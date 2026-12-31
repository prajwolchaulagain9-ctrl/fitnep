package com.fitnep.app

import android.Manifest
import android.app.Activity
import android.app.UiModeManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import androidx.work.Configuration
import com.fitnep.app.health_connect.HealthConnectPlugin
import com.fitnep.app.health_connect.HealthConnectBackgroundWorker
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import androidx.work.WorkManager
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequest
import androidx.work.NetworkType
import java.util.concurrent.TimeUnit

class MainActivity : FlutterActivity() {
    private var mealPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        HealthConnectPlugin.registerWith(this, flutterEngine)

        // Initialize WorkManager for background activity synchronization
        WorkManager.initialize(
            this,
            Configuration.Builder()
                .setMinimumLoggingLevel(android.util.Log.DEBUG)
                .build()
        )
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fitnep/launcher_icon")
            .setMethodCallHandler { call, result ->
                if (call.method != "setMode") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val selected = when (call.arguments) {
                    "system" -> "LauncherSystem"
                    "light" -> "LauncherLight"
                    "dark" -> "LauncherDark"
                    else -> {
                        result.error("invalid-mode", "Unknown launcher appearance.", null)
                        return@setMethodCallHandler
                    }
                }
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        // Android uses this persisted mode for the next system splash.
                        val nightMode = when (call.arguments) {
                            "light" -> UiModeManager.MODE_NIGHT_NO
                            "dark" -> UiModeManager.MODE_NIGHT_YES
                            else -> UiModeManager.MODE_NIGHT_AUTO
                        }
                        getSystemService(UiModeManager::class.java)?.setApplicationNightMode(nightMode)
                    }
                    setLauncher(selected)
                    result.success(null)
                } catch (error: RuntimeException) {
                    result.error("launcher-unavailable", error.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fitnep/meal_reminders")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "access" -> result.success(reminderAccess(call.arguments == true))
                        "requestAccess" -> requestMealReminderAccess(result, call.arguments == true)
                        "retainOnly" -> {
                            MealReminderAlarms.retainOnly(this, call.arguments as String?)
                            result.success(null)
                        }
                        "replace" -> {
                            val uid = requireNotNull(call.argument<String>("uid"))
                            val reminders = requireNotNull(call.argument<List<Map<String, Any>>>("reminders"))
                            MealReminderAlarms.replace(this, uid, reminders)
                            result.success(null)
                        }
                        "replaceWeight" -> {
                            val uid = requireNotNull(call.argument<String>("uid"))
                            MealReminderAlarms.replaceWeight(this, uid, call.argument<Map<String, Any?>>("schedule"))
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: RuntimeException) {
                    result.error("meal-reminders-unavailable", error.message, null)
                }
            }

        // Activity sync worker channel for background synchronization scheduling
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WORKER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scheduleBackgroundSync" -> {
                        val uid = call.argument<String>("uid") ?: run {
                            result.error("missing_uid", "UID is required", null)
                            return@setMethodCallHandler
                        }
                        scheduleBackgroundSync(uid)
                        result.success(null)
                    }
                    "cancelBackgroundSync" -> {
                        cancelBackgroundSync()
                        result.success(null)
                    }
                    "getShareActivityData" -> {
                        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        val enabled = prefs.getBoolean(KEY_SHARE_ACTIVITY_DATA, false)
                        result.success(enabled)
                    }
                    "setShareActivityData" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        prefs.edit().putBoolean(KEY_SHARE_ACTIVITY_DATA, enabled).apply()
                        Log.d(TAG, "share_activity_data set to $enabled")
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun scheduleBackgroundSync(uid: String) {
        Log.d(TAG, "scheduleBackgroundSync → scheduling periodic work for uid=$uid")
        val workRequest = PeriodicWorkRequest.Builder(
            HealthConnectBackgroundWorker::class.java,
            15, TimeUnit.MINUTES
        )
            .setConstraints(
                androidx.work.Constraints.Builder()
                    .setRequiredNetworkType(NetworkType.CONNECTED)
                    .build()
            )
            .build()
        WorkManager.getInstance(this)
            .enqueueUniquePeriodicWork(WORK_NAME, ExistingPeriodicWorkPolicy.KEEP, workRequest)
        Log.d(TAG, "scheduleBackgroundSync → work enqueued (KEEP policy)")
    }

    private fun cancelBackgroundSync() {
        Log.d(TAG, "cancelBackgroundSync → canceling periodic work")
        WorkManager.getInstance(this).cancelUniqueWork(WORK_NAME)
        Log.d(TAG, "cancelBackgroundSync → work canceled")
    }

    private fun reminderAccess(weight: Boolean): String {
        val access = MealReminderAlarms.access(this, weight)
        if (access != "notifications") return access
        val permission = Manifest.permission.POST_NOTIFICATIONS
        val canRequest = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED &&
            !shouldShowRequestPermissionRationale(permission) &&
            !getPreferences(MODE_PRIVATE).getBoolean(NOTIFICATION_PERMISSION_REQUESTED, false)
        return if (canRequest) access else "notificationsBlocked"
    }

    private fun requestMealReminderAccess(result: MethodChannel.Result, weight: Boolean) {
        if (mealPermissionResult != null) {
            result.success(null)
            return
        }
        val app = Uri.fromParts("package", packageName, null)
        when (reminderAccess(weight)) {
            "notifications" -> {
                mealPermissionResult = result
                try {
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), MEAL_PERMISSION_REQUEST)
                    getPreferences(MODE_PRIVATE).edit().putBoolean(NOTIFICATION_PERMISSION_REQUESTED, true).apply()
                } catch (error: RuntimeException) {
                    mealPermissionResult = null
                    throw error
                }
                return
            }
            "notificationsBlocked" -> {
                val settings = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                } else {
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, app)
                }
                startActivity(settings)
            }
            "exactAlarms" -> startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, app))
        }
        result.success(null)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == MEAL_PERMISSION_REQUEST) {
            mealPermissionResult?.success(null)
            mealPermissionResult = null
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        HealthConnectPlugin.onActivityResult(requestCode, resultCode, data)
    }

    private fun setLauncher(selected: String) {
        val changes = listOf(selected, "LauncherSystem", "LauncherLight", "LauncherDark")
            .distinct()
            .mapNotNull { alias ->
                val component = ComponentName(packageName, "$packageName.$alias")
                val current = packageManager.getComponentEnabledSetting(component)
                val enabled = current == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                    (current == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && alias == "LauncherSystem")
                val shouldEnable = alias == selected
                if (enabled == shouldEnable) {
                    null
                } else {
                    val state = if (shouldEnable) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                        else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                    component to state
                }
            }
        if (changes.isEmpty()) return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.setComponentEnabledSettings(changes.map { (component, state) ->
                PackageManager.ComponentEnabledSetting(component, state, PackageManager.DONT_KILL_APP)
            })
        } else {
            // The selected alias is first. Keep at least one launcher available.
            for ((component, state) in changes) {
                packageManager.setComponentEnabledSetting(component, state, PackageManager.DONT_KILL_APP)
            }
        }
    }

    private companion object {
        const val MEAL_PERMISSION_REQUEST = 6105
        const val NOTIFICATION_PERMISSION_REQUESTED = "asked_meal_notification_permission"
        const val TAG = "MainActivity"
        const val WORKER_CHANNEL = "fitnep/activity_sync_worker"
        const val WORK_NAME = "fitnep_background_activity_sync"
        const val PREFS_NAME = "fitnep_sync_prefs"
        const val KEY_SHARE_ACTIVITY_DATA = "share_activity_data"
    }
}
