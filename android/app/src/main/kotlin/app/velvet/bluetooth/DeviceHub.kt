package app.velvet.bluetooth

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import androidx.core.content.ContextCompat
import android.os.Build
import app.velvet.BuildConfig
import app.velvet.bluetooth.lovense.LovenseGattAdapter
import app.velvet.core.LinkDiagnostics
import app.velvet.core.Cancellable
import app.velvet.core.CommandEvent
import app.velvet.core.DeviceAdapter
import app.velvet.core.DeviceAdapterListener
import app.velvet.core.DeviceCapabilities
import app.velvet.core.DeviceLinkState
import app.velvet.core.SessionRuntime
import app.velvet.platform.HandlerScheduler

/** UI-facing state of the current device link. */
data class DeviceSnapshot(
    val linkState: DeviceLinkState,
    val address: String?,
    val advertisedName: String?,
    val modelCode: String?,
    val modelName: String?,
    val batteryPercent: Int?,
    val capabilities: DeviceCapabilities?,
    val error: String?,
    /** The developer simulation: nothing is ever transmitted. */
    val simulated: Boolean = false,
)

/**
 * Owns at most one device connection and wires it to the [SessionRuntime].
 * Selecting an adapter by protocol happens here; today only Lovense exists.
 * Runs on the core scheduler thread.
 */
