package com.fitnep.app.health_connect

import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.Permission
import androidx.health.connect.client.records.ActiveCaloriesBurnedRecord
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import androidx.health.connect.client.units.Energy
import androidx.health.connect.client.units.Length
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.SetOptions
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private const val TAG = "HealthConnectBackgroundWorker"

private const val PREFS_NAME = "fitnep_sync_prefs"
private const val KEY_SHARE_ACTIVITY_DATA = "share_activity_data"

private const val BACKGROUND_PERM = "android.permission.health.READ_HEALTH_DATA_IN_BACKGROUND"

/// Worker that synchronizes activity data from Health Connect to Firestore in
/// the background when the app is not in the foreground.
///
/// The worker runs independently of the Flutter UI and verifies all required
/// preconditions before reading Health Connect data or writing to Firestore.
class HealthConnectBackgroundWorker(
    context: Context,
    params: WorkerParameters
) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        return withContext(Dispatchers.Default) {
            Log.d(TAG, "doWork → starting background activity sync")
            sync()
        }
    }

    private suspend fun sync(): Result {
        // 1. Check authentication
        val firebaseAuth = FirebaseAuth.getInstance()
        val currentUser = firebaseAuth.currentUser
        if (currentUser == null) {
            Log.w(TAG, "doWork → not authenticated, skipping sync")
            return Result.success()
        }
        val uid = currentUser.uid

        // 2. Check Health Connect availability
        val healthConnectClient: HealthConnectClient
        try {
            healthConnectClient = HealthConnectClient.getOrCreate(applicationContext)
        } catch (e: Exception) {
            Log.e(TAG, "doWork → Health Connect not available", e)
            return Result.success()
        }

        // 3. Check foreground Health Connect read permissions
        val foregroundPermissions = setOf(
            Permission.createReadPermission(StepsRecord::class),
            Permission.createReadPermission(ExerciseSessionRecord::class),
            Permission.createReadPermission(DistanceRecord::class),
            Permission.createReadPermission(ActiveCaloriesBurnedRecord::class)
        )
        val permissionController = healthConnectClient.permissionController
        if (permissionController == null) {
            Log.e(TAG, "doWork → Health Connect permission controller unavailable")
            return Result.success()
        }
        val grantedForeground = try {
            permissionController.getGrantedPermissions(foregroundPermissions)
        } catch (e: Exception) {
            Log.e(TAG, "doWork → failed to check foreground permissions", e)
            emptySet()
        }
        val foregroundDescriptions = grantedForeground.filter { foregroundPermissions.contains(it) }
        if (foregroundDescriptions.size != foregroundPermissions.size) {
            Log.w(TAG, "doWork → foreground permissions not fully granted")
            return Result.success()
        }

        // 4. Check background-read permission
        if (ContextCompat.checkSelfPermission(applicationContext, BACKGROUND_PERM) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            Log.w(TAG, "doWork → background-read permission not granted")
            return Result.success()
        }

        // 5. Check sharing preference
        val prefs: SharedPreferences = applicationContext.getSharedPreferences(
            PREFS_NAME,
            Context.MODE_PRIVATE
        )
        if (!prefs.getBoolean(KEY_SHARE_ACTIVITY_DATA, false)) {
            Log.w(TAG, "doWork → activity-data sharing disabled")
            return Result.success()
        }

        // 6. Read activity data from Health Connect
        val result = try {
            readAllData(healthConnectClient)
        } catch (e: Exception) {
            Log.e(TAG, "doWork → Health Connect read failed", e)
            return Result.retry()
        }

        // 7. Write to Firestore with deterministic document IDs (Phase 3)
        val firestore = FirebaseFirestore.getInstance()
        val batch = firestore.batch()
        val written = writeRecords(batch, uid, result)

        if (written == 0 && result.isEmpty()) {
            // Empty but successful read — same policy as foreground sync
            Log.d(TAG, "doWork → empty read, no records to write")
        } else if (written == 0) {
            Log.e(TAG, "doWork → batch write had no effect")
            return Result.retry()
        }

        try {
            batch.commit()
        } catch (e: Exception) {
            Log.e(TAG, "doWork → Firestore batch commit failed", e)
            return Result.retry()
        }

        // 8. Update last successful sync timestamp (Phase 4)
        try {
            val metadataRef = firestore
                .collection("client_records")
                .document(uid)
                .collection("activity_sync_state")
                .document("metadata")
            metadataRef.set(
                mapOf(
                    "uid" to uid,
                    "last_successful_sync" to FieldValue.serverTimestamp(),
                ) as Map<String, Any>,
                SetOptions.merge()
            )
        } catch (e: Exception) {
            Log.e(TAG, "doWork → failed to write sync timestamp", e)
            return Result.retry()
        }

        Log.d(TAG, "doWork → background sync completed successfully, $written record(s) written")
        return Result.success()
    }

    /// Reads steps, activity minutes, distance, and calories from Health Connect
    /// for today's time range.
    private suspend fun readAllData(client: HealthConnectClient): Map<String, Any> {
        val (startTime, endTime) = todayTimeRange()

        val steps = readSteps(client, startTime, endTime)
        val activeMinutes = readActivity(client, startTime, endTime)
        val distanceMeters = readDistance(client, startTime, endTime)
        val activeCaloriesKcal = readCalories(client, startTime, endTime)

        return mapOf(
            "steps" to steps,
            "active_minutes" to activeMinutes,
            "distance_meters" to distanceMeters,
            "active_calories_kcal" to activeCaloriesKcal,
            "source" to "HEALTH_CONNECT",
        ) as Map<String, Any>
    }

    private suspend fun readSteps(client: HealthConnectClient, start: Instant, end: Instant): Int {
        val request = ReadRecordsRequest<StepsRecord>(
            StepsRecord::class,
            TimeRangeFilter.between(start, end),
            emptySet(),
            true,
            100,
            null
        )
        val response = client.readRecords(request)
        var total = 0
        for (record in response.records) {
            if (record is StepsRecord) {
                total += record.count.toInt()
            }
        }
        Log.d(TAG, "readSteps → totalSteps=$total recordCount=${response.records.size}")
        return total
    }

    private suspend fun readActivity(client: HealthConnectClient, start: Instant, end: Instant): Int {
        val request = ReadRecordsRequest<ExerciseSessionRecord>(
            ExerciseSessionRecord::class,
            TimeRangeFilter.between(start, end),
            emptySet(),
            true,
            100,
            null
        )
        val response = client.readRecords(request)
        var totalMinutes = 0
        for (record in response.records) {
            if (record is ExerciseSessionRecord) {
                val duration = record.endTime.toEpochMilli() - record.startTime.toEpochMilli()
                totalMinutes += (duration / 60000).toInt()
            }
        }
        Log.d(TAG, "readActivity → totalActiveMinutes=$totalMinutes recordCount=${response.records.size}")
        return totalMinutes
    }

    private suspend fun readDistance(client: HealthConnectClient, start: Instant, end: Instant): Double? {
        val request = ReadRecordsRequest<DistanceRecord>(
            DistanceRecord::class,
            TimeRangeFilter.between(start, end),
            emptySet(),
            true,
            100,
            null
        )
        val response = client.readRecords(request)
        var total = 0.0
        for (record in response.records) {
            if (record is DistanceRecord) {
                total += record.distance.inMeters
            }
        }
        Log.d(TAG, "readDistance → totalDistanceMeters=$total recordCount=${response.records.size}")
        return total
    }

    private suspend fun readCalories(client: HealthConnectClient, start: Instant, end: Instant): Double? {
        val request = ReadRecordsRequest<ActiveCaloriesBurnedRecord>(
            ActiveCaloriesBurnedRecord::class,
            TimeRangeFilter.between(start, end),
            emptySet(),
            true,
            100,
            null
        )
        val response = client.readRecords(request)
        var total = 0.0
        for (record in response.records) {
            if (record is ActiveCaloriesBurnedRecord) {
                total += record.energy.inCalories / 1000.0
            }
        }
        Log.d(TAG, "readCalories → totalActiveCaloriesKcal=$total recordCount=${response.records.size}")
        return total
    }

    /// Writes activity data to Firestore using deterministic document IDs.
    ///
    /// Document ID format: `{uid}_{YYYYMMDD}_HEALTH_CONNECT` (Phase 3)
    /// Uses `SetOptions.merge()` for idempotent writes.
    private suspend fun writeRecords(
        batch: com.google.firebase.firestore.WriteBatch,
        uid: String,
        data: Map<String, Any>
    ): Int {
        val steps = data["steps"] as Int
        val activeMinutes = data["active_minutes"] as Int
        val distanceMeters = data["distance_meters"] as Double?
        val activeCaloriesKcal = data["active_calories_kcal"] as Double?
        val now = ZonedDateTime.now(ZoneId.systemDefault()).toInstant()
        val utcDate = now.atZone(ZoneId.of("UTC")).toLocalDate()
        val dateKey = "${utcDate.year}${utcDate.monthValue.toString().padStart(2, '0')}${utcDate.dayOfMonth.toString().padStart(2, '0')}"
        val docId = "${uid}_${dateKey}_HEALTH_CONNECT"

        val docRef = FirebaseFirestore.getInstance()
            .collection("client_records")
            .document(uid)
            .collection("activity-data")
            .document(docId)

        batch.set(
            docRef,
            mapOf(
                "steps" to steps,
                "active_minutes" to activeMinutes,
                "distance_meters" to distanceMeters,
                "active_calories_kcal" to activeCaloriesKcal,
                "recorded_at" to now.toString(),
                "source" to "HEALTH_CONNECT",
                "is_mock" to false,
            ) as Map<String, Any>,
            SetOptions.merge()
        )

        Log.d(TAG, "writeRecords → docId=$docId")
        return 1
    }

    /// Returns the start and end of today as Instants.
    private fun todayTimeRange(): Pair<Instant, Instant> {
        val now = ZonedDateTime.now(ZoneId.systemDefault())
        val startOfDay = now.toLocalDate().atStartOfDay(now.zone)
        val endOfDay = startOfDay.plusDays(1).minusNanos(1)
        return Pair(
            startOfDay.toInstant(),
            endOfDay.toInstant()
        )
    }

    companion object {
        const val WORKER_NAME = "HealthConnectBackgroundWorker"
    }
}
