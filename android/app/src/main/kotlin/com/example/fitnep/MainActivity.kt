package com.example.fitnep

import android.app.UiModeManager
import android.content.ComponentName
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
}
