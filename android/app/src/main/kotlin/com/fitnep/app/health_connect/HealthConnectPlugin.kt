package com.fitnep.app.health_connect

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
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
 * Connect answers and never makes up a reading. Belongs to one activity, or to
 * none while [HealthConnectSyncWorker] runs; then it can only read.
 */
class HealthConnectPlugin(
    context: Context,
    messenger: BinaryMessenger,
    private val activity: Activity? = null,
) : MethodChannel.MethodCallHandler {
    private val context = context.applicationContext
    private val reader = HealthConnectReader(this.context)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }
    private var permissionResult: MethodChannel.Result? = null

    /** What the open permission request answers with. */
    private var permissionAnswer: suspend () -> Any = { reader.granted() }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "availability") {
            result.success(reader.availability())
            return
        }
        if (call.method == "install") {
            result.success(open(Intent(Intent.ACTION_VIEW, Uri.parse(STORE_URL)).setPackage("com.android.vending")))
            return
        }
        // Cancelling must also work after Health Connect was removed.
        if (call.method == "cancelSync") {
            HealthConnectSyncWorker.cancel(context)
            result.success(null)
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
            "background" -> reply(call.method, result) { reader.background() }
            "scheduleSync" -> reply(call.method, result) {
                HealthConnectSyncWorker.schedule(context)
                true
            }
            "requestPermissions" ->
                requestPermissions(result, HealthConnectReader.PERMISSIONS.values.toSet()) { reader.granted() }
            "requestBackground" ->
                requestPermissions(result, setOf(HealthConnectReader.BACKGROUND_PERMISSION)) { reader.background() }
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

    private fun requestPermissions(
        result: MethodChannel.Result,
        permissions: Set<String>,
        answer: suspend () -> Any,
    ) {
        if (activity == null) {
            result.error("failed", "FitNep is not open.", null)
            return
        }
        if (permissionResult != null) {
            result.error("in-progress", "A permission request is already open.", null)
            return
        }
        permissionResult = result
        permissionAnswer = answer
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
        reply("requestPermissions", result, permissionAnswer)
    }

    fun onRequestPermissionsResult(requestCode: Int) = finishPermissionRequest(requestCode)

    fun onActivityResult(requestCode: Int) = finishPermissionRequest(requestCode)

    /** FitNep's own page in Health Connect, where the client can remove access. */
    private fun openSettings(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            open(Intent("android.health.connect.action.MANAGE_HEALTH_PERMISSIONS")
                .putExtra(Intent.EXTRA_PACKAGE_NAME, context.packageName))
        ) return true
        return open(Intent(HealthConnectClient.ACTION_HEALTH_CONNECT_SETTINGS))
    }

    private fun open(intent: Intent): Boolean = try {
        activity?.startActivity(intent)
        activity != null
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
