package com.example.fitnep

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

internal fun verifyMealReminderDelivery(
    context: Context,
    owner: String,
    pending: String,
    complete: (Set<String>) -> Unit,
) {
    val handler = Handler(Looper.getMainLooper())
    val loader = FlutterInjector.instance().flutterLoader()
    var engine: FlutterEngine? = null
    var finished = false

    fun finish(allowed: Set<String>) {
        if (finished) return
        finished = true
        handler.removeCallbacksAndMessages(null)
        try {
            complete(allowed)
        } finally {
            engine?.destroy()
        }
    }

    handler.postDelayed({ finish(emptySet()) }, 8_000)
    try {
        loader.startInitialization(context)
        loader.ensureInitializationCompleteAsync(context, null, handler) {
            if (!finished) {
                try {
                    val headless = FlutterEngine(context)
                    engine = headless
                    MethodChannel(headless.dartExecutor.binaryMessenger, "fitnep/meal_reminder_delivery")
                        .setMethodCallHandler { call, result ->
                            if (call.method == "checked") {
                                val allowed = (call.arguments as? List<*>)?.filterIsInstance<String>()?.toSet().orEmpty()
                                result.success(null)
                                handler.post { finish(allowed) }
                            } else {
                                result.notImplemented()
                            }
                        }
                    headless.dartExecutor.executeDartEntrypoint(
                        DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "checkMealReminders"),
                        listOf(owner, pending),
                    )
                } catch (_: RuntimeException) {
                    finish(emptySet())
                }
            }
        }
    } catch (_: RuntimeException) {
        finish(emptySet())
    }
}
