package com.fitnep.app.health_connect

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResult
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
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
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

private const val TAG = "HealthConnectPlugin"

/// Health Connect plugin that integrates with the real Android Health Connect SDK
/// (androidx.health:health-connect-client:1.0.0-alpha03).
///
/// All Health Connect reads are performed asynchronously through [scope] so the
/// Flutter platform (main) thread is never blocked. Blocking the main thread
/// with [kotlinx.coroutines.runBlocking] while Health Connect delivers its
/// asynchronous result back to the main-thread Looper prevents the read from
/// completing and the MethodChannel response from being sent back to Flutter,
/// which leaves the UI without real records even when permissions are granted.
class HealthConnectPlugin private constructor(
    private val activity: Activity,
    private val context: Context,
    channel: MethodChannel
) : MethodChannel.MethodCallHandler {

    private var pendingResult: MethodChannel.Result? = null
    /// Coroutine scope used to run Health Connect suspend functions without
    /// blocking the platform thread.
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val client: HealthConnectClient? = try {
        Log.d(TAG, "Initializing Health Connect client")
        HealthConnectClient.getOrCreate(context)
    } catch (e: Exception) {
        Log.e(TAG, "Failed to initialize Health Connect client", e)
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
                    scope.launch {
                        val granted = try {
                            permissionController?.getGrantedPermissions(readPermissions) ?: emptySet()
                        } catch (e: Exception) {
                            Log.e(TAG, "getGrantedPermissions failed", e)
                            emptySet()
                        }
                        val grantedDescriptions = granted.filter { p ->
                            readPermissionDescriptions.containsKey(p)
                        }.map { p -> readPermissionDescriptions[p]!! }
                        Log.d(
                            TAG,
                            "Permission result: outcome=${if (grantedDescriptions.isNotEmpty()) "granted" else "denied"} " +
                                "granted=$grantedDescriptions denied=${readPermissionDescriptions.values.minus(grantedDescriptions)}"
                        )
                        val outcome = if (grantedDescriptions.isNotEmpty()) "granted" else "denied"
                        pending.success(mapOf(
                            "outcome" to outcome,
                            "granted" to grantedDescriptions,
                            "denied" to readPermissionDescriptions.values.minus(grantedDescriptions)
                        ))
                    }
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
            Log.w(TAG, "Health Connect client unavailable; stubbing ${call.method}")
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
                scope.launch {
                    try {
                        result.success(getPermissionStatus())
                    } catch (e: Exception) {
                        Log.e(TAG, "getPermissionStatus failed", e)
                        result.success(mapOf(
                            "granted" to emptyList<String>(),
                            "denied" to readPermissionDescriptions.values.toList()
                        ))
                    }
                }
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
                scope.launch {
                    try {
                        result.success(readStepsData())
                    } catch (e: Exception) {
                        Log.e(TAG, "readSteps failed", e)
                        result.success(hashMapOf<String, Any>().apply {
                            put("totalSteps", 0)
                            put("error", e.message ?: "Unknown error")
                        })
                    }
                }
            }
            "readActivity" -> {
                scope.launch {
                    try {
                        result.success(readActivityData())
                    } catch (e: Exception) {
                        Log.e(TAG, "readActivity failed", e)
                        result.success(hashMapOf<String, Any>().apply {
                            put("totalActiveMinutes", 0)
                            put("error", e.message ?: "Unknown error")
                        })
                    }
                }
            }
            "readDistance" -> {
                scope.launch {
                    try {
                        result.success(readDistanceData())
                    } catch (e: Exception) {
                        Log.e(TAG, "readDistance failed", e)
                        result.success(hashMapOf<String, Any>().apply {
                            put("totalDistanceMeters", 0.0)
                            put("error", e.message ?: "Unknown error")
                        })
                    }
                }
            }
            "readCalories" -> {
                scope.launch {
                    try {
                        result.success(readCaloriesData())
                    } catch (e: Exception) {
                        Log.e(TAG, "readCalories failed", e)
                        result.success(hashMapOf<String, Any>().apply {
                            put("totalActiveCaloriesKcal", 0.0)
                            put("error", e.message ?: "Unknown error")
                        })
                    }
                }
            }
            "revokePermissions" -> {
                result.success(false)
            }
            "isBackgroundReadSupported" -> {
                try {
                    context.packageManager.getPermissionInfo("android.permission.health.READ_HEALTH_DATA_IN_BACKGROUND", 0)
                    result.success(true)
                } catch (e: PackageManager.NameNotFoundException) {
                    result.success(false)
                }
            }
            "getBackgroundReadPermissionStatus" -> {
                try {
                    val perm = "android.permission.health.READ_HEALTH_DATA_IN_BACKGROUND"
                    val granted = ContextCompat.checkSelfPermission(context, perm) == PackageManager.PERMISSION_GRANTED
                    result.success(mapOf(
                        "granted" to if (granted) listOf(perm) else emptyList(),
                        "denied" to if (granted) emptyList() else listOf(perm)
                    ))
                } catch (e: Exception) {
                    Log.e(TAG, "getBackgroundReadPermissionStatus failed", e)
                    result.success(mapOf(
                        "granted" to emptyList<String>(),
                        "denied" to listOf("android.permission.health.READ_HEALTH_DATA_IN_BACKGROUND")
                    ))
                }
            }
            "requestBackgroundReadPermission" -> {
                try {
                    val perm = "android.permission.health.READ_HEALTH_DATA_IN_BACKGROUND"
                    if (ContextCompat.checkSelfPermission(context, perm) == PackageManager.PERMISSION_GRANTED) {
                        result.success(mapOf(
                            "outcome" to listOf("granted"),
                            "granted" to listOf(perm),
                            "denied" to emptyList<String>()
                        ))
                    } else {
                        // Direct the user to app settings where they can grant
                        // the READ_HEALTH_DATA_IN_BACKGROUND permission.
                        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", context.packageName, null))
                        if (activity is ComponentActivity) {
                            val launcher = (activity as ComponentActivity).registerForActivityResult(
                                ActivityResultContracts.StartActivityForResult()
                            ) { result: ActivityResult ->
                                val grantedNow = ContextCompat.checkSelfPermission(context, perm) == PackageManager.PERMISSION_GRANTED
                                pendingResult?.success(mapOf(
                                    "outcome" to listOf(if (grantedNow) "granted" else "denied"),
                                    "granted" to if (grantedNow) listOf(perm) else emptyList<String>(),
                                    "denied" to if (grantedNow) emptyList<String>() else listOf(perm)
                                ))
                                pendingResult = null
                            }
                            pendingResult = result
                            launcher.launch(intent)
                        } else {
                            result.success(mapOf(
                                "outcome" to listOf("denied"),
                                "granted" to emptyList<String>(),
                                "denied" to listOf(perm)
                            ))
                        }
                    }
                } catch (e: Exception) {
                    Log.e(TAG, "requestBackgroundReadPermission failed", e)
                    result.success(mapOf(
                        "outcome" to listOf("denied"),
                        "granted" to emptyList<String>(),
                        "denied" to listOf("android.permission.health.READ_HEALTH_DATA_IN_BACKGROUND")
                    ))
                }
            }
            else -> {
                result.notImplemented()
            }
        }
    }

    /// Queries the current permission status for steps and activity data types.
    private suspend fun getPermissionStatus(): Map<String, Any> {
        val ctrl = permissionController ?: return mapOf(
            "granted" to emptyList<String>(),
            "denied" to readPermissionDescriptions.values.toList()
        )
        Log.d(TAG, "getPermissionStatus: querying granted permissions")
        val granted = try {
            ctrl.getGrantedPermissions(readPermissions)
        } catch (e: Exception) {
            Log.e(TAG, "getGrantedPermissions failed", e)
            emptySet()
        }
        val grantedDescriptions = granted.filter { p ->
            readPermissionDescriptions.containsKey(p)
        }.map { p -> readPermissionDescriptions[p]!! }
        val deniedDescriptions =
            readPermissionDescriptions.values.minus(grantedDescriptions)
        Log.d(
            TAG,
            "getPermissionStatus: granted=$grantedDescriptions denied=$deniedDescriptions"
        )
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
    private suspend fun readStepsData(): Map<String, Any> {
        val cl = client ?: return hashMapOf("totalSteps" to 0, "error" to "Health Connect not available")
        return try {
            val (startTime, endTime) = todayTimeRange()
            Log.d(TAG, "readSteps: querying Health Connect steps $startTime to $endTime")
            val request: ReadRecordsRequest<StepsRecord> = ReadRecordsRequest(
                StepsRecord::class,
                TimeRangeFilter.between(startTime, endTime),
                emptySet(),
                true,
                100,
                null
            )
            val response = cl.readRecords(request)
            Log.d(TAG, "readSteps: native returned ${response.records.size} records")
            var totalSteps = 0
            for (record in response.records) {
                if (record is StepsRecord) {
                    totalSteps += record.count.toInt()
                }
            }
            Log.d(TAG, "readSteps: totalSteps=$totalSteps recordCount=${response.records.size}")
            hashMapOf<String, Any>().apply {
                put("totalSteps", totalSteps)
                put("recordCount", response.records.size)
                put("source", "HEALTH_CONNECT")
            }
        } catch (e: Exception) {
            Log.e(TAG, "readSteps failed", e)
            hashMapOf<String, Any>().apply {
                put("totalSteps", 0)
                put("error", e.message ?: "Unknown error")
            }
        }
    }

    /// Reads today's active minutes from Health Connect exercise sessions.
    private suspend fun readActivityData(): Map<String, Any> {
        val cl = client ?: return hashMapOf("totalActiveMinutes" to 0, "error" to "Health Connect not available")
        return try {
            val (startTime, endTime) = todayTimeRange()
            Log.d(TAG, "readActivity: querying Health Connect exercise sessions $startTime to $endTime")
            val request: ReadRecordsRequest<ExerciseSessionRecord> = ReadRecordsRequest(
                ExerciseSessionRecord::class,
                TimeRangeFilter.between(startTime, endTime),
                emptySet(),
                true,
                100,
                null
            )
            val response = cl.readRecords(request)
            Log.d(TAG, "readActivity: native returned ${response.records.size} records")
            var totalActiveMinutes = 0
            for (record in response.records) {
                if (record is ExerciseSessionRecord) {
                    val duration =
                        record.endTime.toEpochMilli() - record.startTime.toEpochMilli()
                    totalActiveMinutes += (duration / 60000).toInt()
                }
            }
            Log.d(TAG, "readActivity: totalActiveMinutes=$totalActiveMinutes recordCount=${response.records.size}")
            hashMapOf<String, Any>().apply {
                put("totalActiveMinutes", totalActiveMinutes)
                put("recordCount", response.records.size)
                put("source", "HEALTH_CONNECT")
            }
        } catch (e: Exception) {
            Log.e(TAG, "readActivity failed", e)
            hashMapOf<String, Any>().apply {
                put("totalActiveMinutes", 0)
                put("error", e.message ?: "Unknown error")
            }
        }
    }

    /// Reads today's total distance from Health Connect distance records.
    private suspend fun readDistanceData(): Map<String, Any> {
        val cl = client ?: return hashMapOf("totalDistanceMeters" to 0.0, "error" to "Health Connect not available")
        return try {
            val (startTime, endTime) = todayTimeRange()
            Log.d(TAG, "readDistance: querying Health Connect distance $startTime to $endTime")
            val request: ReadRecordsRequest<DistanceRecord> = ReadRecordsRequest(
                DistanceRecord::class,
                TimeRangeFilter.between(startTime, endTime),
                emptySet(),
                true,
                100,
                null
            )
            val response = cl.readRecords(request)
            Log.d(TAG, "readDistance: native returned ${response.records.size} records")
            var totalDistanceMeters = 0.0
            for (record in response.records) {
                if (record is DistanceRecord) {
                    totalDistanceMeters += record.distance.inMeters
                }
            }
            Log.d(TAG, "readDistance: totalDistanceMeters=$totalDistanceMeters recordCount=${response.records.size}")
            hashMapOf<String, Any>().apply {
                put("totalDistanceMeters", totalDistanceMeters)
                put("recordCount", response.records.size)
                put("source", "HEALTH_CONNECT")
            }
        } catch (e: Exception) {
            Log.e(TAG, "readDistance failed", e)
            hashMapOf<String, Any>().apply {
                put("totalDistanceMeters", 0.0)
                put("error", e.message ?: "Unknown error")
            }
        }
    }

    /// Reads today's total active calories burned from Health Connect.
    private suspend fun readCaloriesData(): Map<String, Any> {
        val cl = client ?: return hashMapOf("totalActiveCaloriesKcal" to 0.0, "error" to "Health Connect not available")
        return try {
            val (startTime, endTime) = todayTimeRange()
            Log.d(TAG, "readCalories: querying Health Connect active calories $startTime to $endTime")
            val request: ReadRecordsRequest<ActiveCaloriesBurnedRecord> = ReadRecordsRequest(
                ActiveCaloriesBurnedRecord::class,
                TimeRangeFilter.between(startTime, endTime),
                emptySet(),
                true,
                100,
                null
            )
            val response = cl.readRecords(request)
            Log.d(TAG, "readCalories: native returned ${response.records.size} records")
            var totalActiveCaloriesKcal = 0.0
            for (record in response.records) {
                if (record is ActiveCaloriesBurnedRecord) {
                    totalActiveCaloriesKcal += record.energy.inCalories / 1000.0
                }
            }
            Log.d(TAG, "readCalories: totalActiveCaloriesKcal=$totalActiveCaloriesKcal recordCount=${response.records.size}")
            hashMapOf<String, Any>().apply {
                put("totalActiveCaloriesKcal", totalActiveCaloriesKcal)
                put("recordCount", response.records.size)
                put("source", "HEALTH_CONNECT")
            }
        } catch (e: Exception) {
            Log.e(TAG, "readCalories failed", e)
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
