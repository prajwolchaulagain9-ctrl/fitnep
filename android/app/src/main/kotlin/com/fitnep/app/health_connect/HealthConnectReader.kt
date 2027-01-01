package com.fitnep.app.health_connect

import android.content.Context
import android.os.Build
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.HealthConnectFeatures
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.ActiveCaloriesBurnedRecord
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.request.AggregateGroupByDurationRequest
import androidx.health.connect.client.time.TimeRangeFilter
import java.time.Duration
import java.time.Instant

/**
 * Reads step, exercise, distance and active calorie totals from Health Connect.
 * Read-only: FitNep never writes to it.
 *
 * The Health Connect library needs Android 8 and Health Connect itself needs
 * Android 9, while FitNep runs on Android 7. Call [availability] first; nothing
 * else here may be used unless it is "available".
 */
internal class HealthConnectReader(private val context: Context) {
    private val client by lazy { HealthConnectClient.getOrCreate(context) }

    fun availability(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return "unavailable"
        return when (HealthConnectClient.getSdkStatus(context)) {
            HealthConnectClient.SDK_AVAILABLE -> "available"
            HealthConnectClient.SDK_UNAVAILABLE_PROVIDER_UPDATE_REQUIRED -> "install"
            else -> "unavailable"
        }
    }

    /** Which of [PERMISSIONS] the client has granted, for example "steps". */
    suspend fun granted(): List<String> {
        val granted = client.permissionController.getGrantedPermissions()
        return PERMISSIONS.filterValues { it in granted }.keys.toList()
    }

    /**
     * Whether FitNep may read while it is closed: "granted", "denied", or
     * "unsupported" by this phone's Health Connect.
     */
    suspend fun background(): String = when {
        client.features.getFeatureStatus(HealthConnectFeatures.FEATURE_READ_HEALTH_DATA_IN_BACKGROUND) !=
            HealthConnectFeatures.FEATURE_STATUS_AVAILABLE -> "unsupported"
        BACKGROUND_PERMISSION in client.permissionController.getGrantedPermissions() -> "granted"
        else -> "denied"
    }

    /**
     * Totals of 24-hour days from [startMillis] up to now. The caller chooses the
     * start of a Nepal day; Nepal has no daylight saving, so every day has 24 hours.
     *
     * Health Connect's own aggregation counts a walk once when several apps or
     * devices recorded it. Records must never be added up here. A day without data
     * has no entry, or a null value, and is never reported as 0.
     */
    suspend fun readDays(startMillis: Long): Map<String, Any> {
        val allowed = granted()
        val metrics = buildSet {
            if ("steps" in allowed) add(StepsRecord.COUNT_TOTAL)
            if ("activity" in allowed) add(ExerciseSessionRecord.EXERCISE_DURATION_TOTAL)
            if ("distance" in allowed) add(DistanceRecord.DISTANCE_TOTAL)
            if ("calories" in allowed) add(ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL)
        }
        val start = Instant.ofEpochMilli(startMillis)
        // Taken before reading, so a later step is never claimed to be included.
        val now = Instant.ofEpochMilli(System.currentTimeMillis())
        val days = if (metrics.isEmpty() || !start.isBefore(now)) emptyList() else
            client.aggregateGroupByDuration(
                AggregateGroupByDurationRequest(metrics, TimeRangeFilter.between(start, now), Duration.ofDays(1))
            ).map { day ->
                mapOf(
                    "start" to day.startTime.toEpochMilli(),
                    "steps" to day.result[StepsRecord.COUNT_TOTAL],
                    "active_minutes" to day.result[ExerciseSessionRecord.EXERCISE_DURATION_TOTAL]?.toMinutes(),
                    "distance_meters" to day.result[DistanceRecord.DISTANCE_TOTAL]?.inMeters,
                    "active_calories_kcal" to
                        day.result[ActiveCaloriesBurnedRecord.ACTIVE_CALORIES_TOTAL]?.inKilocalories,
                )
            }
        return mapOf("observed" to now.toEpochMilli(), "granted" to allowed, "days" to days)
    }

    companion object {
        const val BACKGROUND_PERMISSION = HealthPermission.PERMISSION_READ_HEALTH_DATA_IN_BACKGROUND

        val PERMISSIONS by lazy {
            mapOf(
                "steps" to HealthPermission.getReadPermission(StepsRecord::class),
                "activity" to HealthPermission.getReadPermission(ExerciseSessionRecord::class),
                "distance" to HealthPermission.getReadPermission(DistanceRecord::class),
                "calories" to HealthPermission.getReadPermission(ActiveCaloriesBurnedRecord::class),
            )
        }
    }
}
