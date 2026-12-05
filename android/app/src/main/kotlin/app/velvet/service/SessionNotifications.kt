package app.velvet.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import app.velvet.MainActivity
import app.velvet.R
import app.velvet.core.StopConfirmation
import app.velvet.core.StopReason
import app.velvet.platform.BluetoothPermissions

/**
 * Builds Velvet's notifications. Content is neutral; on the lock screen only
 * the public version ("Velvet · Session active") is shown.
 */
class SessionNotifications(private val context: Context) {
    private val manager = NotificationManagerCompat.from(context)

    fun ensureChannels() {
        val system = context.getSystemService(NotificationManager::class.java) ?: return
        system.createNotificationChannels(
            listOf(
                NotificationChannel(CHANNEL_SESSION, context.getString(R.string.channel_session), NotificationManager.IMPORTANCE_LOW).apply {
                    description = context.getString(R.string.channel_session_description)
                    lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                    setShowBadge(false)
                },
                NotificationChannel(CHANNEL_AFTERCARE, context.getString(R.string.channel_aftercare), NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = context.getString(R.string.channel_aftercare_description)
                    lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                },
                NotificationChannel(CHANNEL_REMINDERS, context.getString(R.string.channel_reminders), NotificationManager.IMPORTANCE_LOW).apply {
                    description = context.getString(R.string.channel_reminders_description)
                    lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                },
            ),
        )
    }

    /** Ongoing notification. Uses a system chronometer, so it never needs per-second updates. */
    fun sessionNotification(elapsedMs: Long): Notification {
        val publicVersion = NotificationCompat.Builder(context, CHANNEL_SESSION)
            .setSmallIcon(R.drawable.ic_stat_velvet)
            .setContentTitle(context.getString(R.string.session_title))
            .setContentText(context.getString(R.string.session_public_text))
            .build()
        return NotificationCompat.Builder(context, CHANNEL_SESSION)
            .setSmallIcon(R.drawable.ic_stat_velvet)
            .setContentTitle(context.getString(R.string.session_title))
            .setContentText(context.getString(R.string.session_text))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setWhen(System.currentTimeMillis() - elapsedMs)
            .setContentIntent(openAppIntent())
            .addAction(0, context.getString(R.string.action_open), openAppIntent())
            .addAction(0, context.getString(R.string.action_stop), stopIntent())
            .build()
    }

    /** Aftercare after an automatic ending. Returns without posting if notifications are not permitted. */
    fun postSessionEnded(reason: StopReason, confirmation: StopConfirmation) {
        val (titleRes, bodyRes) = when (reason) {
            StopReason.PHONE_BATTERY_LOW -> R.string.aftercare_battery_title to R.string.aftercare_battery_body
            StopReason.TIME_LIMIT -> R.string.aftercare_time_title to R.string.aftercare_time_body
            StopReason.DAILY_LIMIT -> R.string.aftercare_time_title to R.string.aftercare_daily_body
            StopReason.CONNECTION_LOST -> R.string.ended_title to R.string.ended_connection_body
            else -> R.string.ended_title to R.string.ended_generic_body
        }
        var body = context.getString(bodyRes)
        if (confirmation != StopConfirmation.ACKNOWLEDGED) body += "\n\n" + context.getString(R.string.unconfirmed_suffix)
        post(NOTIFICATION_AFTERCARE, CHANNEL_AFTERCARE, context.getString(titleRes), body, context.getString(R.string.public_ended_text))
    }

    fun postBreakReminder() {
        post(
            NOTIFICATION_REMINDER,
            CHANNEL_REMINDERS,
            context.getString(R.string.reminder_title),
            context.getString(R.string.reminder_body),
            context.getString(R.string.session_public_text),
            withStopAction = true,
        )
    }

    fun cancelReminder() {
        manager.cancel(NOTIFICATION_REMINDER)
    }

    private fun post(
        id: Int,
        channel: String,
        title: String,
        body: String,
        publicText: String,
        withStopAction: Boolean = false,
    ) {
        if (!BluetoothPermissions.allGranted(context, BluetoothPermissions.notificationPermissions())) return
        if (!manager.areNotificationsEnabled()) return
        val publicVersion = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_stat_velvet)
            .setContentTitle(context.getString(R.string.session_title))
            .setContentText(publicText)
            .build()
        val notification = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_stat_velvet)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setAutoCancel(true)
            .setContentIntent(openAppIntent())
            .apply { if (withStopAction) addAction(0, context.getString(R.string.action_stop), stopIntent()) }
            .build()
        try {
            manager.notify(id, notification)
        } catch (e: SecurityException) {
            // Permission revoked between the check and the call; nothing else to do.
        }
    }

    private fun openAppIntent(): PendingIntent = PendingIntent.getActivity(
        context,
        REQUEST_OPEN,
        Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun stopIntent(): PendingIntent = PendingIntent.getBroadcast(
        context,
        REQUEST_STOP,
        Intent(context, StopSessionReceiver::class.java).setAction(StopSessionReceiver.ACTION_STOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    companion object {
        const val CHANNEL_SESSION = "velvet_session"
        const val CHANNEL_AFTERCARE = "velvet_aftercare"
        const val CHANNEL_REMINDERS = "velvet_reminders"
        const val NOTIFICATION_SESSION = 1001
        const val NOTIFICATION_AFTERCARE = 1002
        const val NOTIFICATION_REMINDER = 1003
        private const val REQUEST_OPEN = 1
        private const val REQUEST_STOP = 2
    }
}
