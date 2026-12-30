package com.erikfazlla.backtrack

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Lock-screen message while guiding. The buzz itself is played from Dart. */
class GuideAlerts(private val context: Context, messenger: BinaryMessenger) {
    private val manager = context.getSystemService(NotificationManager::class.java)

    init {
        MethodChannel(messenger, "backtrack/guide_alerts").setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    show(call.argument<String>("title")!!, call.argument<String>("text")!!)
                    result.success(null)
                }
                "clear" -> {
                    manager.cancel(ID)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun show(title: String, text: String) {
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
        manager.notify(
            ID,
            builder
                .setSmallIcon(R.drawable.ic_stat_guide)
                .setColor(0xFF1E6FE8.toInt())
                .setContentTitle(title)
                .setContentText(text)
                .setCategory(Notification.CATEGORY_NAVIGATION)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setContentIntent(
                    PendingIntent.getActivity(
                        context, 1, open,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    ),
                )
                .build(),
        )
    }

    private companion object {
        const val CHANNEL = "off_trail_warnings"
        const val ID = 7301
    }
}
