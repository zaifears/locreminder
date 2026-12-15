package com.zaifears.locreminder

import android.content.Context
import android.media.RingtoneManager
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Log

/**
 * The user's alarm sound, vibration, and distance unit choices.
 *
 * Kept in its own SharedPreferences file, read directly by the alarm and
 * watch services, so settings are available without the Flutter engine being
 * alive — the alarm has to ring and report distance correctly when the app is
 * long gone.
 */
class AlarmSettings(private val context: Context) {

    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    /** Stored sound, or null when the system default alarm should be used. */
    fun soundUri(): Uri? {
        val raw = prefs.getString(KEY_SOUND_URI, null) ?: return null
        return try {
            Uri.parse(raw)
        } catch (e: Exception) {
            Log.w(TAG, "Stored alarm sound URI is unparseable; using default", e)
            null
        }
    }

    fun soundName(): String? = prefs.getString(KEY_SOUND_NAME, null)

    fun vibrationEnabled(): Boolean = prefs.getBoolean(KEY_VIBRATE, true)

    fun useMiles(): Boolean = prefs.getBoolean(KEY_USE_MILES, false)

    /**
     * How long a triggered alarm may ring before auto-stopping.
     *
     * Stored as one of [ALARM_LENGTH_VALUES]. Unknown or missing values fall
     * back to [DEFAULT_ALARM_LENGTH] (geofence — ring until leave / Stop).
     */
    fun alarmLength(): String {
        val raw = prefs.getString(KEY_ALARM_LENGTH, DEFAULT_ALARM_LENGTH)
        return if (raw != null && raw in ALARM_LENGTH_VALUES) raw else DEFAULT_ALARM_LENGTH
    }

    fun setAlarmLength(value: String) {
        val stored = if (value in ALARM_LENGTH_VALUES) value else DEFAULT_ALARM_LENGTH
        prefs.edit().putString(KEY_ALARM_LENGTH, stored).apply()
    }

    /**
     * Timed auto-stop delay, or null when the ring should not be cut by a
     * timer ([VALUE_GEOFENCE] / [VALUE_INDEFINITE]).
     */
    fun alarmLengthMillis(): Long? = when (alarmLength()) {
        VALUE_5_SEC -> 5_000L
        VALUE_10_SEC -> 10_000L
        VALUE_15_SEC -> 15_000L
        VALUE_30_SEC -> 30_000L
        else -> null
    }

    /** Whether leaving the trigger area should end an active ring. */
    fun shouldStopRingOnGeofenceExit(alarmAutoEndOnExit: Boolean): Boolean =
        when (alarmLength()) {
            VALUE_INDEFINITE -> false
            VALUE_GEOFENCE -> true
            else -> alarmAutoEndOnExit
        }

    fun setSound(uri: Uri?, name: String?) {
        prefs.edit().apply {
            if (uri == null) {
                remove(KEY_SOUND_URI)
                remove(KEY_SOUND_NAME)
            } else {
                putString(KEY_SOUND_URI, uri.toString())
                putString(KEY_SOUND_NAME, name)
            }
        }.apply()
    }

    fun setVibrationEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_VIBRATE, enabled).apply()
    }

    fun setUseMiles(miles: Boolean) {
        prefs.edit().putBoolean(KEY_USE_MILES, miles).apply()
    }

    /**
     * The URI the alarm should actually play, falling back to the system
     * alarm tone. A custom sound can become unreadable at any time — the
     * file is deleted, an SD card is unmounted, or the SAF grant is revoked
     * — and an alarm that goes silent because of that is worse than one that
     * rings with the wrong tone.
     */
    fun resolvePlayableUri(): Uri? {
        val custom = soundUri()
        if (custom != null && isReadable(custom)) return custom
        if (custom != null) {
            Log.w(TAG, "Custom alarm sound is no longer readable; falling back to default")
        }
        return RingtoneManager.getActualDefaultRingtoneUri(context, RingtoneManager.TYPE_ALARM)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
    }

    private fun isReadable(uri: Uri): Boolean {
        return try {
            context.contentResolver.openInputStream(uri)?.use { true } ?: false
        } catch (e: Exception) {
            false
        }
    }

    companion object {
        private const val TAG = "AlarmSettings"
        private const val PREFS_NAME = "locreminder_alarm_settings"
        private const val KEY_SOUND_URI = "sound_uri"
        private const val KEY_SOUND_NAME = "sound_name"
        private const val KEY_VIBRATE = "vibrate"
        private const val KEY_USE_MILES = "use_miles"
        private const val KEY_ALARM_LENGTH = "alarm_length"

        const val VALUE_5_SEC = "5"
        const val VALUE_10_SEC = "10"
        const val VALUE_15_SEC = "15"
        const val VALUE_30_SEC = "30"
        const val VALUE_GEOFENCE = "geofence"
        const val VALUE_INDEFINITE = "indefinite"

        const val DEFAULT_ALARM_LENGTH = VALUE_GEOFENCE

        val ALARM_LENGTH_VALUES = setOf(
            VALUE_5_SEC,
            VALUE_10_SEC,
            VALUE_15_SEC,
            VALUE_30_SEC,
            VALUE_GEOFENCE,
            VALUE_INDEFINITE,
        )

        /** Best-effort human-readable name for a sound URI. */
        fun displayNameFor(context: Context, uri: Uri): String {
            // Files picked through the document picker carry their filename.
            try {
                context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                    val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (index >= 0 && cursor.moveToFirst()) {
                        val name = cursor.getString(index)
                        if (!name.isNullOrBlank()) return name.substringBeforeLast('.')
                    }
                }
            } catch (e: Exception) {
                Log.d(TAG, "No display name column for $uri", e)
            }

            // Ringtones picked from the system picker expose a title instead.
            return try {
                RingtoneManager.getRingtone(context, uri)?.getTitle(context)
                    ?: context.getString(R.string.custom_sound_name)
            } catch (e: Exception) {
                context.getString(R.string.custom_sound_name)
            }
        }
    }
}
