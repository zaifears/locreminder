package com.zaifears.locreminder

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import android.widget.Button
import android.widget.TextView
import androidx.core.content.ContextCompat

/**
 * Full-screen alarm UI. Shows over the lock screen and keeps the display on,
 * the same way a real alarm clock app does. Deliberately a plain [Activity]
 * (not a Flutter route) so it renders even if the Flutter engine isn't
 * running when the alarm fires.
 */
class AlarmActivity : Activity() {

    private val stoppedReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AlarmForegroundService.ACTION_STOPPED) {
                finish()
            }
        }
    }

    private var receiverRegistered = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setupWindowFlags()

        // Android 13+ predictive back gesture can bypass onBackPressed().
        // Register a no-op callback so the alarm cannot be swiped away.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT,
            ) { /* no-op: alarm must be dismissed via Stop button */ }
        }

        setContentView(R.layout.activity_alarm)

        showLabelFrom(intent)

        findViewById<Button>(R.id.stopButton).setOnClickListener {
            startService(
                Intent(this, AlarmForegroundService::class.java).apply {
                    action = AlarmForegroundService.ACTION_STOP
                },
            )
            finish()
        }

        ContextCompat.registerReceiver(
            this,
            stoppedReceiver,
            IntentFilter(AlarmForegroundService.ACTION_STOPPED),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        receiverRegistered = true
    }

    // Launched SINGLE_TOP, so a second arrival while this is already up
    // arrives here rather than through onCreate. Without this the screen kept
    // naming only the first stop while the service had already folded in the
    // second, which reads as the new alarm having been missed.
    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        intent?.let {
            setIntent(it)
            showLabelFrom(it)
        }
    }

    override fun onDestroy() {
        if (receiverRegistered) {
            runCatching { unregisterReceiver(stoppedReceiver) }
            receiverRegistered = false
        }
        super.onDestroy()
    }

    private fun showLabelFrom(source: Intent) {
        val label = source.getStringExtra(AlarmForegroundService.EXTRA_LABEL)
            ?: getString(R.string.alarm_default_destination)
        val isExit = source.getBooleanExtra(AlarmForegroundService.EXTRA_IS_EXIT, false)
        val msgRes = if (isExit) R.string.alarm_left_message else R.string.alarm_arrived_message
        findViewById<TextView>(R.id.alarmLabel).text = getString(msgRes, label)
    }

    private fun setupWindowFlags() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
            val keyguardManager = getSystemService(android.app.KeyguardManager::class.java)
            keyguardManager?.requestDismissKeyguard(this, null)
        }
        // Always set the window flags in addition to the API 27+ Activity methods.
        // MIUI 14 / HyperOS (such as Redmi Note 12 4G) and several other vendor
        // skins still inspect window.attributes.flags for FLAG_SHOW_WHEN_LOCKED
        // and FLAG_TURN_SCREEN_ON in their custom lock-screen window managers.
        @Suppress("DEPRECATION")
        window.addFlags(
            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_ALLOW_LOCK_WHILE_SCREEN_ON,
        )
    }

    // The alarm must be dismissed deliberately via the Stop button, not by
    // swiping/back-pressing away — same behavior as stock alarm clock apps.
    @Suppress("OVERRIDE_DEPRECATION", "DEPRECATION")
    override fun onBackPressed() {
        // No-op.
    }
}
