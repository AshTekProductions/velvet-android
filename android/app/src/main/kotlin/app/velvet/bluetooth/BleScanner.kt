package app.velvet.bluetooth

import android.annotation.SuppressLint
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import app.velvet.bluetooth.lovense.LovenseProtocol
import app.velvet.core.Cancellable
import app.velvet.platform.BluetoothPermissions
import app.velvet.platform.HandlerScheduler

/** A device whose advertisement matches a protocol Velvet knows. Not yet verified. */
data class DiscoveredDevice(
    val address: String,
    val name: String?,
    val rssi: Int,
    val protocol: String,
)

enum class ScanStatus { IDLE, SCANNING, FAILED }

/**
 * Time-boxed BLE discovery. Stops automatically after [SCAN_DURATION_MS], when
 * a device is selected, or when the UI stops listening. Results are bounded.
 */
@SuppressLint("MissingPermission") // start() checks BluetoothPermissions.canScan.
class BleScanner(
    private val context: Context,
    private val scheduler: HandlerScheduler,
    private val onUpdate: (ScanStatus, List<DiscoveredDevice>, String?) -> Unit,
) {
    private val results = LinkedHashMap<String, DiscoveredDevice>()
    private var status = ScanStatus.IDLE
    private var timeout: Cancellable? = null
    private var publishPending = false

    fun start(): String? {
        if (status == ScanStatus.SCANNING) return null
        if (!BluetoothPermissions.canScan(context)) return fail("PERMISSION_DENIED")
        if (BluetoothPermissions.locationServicesRequired() && !BluetoothPermissions.locationServicesEnabled(context)) {
            return fail("LOCATION_SERVICES_OFF")
        }
        val adapter = context.getSystemService(BluetoothManager::class.java)?.adapter
        if (adapter == null || !adapter.isEnabled) return fail("BLUETOOTH_OFF")
        val scanner = adapter.bluetoothLeScanner ?: return fail("BLUETOOTH_OFF")
        results.clear()
        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
            .setReportDelay(0)
            .build()
        try {
            scanner.startScan(null, settings, callback)
        } catch (e: SecurityException) {
            return fail("PERMISSION_DENIED")
        } catch (e: IllegalStateException) {
            // The adapter left STATE_ON between the check above and this call
            // (being switched off, or still finishing turning on).
            return fail("BLUETOOTH_OFF")
        }
        status = ScanStatus.SCANNING
        timeout = scheduler.postDelayed(SCAN_DURATION_MS) { stop() }
        publishNow(null)
        return null
    }

    fun stop() {
        timeout?.cancel()
        timeout = null
        if (status != ScanStatus.SCANNING) return
        try {
            context.getSystemService(BluetoothManager::class.java)?.adapter?.bluetoothLeScanner?.stopScan(callback)
        } catch (e: SecurityException) {
            // Permission revoked mid-scan; the system has already stopped it.
        } catch (e: IllegalStateException) {
            // Bluetooth turned off; the scan is already gone.
        }
        status = ScanStatus.IDLE
        publishNow(null)
    }

    /**
     * Bluetooth is turning off. Android has already ended the scan; record that
     * and tell the UI why, instead of reporting "scanning" until the timeout.
     */
    fun onBluetoothOff() {
        if (status != ScanStatus.SCANNING) return
        timeout?.cancel()
        timeout = null
        fail("BLUETOOTH_OFF")
    }

    private fun fail(code: String): String {
        status = ScanStatus.FAILED
        publishNow(code)
        status = ScanStatus.IDLE
        return code
    }

    private fun onResult(result: ScanResult) {
        if (status != ScanStatus.SCANNING) return
        val record = result.scanRecord
        val name = record?.deviceName ?: try {
            result.device.name
        } catch (e: SecurityException) {
            null
        }
        val serviceMatch = record?.serviceUuids?.any { LovenseProtocol.isKnownService(it.uuid.toString()) } == true
        val manufacturerMatch = record?.getManufacturerSpecificData(LovenseProtocol.MANUFACTURER_ID) != null
        if (!LovenseProtocol.isAdvertisedName(name) && !serviceMatch && !manufacturerMatch) return
        val address = result.device.address
        if (!results.containsKey(address) && results.size >= MAX_RESULTS) return
        results[address] = DiscoveredDevice(address, name, result.rssi, LovenseProtocol.PROTOCOL_ID)
        schedulePublish()
    }

    private fun schedulePublish() {
        if (publishPending) return
        publishPending = true
        scheduler.postDelayed(PUBLISH_INTERVAL_MS) {
            publishPending = false
            publishNow(null)
        }
    }

    private fun publishNow(error: String?) {
        onUpdate(status, results.values.sortedByDescending { it.rssi }, error)
    }

    private val callback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            scheduler.post { onResult(result) }
        }

        override fun onBatchScanResults(batch: MutableList<ScanResult>) {
            val copy = batch.toList()
            scheduler.post { copy.forEach(::onResult) }
        }

        override fun onScanFailed(errorCode: Int) {
            scheduler.post {
                timeout?.cancel()
                status = ScanStatus.FAILED
                publishNow("SCAN_FAILED_$errorCode")
                status = ScanStatus.IDLE
            }
        }
    }

    companion object {
        const val SCAN_DURATION_MS = 20_000L
        const val MAX_RESULTS = 24
        const val PUBLISH_INTERVAL_MS = 400L
    }
}
