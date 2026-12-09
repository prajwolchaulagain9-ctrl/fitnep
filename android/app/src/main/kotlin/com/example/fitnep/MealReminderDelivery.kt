package com.example.fitnep

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

internal fun verifyReminderDelivery(
    context: Context,
    owner: String,
    pending: String,
    complete: (Set<String>) -> Unit,
) {
    val handler = Handler(Looper.getMainLooper())
    val loader = FlutterInjector.instance().flutterLoader()
    var engine: FlutterEngine? = null
    var finished = false
    val allowed = mutableSetOf<String>()

    fun finish() {
        if (finished) return
        finished = true
        handler.removeCallbacksAndMessages(null)
        try {
            complete(allowed)
        } finally {
            engine?.destroy()
        }
    }

    handler.postDelayed({ finish() }, 8_000)
    try {
        loader.startInitialization(context)
        loader.ensureInitializationCompleteAsync(context, null, handler) {
            if (!finished) {
                try {
                    val headless = FlutterEngine(context)
                    engine = headless
                    MethodChannel(headless.dartExecutor.binaryMessenger, "fitnep/reminder_delivery")
                        .setMethodCallHandler { call, result ->
                            when (call.method) {
                                "approved" -> {
                                    allowed.addAll((call.arguments as? List<*>)?.filterIsInstance<String>().orEmpty())
                                    result.success(null)
                                }
                                "checked" -> {
                                    result.success(null)
                                    handler.post { finish() }
                                }
                                else -> result.notImplemented()
                            }
                        }
                    headless.dartExecutor.executeDartEntrypoint(
                        DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "checkReminders"),
                        listOf(owner, pending),
                    )
                } catch (_: RuntimeException) {
                    finish()
                }
            }
        }
    } catch (_: RuntimeException) {
        finish()
    }
}
