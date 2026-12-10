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
import android.os.Bundle
import android.text.format.DateFormat
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.Date

internal object MealReminderAlarms {
    const val alarmAction = "com.example.fitnep.MEAL_REMINDER"
    private const val channelId = "meal_reminders"
    private const val tagPrefix = "fitnep-meal:"
    private const val weightChannelId = "weight_reminders"
    private const val weightTag = "fitnep-weight"
    private const val deliveredHistoryLimit = 256
    private const val logTag = "FitNepReminders"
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

    fun access(context: Context, weight: Boolean = false): String {
        val notifications = notificationManager(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = if (weight) weightChannelId else channelId
            notifications.createNotificationChannels(
                listOf(
                    NotificationChannel(channelId, "Meal reminders", NotificationManager.IMPORTANCE_DEFAULT),
                    NotificationChannel(weightChannelId, "Weight update reminders", NotificationManager.IMPORTANCE_DEFAULT),
                )
            )
            if (notifications.getNotificationChannel(channel)?.importance == NotificationManager.IMPORTANCE_NONE) {
                return "notifications"
            }
        }
        if (!notifications.areNotificationsEnabled()) return "notifications"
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
        if (owner == uid) return
        check(store.edit().clear().putString("owner", uid).commit())
        if (owner == null) return
        alarmManager(context).cancel(alarm(context))
        val notifications = notificationManager(context)
        notifications.activeNotifications.filter { it.tag?.startsWith(tagPrefix) == true }
            .forEach { notifications.cancel(it.tag, it.id) }
        notifications.cancel(weightTag, 0)
    }

    fun replace(context: Context, uid: String, requested: List<Map<String, Any>>) {
        val store = store(context)
        if (store.getString("owner", null) != uid) return
        val now = System.currentTimeMillis()
        val delivered = JSONObject(store.getString("delivered", "{}")!!)
        val queued = readQueue(store).toSet()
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

        check(store.edit().putString("pending", encode(pending)).commit())
        arm(context, pending)
    }

    fun replaceWeight(context: Context, uid: String, requested: Map<String, Any?>?) {
        val store = store(context)
        if (store.getString("owner", null) != uid) return
        val fields = requested?.let { JSONObject(it) }
        val schedule = fields?.let { WeightReminderSchedule(it) }
        val previous = weightSchedule(store)
        val edit = store.edit().putString("weightSchedule", fields?.toString())
        if (previous?.copy(completedPeriodAt = null) != schedule?.copy(completedPeriodAt = null)) {
            edit.putLong("weightActiveFrom", System.currentTimeMillis())
        }
        check(edit.commit())
        if (schedule == null || schedule.completedPeriodAt == store.getLong("weightHandledAt", Long.MIN_VALUE)) {
            notificationManager(context).cancel(weightTag, 0)
        }
        restore(context)
    }

    private fun weightSchedule(store: SharedPreferences): WeightReminderSchedule? =
        store.getString("weightSchedule", null)?.let { WeightReminderSchedule(JSONObject(it)) }

    private fun nextWeight(store: SharedPreferences, now: Long): WeightReminder? = weightSchedule(store)?.next(
        now, store.getLong("weightActiveFrom", 0), store.getLong("weightHandledAt", Long.MIN_VALUE),
    )

    fun restore(context: Context) {
        try {
            arm(context, readQueue(store(context)))
        } catch (error: RuntimeException) {
            Log.w(logTag, "Could not restore reminder alarm.", error)
        }
    }

    fun deliver(context: Context, finish: () -> Unit) {
        val store = store(context)
        val owner = store.getString("owner", null)
        if (checking || owner == null) {
            finish()
            return
        }
        val now = System.currentTimeMillis()
        val due = if (access(context) == "ready") {
            readQueue(store).filter { it.notifyAt <= now && now < it.mealAt }.toSet()
        } else {
            emptySet()
        }
        val weight = nextWeight(store, now)?.takeIf { it.notifyAt <= now && access(context, weight = true) == "ready" }
        if (due.isEmpty() && weight == null) {
            restore(context)
            finish()
            return
        }

        checking = true
        val checks = JSONArray(due.map { it.json() })
        if (weight != null) checks.put(weight.json())
        verifyReminderDelivery(context, owner, checks.toString(), finish) { allowed ->
            try {
                if (store.getString("owner", null) != owner) return@verifyReminderDelivery emptyList()
                val meals = if (due.isEmpty()) emptyList() else deliverChecked(context, due, allowed)
                meals + listOfNotNull(weight?.let { deliverWeight(context, store, it, allowed) })
            } finally {
                checking = false
                restore(context)
            }
        }
    }

