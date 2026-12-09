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

    private data class Reminder(val id: String, val name: String, val mealAt: Long, val notifyAt: Long) {
        fun json(): JSONObject = JSONObject().put("id", id).put("name", name)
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
        for (id in delivered.keys().asSequence().toList()) {
            if (delivered.getLong(id) <= now) delivered.remove(id)
        }
        val pending = requested.map { fields ->
            Reminder(
                fields.getValue("id") as String,
                fields.getValue("name") as String,
                (fields.getValue("mealAt") as Number).toLong(),
                (fields.getValue("notifyAt") as Number).toLong(),
            )
        }.filter { it.notifyAt > now && it.notifyAt < it.mealAt && !delivered.has(it.id) }
            .distinctBy { it.id }

        check(store.edit().putString("owner", uid).putString("delivered", delivered.toString())
            .putString("pending", encode(pending)).commit())
        arm(context, pending)
    }

    fun restore(context: Context) = arm(context, readQueue(store(context)))

    fun deliver(context: Context) {
        if (access(context) != "ready") return
        val store = store(context)
        val now = System.currentTimeMillis()
        val pending = readQueue(store)
        val delivered = JSONObject(store.getString("delivered", "{}")!!)
        val due = pending.filter { it.notifyAt <= now && now < it.mealAt && !delivered.has(it.id) }
        val future = pending.filter { it.notifyAt > now }
        due.forEach { delivered.put(it.id, it.mealAt) }
        if (!store.edit().putString("pending", encode(future))
                .putString("delivered", delivered.toString()).commit()) return
        arm(context, future)
        due.forEach { post(context, it) }
    }

    private fun store(context: Context): SharedPreferences =
        context.getSharedPreferences("fitnep_meal_reminders", Context.MODE_PRIVATE)

    private fun notificationManager(context: Context): NotificationManager =
        requireNotNull(context.getSystemService(NotificationManager::class.java))

    private fun alarmManager(context: Context): AlarmManager =
        requireNotNull(context.getSystemService(AlarmManager::class.java))

    private fun readQueue(store: SharedPreferences): List<Reminder> {
        val pending = JSONArray(store.getString("pending", "[]")!!)
        return List(pending.length()) { index ->
            val fields = pending.getJSONObject(index)
            Reminder(fields.getString("id"), fields.getString("name"), fields.getLong("mealAt"), fields.getLong("notifyAt"))
        }
    }

    private fun encode(reminders: List<Reminder>): String = JSONArray(reminders.map { it.json() }).toString()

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
            MealReminderAlarms.alarmAction -> MealReminderAlarms.deliver(context)
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> MealReminderAlarms.restore(context)
        }
    }
}
