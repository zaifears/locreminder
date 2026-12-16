package com.zaifears.locreminder

import android.Manifest
import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.location.LocationRequest
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import java.util.Calendar

/**
 * Actively watches the device's location while any alarm is armed, and rings
 * the alarm on arrival.
 *
 * This is the whole detection mechanism, deliberately. Play Services
 * geofencing was tried first and is not dependable for an alarm: once the app
 * goes idle, Doze and App Standby defer the transition broadcast, so it can
 * arrive minutes late — or not until the user next opens the app, long after
 * the stop. Holding a foreground service keeps the process out of that idle
 * state, which is what makes the alarm land on time.
 *
 * Uses the platform [LocationManager] rather than Play Services' fused
 * client, so the app carries no proprietary dependency and works on devices
 * with no Google services at all — Huawei's HMS phones and de-Googled ROMs
 * included. On Android 12+ the platform exposes its own fused provider,
 * giving the same sensor-blended efficiency without the dependency.
 *
 * Nothing here touches the network. GNSS is a receive-only radio: the
 * satellites broadcast, the phone listens, and no data connection is involved
 * at any point. That is what lets the alarm ring on a bus with no signal —
 * only the map tiles and the place search need the internet, and neither is
 * part of detection.
 */
class LocationWatchService : Service() {

    private lateinit var locationManager: LocationManager
    private var currentIntervalMillis: Long = FAR_INTERVAL_MILLIS
    private var nearestLabel: String? = null
    private var nearestDistance: Double? = null

    /** Last text put on the ongoing notification, so identical ones are skipped. */
    private var lastNotificationText: String? = null

    /**
     * When a fix last arrived, on the monotonic clock. Registration succeeding
     * says nothing about fixes actually being delivered — see
     * [onStarvationCheck] for the case where it silently is not.
     */
    private var lastFixElapsed: Long = 0
    private var watchStartedElapsed: Long = 0

    /**
     * Whether the platform's own fused provider has been given up on for this
     * run, and the raw providers registered instead. Sticky on purpose: a
     * provider that starved once will starve again, and flapping between the
     * two costs more than staying on the one that works.
     */
    private var escalatedToRawProviders = false

    private val handler by lazy { Handler(mainLooper) }
    private val starvationCheck = Runnable { onStarvationCheck() }
    private var fixWakeLock: PowerManager.WakeLock? = null
    private var activeFixSignal: CancellationSignal? = null
    private val releaseFixWakeLockRunnable = Runnable { releaseRecoveryWakeLock() }
    private var systemStateReceiverRegistered = false

