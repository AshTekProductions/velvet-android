package app.velvet.platform

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import androidx.core.content.ContextCompat

/**
 * The one process-wide listener for the Bluetooth adapter's power state.
 * Registered once with the application context, so activity recreation never
 * adds a second listener. Callbacks run on [handler]'s thread.
 */
class BluetoothPowerMonitor(
    private val context: Context,
    private val handler: Handler,
    private val onChange: (AdapterPower) -> Unit,
) {
    private var registered = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val power = map(intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)) ?: return
            onChange(power)
        }
    }

    fun register() {
        if (registered) return
        ContextCompat.registerReceiver(
            context,
            receiver,
            IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED),
            null,
            handler,
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        registered = true
    }

    /** Current adapter power. A phone without Bluetooth reads as [AdapterPower.OFF]. */
    fun current(): AdapterPower {
        val adapter = context.getSystemService(BluetoothManager::class.java)?.adapter ?: return AdapterPower.OFF
        return map(adapter.state) ?: AdapterPower.OFF
    }

    private companion object {
        fun map(state: Int): AdapterPower? = when (state) {
            BluetoothAdapter.STATE_OFF -> AdapterPower.OFF
            BluetoothAdapter.STATE_TURNING_ON -> AdapterPower.TURNING_ON
            BluetoothAdapter.STATE_ON -> AdapterPower.ON
            BluetoothAdapter.STATE_TURNING_OFF -> AdapterPower.TURNING_OFF
            else -> null
        }
    }
}
