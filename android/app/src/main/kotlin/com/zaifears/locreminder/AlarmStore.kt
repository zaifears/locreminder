package com.zaifears.locreminder

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/**
 * A saved destination alarm, mirrored on the native side so the
 * BroadcastReceiver / BootReceiver can act without the Flutter engine running.
 */
data class AlarmEntry(
    val id: String,
    val label: String,
    val latitude: Double,
    val longitude: Double,
    val radius: Double,
    /**
     * Weekdays this alarm is armed on, 1 = Monday through 7 = Sunday, matching
     * Dart's `DateTime.weekday`. Empty means it fires once and is deleted,
     * which is what every alarm saved before repeats existed becomes.
     */
    val repeatDays: Set<Int> = emptySet(),
    /**
     * When true, rings on every geofence re-entry (including multiple times
     * the same day), still limited to [repeatDays] when that set is non-empty.
     * Ignores [triggerOnEntry] and the once-per-day lock.
     */
    val everyEntry: Boolean = false,
    /**
     * How this alarm alerts the user on arrival: "alarm" (full-screen looping
     * alarm, default) or "notification" (standard dismissible notification).
     */
    val alertMode: String = ALERT_MODE_ALARM,
    /**
     * Optional active time-of-day window in minutes since midnight (0..1439).
     * Both null (or equal) means the alarm is active at any time of day.
     */
    val activeStartMinute: Int? = null,
    val activeEndMinute: Int? = null,
    /**
     * Which arrival into the zone should trigger the alarm (1 = first entry,
     * 2 = second entry, etc.).
     */
    val triggerOnEntry: Int = 1,
    /**
     * When true, stops a ringing full-screen alarm / clears the arrival
     * notification once the user leaves this alarm's radius. Default on.
     */
    val autoEndOnExit: Boolean = true,
    /**
     * Full-screen ring cut-off: `default` (follow Settings), timed seconds
     * (`5`/`10`/`15`/`30`), `geofence` (until leave / Stop), or `indefinite`
     * (Stop only). Ignored for notification-only alerts.
     */
    val alarmLength: String = ALARM_LENGTH_DEFAULT,
) {
    /** Survives after ringing (day schedule or Always), unlike a one-shot. */
    val repeats: Boolean get() = everyEntry || repeatDays.isNotEmpty()

    /** Day schedules that use the once-per-calendar-day lock. */
    val locksToOncePerDay: Boolean get() = repeats && !everyEntry

    val isNotificationOnly: Boolean get() = alertMode == ALERT_MODE_NOTIFICATION
    val hasTimeWindow: Boolean
        get() = activeStartMinute != null &&
            activeEndMinute != null &&
            activeStartMinute != activeEndMinute

    /**
     * Concrete length after resolving [ALARM_LENGTH_DEFAULT] against
     * [AlarmSettings].
     */
    fun resolvedAlarmLength(settings: AlarmSettings): String {
        val raw = if (alarmLength == ALARM_LENGTH_DEFAULT) {
            settings.alarmLength()
        } else {
            alarmLength
        }
        return AlarmSettings.sanitizeAlarmLength(raw)
    }

    /** Timed auto-stop delay, or null when the ring should not be cut by a timer. */
    fun alarmLengthMillis(settings: AlarmSettings): Long? =
        AlarmSettings.millisForAlarmLength(resolvedAlarmLength(settings))

    /**
     * Whether leaving the trigger area should end an active full-screen ring.
     * Only [ALARM_LENGTH_GEOFENCE] (after resolving Default) stops on leave.
     */
    fun shouldStopRingOnGeofenceExit(settings: AlarmSettings): Boolean =
        resolvedAlarmLength(settings) == ALARM_LENGTH_GEOFENCE

    /** Whether this alarm is allowed to ring on [isoWeekday] (1 = Monday). */
    fun ringsOn(isoWeekday: Int): Boolean =
        // Empty days: one-shot (any day) or legacy Always (treat as every day).
        repeatDays.isEmpty() || isoWeekday in repeatDays

    /**
     * Whether [minuteOfDay] (0..1439) falls inside this alarm's active window.
     * Supports both same-day windows (e.g. 09:00..17:00) and overnight windows
     * (e.g. 22:00..06:00).
     */
    fun isWithinTimeWindow(minuteOfDay: Int): Boolean {
        val start = activeStartMinute
        val end = activeEndMinute
        if (start == null || end == null || start == end) return true
        return if (start < end) {
            minuteOfDay in start..end
        } else {
            minuteOfDay >= start || minuteOfDay <= end
        }
    }

    /**
     * Resolves the effective schedule weekday (1 = Monday .. 7 = Sunday) and
     * calendar date (`YYYY-MM-DD`) for [now].
     *
     * For an overnight window such as 22:00 to 06:00, times between midnight
     * and [activeEndMinute] belong to the *previous* evening's shift rather
     * than the new calendar day: a Friday 22:00-06:00 alarm must keep watching
     * until 06:00 Saturday, must not misfire at 05:00 Friday morning, and must
     * record its single ring against Friday's date either side of midnight.
     */
    fun effectiveDay(now: Calendar): Pair<Int, String> {
        val minuteOfDay = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        val start = activeStartMinute
        val end = activeEndMinute
        val effectiveCal = if (
            start != null &&
            end != null &&
            start > end &&
            minuteOfDay <= end
        ) {
            (now.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, -1) }
        } else {
            now
        }
        val isoWeekday = ((effectiveCal.get(Calendar.DAY_OF_WEEK) + 5) % 7) + 1
        val dateStr = "%04d-%02d-%02d".format(
            effectiveCal.get(Calendar.YEAR),
            effectiveCal.get(Calendar.MONTH) + 1,
            effectiveCal.get(Calendar.DAY_OF_MONTH),
        )
        return isoWeekday to dateStr
    }

    /**
     * True while inside the active window or within [leadMinutes] before it
     * opens, so the watcher wakes GPS ahead of the window without polling all
     * day outside it. 30 minutes comfortably outlasts Android Doze's inexact
     * alarm deferral window.
     */
    fun isApproachingOrWithinWindow(
        minuteOfDay: Int,
        leadMinutes: Int = DEFAULT_WINDOW_LEAD_MINUTES,
    ): Boolean {
        val start = activeStartMinute
        val end = activeEndMinute
        if (start == null || end == null || start == end) return true
        if (isWithinTimeWindow(minuteOfDay)) return true
        val minutesUntilStart = (start - minuteOfDay + MINUTES_PER_DAY) % MINUTES_PER_DAY
        return minutesUntilStart in 0..leadMinutes
    }

    /**
     * Minutes from [minuteOfDay] until the lead-in window opens, or null when
     * already inside the lead-in / active window (or when no window is set).
     */
    fun minutesUntilLeadWindow(
        minuteOfDay: Int,
        leadMinutes: Int = DEFAULT_WINDOW_LEAD_MINUTES,
    ): Int? {
        val start = activeStartMinute
        val end = activeEndMinute
        if (start == null || end == null || start == end) return null
        if (isApproachingOrWithinWindow(minuteOfDay, leadMinutes)) return null
        val leadStart = (start - leadMinutes + MINUTES_PER_DAY) % MINUTES_PER_DAY
        return (leadStart - minuteOfDay + MINUTES_PER_DAY) % MINUTES_PER_DAY
    }

    companion object {
        const val ALERT_MODE_ALARM = "alarm"
        const val ALERT_MODE_NOTIFICATION = "notification"
        const val ALARM_LENGTH_DEFAULT = "default"
        const val ALARM_LENGTH_5_SEC = "5"
        const val ALARM_LENGTH_10_SEC = "10"
        const val ALARM_LENGTH_15_SEC = "15"
        const val ALARM_LENGTH_30_SEC = "30"
        const val ALARM_LENGTH_GEOFENCE = "geofence"
        const val ALARM_LENGTH_INDEFINITE = "indefinite"
        const val DEFAULT_WINDOW_LEAD_MINUTES = 30
        private const val MINUTES_PER_DAY = 24 * 60

        /** Per-alarm stored values, including follow-Settings. */
        val ALARM_LENGTH_VALUES = setOf(
            ALARM_LENGTH_DEFAULT,
            ALARM_LENGTH_5_SEC,
            ALARM_LENGTH_10_SEC,
            ALARM_LENGTH_15_SEC,
            ALARM_LENGTH_30_SEC,
            ALARM_LENGTH_GEOFENCE,
            ALARM_LENGTH_INDEFINITE,
        )

        fun sanitizeAlarmLength(raw: String?): String =
            if (raw != null && raw in ALARM_LENGTH_VALUES) raw else ALARM_LENGTH_DEFAULT
    }
}

