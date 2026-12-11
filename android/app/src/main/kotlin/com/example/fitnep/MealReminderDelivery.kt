package com.example.fitnep

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

internal const val reminderReceiptExtra = "fitnep.reminder_receipt"

internal data class ReminderPost(val tag: String, val id: String, val type: String, val referenceId: String)

internal fun verifyReminderDelivery(
    context: Context,
    owner: String,
    pending: String,
    complete: () -> Unit,
    postChecked: (Map<String, Boolean>) -> List<ReminderPost>,
) {
    val handler = Handler(Looper.getMainLooper())
    val loader = FlutterInjector.instance().flutterLoader()
    var engine: FlutterEngine? = null
    var channel: MethodChannel? = null
    var verifying = true
    var finished = false
    val decisions = mutableMapOf<String, Boolean>()

    fun finish() {
        if (finished) return
        finished = true
        handler.removeCallbacksAndMessages(null)
        try {
            engine?.destroy()
        } finally {
            complete()
        }
    }

    fun finishVerification() {
        if (!verifying) return
        verifying = false
        handler.removeCallbacksAndMessages(null)
        try {
            val posted = postChecked(decisions)
            val deliveryChannel = channel
            if (posted.isEmpty() || deliveryChannel == null) {
                finish()
                return
            }
            val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
            val remaining = posted.associateBy { it.tag }.toMutableMap()
            val receipts = mutableListOf<Map<String, Any>>()
            val deadline = SystemClock.elapsedRealtime() + 500

            fun confirmPosts() {
                try {
                    for (active in manager.activeNotifications) {
                        val post = remaining[active.tag] ?: continue
                        val extras = active.notification.extras
                        if (active.id != 0 || extras.getString(reminderReceiptExtra) != post.id) continue
                        val title = extras.getCharSequence(Notification.EXTRA_TITLE) ?: continue
                        val message = extras.getCharSequence(Notification.EXTRA_TEXT) ?: continue
                        receipts.add(mapOf(
                            "id" to post.id,
                            "type" to post.type,
                            "reference_id" to post.referenceId,
                            "title" to title.toString(),
                            "message" to message.toString(),
                            "post_time" to active.postTime,
                        ))
                        remaining.remove(post.tag)
                    }
                    if (remaining.isNotEmpty() && SystemClock.elapsedRealtime() < deadline) {
                        handler.postDelayed({ confirmPosts() }, 50)
                    } else if (receipts.isEmpty()) {
                        finish()
                    } else {
                        handler.postDelayed({ finish() }, 1_250)
                        deliveryChannel.invokeMethod("delivered", receipts, object : MethodChannel.Result {
                            override fun success(result: Any?) { handler.post { finish() } }
                            override fun error(code: String, message: String?, details: Any?) {
                                Log.w("FitNepReminders", "Could not save reminder receipts: $code")
                                handler.post { finish() }
                            }
                            override fun notImplemented() { handler.post { finish() } }
                        })
                    }
                } catch (error: RuntimeException) {
                    Log.w("FitNepReminders", "Could not confirm reminder posts.", error)
                    finish()
                }
            }

            confirmPosts()
        } catch (error: RuntimeException) {
            Log.w("FitNepReminders", "Could not confirm reminder delivery.", error)
            finish()
        }
    }

    handler.postDelayed({ finishVerification() }, 8_000)
    try {
        loader.startInitialization(context)
        loader.ensureInitializationCompleteAsync(context, null, handler) {
            if (verifying) {
                try {
                    val headless = FlutterEngine(context)
                    engine = headless
                    channel = MethodChannel(headless.dartExecutor.binaryMessenger, "fitnep/reminder_delivery").apply {
                        setMethodCallHandler { call, result ->
                            when (call.method) {
                                "decisions" -> {
                                    if (verifying) {
                                        (call.arguments as? Map<*, *>)?.forEach { (id, allowed) ->
                                            if (id is String && allowed is Boolean) decisions[id] = allowed
                                        }
                                    }
                                    result.success(null)
                                }
                                "checked" -> {
                                    result.success(null)
                                    handler.post { finishVerification() }
                                }
                                else -> result.notImplemented()
                            }
                        }
                    }
                    headless.dartExecutor.executeDartEntrypoint(
                        DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "checkReminders"),
                        listOf(owner, pending),
                    )
                } catch (_: RuntimeException) {
                    finishVerification()
                }
            }
        }
    } catch (_: RuntimeException) {
        finishVerification()
    }
}
