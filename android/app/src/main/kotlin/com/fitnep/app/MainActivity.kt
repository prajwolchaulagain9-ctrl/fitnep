package com.fitnep.app

import android.Manifest
import android.app.Activity
import android.app.UiModeManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import com.fitnep.app.health_connect.HealthConnectPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var mealPermissionResult: MethodChannel.Result? = null
    private var healthConnect: HealthConnectPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        healthConnect = HealthConnectPlugin(this, flutterEngine.dartExecutor.binaryMessenger, this)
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
    }

    override fun onStart() {
        super.onStart()
        visible = true
    }

    override fun onStop() {
        visible = false
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        healthConnect?.dispose()
        healthConnect = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /** Android's "how is my data used" link in Health Connect opens the privacy policy. */
    override fun getInitialRoute(): String? =
        if (asksForHealthPrivacy(intent)) PRIVACY_POLICY_ROUTE else super.getInitialRoute()

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (asksForHealthPrivacy(intent)) flutterEngine?.navigationChannel?.pushRouteInformation(PRIVACY_POLICY_ROUTE)
    }

    private fun asksForHealthPrivacy(intent: Intent?) =
        intent?.action == Intent.ACTION_VIEW_PERMISSION_USAGE ||
            intent?.action == "androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE"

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
        healthConnect?.onRequestPermissionsResult(requestCode)
        if (requestCode == MEAL_PERMISSION_REQUEST) {
            mealPermissionResult?.success(null)
            mealPermissionResult = null
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        healthConnect?.onActivityResult(requestCode)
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

    companion object {
        /** FitNep is on screen, so it saves steps itself. */
        @Volatile
        internal var visible = false
            private set

        private const val MEAL_PERMISSION_REQUEST = 6105
        private const val PRIVACY_POLICY_ROUTE = "/privacy-policy"
        private const val NOTIFICATION_PERMISSION_REQUESTED = "asked_meal_notification_permission"
    }
}