/**
 * Plain SharedPreferences-backed store, independent from the
 * shared_preferences Flutter plugin's own storage so native code never
 * depends on the Dart side being alive to read alarm metadata.
 */
class AlarmStore(context: Context) {
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    /**
     * Every armed alarm.
     *
     * Called on every location fix, and on every notification redraw that
     * follows one, so the JSON parse is cached against the raw text it came
     * from. Reading the raw text itself is already free — SharedPreferences
     * keeps the whole file in memory for the process, and every component
     * here shares that one process — so comparing it is both the cheapest and
     * the most honest invalidation available: any write, from any of them,
     * changes the string and the cache misses.
     */
    fun loadAll(): List<AlarmEntry> {
        val raw = prefs.getString(KEY_ENTRIES, null) ?: return emptyList()
        parsed[raw]?.let { return it }

        val array = JSONArray(raw)
        val entries = (0 until array.length()).map { i ->
            val obj = array.getJSONObject(i)
            val everyEntry = obj.optBoolean("everyEntry", false)
            AlarmEntry(
                id = obj.getString("id"),
                label = obj.getString("label"),
                latitude = obj.getDouble("latitude"),
                longitude = obj.getDouble("longitude"),
                radius = obj.getDouble("radius"),
                repeatDays = obj.optJSONArray("repeatDays").toWeekdaySet().let { days ->
                    // Legacy Always cleared days — treat as every day.
                    if (everyEntry && days.isEmpty()) {
                        setOf(1, 2, 3, 4, 5, 6, 7)
                    } else {
                        days
                    }
                },
                everyEntry = everyEntry,
                alertMode = obj.optString("alertMode", AlarmEntry.ALERT_MODE_ALARM)
                    .ifEmpty { AlarmEntry.ALERT_MODE_ALARM },
                activeStartMinute = obj.optMinuteOfDay("activeStartMinute"),
                activeEndMinute = obj.optMinuteOfDay("activeEndMinute"),
                triggerOnEntry = if (everyEntry) {
                    1
                } else {
                    obj.optInt("triggerOnEntry", 1).coerceIn(1, 10)
                },
                // Absent key (legacy / Dart default-on) means true.
                autoEndOnExit = !obj.has("autoEndOnExit") || obj.optBoolean("autoEndOnExit", true),
                alarmLength = AlarmEntry.sanitizeAlarmLength(
                    obj.optString("alarmLength", AlarmEntry.ALARM_LENGTH_DEFAULT)
                        .ifEmpty { AlarmEntry.ALARM_LENGTH_DEFAULT },
                ),
            )
        }

        // One entry, replaced wholesale: the previous text is of no further
        // use the moment the store is written to.
        parsed.clear()
        parsed[raw] = entries
        return entries
    }

