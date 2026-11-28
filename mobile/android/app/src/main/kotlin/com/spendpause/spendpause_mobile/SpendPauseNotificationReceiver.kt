package com.spendpause.spendpause_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class SpendPauseNotificationReceiver : BroadcastReceiver() {
    companion object {
        const val CHANNEL_ID = "spendpause_reminders"

        fun ensureChannel(context: Context) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Bills & Budget Alerts",
                    NotificationManager.IMPORTANCE_DEFAULT,
                ).apply {
                    description = "Opt-in reminders for upcoming bills, category limits, and 24-hour paused items."
                }
                manager.createNotificationChannel(channel)
            }
        }

        fun postNow(context: Context, id: String, title: String, body: String) {
            ensureChannel(context)
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val iconRes = context.applicationInfo.icon.takeIf { it != 0 }
                ?: android.R.drawable.ic_dialog_info
            val notification = Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(iconRes)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .build()
            manager.notify(id.hashCode(), notification)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra("id") ?: "spendpause"
        val title = intent.getStringExtra("title") ?: "SpendPause"
        val body = intent.getStringExtra("body") ?: ""
        postNow(context, id, title, body)
    }
}
