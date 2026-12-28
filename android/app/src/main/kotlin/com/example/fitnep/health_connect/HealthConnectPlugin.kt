package com.example.fitnep.health_connect

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Health Connect plugin that communicates with the Flutter side through a
/// method channel.
///
/// Real Health Connect permission handling (calling the Android Health Connect
/// SDK) is not implemented yet. This plugin reports whether the Health Connect
/// app appears to be installed and returns a not-granted permission status so
/// the UI can show the correct empty/disconnected state. When real SDK
/// integration is added, this is the place to wire it up.
class HealthConnectPlugin private constructor(
    private val activity: Activity,
    private val context: Context,
    channel: MethodChannel
) : MethodChannel.MethodCallHandler {

    private var pendingResult: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> {
                result.success(isHealthConnectInstalled())
            }
            "getPermissionStatus" -> {
                // No real permissions have been granted through the SDK yet.
                result.success(mapOf(
                    "granted" to emptyList<String>(),
                    "denied" to listOf(
                        "androidx.health.connect.client.data.type.StepsDataType",
                        "androidx.health.connect.client.data.type.ExerciseSessionDataType",
                    ),
                ))
            }
            "requestPermissions" -> {
                pendingResult = result
                try {
                    val intent = Intent()
                    intent.action = "android.intent.action.VIEW"
                    intent.setPackage("com.google.android.apps.healthdata")
                    if (context.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY) != null) {
                        activity.startActivity(intent)
                    }
                    result.success(mapOf("outcome" to "denied"))
                } catch (e: Exception) {
                    pendingResult = null
                    result.error("request-failed", e.message, null)
                }
            }
            "revokePermissions" -> {
                // Android Health Connect has no public API to programmatically
                // revoke permissions. Return false so the UI can explain that
                // the client must revoke through Android Health Connect settings.
                result.success(false)
            }
            else -> {
                result.notImplemented()
            }
        }
    }

    private fun isHealthConnectInstalled(): Boolean {
        return try {
            context.packageManager.getPackageInfo(
                "com.google.android.apps.healthdata",
                PackageManager.GET_ACTIVITIES
            )
            true
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (pendingResult != null) {
            pendingResult!!.success(mapOf("outcome" to "denied"))
            pendingResult = null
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
            instance?.onActivityResult(requestCode, resultCode, data)
        }
    }
}
