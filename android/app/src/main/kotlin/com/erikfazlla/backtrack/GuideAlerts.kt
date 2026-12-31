package com.erikfazlla.backtrack

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Warnings while guiding: the lock-screen message, the alarm sound, and an
 * alarm that rings like a phone call until it is noticed. Noticed means:
 * Silence pressed, message swiped away, or phone unlocked (Dart adds: app
 * opened, or walking back).
 */
class GuideAlerts(private val context: Context, messenger: BinaryMessenger) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(messenger, "backtrack/guide_alerts")

    @Suppress("DEPRECATION")
    private val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
    private val wakeLock = context.getSystemService(PowerManager::class.java)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "backtrack:off-trail-alarm")
        .apply { setReferenceCounted(false) }

    private var ring: Ring? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context, intent: Intent) {
            if (ring == null) return
            quiet()
            channel.invokeMethod("noticed", if (intent.action == NOTICED) "silence" else "unlock")
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    show(call.argument("title")!!, call.argument("text")!!, ringing = false)
                    result.success(null)
                }
                "ring" -> {
                    ring(call.argument<List<Int>>("buzz")!!)
                    show(call.argument("title")!!, call.argument("text")!!, ringing = true)
                    result.success(null)
                }
                "quiet" -> {
                    quiet()
                    result.success(null)
                }
                "sound" -> {
                    sound(call.argument<Int>("ms")!!)
                    result.success(null)
                }
                "clear" -> {
                    manager.cancel(ID)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        // Unlocking is announced by the system UI, not by the app or the core
        // system, so that one needs EXPORTED. Only the system can send it.
        val silenced = IntentFilter(NOTICED)
        val unlocked = IntentFilter(Intent.ACTION_USER_PRESENT)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, silenced, Context.RECEIVER_NOT_EXPORTED)
            context.registerReceiver(receiver, unlocked, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            context.registerReceiver(receiver, silenced)
            context.registerReceiver(receiver, unlocked)
        }
    }

    /** The app is closing: guiding ends with it, so must the alarm. */
    fun dispose() {
        quiet()
        channel.setMethodCallHandler(null)
        context.unregisterReceiver(receiver)
    }

    /** Alarm beeps, at the phone's alarm volume, also when it is on silent. */
    private fun sound(ms: Int) {
        val tone = ToneGenerator(AudioManager.STREAM_ALARM, ToneGenerator.MAX_VOLUME)
        tone.startTone(TONE, ms)
        handler.postDelayed({ tone.release() }, ms + 300L)
    }

    /** Buzz and beep over and over. The same alarm again just goes on. */
    private fun ring(buzz: List<Int>) {
        if (ring?.buzz == buzz) return
        ring?.end()
        ring = Ring(buzz).also { it.run() }
    }

    private fun quiet() {
        val r = ring ?: return
        ring = null
        r.end()
        manager.cancel(ID)
    }

    /**
     * Starts afresh every round: locking the phone cancels a running
     * vibration, and nothing that fails once may end the alarm.
     */
    private inner class Ring(val buzz: List<Int>) : Runnable {
        private val pattern = LongArray(buzz.size) { buzz[it].toLong() }
        private val roundMs = pattern.sum() + PAUSE_MS
        private var tone: ToneGenerator? = null

        override fun run() {
            handler.postDelayed(this, roundMs)
            attempt { wakeLock.acquire(roundMs + 5000) }
            attempt { vibrate() }
            attempt {
                val t = tone ?: ToneGenerator(AudioManager.STREAM_ALARM, ToneGenerator.MAX_VOLUME)
                    .also { tone = it }
                if (!t.startTone(TONE, pattern.sum().toInt())) {
                    t.release()
                    tone = null
                }
            }
        }

        private fun vibrate() {
            val alarm = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
            @Suppress("DEPRECATION")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1), alarm)
            } else {
                vibrator.vibrate(pattern, -1, alarm)
            }
        }

        fun end() {
            handler.removeCallbacks(this)
            attempt { vibrator.cancel() }
            attempt { tone?.release() }
            tone = null
            attempt { if (wakeLock.isHeld) wakeLock.release() }
        }
    }

    private fun attempt(f: () -> Unit) {
        try {
            f()
        } catch (e: RuntimeException) {
            Log.w("GuideAlerts", "part of the alarm failed", e)
        }
    }

    private fun show(title: String, text: String, ringing: Boolean) {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Off-trail warnings", NotificationManager.IMPORTANCE_HIGH).apply {
                    description = "Off trail, wrong way and lost GPS while guiding you"
                    setSound(null, null)
                    enableVibration(false)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                },
            )
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH)
        }
        val open = context.packageManager.getLaunchIntentForPackage(context.packageName)!!
            .setPackage(null)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        builder
            .setSmallIcon(R.drawable.ic_stat_guide)
            .setColor(0xFF1E6FE8.toInt())
            .setContentTitle(title)
            .setContentText(text)
            .setCategory(if (ringing) Notification.CATEGORY_ALARM else Notification.CATEGORY_NAVIGATION)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(PendingIntent.getActivity(context, 1, open, flags))
        if (ringing) {
            val noticed = PendingIntent.getBroadcast(
                context, 2, Intent(NOTICED).setPackage(context.packageName), flags,
            )
            builder.setDeleteIntent(noticed)
            @Suppress("DEPRECATION")
            builder.addAction(Notification.Action.Builder(R.drawable.ic_stat_guide, "Silence", noticed).build())
        }
        manager.notify(ID, builder.build())
    }

    private companion object {
        const val CHANNEL = "off_trail_warnings"
        const val ID = 7301
        const val NOTICED = "com.erikfazlla.backtrack.NOTICED"
        const val PAUSE_MS = 400L
        const val TONE = ToneGenerator.TONE_CDMA_EMERGENCY_RINGBACK
    }
}
