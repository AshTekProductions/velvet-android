package app.velvet.platform

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import androidx.core.content.ContextCompat

/**
 * Event-driven phone battery monitoring. [readNow] uses the sticky battery
 * broadcast without registering a receiver; [start]/[stop] register a receiver
 * only for the duration of a session. No polling.
 */
class BatteryMonitor(
    private val context: Context,
    private val scheduler: HandlerScheduler,
    private val onLevel: (Int) -> Unit,
) {
    private var registered = false

    fun readNow(): Int? {
        val sticky = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        return sticky?.let(::percentFrom)
    }

    fun start() {
        if (registered) return
        // The sticky intent delivered on registration gives an immediate reading.
        ContextCompat.registerReceiver(
            context,
            receiver,
            IntentFilter(Intent.ACTION_BATTERY_CHANGED),
            null,
            scheduler.androidHandler,
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        registered = true
    }

    fun stop() {
        if (!registered) return
        context.unregisterReceiver(receiver)
        registered = false
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            percentFrom(intent)?.let(onLevel)
        }
    }

    companion object {
        /** Integer percentage, rounded down so "15%" is reported no later than the system shows it. */
        fun percentFrom(intent: Intent): Int? =
            percentFrom(intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1), intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1))

        fun percentFrom(level: Int, scale: Int): Int? =
            if (level < 0 || scale <= 0) null else (level * 100 / scale).coerceIn(0, 100)
    }
}
