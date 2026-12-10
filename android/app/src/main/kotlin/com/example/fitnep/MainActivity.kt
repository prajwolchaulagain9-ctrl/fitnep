package com.example.fitnep

import android.Manifest
import android.app.UiModeManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var mealPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
                        "access" -> result.success(MealReminderAlarms.access(this, call.arguments == true))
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
    }

    private fun requestMealReminderAccess(result: MethodChannel.Result, weight: Boolean) {
        val app = Uri.fromParts("package", packageName, null)
        when (MealReminderAlarms.access(this, weight)) {
            "notifications" -> {
                val permission = Manifest.permission.POST_NOTIFICATIONS
                val prefs = getPreferences(MODE_PRIVATE)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED &&
                    (!prefs.getBoolean("asked_meal_notification_permission", false) || shouldShowRequestPermissionRationale(permission))
                ) {
                    if (mealPermissionResult == null) {
                        prefs.edit().putBoolean("asked_meal_notification_permission", true).apply()
                        mealPermissionResult = result
                        try {
                            requestPermissions(arrayOf(permission), MEAL_PERMISSION_REQUEST)
                        } catch (error: RuntimeException) {
                            mealPermissionResult = null
                            throw error
                        }
                    } else {
                        result.success(null)
                    }
                    return
                }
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
    }
}
