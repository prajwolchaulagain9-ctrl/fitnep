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
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.format.DateFormat
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.Date

private const val minuteMillis = 60_000L
internal const val reminderGraceMillis = minuteMillis

internal object MealReminderAlarms {
    const val alarmAction = "com.example.fitnep.MEAL_REMINDER"
    const val snoozeAction = "com.example.fitnep.MEAL_REMINDER_SNOOZE"
    private const val channelId = "meal_reminders"
    private const val tagPrefix = "fitnep-meal:"
    private const val weightChannelId = "weight_reminders"
    private const val weightTag = "fitnep-weight"
    private const val deliveredHistoryLimit = 256
    private const val logTag = "FitNepReminders"
    private val snoozeMinutes = listOf(5, 10)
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
        val scheduledAt: Long? = notifyAt,
        val retryAt: Long = 0L,
    ) {
        val isSnoozed: Boolean get() = scheduledAt != null && scheduledAt != notifyAt
        val triggerAt: Long? get() = scheduledAt?.let { maxOf(it, retryAt) }

        fun isDue(now: Long): Boolean = triggerAt?.let { it <= now && now < mealAt } == true

        fun retry(now: Long): Reminder? = (now + minuteMillis).takeIf { retryAt == 0L && it < mealAt }
            ?.let { copy(retryAt = it) }

        fun snoozeTime(now: Long, minutes: Int): Long? =
            (now + minutes * minuteMillis).takeIf { now >= notifyAt && it < mealAt }

        fun json(): JSONObject = JSONObject().put("id", id).put("name", name)
            .put("planId", planId).put("planVersion", planVersion).put("date", date).put("mealKey", mealKey)
            .put("mealAt", mealAt).put("notifyAt", notifyAt).put("scheduledAt", scheduledAt ?: JSONObject.NULL)
            .put("retryAt", retryAt)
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
        val queued = readQueue(store).associateBy { it.id }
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
        }.mapNotNull { reminder ->
            if (reminder.mealAt <= now || reminder.notifyAt >= reminder.mealAt) return@mapNotNull null
            val previous = queued[reminder.id]
            when {
                previous?.copy(scheduledAt = reminder.notifyAt, retryAt = 0L) == reminder -> previous
                !delivered.has(reminder.id) && reminder.notifyAt >= now - reminderGraceMillis -> reminder
                else -> null
            }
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
            edit.putLong("weightActiveFrom", System.currentTimeMillis()).remove("weightRetryAt")
        }
        check(edit.commit())
        if (schedule == null || schedule.completedPeriodAt == store.getLong("weightHandledAt", Long.MIN_VALUE)) {
            notificationManager(context).cancel(weightTag, 0)
        }
        arm(context, readQueue(store))
    }

    private fun weightSchedule(store: SharedPreferences): WeightReminderSchedule? =
        store.getString("weightSchedule", null)?.let { WeightReminderSchedule(JSONObject(it)) }

    private fun nextWeight(store: SharedPreferences, now: Long): WeightReminder? = weightSchedule(store)?.next(
        now, store.getLong("weightActiveFrom", 0), store.getLong("weightHandledAt", Long.MIN_VALUE),
    )

    private fun weightRetryAt(store: SharedPreferences, weight: WeightReminder): Long =
        store.getLong("weightRetryAt", 0L).takeIf { it > weight.notifyAt && it < weight.expiresAt } ?: 0L

    fun restore(context: Context) {
        try {
            arm(context, readQueue(store(context)))
        } catch (error: RuntimeException) {
            Log.w(logTag, "Could not restore reminder alarm.", error)
        }
    }

    fun snooze(context: Context, intent: Intent) {
        try {
            val parts = intent.data?.pathSegments ?: return
            if (parts.size != 3) return
            val (owner, id, delay) = parts
            val minutes = delay.toIntOrNull() ?: return
            if (minutes !in snoozeMinutes) return
            val store = store(context)
            if (store.getString("owner", null) != owner || access(context) != "ready") return
            val queue = readQueue(store)
            val reminder = queue.firstOrNull { it.id == id && it.scheduledAt == null } ?: return
            val snoozeAt = reminder.snoozeTime(System.currentTimeMillis(), minutes) ?: return
            val pending = queue.map { if (it == reminder) it.copy(scheduledAt = snoozeAt) else it }
            check(store.edit().putString("pending", encode(pending)).commit())
            arm(context, pending)
            notificationManager(context).cancel(tagPrefix + id, 0)
        } catch (error: RuntimeException) {
            Log.w(logTag, "Could not snooze meal reminder.", error)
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
            readQueue(store).filter { it.isDue(now) }.toSet()
        } else {
            emptySet()
        }
        val weight = nextWeight(store, now)?.takeIf {
            maxOf(it.notifyAt, weightRetryAt(store, it)) <= now && access(context, weight = true) == "ready"
        }
        if (due.isEmpty() && weight == null) {
            restore(context)
            finish()
            return
        }

        checking = true
        val checks = JSONArray(due.map { it.json() })
        if (weight != null) checks.put(weight.json())
        verifyReminderDelivery(context, owner, checks.toString(), finish) { decisions ->
            try {
                if (store.getString("owner", null) != owner) return@verifyReminderDelivery emptyList()
                if (due.any { it.id !in decisions } || (weight != null && weight.id !in decisions)) {
                    Log.w(logTag, "Some due reminders could not be verified.")
                }
                val meals = if (due.isEmpty()) emptyList() else deliverChecked(context, owner, due, decisions)
                meals + listOfNotNull(weight?.let { deliverWeight(context, store, it, decisions[it.id]) })
            } finally {
                checking = false
                restore(context)
            }
        }
    }

    private fun deliverWeight(
        context: Context, store: SharedPreferences, weight: WeightReminder, allowed: Boolean?,
    ): ReminderPost? {
        val now = System.currentTimeMillis()
        if (now < weight.notifyAt || now >= weight.expiresAt || nextWeight(store, now) != weight) return null
        val retryAt = now + minuteMillis
        val canRetry = weightRetryAt(store, weight) == 0L && retryAt < weight.expiresAt
        if (allowed == null && canRetry) {
            check(store.edit().putLong("weightRetryAt", retryAt).commit())
            return null
        }
        val previousHandled = store.getLong("weightHandledAt", Long.MIN_VALUE)
        if (!store.edit().putLong("weightHandledAt", weight.periodAt).remove("weightRetryAt").commit()) return null
        if (allowed != true || access(context, weight = true) != "ready") return null
        val posted = post(context, weightChannelId, weightTag, weight.id, "weight_reminder", weight.periodAt.toString(),
            "Weight Update Reminder", "It's time to record your latest weight and track your progress.")
        if (posted == null && canRetry) {
            check(store.edit().putLong("weightHandledAt", previousHandled).putLong("weightRetryAt", retryAt).commit())
        }
        return posted
    }

    private fun deliverChecked(
        context: Context, owner: String, checked: Set<Reminder>, decisions: Map<String, Boolean>,
    ): List<ReminderPost> {
        val store = store(context)
        val now = System.currentTimeMillis()
        val (due, future) = readQueue(store).partition { it in checked && it.triggerAt?.let { at -> at <= now } == true }
        val delivered = JSONObject(store.getString("delivered", "{}")!!)
        val eligible = if (access(context) == "ready") {
            due.filter { now < it.mealAt && (it.isSnoozed || !delivered.has(it.id)) }
        } else emptyList()
        val ready = eligible.filter { decisions[it.id] == true }
        val originals = ready.filterNot { it.isSnoozed }
        originals.forEach { delivered.put(it.id, it.mealAt) }
        if (delivered.length() > deliveredHistoryLimit) {
            delivered.keys().asSequence().sortedBy { delivered.getLong(it) }
                .take(delivered.length() - deliveredHistoryLimit).toList()
                .forEach { delivered.remove(it) }
        }
        val retained = future + eligible.filter { it.id !in decisions }.mapNotNull { it.retry(now) } +
            originals.map { it.copy(scheduledAt = null, retryAt = 0L) }
        if (!store.edit().putString("pending", encode(retained))
                .putString("delivered", delivered.toString()).commit()) {
            Log.w(logTag, "Could not save meal reminder delivery state.")
            return emptyList()
        }
        val failed = mutableListOf<Reminder>()
        val posted = ready.mapNotNull { reminder ->
            post(context, owner, reminder).also { if (it == null) failed.add(reminder) }
        }
        if (failed.isNotEmpty()) {
            val failedIds = failed.mapNotNull { if (it.isSnoozed) null else it.id }.toSet()
            failedIds.forEach { delivered.remove(it) }
            val remaining = retained.filterNot { it.id in failedIds } + failed.mapNotNull { it.retry(now) }
            if (!store.edit().putString("pending", encode(remaining))
                    .putString("delivered", delivered.toString()).commit()) {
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
            val notifyAt = fields.getLong("notifyAt")
            Reminder(
                fields.getString("id"), fields.getString("name"), fields.getString("planId"),
                fields.getInt("planVersion"), fields.getString("date"), fields.getString("mealKey"),
                fields.getLong("mealAt"), notifyAt,
                if (fields.has("scheduledAt") && fields.isNull("scheduledAt")) null
                else fields.optLong("scheduledAt", notifyAt),
                fields.optLong("retryAt", 0L),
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
        val mealAt = pending.filter { it.mealAt > now }.mapNotNull { it.triggerAt }.minOrNull()
            ?.takeIf { access(context) == "ready" }
        val store = store(context)
        val weightAt = nextWeight(store, now)?.let { maxOf(it.notifyAt, weightRetryAt(store, it)) }
            ?.takeIf { access(context, weight = true) == "ready" }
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

    private fun snoozeActions(context: Context, owner: String, reminder: Reminder): List<Notification.Action> {
        val now = System.currentTimeMillis()
        return snoozeMinutes.filter { reminder.snoozeTime(now, it) != null }.map { minutes ->
            val data = Uri.Builder().scheme("fitnep").authority("meal-snooze")
                .appendPath(owner).appendPath(reminder.id).appendPath(minutes.toString()).build()
            val broadcast = Intent(context, MealReminderReceiver::class.java).setAction(snoozeAction).setData(data)
            val action = PendingIntent.getBroadcast(context, 0, broadcast, PendingIntent.FLAG_IMMUTABLE)
            Notification.Action.Builder(null, "Snooze $minutes min", action).build()
        }
    }

    private fun post(context: Context, owner: String, reminder: Reminder): ReminderPost? {
        val time = DateFormat.getTimeFormat(context).format(Date(reminder.mealAt))
        val body = if (reminder.isSnoozed) "Snoozed reminder. Scheduled for $time." else "Scheduled for $time."
        return post(context, channelId, tagPrefix + reminder.id, reminder.id, "meal_reminder", reminder.date,
            "Upcoming meal: ${reminder.name}", body,
            actions = if (reminder.isSnoozed) emptyList() else snoozeActions(context, owner, reminder),
            snoozed = reminder.isSnoozed,
        )
    }

    private fun post(
        context: Context, channel: String, tag: String, occurrence: String, type: String, referenceId: String,
        title: String, body: String, actions: List<Notification.Action> = emptyList(), snoozed: Boolean = false,
    ): ReminderPost? {
        val receiptKind = if (snoozed) "meal_snooze" else type
        val digest = MessageDigest.getInstance("SHA-256").digest("$receiptKind:$occurrence".toByteArray())
        val receipt = ReminderPost(tag, "reminder-" + digest.joinToString("") { "%02x".format(it) }, type, referenceId)
        val notifications = notificationManager(context)
        if (channel == channelId && notifications.activeNotifications.any {
                it.tag == tag && it.id == 0 && (!snoozed || it.notification.extras.getString(reminderReceiptExtra) == receipt.id)
            }) return receipt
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
        actions.forEach { builder.addAction(it) }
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
            MealReminderAlarms.snoozeAction -> MealReminderAlarms.snooze(context, intent)
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> MealReminderAlarms.restore(context)
        }
    }
}
