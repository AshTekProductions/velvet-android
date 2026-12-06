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
import app.velvet.bluetooth.ConnectionLog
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
 * a controllable model in [LovenseModels]. Before that, the only writes are
 * identification requests ("DeviceType;").
 *
 * Every stage is recorded in [log] (local only, identifiers removed) so a
 * failure on a real device can be diagnosed from the connection report.
 */
@SuppressLint("MissingPermission") // Every entry point checks BluetoothPermissions.canConnect first.
class LovenseGattAdapter(
    private val context: Context,
    private val device: BluetoothDevice,
    advertisedName: String?,
    private val scheduler: HandlerScheduler,
    private val log: ConnectionLog = ConnectionLog(scheduler::nowElapsedMs),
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
    private var rx: BluetoothGattCharacteristic? = null
    private var pipeline: LovenseCommandPipeline? = null
    private var connectTimeout: Cancellable? = null
    private var intentionalDisconnect = false
    private var firmware: Int? = null

    /** Whether Android ever reported the link as connected in this attempt. */
    private var linkEstablished = false

    // Identification evidence, to tell "no reply" from "write failed" from "unreadable reply".
    private var identifyRequestsStarted = 0
    private var identifyWritesConfirmed = 0
    private var identifyNotifications = 0

    /** Writes other than identification and battery requests (motor and stop commands). */
    private var actuatorWrites = 0

    /**
     * Remaining session events to record in full (every command, write
     * callback and reply). Refilled when a session starts and when a stop is
     * requested, so the start and end of each session are always in the report.
     */
    private var sessionDetail = 0
    private var sessions = 0
    private var okSeen = false

    private fun detailed(): Boolean = linkState != DeviceLinkState.READY || sessionDetail > 0

    override val linkDiagnostics: LinkDiagnostics?
        get() = pipeline?.diagnostics(firmware)

    override val stopInProgress: Boolean
        get() = pipeline?.stopInProgress == true

    override fun connect() {
        if (linkState != DeviceLinkState.DISCONNECTED) return
        log.event("Connect requested (advertised name: ${descriptor.advertisedName ?: "none"})")
        if (!BluetoothPermissions.canConnect(context)) {
            fail("PERMISSION_DENIED", "Nearby devices permission is not granted")
            return
        }
        intentionalDisconnect = false
        setState(DeviceLinkState.CONNECTING)
        log.note("Connection", "connecting")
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
            log.event("connectGatt threw ${e.javaClass.simpleName}")
            null
        }
        if (gatt == null) {
            log.note("Connection", "Android refused to start the connection")
            fail("CONNECT_FAILED", "Android could not start a connection")
            return
        }
        connectTimeout = scheduler.postDelayed(CONNECT_TIMEOUT_MS) {
            if (linkState == DeviceLinkState.CONNECTING || linkState == DeviceLinkState.IDENTIFYING) {
                if (linkEstablished) {
                    fail("SETUP_TIMEOUT", "Connected, but setup did not finish within ${CONNECT_TIMEOUT_MS / 1000} s")
                } else {
                    log.note("Connection", "no connection within ${CONNECT_TIMEOUT_MS / 1000} s")
                    fail("CONNECT_TIMEOUT", "No connection within ${CONNECT_TIMEOUT_MS / 1000} s")
                }
            }
        }
    }

    override fun beginSession(token: Long) {
        sessions++
        sessionDetail = SESSION_DETAIL_EVENTS
        val mode = pipeline?.ackMode?.let(::ackModeText) ?: "not connected"
        log.event("Session $sessions started (acknowledgements: $mode)")
        requestPriority(high = true)
        pipeline?.beginSession(token)
    }

    override fun setOutput(token: Long, steps: List<Int>) {
        if (linkState != DeviceLinkState.READY) return
        pipeline?.setOutput(token, steps)
    }

    override fun stop(onComplete: (StopConfirmation) -> Unit) {
        val p = pipeline
        if (p == null || linkState != DeviceLinkState.READY) {
            log.event("Stop requested while not connected: nothing could be sent")
            onComplete(StopConfirmation.UNCONFIRMED)
            return
        }
        sessionDetail = maxOf(sessionDetail, STOP_DETAIL_EVENTS)
        log.event("Stop requested")
        p.stop { confirmation ->
            val meaning = when (confirmation) {
                StopConfirmation.ACKNOWLEDGED -> "every stop command was answered \"OK\""
                StopConfirmation.COMMAND_SENT ->
                    "every stop command was written, but not every one was answered \"OK\"" +
                        if (p.ackMode == AckMode.WRITE_ONLY) " (this device does not answer motor commands)" else ""
                StopConfirmation.UNCONFIRMED -> "not every stop command could be written"
            }
            log.noteAndEvent("Last stop", "${confirmation.name}: $meaning")
            if (linkState == DeviceLinkState.READY) requestPriority(high = false)
            onComplete(confirmation)
        }
    }

    override fun requestBattery() {
        if (linkState != DeviceLinkState.READY) return
        pipeline?.query(LovenseQuery.BATTERY) { reply ->
            reply?.let(LovenseProtocol::parseBattery)?.let { listener?.onBatteryLevel(it) }
        }
    }

    override fun disconnect() {
        if (linkState != DeviceLinkState.DISCONNECTED) log.event("Disconnected by Velvet")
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
        rx = null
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

    private fun fail(code: String, detail: String) {
        lastError = code
        log.finish(code, detail + actuatorNote())
        listener?.onAdapterError(code)
        val wasReady = linkState == DeviceLinkState.READY
        teardown()
        setState(DeviceLinkState.DISCONNECTED)
        if (wasReady && !intentionalDisconnect) listener?.onConnectionLost()
    }

    private fun markUnsupported(code: String, detail: String) {
        lastError = code
        log.finish(code, detail + actuatorNote())
        listener?.onAdapterError(code)
        intentionalDisconnect = true
        teardown()
        setState(DeviceLinkState.UNSUPPORTED)
    }

    private fun actuatorNote(): String =
        if (actuatorWrites == 0) ". No motor or stop commands were sent" else ". $actuatorWrites motor/stop commands were sent"

    private fun setState(state: DeviceLinkState) {
        if (linkState == state) return
        linkState = state
        log.event("State: ${state.name}")
        listener?.onLinkStateChanged(state)
    }

    private fun onServicesReady(g: BluetoothGatt) {
        val services = g.services.orEmpty()
        log.note("Service discovery", "${services.size} services")
        services.forEach { service ->
            val known = if (LovenseProtocol.isKnownService(service.uuid.toString())) " (Lovense)" else ""
            log.event("Service ${service.uuid}$known")
            service.characteristics.orEmpty().forEach { c ->
                val descriptors = c.descriptors.orEmpty().joinToString { d -> shortUuid(d.uuid) }
                log.event(
                    "  Characteristic ${c.uuid} [${propertyNames(c.properties)}]" +
                        (if (descriptors.isEmpty()) "" else " descriptors: $descriptors"),
                )
            }
        }
        val match = services.firstNotNullOfOrNull { service ->
            LovenseProtocol.SERVICES.firstOrNull { it.service.equals(service.uuid.toString(), ignoreCase = true) }
                ?.let { spec -> Pair(service, spec) }
        }
        if (match == null) {
            log.note("Lovense service", "not found")
            markUnsupported("NO_KNOWN_SERVICE", "No Lovense service among the ${services.size} services the device offers")
            return
        }
        val (service, spec) = match
        log.note("Lovense service", service.uuid.toString())
        val txChar = service.getCharacteristic(UUID.fromString(spec.tx))
        val rxChar = service.getCharacteristic(UUID.fromString(spec.rx))
        val cccd = rxChar?.getDescriptor(CCCD_UUID)
        log.note("Write characteristic", txChar?.let { "${it.uuid} [${propertyNames(it.properties)}]" } ?: "missing (${spec.tx})")
        log.note(
            "Notify characteristic",
            rxChar?.let { "${it.uuid} [${propertyNames(it.properties)}]" + (if (cccd == null) ", no 2902 descriptor" else "") }
                ?: "missing (${spec.rx})",
        )
        if (txChar == null || rxChar == null || cccd == null) {
            markUnsupported("MISSING_CHARACTERISTIC", "The Lovense service is missing its write or notify characteristic")
            return
        }
        tx = txChar
        rx = rxChar
        log.note("Write type", writeTypeName(writeTypeFor(txChar)))
        val enabled = g.setCharacteristicNotification(rxChar, true)
        log.event("setCharacteristicNotification: ${if (enabled) "accepted" else "refused"}")
        if (!enabled) {
            log.note("Notifications", "Android refused to enable them")
            fail("NOTIFY_FAILED", "Android refused to enable notifications")
            return
        }
        val value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val code = g.writeDescriptor(cccd, value)
            log.event("Notification descriptor write started: status $code")
            code == BluetoothStatusCodes.SUCCESS
        } else {
            @Suppress("DEPRECATION")
            run {
                cccd.value = value
                g.writeDescriptor(cccd).also { log.event("Notification descriptor write started: $it") }
            }
        }
        if (!started) {
            log.note("Notifications", "descriptor write could not be started")
            fail("NOTIFY_FAILED", "The notification descriptor write could not be started")
        }
    }

    private fun startIdentification() {
        setState(DeviceLinkState.IDENTIFYING)
        val p = LovenseCommandPipeline(
            scheduler,
            ::writeTx,
            onUnsolicitedBattery = { level -> listener?.onBatteryLevel(level) },
            onOutputFault = { code ->
                lastError = code
                sessionDetail = maxOf(sessionDetail, STOP_DETAIL_EVENTS)
                log.noteAndEvent("Output fault", "$code - ${faultText(code)}; the session ends and every motor is told to stop")
                listener?.onAdapterError(code)
                listener?.onOutputFault(code)
            },
            trace = { log.event(it) },
            onAckModeChanged = { mode ->
                log.noteAndEvent("Acknowledgements", ackModeText(mode))
                capabilities = capabilities?.copy(acknowledgesCommands = mode == AckMode.REPLY)
            },
            onCommand = { listener?.onCommand(it) },
        )
        pipeline = p
        identify(p, attempt = 1)
    }

    private fun identify(p: LovenseCommandPipeline, attempt: Int) {
        log.note("Identification", "attempt $attempt of $IDENTIFY_ATTEMPTS")
        p.query(LovenseQuery.DEVICE_TYPE) { reply ->
            if (pipeline !== p) return@query
            val type = reply?.let(LovenseProtocol::parseDeviceType)
            when {
                type == null && attempt < IDENTIFY_ATTEMPTS -> identify(p, attempt + 1)
                type == null -> identificationFailed()
                else -> {
                    log.note("Identification", "answered on attempt $attempt of $IDENTIFY_ATTEMPTS")
                    log.note("Model code", "${type.identifier}, firmware ${type.firmware ?: "not reported"}")
                    onIdentified(type)
                }
            }
        }
    }

    private fun identificationFailed() {
        val summary = "$identifyRequestsStarted requests started, $identifyWritesConfirmed confirmed written, " +
            "$identifyNotifications notifications received"
        log.note("Identification", "failed: $summary")
        when {
            identifyWritesConfirmed == 0 ->
                markUnsupported("IDENTIFY_WRITE_FAILED", "No identification request was confirmed written ($summary)")
            identifyNotifications > 0 ->
                markUnsupported("IDENTIFY_MALFORMED", "The device answered, but not with a readable model ($summary)")
            else ->
                markUnsupported("IDENTIFY_NO_REPLY", "The device did not answer any identification request ($summary)")
        }
    }

    private fun onIdentified(type: LovenseProtocol.DeviceType) {
        when (val match = LovenseModels.match(type)) {
            is ModelMatch.Unknown -> {
                // Unknown hardware is never commanded. Report what it said so it can be researched.
                descriptor = descriptor.copy(modelCode = type.identifier, modelName = null)
                markUnsupported("MODEL_UNKNOWN", "Model code \"${type.identifier}\" is not in Velvet's model list")
            }
            is ModelMatch.NotControlled -> {
                descriptor = descriptor.copy(modelCode = type.identifier, modelName = match.model.name)
                val firmwareTooOld = match.model.minFirmware != null && match.model.controllable
                if (firmwareTooOld) {
                    markUnsupported(
                        "MODEL_FIRMWARE_UNSUPPORTED",
                        "${match.model.name} needs firmware ${match.model.minFirmware}+, device reports ${type.firmware}",
                    )
                } else {
                    markUnsupported("MODEL_NOT_SUPPORTED", "${match.model.name} is not a model Velvet controls")
                }
            }
            is ModelMatch.Supported -> {
                val model = match.model
                firmware = match.firmware
                descriptor = descriptor.copy(modelCode = type.identifier, modelName = model.name)
                pipeline?.outputScheme = model.scheme
                pipeline?.expectedDeviceType = type.identifier
                log.note("Acknowledgements", "not yet known (learned from the first motor commands)")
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
                log.finish("READY", "Identified as ${model.name} (${model.channels.size} motor(s))" + actuatorNote())
                setState(DeviceLinkState.READY)
                requestBattery()
            }
        }
    }

    /**
     * "Write without response" when the characteristic offers it, as the
     * Buttplug.io reference implementation does for every Lovense write;
     * otherwise "write with response". Replies come back as notifications
     * either way.
     */
    private fun writeTypeFor(c: BluetoothGattCharacteristic): Int = when {
        c.properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0 ->
            BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
        else -> BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
    }

    /**
     * Motor commands during a session use "write with response" when the
     * device offers it. Android reports a write-without-response as done as
     * soon as it is queued in the phone's Bluetooth stack, not when it is sent,
     * so on a slow link motor commands could pile up there ahead of a stop and
     * the device would keep vibrating until they had drained. With a response,
     * at most one motor command is ever outstanding. Stop commands keep the
     * fastest write type so every motor's stop goes out back to back.
     * Identification and queries are unchanged.
     */
    private fun motorWriteTypeFor(c: BluetoothGattCharacteristic, bytes: ByteArray): Int {
        val stopping = pipeline?.stopInProgress == true
        val isMotor = bytes.isNotEmpty() && bytes[0] != 'D'.code.toByte() && bytes[0] != 'B'.code.toByte()
        return if (linkState == DeviceLinkState.READY && isMotor && !stopping &&
            c.properties and BluetoothGattCharacteristic.PROPERTY_WRITE != 0
        ) {
            BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
        } else {
            writeTypeFor(c)
        }
    }

    /**
     * A short connection interval while a session runs, so every command (and
     * above all a stop) reaches the device within a few milliseconds instead
     * of waiting for the next of Android's slower default connection events.
     * Back to balanced afterwards to save battery.
     */
    private fun requestPriority(high: Boolean) {
        val g = gatt ?: return
        val priority = if (high) BluetoothGatt.CONNECTION_PRIORITY_HIGH else BluetoothGatt.CONNECTION_PRIORITY_BALANCED
        val ok = try {
            g.requestConnectionPriority(priority)
        } catch (e: SecurityException) {
            false
        }
        log.note("Connection priority", (if (high) "high (session)" else "balanced") + if (ok) "" else " (Android refused)")
    }

    private fun writeTx(bytes: ByteArray): Boolean {
        val g = gatt ?: return false
        val characteristic = tx ?: return false
        val writeType = motorWriteTypeFor(characteristic, bytes)
        val text = ConnectionLog.printable(bytes)
        val kind = when {
            text.startsWith("DeviceType") -> "identification request"
            text.startsWith("Battery") -> "battery request"
            else -> "motor/stop command"
        }
        val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val code = g.writeCharacteristic(characteristic, bytes, writeType)
            if (code != BluetoothStatusCodes.SUCCESS) log.event("TX $kind \"$text\" not started: status $code")
            code == BluetoothStatusCodes.SUCCESS
        } else {
            @Suppress("DEPRECATION")
            run {
                characteristic.writeType = writeType
                characteristic.value = bytes
                g.writeCharacteristic(characteristic)
            }.also { if (!it) log.event("TX $kind \"$text\" not started") }
        }
        if (started) {
            // Once ready, routine motor commands are logged around the start and
            // end of each session (and when something goes wrong), and counted
            // otherwise, so a long session can't push out what matters.
            if (kind != "motor/stop command" || detailed()) {
                log.event("TX $kind \"$text\" (${writeTypeName(writeType)})")
                if (linkState == DeviceLinkState.READY && kind == "motor/stop command") sessionDetail--
            }
            when (kind) {
                "identification request" -> identifyRequestsStarted++
                "motor/stop command" -> actuatorWrites++
            }
        }
        return started
    }

    private val callback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            if (g !== gatt) return
            val stateName = when (newState) {
                BluetoothProfile.STATE_CONNECTED -> "connected"
                BluetoothProfile.STATE_DISCONNECTED -> "disconnected"
                else -> "state $newState"
            }
            log.event("Connection state: $stateName, GATT status ${gattStatusName(status)}")
            when {
                newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS -> {
                    linkEstablished = true
                    log.note("Connection", "connected")
                    val started = g.discoverServices()
                    log.event("Service discovery ${if (started) "started" else "could not be started"}")
                    if (!started) {
                        log.note("Service discovery", "could not be started")
                        fail("DISCOVERY_FAILED", "Android could not start service discovery")
                    }
                }
                newState == BluetoothProfile.STATE_DISCONNECTED || status != BluetoothGatt.GATT_SUCCESS -> {
                    if (intentionalDisconnect) return
                    val gattStatus = gattStatusName(status)
                    when {
                        linkState == DeviceLinkState.READY -> fail("LINK_LOST", "Connection lost ($gattStatus)")
                        linkEstablished -> {
                            log.note("Connection", "dropped during setup ($gattStatus)")
                            fail("DISCONNECTED_DURING_SETUP", "Connection dropped before setup finished ($gattStatus)")
                        }
                        else -> {
                            log.note("Connection", "failed ($gattStatus)")
                            fail("CONNECT_FAILED", "Connection failed ($gattStatus)")
                        }
                    }
                }
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            if (g !== gatt) return
            log.event("Services discovered: GATT status ${gattStatusName(status)}")
            if (status != BluetoothGatt.GATT_SUCCESS) {
                log.note("Service discovery", "failed (${gattStatusName(status)})")
                fail("DISCOVERY_FAILED", "Service discovery failed (${gattStatusName(status)})")
                return
            }
            onServicesReady(g)
        }

        override fun onDescriptorWrite(g: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
            if (g !== gatt || descriptor.uuid != CCCD_UUID) return
            log.event("Notification descriptor written: GATT status ${gattStatusName(status)}")
            if (status == BluetoothGatt.GATT_SUCCESS) {
                log.note("Notifications", "enabled")
                startIdentification()
            } else {
                log.note("Notifications", "descriptor write failed (${gattStatusName(status)})")
                fail("NOTIFY_FAILED", "Enabling notifications failed (${gattStatusName(status)})")
            }
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) {
            if (g !== gatt) return
            if (linkState == DeviceLinkState.IDENTIFYING) {
                log.event("Write callback: GATT status ${gattStatusName(status)}")
                if (status == BluetoothGatt.GATT_SUCCESS) identifyWritesConfirmed++
            } else if (status != BluetoothGatt.GATT_SUCCESS || detailed()) {
                log.event("Write callback: GATT status ${gattStatusName(status)}")
            }
            pipeline?.onWriteComplete(status == BluetoothGatt.GATT_SUCCESS)
        }

        override fun onCharacteristicChanged(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
        ) {
            if (g !== gatt) return
            onNotification(characteristic, value)
        }

        @Deprecated("Used on Android 12L and lower")
        override fun onCharacteristicChanged(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU || g !== gatt) return
            @Suppress("DEPRECATION")
            characteristic.value?.let { onNotification(characteristic, it.copyOf()) }
        }
    }

    private fun onNotification(characteristic: BluetoothGattCharacteristic, value: ByteArray) {
        if (linkState == DeviceLinkState.IDENTIFYING) identifyNotifications++
        val source = if (characteristic.uuid == rx?.uuid) "" else " on ${characteristic.uuid}"
        val isOk = value.contentEquals(OK_REPLY)
        if (isOk && linkState == DeviceLinkState.READY && !okSeen) {
            okSeen = true
            log.noteAndEvent("Acknowledgements", "the device answers commands with \"OK\"")
        }
        if (!isOk || detailed()) log.event("RX$source (${value.size} bytes) \"${ConnectionLog.printable(value)}\"")
        pipeline?.onNotification(value)
    }

    companion object {
        private val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private const val CONNECT_TIMEOUT_MS = 20_000L
        private const val IDENTIFY_ATTEMPTS = 5
        private val OK_REPLY = "OK;".toByteArray(Charsets.US_ASCII)

        /** Motor commands recorded in full at the start of each session. */
        private const val SESSION_DETAIL_EVENTS = 40

        /** Motor commands recorded in full once a stop or fault begins. */
        private const val STOP_DETAIL_EVENTS = 20

        fun ackModeText(mode: AckMode): String = when (mode) {
            AckMode.REPLY -> "waiting for \"OK\" after each motor command"
            AckMode.WRITE_ONLY ->
                "the device does not answer motor commands; they count as sent, not acknowledged, " +
                    "and the device must answer a check-in every ${LovenseCommandPipeline.HEARTBEAT_INTERVAL_MS} ms"
        }

        fun faultText(code: String): String = when (code) {
            LovenseCommandPipeline.FAULT_UNACKNOWLEDGED -> "a motor command was not answered in time"
            LovenseCommandPipeline.FAULT_WRITE_FAILED -> "Android could not write a motor command"
            LovenseCommandPipeline.FAULT_UNRESPONSIVE -> "the device stopped answering check-ins"
            else -> "unexpected fault"
        }

        private fun shortUuid(uuid: UUID): String {
            val s = uuid.toString()
            return if (s.endsWith("-0000-1000-8000-00805f9b34fb")) s.substring(4, 8) else s
        }

        fun propertyNames(properties: Int): String = buildList {
            if (properties and BluetoothGattCharacteristic.PROPERTY_READ != 0) add("read")
            if (properties and BluetoothGattCharacteristic.PROPERTY_WRITE != 0) add("write")
            if (properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0) add("write without response")
            if (properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY != 0) add("notify")
            if (properties and BluetoothGattCharacteristic.PROPERTY_INDICATE != 0) add("indicate")
            if (properties and BluetoothGattCharacteristic.PROPERTY_SIGNED_WRITE != 0) add("signed write")
        }.joinToString().ifEmpty { "none" }

        fun writeTypeName(type: Int): String = when (type) {
            BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE -> "write without response"
            BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT -> "write with response"
            else -> "write type $type"
        }

        /** GATT status with its common name; 133 is Android's generic GATT_ERROR. */
        fun gattStatusName(status: Int): String = when (status) {
            0 -> "0 (success)"
            5 -> "5 (insufficient authentication)"
            8 -> "8 (connection timeout)"
            15 -> "15 (insufficient encryption)"
            19 -> "19 (disconnected by the device)"
            22 -> "22 (disconnected by the phone)"
            34 -> "34 (link-layer timeout)"
            62 -> "62 (connection could not be established)"
            133 -> "133 (GATT_ERROR, Android's generic failure)"
            257 -> "257 (GATT_FAILURE)"
            else -> status.toString()
        }
    }
}
