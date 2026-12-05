package app.velvet.service

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import app.velvet.VelvetCore
import app.velvet.core.StopReason

/** Handles the notification's "Stop session" action without opening the UI. Not exported. */
class StopSessionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_STOP) return
        VelvetCore.get(context).requestStop(StopReason.NOTIFICATION_STOP)
    }

    companion object {
        const val ACTION_STOP = "app.velvet.action.STOP_SESSION"
    }
}
