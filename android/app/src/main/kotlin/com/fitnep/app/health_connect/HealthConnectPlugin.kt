package com.fitnep.app.health_connect

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Connects the Flutter app to Android Health Connect. It reports what Health
 * Connect answers and never makes up a reading. Belongs to one activity.
 */
class HealthConnectPlugin(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val reader = HealthConnectReader(activity.applicationContext)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }
    private var permissionResult: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "availability") {
            result.success(reader.availability())
            return
        }
        if (call.method == "install") {
            result.success(open(Intent(Intent.ACTION_VIEW, Uri.parse(STORE_URL)).setPackage("com.android.vending")))
            return
        }
        if (reader.availability() != "available") {
            result.error("unavailable", "Health Connect is not available.", null)
            return
        }
        when (call.method) {
            "granted" -> reply(call.method, result) { reader.granted() }
            "readDays" -> reply(call.method, result) {
                reader.readDays(requireNotNull(call.argument<Number>("start")).toLong())
            }
            "requestPermissions" -> requestPermissions(result)
            "openSettings" -> result.success(openSettings())
            else -> result.notImplemented()
        }
    }

    /**
     * Never blocks the main thread: Health Connect answers on it. The log names
     * the call and a failure, never a reading.
     */
    private fun reply(method: String, result: MethodChannel.Result, read: suspend () -> Any) {
        scope.launch {
            try {
                val answer = read()
                Log.d(TAG, "$method: answered")
                result.success(answer)
            } catch (error: CancellationException) {
                throw error
            } catch (error: SecurityException) {
                Log.w(TAG, "$method: permission refused")
                result.error("permission", "Health Connect refused the read.", null)
            } catch (error: Exception) {
                Log.w(TAG, "$method: ${error.javaClass.simpleName}")
                result.error("failed", error.javaClass.simpleName, null)
            }
        }
    }

    private fun requestPermissions(result: MethodChannel.Result) {
        if (permissionResult != null) {
            result.error("in-progress", "A permission request is already open.", null)
            return
        }
        val permissions = HealthConnectReader.PERMISSIONS.values.toSet()
        permissionResult = result
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                // Part of Android: ordinary runtime permissions.
                activity.requestPermissions(permissions.toTypedArray(), PERMISSION_REQUEST)
            } else {
                // The Health Connect app shows its own screen.
                val intent = PermissionController.createRequestPermissionResultContract()
                    .createIntent(activity, permissions)
                activity.startActivityForResult(intent, PERMISSION_REQUEST)
            }
        } catch (error: RuntimeException) {
            permissionResult = null
            result.error("failed", error.javaClass.simpleName, null)
        }
    }

    /** Asks Health Connect what is granted now, whichever way the request ended. */
    private fun finishPermissionRequest(requestCode: Int) {
        if (requestCode != PERMISSION_REQUEST) return
        val result = permissionResult ?: return
        permissionResult = null
        reply("requestPermissions", result) { reader.granted() }
    }

    fun onRequestPermissionsResult(requestCode: Int) = finishPermissionRequest(requestCode)

    fun onActivityResult(requestCode: Int) = finishPermissionRequest(requestCode)

    /** FitNep's own page in Health Connect, where the client can remove access. */
    private fun openSettings(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            open(Intent("android.health.connect.action.MANAGE_HEALTH_PERMISSIONS")
                .putExtra(Intent.EXTRA_PACKAGE_NAME, activity.packageName))
        ) return true
        return open(Intent(HealthConnectClient.ACTION_HEALTH_CONNECT_SETTINGS))
    }

    private fun open(intent: Intent): Boolean = try {
        activity.startActivity(intent)
        true
    } catch (error: ActivityNotFoundException) {
        false
    } catch (error: SecurityException) {
        false
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        scope.cancel()
        permissionResult = null
    }

    private companion object {
        const val TAG = "HealthConnectPlugin"
        const val CHANNEL = "fitnep/health_connect"
        const val PERMISSION_REQUEST = 6106
        const val STORE_URL =
            "market://details?id=com.google.android.apps.healthdata&url=healthconnect%3A%2F%2Fonboarding"
    }
}