    private val systemStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                AlarmForegroundService.ACTION_STOPPED -> {
                    if (pendingAutoEndZones.isNotEmpty()) {
                        pendingAutoEndZones.clear()
                        if (AlarmStore(this@LocationWatchService).loadAll().isEmpty()) {
                            stopWatching()
                        } else if (isWatching) {
                            applyTodaysSchedule()
                        }
                    }
                }
                PowerManager.ACTION_POWER_SAVE_MODE_CHANGED,
                LocationManager.PROVIDERS_CHANGED_ACTION,
                LocationManager.MODE_CHANGED_ACTION,
                -> {
                    if (!isWatching || isDormant || isWaitingForWindow) return
                    requestUpdates(currentIntervalMillis)
                    WatchdogReceiver.schedule(this@LocationWatchService)
                }
            }
        }
    }

    private data class PendingAutoEnd(
        val entry: AlarmEntry,
        val startedAtElapsed: Long,
    )

    /**
     * Active ringing arrival alarms that opted into auto-stop on exit.
     * Held separately from [AlarmStore] so one-shot and once-per-day alarms
     * still know when the user leaves the zone while the alarm is ringing.
     */
    private val pendingAutoEndZones = mutableMapOf<String, PendingAutoEnd>()

    /**
     * When each alarm was first seen inside its radius by a fix too
     * imprecise to trust on its own. In-memory only: if the service is
     * killed and restarted the count starts over, which just means the
     * fallback below waits its full duration again rather than misfiring.
     */
    private val ignoredSince = mutableMapOf<String, Long>()

    /**
     * Which alarms have been seen from outside, and so may ring on the way
     * back in. Persisted rather than held in fields: see [ArrivalState] for
     * the missed alarm that taught us the difference.
     */
    private val arrivalState by lazy { ArrivalState(this) }

    private val locationListener = object : LocationListener {
        override fun onLocationChanged(location: Location) = onLocation(location)

        // Declared explicitly rather than relying on the interface defaults,
        // which only exist from API 30 — this app supports API 23.
        @Deprecated("Deprecated in Java")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit

        // A provider coming back (user re-enabling GPS, leaving airplane mode)
        // is the cue to re-register: the set of usable providers has changed,
        // and on the way in it may have been empty.
        override fun onProviderEnabled(provider: String) {
            requestUpdates(currentIntervalMillis)
        }

        override fun onProviderDisabled(provider: String) {
            requestUpdates(currentIntervalMillis)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        locationManager = getSystemService(LocationManager::class.java)
        NotificationHelper.ensureWatchChannel(this)
        registerSystemStateReceiver()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            WatchdogReceiver.releaseHandoffWakeLock()
            WatchdogReceiver.cancel(this)
            stopWatching()
            return START_NOT_STICKY
        }

        // Before anything else, including the decision to stop again.
        //
        // Every caller that can reach this from the background — the
        // watchdog's tick, the boot receiver — arrives via
        // startForegroundService, which is a promise to the system that this
        // notification appears within five seconds. On Android 14+ (targetSdk
        // 34+), starting a location foreground service after background
        // location permission was revoked throws SecurityException, so catch
        // that cleanly instead of crash-looping.
        try {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                buildNotification(),
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                } else {
                    0
                },
            )
        } catch (e: Exception) {
            Log.e(TAG, "Foreground location start denied by system", e)
            WatchdogReceiver.releaseHandoffWakeLock()
            NotificationHelper.postWatchStoppedNotification(this)
            WatchdogReceiver.cancel(this)
            stopSelf()
            return START_NOT_STICKY
        }

        // Nothing armed means nothing to watch; don't hold a notification for
        // no reason — unless a ringing alarm is waiting to auto-stop on exit.
        pruneStoppedAutoEndZones()
        if (AlarmStore(this).loadAll().isEmpty() && pendingAutoEndZones.isEmpty()) {
            WatchdogReceiver.releaseHandoffWakeLock()
            stopWatching()
            return START_NOT_STICKY
        }

        // Deliberately reported even when registration fails. The service is
        // alive either way; what the watchdog needs to know is whether fixes
        // are actually arriving, which isReceivingUpdates carries separately.
        isWatching = true
        val wasAlreadyReceiving = isReceivingUpdates
        applyTodaysSchedule()

        if (intent?.action == ACTION_WATCHDOG_CHECK &&
            wasAlreadyReceiving &&
            !isDormant &&
            !isWaitingForWindow &&
            isWatching &&
            isFixStale()
        ) {
            recoverFromStall()
        }

        WatchdogReceiver.schedule(this)
        WatchdogReceiver.releaseHandoffWakeLock()
        return START_STICKY
    }

    /**
     * OEM task managers (Xiaomi MIUI/HyperOS, Oppo ColorOS, Vivo OriginOS,
     * OnePlus) often kill service processes when the user swipes the app card
     * from Recents. Schedule an immediate 3-second wakeup so watching resumes
     * instead of going blind for up to 15 minutes.
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        if (AlarmStore(this).loadAll().isNotEmpty()) {
            WatchdogReceiver.scheduleIn(this, 3_000L)
        }
        super.onTaskRemoved(rootIntent)
    }

    /**
     * Watches only on days something can actually ring.
     *
     * A weekday commute alarm used to hold the GPS open all weekend for an
     * alarm that could not fire until Monday — two days of polling for
     * nothing, which is a large share of what people mean when they say this
     * app drains their battery. On a day when no armed alarm is scheduled the
     * service stays alive, keeps its notification and stays out of Doze, but
     * asks for no fixes at all.
     *
     * Both edges of that are the watchdog's ordinary 15-minute tick, which
     * pokes the service whether or not anything looks wrong precisely so this
     * runs again: the day rolls over in the middle of a run, in both
     * directions, and nothing else would notice. A quarter of an hour either
     * side of midnight is ample for a journey nobody has started yet.
     *
     * Which is why this only re-registers when the state actually has to
     * change. Called every fifteen minutes for the life of an alarm, tearing
     * the registration down and building it back up each time would restart
     * the receiver's acquisition cycle four times an hour for nothing.
     */
    private fun applyTodaysSchedule() {
        pruneStoppedAutoEndZones()
        val now = Calendar.getInstance()
        val nowMinute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        val allEntries = AlarmStore(this).loadAll()

        val scheduledToday = allEntries.filter { entry ->
            val (effWeekday, effDate) = entry.effectiveDay(now)
            entry.ringsOn(effWeekday) &&
                !(entry.locksToOncePerDay && arrivalState.hasRungToday(entry.id, effDate))
        }
        val activeNow = scheduledToday.filter {
            it.isApproachingOrWithinWindow(nowMinute)
        }

        if (activeNow.isNotEmpty() || pendingAutoEndZones.isNotEmpty()) {
            val wasStandingDown = isDormant || isWaitingForWindow
            isDormant = false
            isWaitingForWindow = false
            nextWindowLeadDelayMillis = null
            if (wasStandingDown) {
                nearestLabel = null
                nearestDistance = null
            } else {
                if (nearestLabel != null && activeNow.none { it.label == nearestLabel }) {
                    nearestLabel = null
                    nearestDistance = null
                }
                if (isReceivingUpdates) {
                    updateNotification()
                    return
                }
            }
            requestUpdates(currentIntervalMillis)
            return
        }

        if (scheduledToday.isNotEmpty()) {
            val minMinutes = scheduledToday
                .mapNotNull { it.minutesUntilLeadWindow(nowMinute) }
                .minOrNull()
            nextWindowLeadDelayMillis = minMinutes?.let { maxOf(1, it) * 60_000L }
            if (isWaitingForWindow && !isDormant) {
                updateNotification()
                return
            }
            Log.i(TAG, "Scheduled today, waiting for active time window; pausing GPS")
            isDormant = false
            isWaitingForWindow = true
            isReceivingUpdates = false
            nearestLabel = null
            nearestDistance = null
            handler.removeCallbacks(starvationCheck)
            releaseRecoveryWakeLock()
            runCatching { locationManager.removeUpdates(locationListener) }
            NotificationHelper.clearLocationOffNotification(this)
            updateNotification()
            return
        }

        nextWindowLeadDelayMillis = null
        if (isDormant && !isWaitingForWindow) return

        Log.i(TAG, "Nothing is scheduled to ring today (or all scheduled alarms have already rung); standing down until it is")
        isDormant = true
        isWaitingForWindow = false
        isReceivingUpdates = false
        handler.removeCallbacks(starvationCheck)
        releaseRecoveryWakeLock()
        runCatching { locationManager.removeUpdates(locationListener) }
        NotificationHelper.clearLocationOffNotification(this)
        updateNotification()
    }

    /**
     * Providers to listen on, best first.
     *
     * Android 12 added a platform fused provider that blends GPS, wifi and
     * sensors the way Play Services does — preferred where present. Below
     * that, GPS and network are used together: network gives cheap coarse
     * fixes indoors, GPS the accuracy needed near the destination.
     *
     * The enabled check matters as much as the availability one. A provider
     * that exists but is switched off delivers nothing, and registering on it
     * regardless left the service claiming to watch while location was off at
     * the OS level — armed, notified, and incapable of ever ringing.
     */
    private fun activeProviders(): List<String> {
        val available = try {
            locationManager.allProviders
        } catch (e: Exception) {
            emptyList<String>()
        }

        if (!escalatedToRawProviders &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            available.contains(LocationManager.FUSED_PROVIDER) &&
            runCatching { locationManager.isProviderEnabled(LocationManager.FUSED_PROVIDER) }
                .getOrDefault(false)
        ) {
            // Fused location is efficient when it works, but some Android
            // builds stop producing fused fixes without a data connection.
            // Listen to raw GPS at the same time so an offline journey never
            // has to wait several minutes for the starvation fallback.
            return listOf(
                LocationManager.FUSED_PROVIDER,
                LocationManager.GPS_PROVIDER,
            ).filter { provider ->
                available.contains(provider) &&
                    runCatching { locationManager.isProviderEnabled(provider) }
                        .getOrDefault(false)
            }
        }

        return listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
            .filter { provider ->
                available.contains(provider) &&
                    runCatching { locationManager.isProviderEnabled(provider) }
                        .getOrDefault(false)
            }
    }

    private fun requestUpdates(intervalMillis: Long) {
        val providers = activeProviders()
        if (providers.isEmpty()) {
            // Location is switched off at the OS level. Nothing can be
            // registered, so no callback will ever arrive to recover on its
            // own — the watchdog's retry is the only way back, and until then
            // the user must be told, or they will trust an alarm that cannot
            // possibly ring.
            Log.w(TAG, "No location provider is enabled; cannot watch")
            isReceivingUpdates = false
            handler.removeCallbacks(starvationCheck)
            updateNotification()
            NotificationHelper.postLocationOffNotification(this)
            return
        }

        try {
            locationManager.removeUpdates(locationListener)
            for (provider in providers) {
                register(provider, intervalMillis)
            }

            // Fixes another app has already paid for are free to read, so at
            // the long intervals of a journey's early hours it is worth
            // listening for them: a mapping app running alongside this one
            // keeps the distance current at no cost in battery at all.
            if (intervalMillis >= PASSIVE_PIGGYBACK_FROM_MILLIS &&
                runCatching { locationManager.allProviders }
                    .getOrDefault(emptyList<String>())
                    .contains(LocationManager.PASSIVE_PROVIDER)
            ) {
                register(
                    LocationManager.PASSIVE_PROVIDER,
                    maxOf(NEAR_INTERVAL_MILLIS, intervalMillis / 4),
                )
            }

            currentIntervalMillis = intervalMillis
            currentWatchIntervalMillis = intervalMillis
            if (!isReceivingUpdates || watchStartedElapsed == 0L) {
                watchStartedElapsed = SystemClock.elapsedRealtime()
            }
            armStarvationCheck()
            if (!isReceivingUpdates) {
                isReceivingUpdates = true
                NotificationHelper.clearLocationOffNotification(this)
                updateNotification()
            }
        } catch (e: SecurityException) {
            Log.e(TAG, "Location permission missing; stopping watch", e)
            isReceivingUpdates = false
            stopWatching()
        } catch (e: Exception) {
            Log.e(TAG, "Could not request location updates", e)
            isReceivingUpdates = false
        }
    }

    /**
     * Registers one provider, asking for as little power as the current
     * distance allows.
     *
     * Android 12 added a way to say what a request is actually for, and the
     * platform bills accordingly: [LocationRequest.QUALITY_HIGH_ACCURACY]
     * turns the GNSS receiver on for every fix, while
     * [LocationRequest.QUALITY_BALANCED_POWER_ACCURACY] lets it answer from
     * whatever it already knows when that is good enough. Only the last few
     * hundred metres need the expensive answer, so only they ask for it.
     *
     * [LocationRequest.QUALITY_LOW_POWER] is deliberately never used: it is
     * the tier that gives up on GNSS entirely, and on a phone with no data
     * connection — the exact situation this alarm exists for — that is a
     * request for fixes that can never arrive.
     */
    private fun isPowerSaveMode(): Boolean = isEffectivePowerSaveMode(this)

    private fun isFixStale(): Boolean {
        val now = SystemClock.elapsedRealtime()
        val baseline = maxOf(lastFixElapsed, watchStartedElapsed)
        if (baseline == 0L) return false
        val silentFor = now - baseline
        val threshold = if (isPowerSaveMode()) {
            maxOf(currentIntervalMillis, MIN_STARVATION_MILLIS)
        } else {
            maxOf(currentIntervalMillis * 2, MIN_STARVATION_MILLIS)
        }
        return silentFor >= threshold
    }

    /**
     * Recovers when the OS or a vendor battery saver (e.g. Xiaomi MIUI/HyperOS)
     * froze continuous location delivery while the screen was off.
     *
     * Holds a short, bounded partial wake lock while forcing raw GPS
     * registration and an explicit single-shot fix on API 30+, then releases
     * the wake lock as soon as a fix lands or the timeout expires.
     */
    private fun recoverFromStall() {
        val silentFor = if (lastFixElapsed == 0L) -1L else SystemClock.elapsedRealtime() - lastFixElapsed
        Log.w(
            TAG,
            "Watchdog detected stale location (silent=${silentFor}ms, powerSave=${isPowerSaveMode()}); forcing GPS recovery",
        )
        escalatedToRawProviders = true
        acquireRecoveryWakeLock()
        requestUpdates(currentIntervalMillis)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val gpsEnabled = runCatching {
                locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER)
            }.getOrDefault(false)
            if (gpsEnabled) {
                try {
                    activeFixSignal?.cancel()
                    val signal = CancellationSignal()
                    activeFixSignal = signal
                    locationManager.getCurrentLocation(
                        LocationManager.GPS_PROVIDER,
                        signal,
                        mainExecutor,
                    ) { location ->
                        if (activeFixSignal === signal) {
                            activeFixSignal = null
                        }
                        if (location != null && isWatching && !isDormant && !isWaitingForWindow) {
                            onLocation(location)
                        } else {
                            releaseRecoveryWakeLock()
                        }
                    }
                } catch (e: SecurityException) {
                    Log.e(TAG, "Location permission missing during stall recovery", e)
                    releaseRecoveryWakeLock()
                } catch (e: Exception) {
                    Log.w(TAG, "Single-shot GPS recovery failed; relying on re-registered listener", e)
                }
            }
        }
    }

    private fun acquireRecoveryWakeLock() {
        handler.removeCallbacks(releaseFixWakeLockRunnable)
        fixWakeLock?.let { if (it.isHeld) it.release() }
        val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
        fixWakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "locreminder:WatchFixWakeLock",
        ).apply { acquire(RECOVERY_WAKELOCK_MILLIS) }
        handler.postDelayed(releaseFixWakeLockRunnable, RECOVERY_WAKELOCK_MILLIS)
    }

    private fun releaseRecoveryWakeLock() {
        handler.removeCallbacks(releaseFixWakeLockRunnable)
        activeFixSignal?.cancel()
        activeFixSignal = null
        fixWakeLock?.let { if (it.isHeld) it.release() }
        fixWakeLock = null
    }

    private fun register(provider: String, intervalMillis: Long) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val forceHighAccuracy = provider == LocationManager.GPS_PROVIDER &&
                (isPowerSaveMode() || escalatedToRawProviders)
            val request = LocationRequest.Builder(intervalMillis)
                .setQuality(
                    if (intervalMillis <= HIGH_ACCURACY_UP_TO_MILLIS || forceHighAccuracy) {
                        LocationRequest.QUALITY_HIGH_ACCURACY
                    } else {
                        LocationRequest.QUALITY_BALANCED_POWER_ACCURACY
                    },
                )
                // Do not set a maximum update delay. Location batching allows
                // Android to hold completed fixes and deliver them later,
                // which saves some wakeups but is the wrong trade-off for an
                // alarm whose main failure condition is learning about an
                // arrival several minutes late.
                .build()
            locationManager.requestLocationUpdates(provider, request, mainExecutor, locationListener)
        } else {
            locationManager.requestLocationUpdates(
                provider,
                intervalMillis,
                0f,
                locationListener,
                mainLooper,
            )
        }
    }

    /** Re-checks, after a generous grace period, that fixes are still arriving. */
    private fun armStarvationCheck() {
        handler.removeCallbacks(starvationCheck)
        handler.postDelayed(starvationCheck, starvationDeadlineMillis())
    }

    /**
     * How long silence has to last before it counts as a provider failing
     * rather than a phone indoors.
     *
     * Three missed intervals is the signal, but with a floor under it: near
     * the destination the interval is ten seconds, and a GNSS receiver in a
     * building can easily take longer than thirty to produce anything at all.
     * Treating that as a fault would mean tearing down a working registration
     * every time somebody waits inside a shop.
     */
    private fun starvationDeadlineMillis(): Long {
        // Getting the first fix is the highest-risk period. Waiting the normal
        // multi-interval deadline here can leave an offline alarm unaware of
        // movement for several minutes.
        if (lastFixElapsed == 0L) return FIRST_FIX_STARVATION_MILLIS

        return maxOf(
            currentIntervalMillis * 3,
            MIN_STARVATION_MILLIS,
        ) + STARVATION_GRACE_MILLIS
    }

    /**
     * Handles a registration that succeeded but delivers nothing.
     *
     * The fused provider is the usual cause. It is a blend, and on some
     * builds — de-Googled ROMs especially, but also ordinary phones with no
     * data connection — the half of the blend it prefers is the network one,
     * so with no internet it can sit there answering nothing at all while
     * GPS, which needs no internet whatsoever, would have had a fix in
     * seconds. Falling back to the raw providers is what makes the alarm work
     * on a bus with no signal.
     */
    private fun onStarvationCheck() {
        if (isDormant || isWaitingForWindow || !isWatching) return

        val baseline = maxOf(lastFixElapsed, watchStartedElapsed)
        val silentFor = SystemClock.elapsedRealtime() - baseline
        if (baseline != 0L && silentFor < starvationDeadlineMillis()) {
            armStarvationCheck()
            return
        }

        if (!escalatedToRawProviders || isPowerSaveMode()) {
            recoverFromStall()
            return
        }

        Log.w(TAG, "No fix in ${silentFor}ms on raw providers")
        armStarvationCheck()
    }

    private fun onLocation(location: Location) {
        lastFixElapsed = SystemClock.elapsedRealtime()
        releaseRecoveryWakeLock()
        if (!isReceivingUpdates) {
            isReceivingUpdates = true
            NotificationHelper.clearLocationOffNotification(this)
        }

        // Check any ringing arrival alarms that opted into auto-stop on exit,
        // even if the alarm was one-shot (already consumed from AlarmStore).
        pruneStoppedAutoEndZones()
        if (pendingAutoEndZones.isNotEmpty()) {
            val exitedIds = mutableListOf<String>()
            for ((id, pending) in pendingAutoEndZones) {
                val zone = pending.entry
                val dist = distanceBetween(location, zone)
                if (dist > zone.radius && canConfirmArrival(location, zone.radius)) {
                    if (AlarmForegroundService.isRingingAlarm(id)) {
                        AlarmForegroundService.stopIfRingingAlarm(this, id)
                        exitedIds.add(id)
                    }
                }
            }
            exitedIds.forEach { pendingAutoEndZones.remove(it) }
        }

        val entries = AlarmStore(this).loadAll()
        if (entries.isEmpty() && pendingAutoEndZones.isEmpty()) {
            stopWatching()
            return
        }

        val liveIds = entries.map { it.id }
        arrivalState.forgetAllExcept(liveIds)
        ignoredSince.keys.retainAll(liveIds.toSet())

        val now = Calendar.getInstance()
        val nowMinute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)
        var closest: Pair<AlarmEntry, Double>? = null
        val triggeredIds = mutableSetOf<String>()

        for (entry in entries) {
            val distance = distanceBetween(location, entry)
            val (effWeekday, effDate) = entry.effectiveDay(now)

            if (entry.isExitTrigger) {
                if (distance > entry.radius) {
                    val confirmed = canConfirmArrival(location, entry.radius) || run {
                        val since = ignoredSince.getOrPut(entry.id) { SystemClock.elapsedRealtime() }
                        val overdue = SystemClock.elapsedRealtime() - since >= ACCURACY_FALLBACK_MILLIS
                        overdue && location.accuracy <= ACCURACY_FALLBACK_CEILING_METRES
                    }

                    if (!confirmed) {
                        Log.i(TAG, "Ignoring ${location.accuracy}m exit fix for ${entry.label}")
                    } else {
                        ignoredSince.remove(entry.id)

                        if (!entry.ringsOn(effWeekday)) {
                            Log.i(TAG, "Outside ${entry.label} but not scheduled today")
                            arrivalState.suppressUntilExit(entry.id)
                        } else if (!entry.isWithinTimeWindow(nowMinute)) {
                            Log.i(TAG, "Outside ${entry.label} but outside active time window")
                            arrivalState.suppressUntilExit(entry.id)
                        } else if (entry.locksToOncePerDay && arrivalState.hasRungToday(entry.id, effDate)) {
                            Log.i(TAG, "${entry.label} already rang today")
                            arrivalState.suppressUntilExit(entry.id)
                        } else if (arrivalState.shouldSuppress(entry.id)) {
                            Log.i(TAG, "Outside ${entry.label} but not yet entered; awaiting entry")
                        } else {
                            triggeredIds.add(entry.id)
                            triggerAlarm(entry, effDate)
                        }
                    }
                } else if (canConfirmArrival(location, entry.radius)) {
                    ignoredSince.remove(entry.id)
                    arrivalState.markOutside(entry.id)
                }
            } else if (distance <= entry.radius) {
                val confirmed = canConfirmArrival(location, entry.radius) || run {
                    val since = ignoredSince.getOrPut(entry.id) { SystemClock.elapsedRealtime() }
                    val overdue = SystemClock.elapsedRealtime() - since >= ACCURACY_FALLBACK_MILLIS
                    overdue && location.accuracy <= ACCURACY_FALLBACK_CEILING_METRES
                }

                if (!confirmed) {
                    Log.i(TAG, "Ignoring ${location.accuracy}m fix for ${entry.label}")
                } else {
                    ignoredSince.remove(entry.id)

                    if (!entry.ringsOn(effWeekday)) {
                        Log.i(TAG, "Inside ${entry.label} but not scheduled today")
                        arrivalState.suppressUntilExit(entry.id)
                    } else if (!entry.isWithinTimeWindow(nowMinute)) {
                        Log.i(TAG, "Inside ${entry.label} but outside active time window")
                        arrivalState.suppressUntilExit(entry.id)
                    } else if (entry.locksToOncePerDay && arrivalState.hasRungToday(entry.id, effDate)) {
                        Log.i(TAG, "${entry.label} already rang today")
                        arrivalState.suppressUntilExit(entry.id)
                    } else if (arrivalState.shouldSuppress(entry.id)) {
                        Log.i(TAG, "Inside ${entry.label} but not arrived; awaiting exit")
                    } else if (!entry.everyEntry && entry.triggerOnEntry > 1) {
                        val count = arrivalState.recordEntry(entry.id, effDate)
                        if (count < entry.triggerOnEntry) {
                            Log.i(
                                TAG,
                                "Entry $count/${entry.triggerOnEntry} for ${entry.label}; awaiting next arrival",
                            )
                            arrivalState.suppressUntilExit(entry.id)
                        } else {
                            arrivalState.resetEntryCount(entry.id)
                            triggeredIds.add(entry.id)
                            triggerAlarm(entry, effDate)
                        }
                    } else {
                        triggeredIds.add(entry.id)
                        triggerAlarm(entry, effDate)
                    }
                }
            } else {
                ignoredSince.remove(entry.id)
                arrivalState.markOutside(entry.id)
                if (entry.effectiveAutoEndOnExit && canConfirmArrival(location, entry.radius)) {
                    NotificationHelper.clearReminderNotification(this, entry.id)
                    AlarmForegroundService.stopIfRingingAlarm(this, entry.id)
                }
            }

            if (entry.id !in triggeredIds && (closest == null || distance < closest.second)) {
                closest = entry to distance
            }
        }

        if (!isWatching || isDormant || isWaitingForWindow) return

        if (closest != null) {
            nearestLabel = closest.first.label
            nearestDistance = closest.second
        } else {
            nearestLabel = null
            nearestDistance = null
        }
        updateNotification()
        val remaining = AlarmStore(this).loadAll().filter { it.id !in triggeredIds || it.repeats }
        adaptIntervalTo(location, remaining, now)
    }

    private fun distanceBetween(location: Location, entry: AlarmEntry): Double {
        val results = FloatArray(1)
        Location.distanceBetween(
            location.latitude,
            location.longitude,
            entry.latitude,
            entry.longitude,
            results,
        )
        return results[0].toDouble()
    }

    /**
     * Whether [location] is precise enough to say the user is inside a
     * [radiusMetres] circle.
     *
     * The floor matters as much as the ratio: with a tight radius on a phone
     * indoors, insisting on radius-grade accuracy could hold the alarm back
     * indefinitely, and a missed stop is the worse failure. Anything up to
     * [ACCURACY_FLOOR_METRES] is therefore accepted regardless of radius,
     * which still excludes the kilometre-scale fixes that cause false alarms.
     */
    private fun canConfirmArrival(location: Location, radiusMetres: Double): Boolean {
        if (!location.hasAccuracy()) return true
        return location.accuracy <= maxOf(radiusMetres, ACCURACY_FLOOR_METRES)
    }

    /**
     * Sets the polling interval from the one thing that actually decides
     * whether an alarm can be missed: how long the user could still be far
     * enough away for the next fix to be worth waiting for.
     *
     * The gap between two fixes is safe as long as it cannot cover the whole
     * distance to the far side of the destination circle — that is
     * `distance + radius` metres. Divided by the speed being travelled and by
     * [SAMPLES_BEFORE_ARRIVAL], it gives an interval that keeps several fixes
     * between here and the stop no matter what the numbers are, and it does
     * so without a table of hand-picked distance bands that were each only
     * ever right for one kind of journey.
     *
     * Where the fix reports a speed, that speed is used. Where it does not —
     * or reports a bus sitting at a light — [CRUISE_SPEED_MPS] stands in for
     * how fast the journey could resume, so a stationary phone is never
     * lulled into an interval it cannot get out of.
     *
     * What this changes in practice: two hours into a 300 km coach journey
     * the old fixed ladder was still waking the GNSS receiver every five
     * minutes, for a stop that could not physically arrive for another hour.
     * It now waits a quarter of an hour, and tightens continuously as the
     * distance falls, reaching ten-second fixes for the final approach
     * exactly as before.
     */
    private fun adaptIntervalTo(location: Location, entries: List<AlarmEntry>, now: Calendar) {
        if (pendingAutoEndZones.isNotEmpty()) {
            if (currentIntervalMillis != NEAR_INTERVAL_MILLIS) {
                requestUpdates(NEAR_INTERVAL_MILLIS)
                WatchdogReceiver.schedule(this)
            }
            return
        }

        val reported = if (location.hasSpeed() && location.speed > 1f) location.speed else 0f
        val planned = maxOf(reported, CRUISE_SPEED_MPS)
        val nowMinute = now.get(Calendar.HOUR_OF_DAY) * 60 + now.get(Calendar.MINUTE)

        var target = MAX_INTERVAL_MILLIS
        for (entry in entries) {
            val (effWeekday, effDate) = entry.effectiveDay(now)
            if (!entry.ringsOn(effWeekday)) continue
            if (!entry.isApproachingOrWithinWindow(nowMinute)) continue
            if (entry.locksToOncePerDay && arrivalState.hasRungToday(entry.id, effDate)) continue

            val distance = distanceBetween(location, entry)
            // Measure time to cross the *near* perimeter (plus a small
            // interior margin capped at 500 m) rather than distance + radius,
            // so custom radii up to 100 km tighten polling as you approach the
            // boundary instead of staying at 15-minute intervals right outside it.
            val margin = minOf(entry.radius, 500.0)
            val reach = if (entry.isExitTrigger) {
                if (distance <= entry.radius) {
                    (entry.radius - distance) + minOf(entry.radius, 250.0)
                } else {
                    (distance - entry.radius) + margin
                }
            } else if (distance > entry.radius) {
                (distance - entry.radius) + margin
            } else {
                margin
            }
            var safe = (reach / planned / SAMPLES_BEFORE_ARRIVAL * 1000).toLong()

            if (arrivalState.isSuppressed(entry.id)) {
                safe = maxOf(safe, SUPPRESSED_EXIT_INTERVAL_MILLIS)
            }

            target = minOf(target, safe)
        }

        // Quantised, because re-registering restarts the receiver's whole
        // acquisition cycle. Left continuous, a target that drifted by a
        // second between fixes would pay that cost on every single one.
        val stepped = INTERVAL_STEPS_MILLIS.lastOrNull { it <= target } ?: NEAR_INTERVAL_MILLIS
        if (stepped != currentIntervalMillis) {
            requestUpdates(stepped)
            WatchdogReceiver.schedule(this)
        }
    }

    private fun triggerAlarm(entry: AlarmEntry, effectiveDate: String) {
        val actionWord = if (entry.isExitTrigger) "Left" else "Arrived at"
        if (entry.isNotificationOnly) {
            Log.i(TAG, "$actionWord ${entry.label}; posting standard notification")
            NotificationHelper.postReminderNotification(
                this,
                entry.id,
                entry.label,
                isExit = entry.isExitTrigger,
            )
            if (!entry.repeats) {
                AlarmStore(this).remove(entry.id)
            }
        } else {
            Log.i(TAG, "$actionWord ${entry.label}; starting alarm")
            val alarmIntent = Intent(this, AlarmForegroundService::class.java).apply {
                action = AlarmForegroundService.ACTION_START
                putExtra(AlarmForegroundService.EXTRA_ALARM_ID, entry.id)
                putExtra(AlarmForegroundService.EXTRA_LABEL, entry.label)
                putExtra(AlarmForegroundService.EXTRA_IS_EXIT, entry.isExitTrigger)
            }
            try {
                ContextCompat.startForegroundService(this, alarmIntent)
                if (entry.effectiveAutoEndOnExit) {
                    pendingAutoEndZones[entry.id] = PendingAutoEnd(
                        entry = entry,
                        startedAtElapsed = SystemClock.elapsedRealtime(),
                    )
                }
            } catch (e: Exception) {
                Log.e(TAG, "Could not start AlarmForegroundService; posting fallback notification", e)
                NotificationHelper.postFallbackAlarmNotification(
                    this,
                    entry.label,
                    isExit = entry.isExitTrigger,
                )
            }
        }

        if (entry.repeats) {
            if (entry.locksToOncePerDay) {
                arrivalState.markRungToday(entry.id, effectiveDate)
            }
            arrivalState.suppressUntilExit(entry.id)
        }

        // The alarm service consumes the entry itself, so this deliberately
        // asks only about the *other* entries: whether this one has been
        // removed yet is a race, and whether anything else is armed is not.
        //
        // A repeating alarm is not consumed at all, so it still counts as
        // armed and the watch has to stay up for it. Similarly, an arrival
        // alarm that opted into auto-stop on exit needs the watch to stay up
        // briefly until the user exits or dismisses the ring.
        val othersArmed = AlarmStore(this).loadAll().any { it.id != entry.id }
        if (!entry.repeats && !othersArmed && pendingAutoEndZones.isEmpty()) {
            stopWatching()
        } else if (entry.repeats || pendingAutoEndZones.isNotEmpty()) {
            applyTodaysSchedule()
        }
    }

    private fun pruneStoppedAutoEndZones() {
        if (pendingAutoEndZones.isEmpty()) return
        val nowElapsed = SystemClock.elapsedRealtime()
        pendingAutoEndZones.entries.removeAll { (id, pending) ->
            !AlarmForegroundService.isRingingAlarm(id) &&
                nowElapsed - pending.startedAtElapsed >= AUTO_END_START_GRACE_MILLIS
        }
    }

    private fun registerSystemStateReceiver() {
        if (systemStateReceiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(AlarmForegroundService.ACTION_STOPPED)
            addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            addAction(LocationManager.PROVIDERS_CHANGED_ACTION)
            addAction(LocationManager.MODE_CHANGED_ACTION)
        }
        try {
            ContextCompat.registerReceiver(
                this,
                systemStateReceiver,
                filter,
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            systemStateReceiverRegistered = true
        } catch (e: Exception) {
            Log.w(TAG, "Could not register system state receiver", e)
        }
    }

    private fun unregisterSystemStateReceiver() {
        if (!systemStateReceiverRegistered) return
        systemStateReceiverRegistered = false
        runCatching { unregisterReceiver(systemStateReceiver) }
    }

    private fun stopWatching() {
        isWatching = false
        isReceivingUpdates = false
        isDormant = false
        isWaitingForWindow = false
        nextWindowLeadDelayMillis = null
        watchStartedElapsed = 0
        pendingAutoEndZones.clear()
        handler.removeCallbacks(starvationCheck)
        releaseRecoveryWakeLock()
        unregisterSystemStateReceiver()
        NotificationHelper.clearLocationOffNotification(this)
        try {
            locationManager.removeUpdates(locationListener)
        } catch (_: Exception) {
            // Manager may already be torn down.
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    override fun onDestroy() {
        isWatching = false
        isReceivingUpdates = false
        isDormant = false
        isWaitingForWindow = false
        nextWindowLeadDelayMillis = null
        watchStartedElapsed = 0
        pendingAutoEndZones.clear()
        handler.removeCallbacks(starvationCheck)
        releaseRecoveryWakeLock()
        unregisterSystemStateReceiver()
        try {
            locationManager.removeUpdates(locationListener)
        } catch (_: Exception) {
            // Ignored.
        }
        super.onDestroy()
    }

    /**
     * Re-posts the ongoing notification, but only when it would actually read
     * differently.
     *
     * Every fix used to re-post it, which at ten-second fixes is a wakeup and
     * a round trip to the notification manager six times a minute to redraw
     * the same sentence. The distance only changes the text when the rounded
     * number does.
     */
    private fun updateNotification() {
        val text = notificationText()
        if (text == lastNotificationText) return

        val manager = getSystemService(android.app.NotificationManager::class.java) ?: return
        val notification = buildNotification(text)
        try {
            manager.notify(NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // Notification permission revoked.
        }
    }

    private fun notificationText(): String {
        val distance = nearestDistance
        val label = nearestLabel
        return when {
            isDormant -> getString(R.string.watch_dormant_body)
            isWaitingForWindow -> {
                val armedCount = AlarmStore(this).loadAll().size
                resources.getQuantityString(R.plurals.watch_armed, armedCount, armedCount)
            }
            !isReceivingUpdates -> getString(R.string.watch_location_off)
            label == null || distance == null -> {
                val armedCount = AlarmStore(this).loadAll().size
                resources.getQuantityString(R.plurals.watch_armed, armedCount, armedCount)
            }
            AlarmSettings(this).useMiles() -> {
                val miles = distance / 1609.344
                if (miles >= 0.1) {
                    getString(R.string.watch_distance_mi, "%.1f".format(miles), label)
                } else {
                    val feet = ((distance * 3.28084) / 10).toInt() * 10
                    getString(R.string.watch_distance_ft, maxOf(feet, 10).toString(), label)
                }
            }
            distance >= 1000 ->
                getString(R.string.watch_distance_km, "%.1f".format(distance / 1000), label)
            else ->
                getString(R.string.watch_distance_m, distance.toInt().toString(), label)
        }
    }

    private fun buildNotification(text: String = notificationText()): Notification {
        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        lastNotificationText = text

        return NotificationCompat.Builder(this, NotificationHelper.WATCH_CHANNEL_ID)
            .setContentTitle(
                getString(
                    when {
                        isDormant -> R.string.watch_title_dormant
                        isReceivingUpdates || isWaitingForWindow -> R.string.watch_title_active
                        else -> R.string.watch_title_inactive
                    },
                ),
            )
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_notification_alarm)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setOngoing(true)
            .setSilent(true)
            .setShowWhen(false)
            // Shown the moment the service starts, rather than ten seconds
            // later.
            //
            // Android 12 defers foreground-service notifications by ten
            // seconds, so that a service which starts and finishes quickly
            // does not flash a notification nobody needed to read. Sensible
            // in general, wrong here: this notification is the receipt for
            // "your alarm is armed", and a person who has just set one and
            // sees nothing in the status bar concludes it did not work — then
            // leaves the app and comes back to check, by which time the ten
            // seconds have quietly passed and it is there.
            //
            // The deferral only applies to notifications with nothing urgent
            // about them: no action buttons, a low-importance channel, an
            // unremarkable category. This one is all three, deliberately —
            // it is a status line, not an alert — so it qualifies on every
            // count and this is the way out. The ringing alarm's own
            // notification was never affected: it is MAX priority, on an
            // ALARM category, with a button on it.
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(openIntent)
            .build()
    }

    companion object {
        private const val TAG = "LocationWatchService"
        const val ACTION_STOP = "com.zaifears.locreminder.action.STOP_WATCH"
        const val ACTION_WATCHDOG_CHECK = "com.zaifears.locreminder.action.WATCHDOG_CHECK"
        private const val NOTIFICATION_ID = 4203
        private const val RECOVERY_WAKELOCK_MILLIS = 45_000L
        private const val WATCHDOG_MIN_INTERVAL_MILLIS = 3 * 60 * 1000L
        private const val WATCHDOG_POWER_SAVE_CAP_MILLIS = 5 * 60 * 1000L
        private const val WATCHDOG_MAX_INTERVAL_MILLIS = 15 * 60 * 1000L
        private const val FAR_INTERVAL_MILLIS = 120_000L
        private const val NEAR_INTERVAL_MILLIS = 10_000L
        private const val SUPPRESSED_EXIT_INTERVAL_MILLIS = 60_000L
        private const val MAX_INTERVAL_MILLIS = 900_000L
        private const val ACCURACY_FLOOR_METRES = 500.0
        private const val ACCURACY_FALLBACK_MILLIS = 60_000L

        /**
         * The intervals actually used, so that a continuously computed target
         * turns into a handful of stable registrations rather than a new one
         * on every fix.
         */
        private val INTERVAL_STEPS_MILLIS = listOf(
            10_000L, 15_000L, 20_000L, 30_000L, 45_000L, 60_000L,
            90_000L, 120_000L, 180_000L, 300_000L, 600_000L, MAX_INTERVAL_MILLIS,
        )

        /**
         * How fast to assume the journey could be moving when the fix does not
         * say — 72 km/h, which covers a highway coach and leaves margin for an
         * intercity train that has not reported its speed yet.
         */
        private const val CRUISE_SPEED_MPS = 20f

        /** Fixes to fit between here and the far side of the destination. */
        private const val SAMPLES_BEFORE_ARRIVAL = 3

        /** Above this interval, the expensive always-GNSS tier is not asked for. */
        private const val HIGH_ACCURACY_UP_TO_MILLIS = 30_000L

        /** Above this interval, other apps' fixes are worth listening for. */
        private const val PASSIVE_PIGGYBACK_FROM_MILLIS = 60_000L

        /**
         * Maximum wait for the first fix before rebuilding the registration
         * around the raw providers. Long enough for an ordinary GNSS cold
         * start, but short enough that an offline journey is not invisible
         * for several minutes.
         */
        private const val FIRST_FIX_STARVATION_MILLIS = 90_000L

        /** Slack on top of missed intervals before calling later silence starvation. */
        private const val STARVATION_GRACE_MILLIS = 30_000L

        /** Floor for later starvation checks after at least one fix has arrived. */
        private const val MIN_STARVATION_MILLIS = 120_000L

        // Bad-but-plausible GPS or network accuracy under a viaduct or roof
        // is in the hundreds to low thousands of metres. Far past that is not
        // a degraded fix, it is cell-ID-only noise with no real position in
        // it, and no amount of waiting makes it worth trusting.
        private const val ACCURACY_FALLBACK_CEILING_METRES = 3_000.0

        @Volatile
        private var currentWatchIntervalMillis: Long = FAR_INTERVAL_MILLIS

        @Volatile
        private var nextWindowLeadDelayMillis: Long? = null

        fun hasLocationPermission(context: Context): Boolean {
            val fine = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_FINE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
            val coarse = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
            return fine || coarse
        }

        /**
         * Detects both stock Android Battery Saver and OEM power-saving modes
         * (specifically Xiaomi MIUI/HyperOS `POWER_SAVE_MODE_OPEN` and Huawei
         * `SmartModeStatus`), which throttle background GNSS while leaving
         * [PowerManager.isPowerSaveMode] false.
         */
        fun isEffectivePowerSaveMode(context: Context): Boolean {
            val aosp = (context.getSystemService(Context.POWER_SERVICE) as? PowerManager)
                ?.isPowerSaveMode == true
            if (aosp) return true
            val miui = runCatching {
                Settings.System.getInt(context.contentResolver, "POWER_SAVE_MODE_OPEN", 0) == 1
            }.getOrDefault(false)
            if (miui) return true
            val huawei = runCatching {
                Settings.System.getInt(context.contentResolver, "SmartModeStatus", 1) == 4
            }.getOrDefault(false)
            return huawei
        }

        /**
         * How soon the watchdog should next wake the device. Matches the active
         * polling interval (clamped to 3–15 minutes), wakes right when an
         * upcoming active time window's 30-minute lead-in opens, and caps at
         * 5 minutes when system/OEM Battery Saver is on.
         */
        fun recommendedWatchdogIntervalMillis(context: Context): Long {
            if (isDormant) return WATCHDOG_MAX_INTERVAL_MILLIS
            if (isWaitingForWindow) {
                val lead = nextWindowLeadDelayMillis ?: WATCHDOG_MAX_INTERVAL_MILLIS
                return lead.coerceIn(60_000L, WATCHDOG_MAX_INTERVAL_MILLIS)
            }
            var interval = currentWatchIntervalMillis.coerceIn(
                WATCHDOG_MIN_INTERVAL_MILLIS,
                WATCHDOG_MAX_INTERVAL_MILLIS,
            )
            if (isEffectivePowerSaveMode(context)) {
                interval = minOf(interval, WATCHDOG_POWER_SAVE_CAP_MILLIS)
            }
            return interval
        }

        private const val AUTO_END_START_GRACE_MILLIS = 5_000L

        var isWatching: Boolean = false
            private set

        var isReceivingUpdates: Boolean = false
            private set

        var isDormant: Boolean = false
            private set

        var isWaitingForWindow: Boolean = false
            private set
    }
}
