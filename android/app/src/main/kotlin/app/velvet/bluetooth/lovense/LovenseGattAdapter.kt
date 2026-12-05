package app.velvet.bluetooth.lovense

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.content.Context
import android.os.Build
import app.velvet.core.Cancellable
import app.velvet.core.DeviceAdapter
import app.velvet.core.DeviceAdapterListener
import app.velvet.core.DeviceCapabilities
import app.velvet.core.DeviceDescriptor
import app.velvet.core.DeviceLinkState
import app.velvet.core.LinkDiagnostics
import app.velvet.core.StopConfirmation
import app.velvet.platform.BluetoothPermissions
import app.velvet.platform.HandlerScheduler
import java.util.UUID

/**
 * Lovense integration over Android GATT. All GATT callbacks are delivered on
 * the core scheduler thread (the Handler passed to connectGatt), so state is
 * confined to one thread.
 *
 * No output command is sent until the device has answered "DeviceType;" with
 * a controllable model in [LovenseModels].
 */
@SuppressLint("MissingPermission") // Every entry point checks BluetoothPermissions.canConnect first.
class LovenseGattAdapter(
    private val context: Context,
    private val device: BluetoothDevice,
    advertisedName: String?,
    private val scheduler: HandlerScheduler,
) : DeviceAdapter {
    override var descriptor = DeviceDescriptor(
        address = device.address,
        advertisedName = advertisedName,
        protocol = LovenseProtocol.PROTOCOL_ID,
        modelCode = null,
        modelName = null,
    )
        private set

    override var linkState = DeviceLinkState.DISCONNECTED
        private set

    override var capabilities: DeviceCapabilities? = null
        private set

    override var listener: DeviceAdapterListener? = null

    /** Last error code, for display. Never contains user data. */
    var lastError: String? = null
        private set

    private var gatt: BluetoothGatt? = null
    private var tx: BluetoothGattCharacteristic? = null
    private var pipeline: LovenseCommandPipeline? = null
    private var connectTimeout: Cancellable? = null
    private var intentionalDisconnect = false
    private var firmware: Int? = null

    override val linkDiagnostics: LinkDiagnostics?
        get() = pipeline?.diagnostics(firmware)

    override fun connect() {
        if (linkState != DeviceLinkState.DISCONNECTED) return
        if (!BluetoothPermissions.canConnect(context)) {
            fail("PERMISSION_DENIED")
            return
        }
        intentionalDisconnect = false
        setState(DeviceLinkState.CONNECTING)
        gatt = try {
            device.connectGatt(
                context,
                false,
                callback,
                BluetoothDevice.TRANSPORT_LE,
                BluetoothDevice.PHY_LE_1M_MASK,
                scheduler.androidHandler,
            )
        } catch (e: SecurityException) {
            null
        }
        if (gatt == null) {
            fail("CONNECT_FAILED")
            return
        }
        connectTimeout = scheduler.postDelayed(CONNECT_TIMEOUT_MS) {
            if (linkState == DeviceLinkState.CONNECTING || linkState == DeviceLinkState.IDENTIFYING) {
                fail("CONNECT_TIMEOUT")
            }
        }
    }

    override fun beginSession(token: Long) {
        pipeline?.beginSession(token)
    }

    override fun setOutput(token: Long, steps: List<Int>) {
        if (linkState != DeviceLinkState.READY) return
        pipeline?.setOutput(token, steps)
    }

    override fun stop(onComplete: (StopConfirmation) -> Unit) {
        val p = pipeline
        if (p == null || linkState != DeviceLinkState.READY) {
            onComplete(StopConfirmation.UNCONFIRMED)
            return
        }
        p.stop(onComplete)
    }

    override fun requestBattery() {
        if (linkState != DeviceLinkState.READY) return
        pipeline?.query(LovenseQuery.BATTERY) { reply ->
            reply?.let(LovenseProtocol::parseBattery)?.let { listener?.onBatteryLevel(it) }
        }
    }

    override fun disconnect() {
        intentionalDisconnect = true
        teardown()
        setState(DeviceLinkState.DISCONNECTED)
    }

    private fun teardown() {
        connectTimeout?.cancel()
        connectTimeout = null
        pipeline?.close()
        pipeline = null
        tx = null
        val g = gatt
        gatt = null
        if (g != null) {
            try {
                g.disconnect()
                g.close()
            } catch (e: SecurityException) {
                lastError = "PERMISSION_DENIED"
            }
        }
    }

    private fun fail(code: String) {
        lastError = code
        listener?.onAdapterError(code)
        val wasReady = linkState == DeviceLinkState.READY
        teardown()
        setState(DeviceLinkState.DISCONNECTED)
        if (wasReady && !intentionalDisconnect) listener?.onConnectionLost()
    }

    private fun markUnsupported(code: String) {
        lastError = code
        listener?.onAdapterError(code)
        intentionalDisconnect = true
        teardown()
        setState(DeviceLinkState.UNSUPPORTED)
    }

    private fun setState(state: DeviceLinkState) {
        if (linkState == state) return
        linkState = state
        listener?.onLinkStateChanged(state)
    }

    private fun onServicesReady(g: BluetoothGatt) {
        val match = g.services.firstNotNullOfOrNull { service ->
            LovenseProtocol.SERVICES.firstOrNull { it.service.equals(service.uuid.toString(), ignoreCase = true) }
                ?.let { spec -> Pair(service, spec) }
        }
        if (match == null) {
            markUnsupported("NO_KNOWN_SERVICE")
            return
        }
        val (service, spec) = match
        val txChar = service.getCharacteristic(UUID.fromString(spec.tx))
        val rxChar = service.getCharacteristic(UUID.fromString(spec.rx))
        val cccd = rxChar?.getDescriptor(CCCD_UUID)
        if (txChar == null || rxChar == null || cccd == null) {
            markUnsupported("MISSING_CHARACTERISTIC")
            return
        }
        tx = txChar
        if (!g.setCharacteristicNotification(rxChar, true)) {
            fail("NOTIFY_FAILED")
            return
        }
        val value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            g.writeDescriptor(cccd, value) == BluetoothStatusCodes.SUCCESS
        } else {
            @Suppress("DEPRECATION")
            run {
                cccd.value = value
                g.writeDescriptor(cccd)
            }
        }
        if (!started) fail("NOTIFY_FAILED")
    }

    private fun startIdentification() {
        setState(DeviceLinkState.IDENTIFYING)
        val p = LovenseCommandPipeline(
            scheduler,
            ::writeTx,
            onUnsolicitedBattery = { level -> listener?.onBatteryLevel(level) },
            onOutputFault = { code ->
                lastError = code
                listener?.onAdapterError(code)
                listener?.onOutputFault(code)
            },
        )
        pipeline = p
        identify(p, attempt = 1)
    }

    private fun identify(p: LovenseCommandPipeline, attempt: Int) {
        p.query(LovenseQuery.DEVICE_TYPE) { reply ->
            if (pipeline !== p) return@query
            val type = reply?.let(LovenseProtocol::parseDeviceType)
            when {
                type == null && attempt < IDENTIFY_ATTEMPTS -> identify(p, attempt + 1)
                type == null -> markUnsupported("IDENTIFY_FAILED")
                else -> onIdentified(type)
            }
        }
    }

    private fun onIdentified(type: LovenseProtocol.DeviceType) {
        when (val match = LovenseModels.match(type)) {
            is ModelMatch.Unknown -> {
                // Unknown hardware is never commanded. Report what it said so it can be researched.
                descriptor = descriptor.copy(modelCode = type.identifier, modelName = null)
                markUnsupported("MODEL_UNKNOWN")
            }
            is ModelMatch.NotControlled -> {
                descriptor = descriptor.copy(modelCode = type.identifier, modelName = match.model.name)
                val firmwareTooOld = match.model.minFirmware != null && match.model.controllable
                markUnsupported(if (firmwareTooOld) "MODEL_FIRMWARE_UNSUPPORTED" else "MODEL_NOT_SUPPORTED")
            }
            is ModelMatch.Supported -> {
                val model = match.model
                firmware = match.firmware
                descriptor = descriptor.copy(modelCode = type.identifier, modelName = model.name)
                pipeline?.outputScheme = model.scheme
                connectTimeout?.cancel()
                connectTimeout = null
                capabilities = DeviceCapabilities(
                    maxIntensityStep = LovenseProtocol.MAX_VIBRATE_STEP,
                    reportsBattery = true,
                    acknowledgesCommands = true,
                    verifiedDeviceSideTimeout = false,
                    safetyValidated = model.status == CompatibilityStatus.HARDWARE_VALIDATED,
                    channels = model.channels,
                )
                setState(DeviceLinkState.READY)
                requestBattery()
            }
        }
    }
    private fun writeTx(bytes: ByteArray): Boolean {
        val g = gatt ?: return false
        val characteristic = tx ?: return false
        val writeType = if (characteristic.properties and BluetoothGattCharacteristic.PROPERTY_WRITE != 0) {
            BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
        } else {
            BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
        }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            g.writeCharacteristic(characteristic, bytes, writeType) == BluetoothStatusCodes.SUCCESS
        } else {
            @Suppress("DEPRECATION")
            run {
                characteristic.writeType = writeType
                characteristic.value = bytes
                g.writeCharacteristic(characteristic)
            }
        }
    }

    private val callback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            if (g !== gatt) return
            when {
                newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS -> {
                    if (!g.discoverServices()) fail("DISCOVERY_FAILED")
                }
                newState == BluetoothProfile.STATE_DISCONNECTED || status != BluetoothGatt.GATT_SUCCESS -> {
                    if (!intentionalDisconnect) fail(if (linkState == DeviceLinkState.READY) "LINK_LOST" else "CONNECT_FAILED")
                }
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            if (g !== gatt) return
            if (status != BluetoothGatt.GATT_SUCCESS) {
                fail("DISCOVERY_FAILED")
                return
            }
            onServicesReady(g)
        }

        override fun onDescriptorWrite(g: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
            if (g !== gatt || descriptor.uuid != CCCD_UUID) return
            if (status == BluetoothGatt.GATT_SUCCESS) startIdentification() else fail("NOTIFY_FAILED")
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) {
            if (g !== gatt) return
            pipeline?.onWriteComplete(status == BluetoothGatt.GATT_SUCCESS)
        }

        override fun onCharacteristicChanged(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
        ) {
            if (g !== gatt) return
            pipeline?.onNotification(value)
        }

        @Deprecated("Used on Android 12L and lower")
        override fun onCharacteristicChanged(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU || g !== gatt) return
            @Suppress("DEPRECATION")
            characteristic.value?.let { pipeline?.onNotification(it.copyOf()) }
        }
    }

    companion object {
        private val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private const val CONNECT_TIMEOUT_MS = 20_000L
        private const val IDENTIFY_ATTEMPTS = 5
    }
}