class DeviceHub(
    private val context: Context,
    private val scheduler: HandlerScheduler,
    private val runtime: SessionRuntime,
    private val onChanged: () -> Unit,
) {
    private var adapter: DeviceAdapter? = null
    private var battery: Int? = null
    private var error: String? = null
    private var batteryPoll: Cancellable? = null
    private var bluetoothReceiverRegistered = false

    /** Record of the latest connection attempt. Kept after the link is released; memory only. */
    private var lastLog: ConnectionLog? = null
    private var lastLogName: String? = null

    fun snapshot(): DeviceSnapshot {
        val a = adapter
        return DeviceSnapshot(
            linkState = a?.linkState ?: DeviceLinkState.DISCONNECTED,
            address = a?.descriptor?.address,
            advertisedName = a?.descriptor?.advertisedName,
            modelCode = a?.descriptor?.modelCode,
            modelName = a?.descriptor?.modelName,
            batteryPercent = battery,
            capabilities = a?.capabilities,
            error = error,
            simulated = a?.simulated == true,
        )
    }

    val isConnected: Boolean get() = adapter?.linkState == DeviceLinkState.READY

    fun stopInProgress(): Boolean = adapter?.stopInProgress == true

    /** Link health counters of the connected adapter, for developer diagnostics. */
    fun linkDiagnostics(): LinkDiagnostics? = adapter?.linkDiagnostics

    /**
     * Plain-text report of the latest connection attempt, or null if there has
     * been none since Velvet started. Local only; no address or serial number.
     */
    fun connectionReport(): String? = lastLog?.render(
        listOf(
            "Velvet ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
            "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT}), ${Build.MANUFACTURER} ${Build.MODEL}",
            "Device: ${lastLogName ?: "unnamed"} (address not included)",
        ),
    )

    /** Connect to [address]. Returns an error code, or null when connection started. */
    fun connect(address: String, advertisedName: String?): String? {
        if (runtime.isBusy) return "SESSION_ACTIVE"
        if (!BluetoothAdapter.checkBluetoothAddress(address)) return "INVALID_ADDRESS"
        val current = adapter
        if (current != null && current.descriptor.address == address &&
            current.linkState != DeviceLinkState.DISCONNECTED && current.linkState != DeviceLinkState.UNSUPPORTED
        ) {
            return null
        }
        val bluetooth = context.getSystemService(BluetoothManager::class.java)?.adapter
        if (bluetooth == null || !bluetooth.isEnabled) return "BLUETOOTH_OFF"
        releaseAdapter()
        val device = bluetooth.getRemoteDevice(address)
        val log = ConnectionLog(scheduler::nowElapsedMs)
        lastLog = log
        lastLogName = advertisedName
        val next = LovenseGattAdapter(context, device, advertisedName, scheduler, log)
        next.listener = adapterListener(next)
        adapter = next
        battery = null
        error = null
        runtime.attachAdapter(next)
        registerBluetoothReceiver()
        next.connect()
        onChanged()
        return null
    }

    /**
     * Connect the developer simulation instead of a real device. Never uses
     * Bluetooth. Refused during a session, like any connection change.
     */
    fun connectSimulated(): String? {
        if (runtime.isBusy) return "SESSION_ACTIVE"
        if (adapter?.simulated == true && adapter?.linkState != DeviceLinkState.DISCONNECTED) return null
        releaseAdapter()
        val next = SimulatedDeviceAdapter(scheduler)
        next.listener = adapterListener(next)
        adapter = next
        battery = null
        error = null
        runtime.attachAdapter(next)
        next.connect()
        onChanged()
        return null
    }

    /** Disconnect. Refused during a session so the link is never dropped mid-output by the UI. */
    fun disconnect(): String? {
        if (runtime.isBusy) return "SESSION_ACTIVE"
        releaseAdapter()
        onChanged()
        return null
    }

    /** Used by wipe/uninstall after the session has been stopped. */
    fun forceDisconnect() {
        releaseAdapter()
        onChanged()
    }

    fun onSessionStarted() {
        batteryPoll?.cancel()
        scheduleBatteryPoll()
    }

    fun onSessionEnded() {
        batteryPoll?.cancel()
        batteryPoll = null
    }

    private fun scheduleBatteryPoll() {
        batteryPoll = scheduler.postDelayed(SESSION_BATTERY_POLL_MS) {
            if (runtime.isActive) {
                adapter?.requestBattery()
                scheduleBatteryPoll()
            }
        }
    }

    private fun releaseAdapter() {
        batteryPoll?.cancel()
        batteryPoll = null
        adapter?.let {
            it.listener = null
            it.disconnect()
        }
        adapter = null
        runtime.attachAdapter(null)
        battery = null
        unregisterBluetoothReceiver()
    }

    private fun adapterListener(owner: DeviceAdapter) = object : DeviceAdapterListener {
        override fun onLinkStateChanged(state: DeviceLinkState) {
            if (adapter !== owner) return
            if (state == DeviceLinkState.READY) error = null
            onChanged()
        }

        override fun onBatteryLevel(percent: Int) {
            if (adapter !== owner) return
            battery = percent
            onChanged()
        }

        override fun onConnectionLost() {
            if (adapter !== owner) return
            runtime.onConnectionLost()
            onChanged()
        }

        override fun onAdapterError(code: String) {
            if (adapter !== owner) return
            error = code
            runtime.diagnostics.error("Device error: $code")
            onChanged()
        }

        override fun onCommand(event: CommandEvent) {
            if (adapter !== owner) return
            runtime.diagnostics.onCommand(event)
        }

        override fun onOutputFault(code: String) {
            if (adapter !== owner) return
            runtime.diagnostics.error("Output fault: $code")
            // The adapter has already reported the code; end the session now.
            runtime.onOutputFault()
            onChanged()
        }
    }

    private val bluetoothReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val state = intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)
            if (state == BluetoothAdapter.STATE_TURNING_OFF || state == BluetoothAdapter.STATE_OFF) {
                // Stop now, while the radio may still deliver the stop command.
                runtime.onConnectionLost()
                error = "BLUETOOTH_OFF"
                if (state == BluetoothAdapter.STATE_OFF) releaseAdapter()
                onChanged()
            }
        }
    }

    private fun registerBluetoothReceiver() {
        if (bluetoothReceiverRegistered) return
        ContextCompat.registerReceiver(
            context,
            bluetoothReceiver,
            IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED),
            null,
            scheduler.androidHandler,
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        bluetoothReceiverRegistered = true
    }

    private fun unregisterBluetoothReceiver() {
        if (!bluetoothReceiverRegistered) return
        context.unregisterReceiver(bluetoothReceiver)
        bluetoothReceiverRegistered = false
    }

    companion object {
        /** Device battery is read on connect and then every 10 minutes during a session only. */
        const val SESSION_BATTERY_POLL_MS = 10L * 60L * 1000L
    }
}
