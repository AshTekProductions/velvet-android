package app.velvet.platform

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat

/**
 * Runtime permissions Velvet needs, grouped by the operation that needs them.
 * Only the group for the current operation is ever requested.
 */
object BluetoothPermissions {
    /** Permissions to discover devices. Android 11 needs location; 12+ uses BLUETOOTH_SCAN (neverForLocation). */
    fun scanPermissions(): Array<String> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
    } else {
        arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
    }

    /** Permissions to connect to a known device. Install-time before Android 12. */
    fun connectPermissions(): Array<String> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        arrayOf(Manifest.permission.BLUETOOTH_CONNECT)
    } else {
        emptyArray()
    }

    fun notificationPermissions(): Array<String> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        arrayOf(Manifest.permission.POST_NOTIFICATIONS)
    } else {
        emptyArray()
    }

    fun allGranted(context: Context, permissions: Array<String>): Boolean =
        permissions.all { ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED }

    fun canScan(context: Context): Boolean = allGranted(context, scanPermissions())

    fun canConnect(context: Context): Boolean = allGranted(context, connectPermissions())

    /** Android 11 only delivers BLE scan results while location services are on. */
    fun locationServicesRequired(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S

    fun locationServicesEnabled(context: Context): Boolean {
        val manager = context.getSystemService(LocationManager::class.java) ?: return false
        return LocationManagerCompat.isLocationEnabled(manager)
    }
}