    private fun deliverWeight(
        context: Context, store: SharedPreferences, weight: WeightReminder, allowed: Set<String>,
    ): ReminderPost? {
        val now = System.currentTimeMillis()
        if (now < weight.notifyAt || now >= weight.expiresAt || nextWeight(store, now) != weight) return null
        if (!store.edit().putLong("weightHandledAt", weight.periodAt).commit()) return null
        if (weight.id !in allowed || access(context, weight = true) != "ready") return null
        return post(context, weightChannelId, weightTag, weight.id, "weight_reminder", weight.periodAt.toString(),
            "Weight Update Reminder", "It's time to record your latest weight and track your progress.")
    }

    private fun deliverChecked(context: Context, checked: Set<Reminder>, allowed: Set<String>): List<ReminderPost> {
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
        if (delivered.length() > deliveredHistoryLimit) {
            delivered.keys().asSequence().sortedBy { delivered.getLong(it) }
                .take(delivered.length() - deliveredHistoryLimit).toList()
                .forEach { delivered.remove(it) }
        }
        if (!store.edit().putString("pending", encode(future))
                .putString("delivered", delivered.toString()).commit()) {
            Log.w(logTag, "Could not save meal reminder delivery state.")
            return emptyList()
        }
        val posted = ready.mapNotNull { reminder ->
            post(context, reminder).also { if (it == null) delivered.remove(reminder.id) }
        }
        if (posted.size != ready.size) {
            if (!store.edit().putString("delivered", delivered.toString()).commit()) {
                Log.w(logTag, "Could not save meal reminder posting failures.")
            }
        }
        return posted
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
        if (checking) return
        val now = System.currentTimeMillis()
        val mealAt = pending.filter { it.mealAt > now }.minOfOrNull { it.notifyAt }
            ?.takeIf { access(context) == "ready" }
        val weightAt = nextWeight(store(context), now)?.notifyAt?.takeIf { access(context, weight = true) == "ready" }
        val next = listOfNotNull(mealAt, weightAt).minOrNull()
        val manager = alarmManager(context)
        val intent = alarm(context)
        if (next == null) {
            manager.cancel(intent)
            return
        }
        try {
            manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, maxOf(now, next), intent)
        } catch (error: SecurityException) {
            manager.cancel(intent)
            throw error
        }
    }

    private fun post(context: Context, reminder: Reminder): ReminderPost? {
        val time = DateFormat.getTimeFormat(context).format(Date(reminder.mealAt))
        return post(context, channelId, tagPrefix + reminder.id, reminder.id, "meal_reminder", reminder.date,
            "Upcoming meal: ${reminder.name}", "Scheduled for $time.")
    }

    private fun post(
        context: Context, channel: String, tag: String, occurrence: String, type: String, referenceId: String,
        title: String, body: String,
    ): ReminderPost? {
        val digest = MessageDigest.getInstance("SHA-256").digest("$type:$occurrence".toByteArray())
        val receipt = ReminderPost(tag, "reminder-" + digest.joinToString("") { "%02x".format(it) }, type, referenceId)
        val notifications = notificationManager(context)
        if (channel == channelId && notifications.activeNotifications.any { it.tag == tag && it.id == 0 }) return receipt
        val openApp = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        val notification = builder.setSmallIcon(R.drawable.ic_meal_reminder)
            .setContentTitle(title)
            .setContentText(body)
            .setExtras(Bundle().apply { putString(reminderReceiptExtra, receipt.id) })
            .setCategory(Notification.CATEGORY_REMINDER)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentIntent(openApp)
            .setAutoCancel(true)
            .build()
        return try {
            notifications.notify(tag, 0, notification)
            receipt
        } catch (error: RuntimeException) {
            Log.w(logTag, "Could not post reminder notification on $channel.", error)
            null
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
