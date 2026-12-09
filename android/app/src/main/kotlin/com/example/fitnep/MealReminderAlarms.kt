package com.example.fitnep

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.text.format.DateFormat
import org.json.JSONArray
import org.json.JSONObject
import java.util.Date

internal object MealReminderAlarms {
    const val alarmAction = "com.example.fitnep.MEAL_REMINDER"
    private const val channelId = "meal_reminders"
    private const val tagPrefix = "fitnep-meal:"
    private var checking = false

    private data class Reminder(
        val id: String,
        val name: String,
        val planId: String,
        val planVersion: Int,
        val date: String,
        val mealKey: String,
        val mealAt: Long,
        val notifyAt: Long,
    ) {
        fun json(): JSONObject = JSONObject().put("id", id).put("name", name)
            .put("planId", planId).put("planVersion", planVersion).put("date", date).put("mealKey", mealKey)
            .put("mealAt", mealAt).put("notifyAt", notifyAt)
    }

    fun access(context: Context): String {
        val notifications = notificationManager(context)
        if (!notifications.areNotificationsEnabled()) return "notifications"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notifications.createNotificationChannel(
                NotificationChannel(channelId, "Meal reminders", NotificationManager.IMPORTANCE_DEFAULT)
            )
            if (notifications.getNotificationChannel(channelId)?.importance == NotificationManager.IMPORTANCE_NONE) {
                return "notifications"
            }
        }
        val alarms = alarmManager(context)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !alarms.canScheduleExactAlarms()) {
            "exactAlarms"
        } else {
            "ready"
        }
    }

    fun retainOnly(context: Context, uid: String?) {
        val store = store(context)
        val owner = store.getString("owner", null)
        if (owner == null || owner == uid) return
        check(store.edit().clear().commit())
        alarmManager(context).cancel(alarm(context))
        val notifications = notificationManager(context)
        notifications.activeNotifications.filter { it.tag?.startsWith(tagPrefix) == true }
            .forEach { notifications.cancel(it.tag, it.id) }
    }

    fun replace(context: Context, uid: String, requested: List<Map<String, Any>>) {
        retainOnly(context, uid)
        val store = store(context)
        val now = System.currentTimeMillis()
        val delivered = JSONObject(store.getString("delivered", "{}")!!)
        val queued = readQueue(store).toSet()
        for (id in delivered.keys().asSequence().toList()) {
            if (delivered.getLong(id) <= now) delivered.remove(id)
        }
        val pending = requested.map { fields ->
            Reminder(
                fields.getValue("id") as String,
                fields.getValue("name") as String,
                fields.getValue("planId") as String,
                (fields.getValue("planVersion") as Number).toInt(),
                fields.getValue("date") as String,
                fields.getValue("mealKey") as String,
                (fields.getValue("mealAt") as Number).toLong(),
                (fields.getValue("notifyAt") as Number).toLong(),
            )
        }.filter {
            now < it.mealAt && it.notifyAt < it.mealAt && !delivered.has(it.id) &&
                (it.notifyAt > now || it in queued)
        }.distinctBy { it.id }

        check(store.edit().putString("owner", uid).putString("delivered", delivered.toString())
            .putString("pending", encode(pending)).commit())
        arm(context, pending)
    }

    fun restore(context: Context) = arm(context, readQueue(store(context)))

    fun deliver(context: Context, finish: () -> Unit) {
        val store = store(context)
        val owner = store.getString("owner", null)
        if (checking || owner == null || access(context) != "ready") {
            finish()
            return
        }
        val now = System.currentTimeMillis()
        val due = readQueue(store).filter { it.notifyAt <= now && now < it.mealAt }.toSet()
        if (due.isEmpty()) {
            restore(context)
            finish()
            return
        }

        checking = true
        verifyMealReminderDelivery(context, owner, encode(due)) { allowed ->
            try {
                if (store.getString("owner", null) == owner) {
                    deliverChecked(context, due, allowed)
                }
            } finally {
                checking = false
                try {
                    restore(context)
                } finally {
                    finish()
                }
            }
        }
    }

    private fun deliverChecked(context: Context, checked: Set<Reminder>, allowed: Set<String>) {
        val store = store(context)
        val now = System.currentTimeMillis()
        val (due, future) = readQueue(store).partition { it in checked && it.notifyAt <= now }
        val delivered = JSONObject(store.getString("delivered", "{}")!!)
        val ready = if (access(context) == "ready") {
            due.filter { it.id in allowed && now < it.mealAt && !delivered.has(it.id) }
        } else {
            emptyList()
        }
        ready.forEach { delivered.put(it.id, it.mealAt) }
        if (!store.edit().putString("pending", encode(future))
                .putString("delivered", delivered.toString()).commit()) return
        ready.forEach { post(context, it) }
    }

    private fun store(context: Context): SharedPreferences =
        context.getSharedPreferences("fitnep_meal_reminders", Context.MODE_PRIVATE)

    private fun notificationManager(context: Context): NotificationManager =
        requireNotNull(context.getSystemService(NotificationManager::class.java))

    private fun alarmManager(context: Context): AlarmManager =
        requireNotNull(context.getSystemService(AlarmManager::class.java))

    private fun readQueue(store: SharedPreferences): List<Reminder> {
        val pending = JSONArray(store.getString("pending", "[]")!!)
        return (0 until pending.length()).mapNotNull { index ->
            val fields = pending.getJSONObject(index)
            if (!fields.has("planVersion")) return@mapNotNull null
            Reminder(
                fields.getString("id"), fields.getString("name"), fields.getString("planId"),
                fields.getInt("planVersion"), fields.getString("date"), fields.getString("mealKey"),
                fields.getLong("mealAt"), fields.getLong("notifyAt"),
            )
        }
    }

    private fun encode(reminders: Collection<Reminder>): String = JSONArray(reminders.map { it.json() }).toString()

    private fun alarm(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context, 0, Intent(context, MealReminderReceiver::class.java).setAction(alarmAction),
        PendingIntent.FLAG_IMMUTABLE,
    )

    private fun arm(context: Context, pending: List<Reminder>) {
        val now = System.currentTimeMillis()
        val next = pending.filter { it.mealAt > now }.minOfOrNull { it.notifyAt }
        val manager = alarmManager(context)
        val intent = alarm(context)
        if (next == null || access(context) != "ready") {
            manager.cancel(intent)
            return
        }
        try {
            manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, maxOf(now, next), intent)
        } catch (_: SecurityException) {
            manager.cancel(intent)
        }
    }

    private fun post(context: Context, reminder: Reminder) {
        val time = DateFormat.getTimeFormat(context).format(Date(reminder.mealAt))
        val openApp = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        val notification = builder.setSmallIcon(R.drawable.ic_meal_reminder)
            .setContentTitle("Upcoming meal: ${reminder.name}")
            .setContentText("Scheduled for $time.")
            .setCategory(Notification.CATEGORY_REMINDER)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(openApp)
            .setAutoCancel(true)
            .build()
        try {
            notificationManager(context).notify(tagPrefix + reminder.id, 0, notification)
        } catch (_: SecurityException) {
        }
    }
}

class MealReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            MealReminderAlarms.alarmAction -> {
                val pending = goAsync()
                MealReminderAlarms.deliver(context.applicationContext, pending::finish)
            }
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> MealReminderAlarms.restore(context)
        }
    }
}
