package com.example.fitnep.health_connect

import android.app.Activity
import android.content.Context
import android.content.Intent
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.data.type.StepsDataType
import androidx.health.connect.client.data.type.ExerciseSessionDataType
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class HealthConnectPlugin private constructor(
    private val activity: Activity,
    private val context: Context,
    channel: MethodChannel
) : MethodChannel.MethodCallHandler {

    private var pendingResult: MethodChannel.Result? = null
    private val client = HealthConnectClient.getOrCreate(context)

    private val readTypeNames = setOf(
        StepsDataType::class.java.name,
        ExerciseSessionDataType::class.java.name,
    )

    private val readTypes = setOf(
        StepsDataType::class.java,
        ExerciseSessionDataType::class.java,
    )

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> {
                try {
                    HealthConnectClient.getProviderPackageName(context)
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "getPermissionStatus" -> {
                try {
                    val status = client.getPermissionStatusForApplication(readTypeNames)
                    val granted = mutableListOf<String>()
                    val denied = mutableListOf<String>()
                    for ((typeName, intStatus) in status) {
                        when (intStatus) {
                            PermissionController.PermissionStatus.GRANTED -> granted.add(typeName)
                            else -> denied.add(typeName)
                        }
                    }
                    result.success(mapOf(
                        "granted" to granted,
                        "denied" to denied,
                    ))
                } catch (e: Exception) {
                    result.success(mapOf(
                        "granted" to emptyList<String>(),
                        "denied" to readTypeNames.toList(),
                    ))
                }
            }
            "requestPermissions" -> {
                pendingResult = result
                try {
                    val intent = PermissionController.createRequestPermissionResultIntent(
                        context,
                        readTypes,
                        emptySet()
                    )
                    activity.startActivityForResult(intent, REQUEST_CODE)
                    result.success(null)
                } catch (e: Exception) {
                    pendingResult = null
                    result.error("request-failed", e.message, null)
                }
            }
            else -> {
                result.notImplemented()
            }
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_CODE && pendingResult != null) {
            val outcome = if (resultCode == Activity.RESULT_OK) "granted" else "denied"
            pendingResult!!.success(mapOf(
                "outcome" to outcome,
            ))
            pendingResult = null
        }
    }

    companion object {
        const val CHANNEL = "fitnep/health_connect"
        private const val REQUEST_CODE = 6106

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
