package com.zaifears.locreminder

import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat


/**
 * Rings the alarm. Runs as a foreground service so Android won't kill it
 * mid-ring, plays audio on STREAM_ALARM (separate from the ringer/media
 * volume, so it sounds even if the phone is on silent/vibrate), and shows a
 * full-screen notification that pulls [AlarmActivity] on top of the lock
 * screen. Entirely native: it is started by [LocationWatchService]
 * whether or not the Flutter engine is running.
 */
class AlarmForegroundService : Service() {

    private var mediaPlayer: MediaPlayer? = null
    private var vibrator: Vibrator? = null
    private var wakeLock: PowerManager.WakeLock? = null
    /** Held as Any so API 23-25 ART verification never resolves AudioFocusRequest. */
    private var audioFocusRequest: Any? = null
    private var hasAudioFocus = false
    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener {
        // An active destination alarm must keep sounding until the user stops
        // it, even if another app briefly requests audio focus.
    }
    private val handler = Handler(Looper.getMainLooper())
    private var autoStopRunnable: Runnable? = null

    /** Every destination this ring covers, in arrival order. */
    private val ringingLabels = mutableListOf<String>()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // A null intent means the system restarted this service on its own.
        // There is no alarm to resume in that case, and ringing with default
        // values would be a phantom alarm the user never set, so bail out.
        if (intent == null) {
            stopSelf()
            return START_NOT_STICKY
        }

        if (intent.action == ACTION_STOP) {
            stopAlarm()
            return START_NOT_STICKY
        }

        val label = intent.getStringExtra(EXTRA_LABEL)
            ?: getString(R.string.alarm_default_destination)
        val alarmId = intent.getStringExtra(EXTRA_ALARM_ID) ?: ""
        startAlarm(alarmId, label)

