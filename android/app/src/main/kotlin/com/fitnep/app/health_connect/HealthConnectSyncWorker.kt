package com.fitnep.app.health_connect

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.await
import com.fitnep.app.MainActivity
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import kotlin.coroutines.resume
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.TimeUnit

/**
 * Saves the client's daily steps while FitNep is closed.
 *
 * The work itself is the app's own Dart code (`syncSteps` in main.dart), so the
 * account, the client's choice, Nepal days and the server rules are the same as
 * in the open app. This class only decides whether that code may run and how
 * often a failed run is repeated. It never logs a reading.
 */
class HealthConnectSyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        // The open app reads and saves by itself.
        if (MainActivity.visible) return Result.success()
        return try {
            val reader = HealthConnectReader(applicationContext)
            val allowed = reader.availability() == "available" &&
                reader.background() == "granted" && "steps" in reader.granted()
            when (if (allowed) withTimeoutOrNull(TIMEOUT_MILLIS) { runDart() } else "stop") {
                "done" -> Result.success()
                // Nothing can be saved until the client opens FitNep, which schedules this again.
                // If it was opened meanwhile, its own schedule must stay.
                "stop" -> Result.success().also { if (!MainActivity.visible) cancel(applicationContext) }
                else -> retry()
            }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            Log.w(TAG, "sync: ${error.javaClass.simpleName}")
            retry()
        }
    }

    /** Waits longer before each repeat. After the last one, the next period tries again. */
    private fun retry() = if (runAttemptCount < MAX_RETRIES) Result.retry() else Result.success()

    /** The answer of `syncSteps`: "done", "retry" or "stop". Null when it could not start. */
    private suspend fun runDart(): String? = withContext(Dispatchers.Main) {
        suspendCancellableCoroutine { waiting ->
            val handler = Handler(Looper.getMainLooper())
            var engine: FlutterEngine? = null
            var healthConnect: HealthConnectPlugin? = null

            fun close() {
                healthConnect?.dispose()
                healthConnect = null
                engine?.destroy()
                engine = null
            }

            fun finish(answer: String?) {
                close()
                if (waiting.isActive) waiting.resume(answer)
            }

            // Also when Android stops the work or it takes too long.
            waiting.invokeOnCancellation { handler.post { close() } }
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationCompleteAsync(applicationContext, null, handler) {
                if (waiting.isActive) {
                    try {
                        val headless = FlutterEngine(applicationContext)
                        engine = headless
                        val messenger = headless.dartExecutor.binaryMessenger
                        healthConnect = HealthConnectPlugin(applicationContext, messenger)
                        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
                            if (call.method == "finished") {
                                result.success(null)
                                handler.post { finish(call.arguments as? String) }
                            } else {
                                result.notImplemented()
                            }
                        }
                        headless.dartExecutor.executeDartEntrypoint(
                            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "syncSteps"),
                        )
                    } catch (error: RuntimeException) {
                        Log.w(TAG, "start: ${error.javaClass.simpleName}")
                        finish(null)
                    }
                }
            }
        }
    }

    companion object {
        private const val TAG = "HealthConnectSync"
        private const val CHANNEL = "fitnep/step_sync"
        private const val WORK_NAME = "fitnep_step_sync"
        private const val MAX_RETRIES = 3
        private const val TIMEOUT_MILLIS = 120_000L

        /** The shortest period Android allows. */
        private const val PERIOD_MINUTES = 15L

        /**
         * Only one is ever scheduled; scheduling again keeps the running one.
         * Returns once Android has stored it, and throws when it could not.
         */
        suspend fun schedule(context: Context) {
            val work = PeriodicWorkRequest.Builder(
                HealthConnectSyncWorker::class.java, PERIOD_MINUTES, TimeUnit.MINUTES,
            ).setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).build()
            WorkManager.getInstance(context)
                .enqueueUniquePeriodicWork(WORK_NAME, ExistingPeriodicWorkPolicy.KEEP, work).await()
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
        }
    }
}
