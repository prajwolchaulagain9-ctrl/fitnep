package com.fitnep.app.health_connect

import android.app.Activity
import android.content.Context
import android.content.Intent
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.Permission
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.response.ReadRecordsResponse
import androidx.health.connect.client.records.ActiveCaloriesBurnedRecord
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.time.TimeRangeFilter
import androidx.health.connect.client.units.Energy
import androidx.health.connect.client.units.Length
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import kotlinx.coroutines.runBlocking
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Health Connect plugin that integrates with the real Android Health Connect SDK
/// (androidx.health:health-connect-client:1.0.0-alpha03).
class HealthConnectPlugin private constructor(
    private val activity: Activity,
    private val context: Context,
    channel: MethodChannel
) : MethodChannel.MethodCallHandler {

    private var pendingResult: MethodChannel.Result? = null
    private val client: HealthConnectClient? = try {
        HealthConnectClient.getOrCreate(context)
    } catch (_: Exception) {
        null
    }
    private val permissionController: PermissionController? = client?.permissionController

    /// Mapping from permission to a human-readable description.
    private val readPermissionDescriptions = mapOf(
        Permission.createReadPermission(StepsRecord::class) to "StepsRecord",
        Permission.createReadPermission(ExerciseSessionRecord::class) to
            "ExerciseSessionRecord",
        Permission.createReadPermission(DistanceRecord::class) to "DistanceRecord",
        Permission.createReadPermission(ActiveCaloriesBurnedRecord::class) to
            "ActiveCaloriesBurnedRecord"
    )

    /// Permission types to request: read steps and read exercise sessions.
    private val readPermissions: Set<Permission> = readPermissionDescriptions.keys

    /// Activity result launcher for the system permission request.
    private val permissionLauncher: ActivityResultLauncher<Set<Permission>>? =
        if (permissionController != null && activity is ComponentActivity) {
            activity.registerForActivityResult(
                permissionController.createRequestPermissionActivityContract()
            ) { result: Set<Permission> ->
                val pending = pendingResult
                pendingResult = null
                if (pending != null) {
                    val granted = runBlocking {
                        permissionController.getGrantedPermissions(readPermissions)
                    }
                    val grantedDescriptions = granted.filter { p ->
                        readPermissionDescriptions.containsKey(p)
                    }.map { p -> readPermissionDescriptions[p]!! }
                    val outcome = if (grantedDescriptions.isNotEmpty()) "granted" else "denied"
                    pending.success(mapOf(
                        "outcome" to outcome,
                        "granted" to grantedDescriptions,
                        "denied" to readPermissionDescriptions.values.minus(grantedDescriptions)
                    ))
                }
            }
        } else {
            null
        }

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (client == null || permissionController == null) {
            when (call.method) {
                "isAvailable" -> result.success(false)
                "getPermissionStatus" -> result.success(mapOf(
                    "granted" to emptyList<String>(),
                    "denied" to readPermissionDescriptions.values.toList()
                ))
                "requestPermissions" -> result.success(mapOf(
                    "outcome" to "denied",
                    "granted" to emptyList<String>(),
                    "denied" to readPermissionDescriptions.values.toList()
                ))
                "readSteps" -> result.success(hashMapOf("totalSteps" to 0, "error" to "Health Connect not available"))
                "readActivity" -> result.success(hashMapOf("totalActiveMinutes" to 0, "error" to "Health Connect not available"))
                "readDistance" -> result.success(hashMapOf("totalDistanceMeters" to 0.0, "error" to "Health Connect not available"))
                "readCalories" -> result.success(hashMapOf("totalActiveCaloriesKcal" to 0.0, "error" to "Health Connect not available"))
                else -> result.success(false)
            }
            return
        }

        when (call.method) {
            "isAvailable" -> {
                result.success(true)
            }
            "getPermissionStatus" -> {
                result.success(getPermissionStatus())
            }
            "requestPermissions" -> {
                pendingResult = result
                permissionLauncher?.launch(readPermissions) ?: result.success(mapOf(
                    "outcome" to "denied",
                    "granted" to emptyList<String>(),
                    "denied" to readPermissionDescriptions.values.toList()
                ))
            }
            "readSteps" -> {
                result.success(readStepsData())
            }
            "readActivity" -> {
                result.success(readActivityData())
            }
            "readDistance" -> {
                result.success(readDistanceData())
            }
            "readCalories" -> {
                result.success(readCaloriesData())
            }
            "revokePermissions" -> {
                result.success(false)
            }
            else -> {
                result.notImplemented()
            }
        }
    }

    /// Queries the current permission status for steps and activity data types.
    private fun getPermissionStatus(): Map<String, Any> {
        val ctrl = permissionController ?: return mapOf(
            "granted" to emptyList<String>(),
            "denied" to readPermissionDescriptions.values.toList()
        )
        val granted = runBlocking {
            ctrl.getGrantedPermissions(readPermissions)
        }
        val grantedDescriptions = granted.filter { p ->
            readPermissionDescriptions.containsKey(p)
        }.map { p -> readPermissionDescriptions[p]!! }
        val deniedDescriptions =
            readPermissionDescriptions.values.minus(grantedDescriptions)
        return mapOf(
            "granted" to grantedDescriptions,
            "denied" to deniedDescriptions
        )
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

    /// Reads today's step count from Health Connect.
    private fun readStepsData(): Map<String, Any> {
        val cl = client ?: return hashMapOf("totalSteps" to 0, "error" to "Health Connect not available")
        return try {
            val (startTime, endTime) = todayTimeRange()
            val request: ReadRecordsRequest<StepsRecord> = ReadRecordsRequest(
                StepsRecord::class,
                TimeRangeFilter.between(startTime, endTime),
                emptySet(),
                true,
                100,
                null
            )
            val response = runBlocking {
                cl.readRecords(request)
            }
            var totalSteps = 0
            for (record in response.records) {
                if (record is StepsRecord) {
                    totalSteps += record.count.toInt()
                }
            }
            hashMapOf<String, Any>().apply {
                put("totalSteps", totalSteps)
                put("recordCount", response.records.size)
                put("source", "HEALTH_CONNECT")
            }
        } catch (e: Exception) {
            hashMapOf<String, Any>().apply {
                put("totalSteps", 0)
                put("error", e.message ?: "Unknown error")
            }
        }
    }

    /// Reads today's active minutes from Health Connect exercise sessions.
    private fun readActivityData(): Map<String, Any> {
        val cl = client ?: return hashMapOf("totalActiveMinutes" to 0, "error" to "Health Connect not available")
        return try {
            val (startTime, endTime) = todayTimeRange()
            val request: ReadRecordsRequest<ExerciseSessionRecord> = ReadRecordsRequest(
                ExerciseSessionRecord::class,
                TimeRangeFilter.between(startTime, endTime),
                emptySet(),
                true,
                100,
                null
            )
            val response = runBlocking {
                cl.readRecords(request)
            }
            var totalActiveMinutes = 0
            for (record in response.records) {
                if (record is ExerciseSessionRecord) {
                    val duration =
                        record.endTime.toEpochMilli() - record.startTime.toEpochMilli()
                    totalActiveMinutes += (duration / 60000).toInt()
                }
            }
            hashMapOf<String, Any>().apply {
                put("totalActiveMinutes", totalActiveMinutes)
                put("recordCount", response.records.size)
                put("source", "HEALTH_CONNECT")
            }
        } catch (e: Exception) {
            hashMapOf<String, Any>().apply {
                put("totalActiveMinutes", 0)
                put("error", e.message ?: "Unknown error")
            }
        }
    }

    /// Reads today's total distance from Health Connect distance records.
    ///
    /// Queries [DistanceRecord] entries for the current local calendar day and
    /// aggregates their [DistanceRecord.distance] values (in meters).
    ///
    /// Returns the total distance in **meters** under the key
    /// `"totalDistanceMeters"`, along with `"recordCount"` and `"source"`.
    private fun readDistanceData(): Map<String, Any> {
        val cl = client ?: return hashMapOf("totalDistanceMeters" to 0.0, "error" to "Health Connect not available")
        return try {
            val (startTime, endTime) = todayTimeRange()
            val request: ReadRecordsRequest<DistanceRecord> = ReadRecordsRequest(
                DistanceRecord::class,
                TimeRangeFilter.between(startTime, endTime),
                emptySet(),
                true,
                100,
                null
            )
            val response = runBlocking {
                cl.readRecords(request)
            }
            var totalDistanceMeters = 0.0
            for (record in response.records) {
                if (record is DistanceRecord) {
                    totalDistanceMeters += record.distance.inMeters
                }
            }
            hashMapOf<String, Any>().apply {
                put("totalDistanceMeters", totalDistanceMeters)
                put("recordCount", response.records.size)
                put("source", "HEALTH_CONNECT")
            }
        } catch (e: Exception) {
            hashMapOf<String, Any>().apply {
                put("totalDistanceMeters", 0.0)
                put("error", e.message ?: "Unknown error")
            }
        }
    }

    /// Reads today's total active calories burned from Health Connect.
    ///
    /// Queries [ActiveCaloriesBurnedRecord] entries for the current local
    /// calendar day and aggregates their [ActiveCaloriesBurnedRecord.energy]
    /// values (converted from calories to kilocalories).
    ///
    /// Returns the total active calories in **kcal** under the key
    /// `"totalActiveCaloriesKcal"`, along with `"recordCount"` and `"source"`.
    private fun readCaloriesData(): Map<String, Any> {
        val cl = client ?: return hashMapOf("totalActiveCaloriesKcal" to 0.0, "error" to "Health Connect not available")
        return try {
            val (startTime, endTime) = todayTimeRange()
            val request: ReadRecordsRequest<ActiveCaloriesBurnedRecord> = ReadRecordsRequest(
                ActiveCaloriesBurnedRecord::class,
                TimeRangeFilter.between(startTime, endTime),
                emptySet(),
                true,
                100,
                null
            )
            val response = runBlocking {
                cl.readRecords(request)
            }
            var totalActiveCaloriesKcal = 0.0
            for (record in response.records) {
                if (record is ActiveCaloriesBurnedRecord) {
                    totalActiveCaloriesKcal += record.energy.inCalories / 1000.0
                }
            }
            hashMapOf<String, Any>().apply {
                put("totalActiveCaloriesKcal", totalActiveCaloriesKcal)
                put("recordCount", response.records.size)
                put("source", "HEALTH_CONNECT")
            }
        } catch (e: Exception) {
            hashMapOf<String, Any>().apply {
                put("totalActiveCaloriesKcal", 0.0)
                put("error", e.message ?: "Unknown error")
            }
        }
    }

    companion object {
        const val CHANNEL = "fitnep/health_connect"

        private var instance: HealthConnectPlugin? = null

        fun registerWith(activity: Activity, flutterEngine: FlutterEngine) {
            instance = HealthConnectPlugin(
                activity,
                activity.applicationContext,
                MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            )
        }

        fun getInstance(): HealthConnectPlugin? = instance

        fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
            // Not used with ActivityResultLauncher; kept for compatibility.
        }
    }
}
