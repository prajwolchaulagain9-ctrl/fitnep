package com.example.fitnep

import org.json.JSONObject

private const val dayMillis = 86_400_000L

internal data class WeightReminderSchedule(
    val firstDueAt: Long,
    val firstPeriodAt: Long,
    val everyDays: Int,
    val completedPeriodAt: Long?,
) {
    constructor(fields: JSONObject) : this(
        fields.getLong("firstDueAt"), fields.getLong("firstPeriodAt"), fields.getInt("everyDays"),
        if (fields.isNull("completedPeriodAt")) null else fields.getLong("completedPeriodAt"),
    )

    init {
        require(everyDays in 1..365 && firstDueAt - firstPeriodAt in 0L until dayMillis)
    }

    fun next(now: Long, activeFrom: Long, handledPeriod: Long): WeightReminder {
        val length = everyDays * dayMillis
        var periodAt = firstPeriodAt + maxOf(0L, now - firstPeriodAt) / length * length
        val offset = firstDueAt - firstPeriodAt
        if (periodAt <= handledPeriod || periodAt == completedPeriodAt ||
            periodAt + offset < activeFrom - reminderGraceMillis || now >= periodAt + dayMillis) {
            periodAt += length
        }
        return WeightReminder(firstDueAt, everyDays, periodAt, periodAt + offset, periodAt + dayMillis)
    }
}

internal data class WeightReminder(
    val firstDueAt: Long,
    val everyDays: Int,
    val periodAt: Long,
    val notifyAt: Long,
    val expiresAt: Long,
) {
    val id: String get() = "weight:$periodAt"

    fun json(): JSONObject = JSONObject().put("id", id).put("kind", "weight")
        .put("firstDueAt", firstDueAt).put("everyDays", everyDays).put("periodAt", periodAt)
}