        // If the system kills us mid-ring it redelivers this same intent, so
        // the alarm resumes with the right destination instead of defaults.
        return START_REDELIVER_INTENT
    }

    private fun startAlarm(alarmId: String, label: String) {
        // A second arrival landing mid-ring used to be dropped here, and
        // because the entry is consumed further down it was left armed too.
        // Two alarms close enough together that the first was still ringing
        // therefore lost the second outright: it stayed silent for the rest
        // of the journey and only went off on the way back past it, once the
        // user had left its radius and re-entered. Fold it into the ring that
        // is already happening instead of discarding it.
        if (isRinging) {
            Log.i(TAG, "Already ringing; folding in $label")
            if (label !in ringingLabels) ringingLabels.add(label)
            rememberAlarmLength(alarmId)
            if (alarmId.isNotEmpty()) ringingAlarmIds.add(alarmId)
            consumeAlarm(alarmId)
            promoteToForeground(ringingLabel(), alarmId)
            if (!hasAudioFocus) requestAudioFocus()
            launchAlarmActivity(ringingLabel(), alarmId)
            autoStopRunnable?.let { handler.removeCallbacks(it) }
            scheduleAutoStop()
            acquireWakeLock()
            return
        }

        isRinging = true
        ringingLabels.clear()
        ringingAlarmIds.clear()
        ringingTimedMillis.clear()
        ringingLabels.add(label)
        rememberAlarmLength(alarmId)
        if (alarmId.isNotEmpty()) ringingAlarmIds.add(alarmId)

        NotificationHelper.ensureAlarmChannel(this)
        if (!promoteToForeground(ringingLabel(), alarmId)) {
            isRinging = false
            ringingLabels.clear()
            ringingAlarmIds.clear()
            ringingTimedMillis.clear()
            NotificationHelper.postFallbackAlarmNotification(this, label)
            consumeAlarm(alarmId)
            stopSelf()
            return
        }
        acquireWakeLock()
        // AlarmActivity is opened by the notification's full-screen
        // PendingIntent. Direct background activity launches are restricted
        // by modern Android versions.
        // Launch AlarmActivity explicitly in addition to the notification's
        // fullScreenIntent so that devices like Xiaomi/Redmi (MIUI/HyperOS)
        // and unlocked screens immediately display the full-screen alarm UI.
        launchAlarmActivity(ringingLabel(), alarmId)
        playAlarmSound()
        startVibration()
        scheduleAutoStop()
        consumeAlarm(alarmId)
    }

    /** What the notification calls this ring, once it may cover more than one stop. */
    private fun ringingLabel(): String = when (ringingLabels.size) {
        0 -> getString(R.string.alarm_default_destination)
        1 -> ringingLabels.first()
        else -> ringingLabels.joinToString(getString(R.string.alarm_label_joiner))
    }

    /**
     * Schedules a timed cut-off from the shortest per-alarm Alarm length among
     * ringing IDs (5 / 10 / 15 / 30 seconds). Geofence and indefinite leave
     * the timer off — those modes end on leave or only when Stop is pressed.
     */
    private fun scheduleAutoStop() {
        autoStopRunnable?.let { handler.removeCallbacks(it) }
        autoStopRunnable = null
        val millis = ringingAlarmLengthMillis() ?: return
        autoStopRunnable = Runnable {
            Log.i(TAG, "Auto-stopping alarm after $millis ms (alarm length)")
            stopAlarm()
        }.also { handler.postDelayed(it, millis) }
    }

    /**
     * Captures this alarm's timed cut-off before [consumeAlarm] may delete the
     * store entry (one-shots). Resolves per-alarm Default against Settings.
     * Untimed lengths leave no map entry.
     */
    private fun rememberAlarmLength(alarmId: String) {
        if (alarmId.isEmpty()) return
        val settings = AlarmSettings(this)
        val timed = AlarmStore(this).getById(alarmId)?.alarmLengthMillis(settings) ?: return
        ringingTimedMillis[alarmId] = timed
    }

    /** Shortest timed length among alarms currently folded into this ring. */
    private fun ringingAlarmLengthMillis(): Long? =
        ringingTimedMillis.values.minOrNull()

    /**
     * Retires a one-shot alarm so re-entering cannot re-fire it.
     *
     * A repeating alarm is deliberately left in the store: it has to be there
     * next Tuesday. What stops *it* re-firing is not deletion but
     * [ArrivalState.suppressUntilExit] plus the once-a-day check, both applied
     * by [LocationWatchService] at the moment it rings. Deleting it here would
     * make every repeat a one-shot with extra steps.
     */
    private fun consumeAlarm(alarmId: String) {
        if (alarmId.isEmpty()) return
        val store = AlarmStore(this)
        if (store.getById(alarmId)?.repeats == true) return
        store.remove(alarmId)
    }

    private fun stopAlarm() {
        autoStopRunnable?.let { handler.removeCallbacks(it) }
        autoStopRunnable = null

        try {
            mediaPlayer?.apply {
                if (isPlaying) stop()
                release()
            }
        } catch (e: IllegalStateException) {
            Log.w(TAG, "MediaPlayer already stopped", e)
        }
        mediaPlayer = null
        abandonAudioFocus()

        vibrator?.cancel()
        vibrator = null

        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null

        isRinging = false
        ringingLabels.clear()
        ringingAlarmIds.clear()
        ringingTimedMillis.clear()
        sendBroadcast(
            Intent(ACTION_STOPPED).setPackage(packageName),
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    override fun onDestroy() {
        if (isRinging) stopAlarm()
        super.onDestroy()
    }

    private fun promoteToForeground(label: String, alarmId: String): Boolean {
        return try {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                buildNotification(label, alarmId),
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                } else {
                    0
                },
            )
            true
        } catch (e: Exception) {
            Log.e(TAG, "Could not start mediaPlayback foreground service", e)
            false
        }
    }

    /** Takes the wake lock, replacing any already held so the timeout restarts. */
    private fun acquireWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        val timed = ringingAlarmLengthMillis()
        // Timed rings only need a short lock. Geofence / indefinite may run
        // much longer — hold for an hour and refresh whenever we re-enter
        // startAlarm (e.g. a second arrival folds in).
        val timeout = if (timed != null) {
            maxOf(timed + 30_000L, 2 * 60 * 1000L)
        } else {
            60 * 60 * 1000L
        }
        wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "locreminder:AlarmWakeLock",
        ).apply { acquire(timeout) }
    }

    private fun playAlarmSound() {
        requestAudioFocus()
        val settings = AlarmSettings(this)
        // resolvePlayableUri already falls back to the system alarm tone if
        // the user's chosen file has become unreadable.
        if (!startPlayer(settings.resolvePlayableUri())) {
            // Even the resolved URI failed. Try the stock alarm tone outright
            // rather than leaving the user with a silent "alarm".
            val fallback = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            if (!startPlayer(fallback)) {
                Log.e(TAG, "No alarm sound could be played at all")
            }
        }
    }

    /**
     * Asks other media apps (music, podcasts, video) to pause while the alarm
     * rings, using [AudioManager.AUDIOFOCUS_GAIN_TRANSIENT] so they resume
     * playback automatically once [abandonAudioFocus] is called on dismiss.
     */
    private fun requestAudioFocus() {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ALARM)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build(),
                    )
                    .setAcceptsDelayedFocusGain(false)
                    .setWillPauseWhenDucked(false)
                    .setOnAudioFocusChangeListener(audioFocusListener)
                    .build()
                val result = audioManager.requestAudioFocus(request)
                hasAudioFocus = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
                audioFocusRequest = if (hasAudioFocus) request else null
            } else {
                @Suppress("DEPRECATION")
                val result = audioManager.requestAudioFocus(
                    audioFocusListener,
                    AudioManager.STREAM_ALARM,
                    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
                )
                hasAudioFocus = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not request audio focus; ringing anyway", e)
        }
    }

    private fun abandonAudioFocus() {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        if (audioManager != null) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    if (hasAudioFocus) {
                        (audioFocusRequest as? AudioFocusRequest)?.let {
                            audioManager.abandonAudioFocusRequest(it)
                        }
                    }
                } else if (hasAudioFocus) {
                    @Suppress("DEPRECATION")
                    audioManager.abandonAudioFocus(audioFocusListener)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Could not abandon audio focus", e)
            }
        }
        audioFocusRequest = null
        hasAudioFocus = false
    }

    private fun startPlayer(uri: android.net.Uri?): Boolean {
        if (uri == null) return false
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val inCall = audioManager?.mode == AudioManager.MODE_IN_CALL ||
            audioManager?.mode == AudioManager.MODE_IN_COMMUNICATION
        val volume = if (inCall) 0.25f else 1f
        return try {
            mediaPlayer = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                setDataSource(this@AlarmForegroundService, uri)
                isLooping = true
                setVolume(volume, volume)
                prepare()
                start()
            }
            true
        } catch (e: Exception) {
            Log.e(TAG, "Failed to play alarm sound from $uri", e)
            try {
                mediaPlayer?.release()
            } catch (_: Exception) {
                // Already torn down.
            }
            mediaPlayer = null
            false
        }
    }

    private fun startVibration() {
        if (!AlarmSettings(this).vibrationEnabled()) {
            Log.i(TAG, "Alarm vibration disabled in app settings")
            return
        }

        // VibratorManager is the preferred accessor on Android 12 and newer.
        val device = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }

        if (device == null) {
            Log.w(TAG, "Vibrator service unavailable")
            return
        }

        if (!device.hasVibrator()) {
            Log.i(TAG, "No vibrator available; ringing without it")
            return
        }

        vibrator = device

        val audioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val pattern = longArrayOf(0, 800, 400)

        try {
            when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> {
                    val effect = VibrationEffect.createWaveform(pattern, 0)
                    val vibrationAttributes = VibrationAttributes.Builder()
                        .setUsage(VibrationAttributes.USAGE_ALARM)
                        .build()

                    device.vibrate(effect, vibrationAttributes)
                }

                Build.VERSION.SDK_INT >= Build.VERSION_CODES.O -> {
                    val effect = VibrationEffect.createWaveform(pattern, 0)
                    device.vibrate(effect, audioAttributes)
                }

                else -> {
                    @Suppress("DEPRECATION")
                    device.vibrate(pattern, 0, audioAttributes)
                }
            }

            Log.i(TAG, "Alarm vibration started")
        } catch (e: SecurityException) {
            Log.e(TAG, "Vibration permission was denied", e)
        } catch (e: Throwable) {
            Log.w(TAG, "Vibration failed; the tone still plays", e)
        }
    }

    private fun launchAlarmActivity(label: String, alarmId: String) {
        val activityIntent = Intent(this, AlarmActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra(EXTRA_LABEL, label)
            putExtra(EXTRA_ALARM_ID, alarmId)
        }

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                // Android 14+ requires explicit background activity start mode
                val options = android.app.ActivityOptions.makeBasic().apply {
                    pendingIntentBackgroundActivityStartMode =
                        android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                }
                val pending = PendingIntent.getActivity(
                    this,
                    alarmId.hashCode(),
                    activityIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                pending.send(this, 0, null, null, null, null, options.toBundle())
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // Android 12+ restricts background activity starts. Use a
                // full-screen-intent PendingIntent instead, which the system
                // is obligated to launch immediately for alarm-category
                // foreground services.
                val pending = PendingIntent.getActivity(
                    this,
                    alarmId.hashCode(),
                    activityIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                pending.send()
            } else {
                startActivity(activityIntent)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not update the visible alarm activity", e)
        }
    }

    private fun buildNotification(label: String, alarmId: String): Notification {
        val fullScreenIntent = Intent(this, AlarmActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra(EXTRA_LABEL, label)
            putExtra(EXTRA_ALARM_ID, alarmId)
        }
        val fullScreenPendingIntent = PendingIntent.getActivity(
            this,
            alarmId.hashCode(),
            fullScreenIntent,
            PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val stopIntent = Intent(this, AlarmForegroundService::class.java).apply { action = ACTION_STOP }
        val stopPendingIntent = PendingIntent.getService(
            this,
            0,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return NotificationCompat.Builder(this, NotificationHelper.ALARM_CHANNEL_ID)
            .setContentTitle(getString(R.string.alarm_notification_title, label))
            .setContentText(getString(R.string.alarm_notification_body))
            .setSmallIcon(R.drawable.ic_notification_alarm)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setFullScreenIntent(fullScreenPendingIntent, true)
            .setContentIntent(fullScreenPendingIntent)
            .addAction(
                R.drawable.ic_stop,
                getString(R.string.alarm_stop_button),
                stopPendingIntent,
            )
            .setOngoing(true)
            .setAutoCancel(false)
            .build()
    }

    companion object {
        private const val TAG = "AlarmForegroundService"
        const val ACTION_START = "com.zaifears.locreminder.action.START_ALARM"
        const val ACTION_STOP = "com.zaifears.locreminder.action.STOP_ALARM"
        /** Broadcast so [AlarmActivity] can close when the ring ends remotely. */
        const val ACTION_STOPPED = "com.zaifears.locreminder.action.ALARM_STOPPED"
        const val EXTRA_ALARM_ID = "extra_alarm_id"
        const val EXTRA_LABEL = "extra_label"
        private const val NOTIFICATION_ID = 4201

        var isRinging: Boolean = false
            private set

        private val ringingAlarmIds = mutableSetOf<String>()

        /** Timed auto-stop millis per ringing alarm id (captured before consume). */
        private val ringingTimedMillis = mutableMapOf<String, Long>()

        fun isRingingAlarm(alarmId: String): Boolean =
            isRinging && alarmId.isNotEmpty() && alarmId in ringingAlarmIds

        /** Stops the current ring if [alarmId] is among the destinations ringing. */
        fun stopIfRingingAlarm(context: Context, alarmId: String) {
            if (!isRingingAlarm(alarmId)) return
            Log.i(TAG, "Auto-ending ring for $alarmId after geofence exit")
            val intent = Intent(context, AlarmForegroundService::class.java).apply {
                action = ACTION_STOP
            }
            try {
                context.startService(intent)
            } catch (e: Exception) {
                Log.e(TAG, "Could not auto-stop alarm service", e)
            }
        }
    }
}