    fun getById(id: String): AlarmEntry? = loadAll().find { it.id == id }

    fun save(entry: AlarmEntry) {
        val entries = loadAll().filterNot { it.id == entry.id } + entry
        persist(entries)
    }

    fun remove(id: String) {
        persist(loadAll().filterNot { it.id == id })
    }

    fun clear() {
        parsed.clear()
        prefs.edit().remove(KEY_ENTRIES).commit()
    }

    private fun persist(entries: List<AlarmEntry>) {
        val array = JSONArray()
        entries.forEach { e ->
            val obj = JSONObject()
            obj.put("id", e.id)
            obj.put("label", e.label)
            obj.put("latitude", e.latitude)
            obj.put("longitude", e.longitude)
            obj.put("radius", e.radius)
            obj.put(
                "repeatDays",
                JSONArray(e.repeatDays.sorted()),
            )
            if (e.everyEntry) {
                obj.put("everyEntry", true)
            }
            obj.put("alertMode", e.alertMode)
            if (e.activeStartMinute != null && e.activeEndMinute != null) {
                obj.put("activeStartMinute", e.activeStartMinute)
                obj.put("activeEndMinute", e.activeEndMinute)
            }
            if (!e.everyEntry && e.triggerOnEntry > 1) {
                obj.put("triggerOnEntry", e.triggerOnEntry)
            }
            if (!e.autoEndOnExit) {
                obj.put("autoEndOnExit", false)
            }
            if (e.alarmLength != AlarmEntry.ALARM_LENGTH_DEFAULT) {
                obj.put("alarmLength", e.alarmLength)
            }
            array.put(obj)
        }
        prefs.edit().putString(KEY_ENTRIES, array.toString()).commit()
    }

    companion object {
        /** Parsed entries, keyed by the raw JSON they were parsed from. */
        private val parsed = java.util.concurrent.ConcurrentHashMap<String, List<AlarmEntry>>()

        // Legacy name kept deliberately: renaming it would orphan the
        // alarms of anyone upgrading from an earlier version.
        private const val PREFS_NAME = "locreminder_geofences"
        private const val KEY_ENTRIES = "entries"
    }
}

/**
 * Reads a weekday array, dropping anything outside 1..7.
 *
 * Absent on every record written before repeats existed, and null is the
 * honest answer for those: they were one-shot alarms, and an empty set is
 * exactly that.
 *
 * Top-level rather than a member of the companion: a member extension needs
 * both its receivers in scope at the call site, which is a subtlety this does
 * not need to depend on.
 */
private fun JSONArray?.toWeekdaySet(): Set<Int> {
    if (this == null) return emptySet()
    val days = mutableSetOf<Int>()
    for (i in 0 until length()) {
        val day = optInt(i, -1)
        if (day in 1..7) days.add(day)
    }
    return days
}

private fun JSONObject.optMinuteOfDay(key: String): Int? {
    if (!has(key) || isNull(key)) return null
    val value = optInt(key, -1)
    return if (value in 0 until 24 * 60) value else null
}
