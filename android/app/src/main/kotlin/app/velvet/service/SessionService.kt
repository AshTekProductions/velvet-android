package app.velvet.service

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import app.velvet.VelvetCore
import app.velvet.core.StopReason

/**
 * Foreground service (type connectedDevice) that keeps the process alive and
 * the CPU awake for the duration of an explicitly started session only.
 *
 * The session logic itself lives in [VelvetCore] and does not depend on this
 * service or on the Flutter UI. The service never restarts itself
 * (START_NOT_STICKY) and shuts down as soon as the session ends.
 */
class SessionService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var inForeground = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val core = VelvetCore.get(this)
        // startForeground must be called promptly after startForegroundService,
        // even if the session has already ended in the meantime.
        try {
            ServiceCompat.startForeground(
                this,
                SessionNotifications.NOTIFICATION_SESSION,
                core.notifications.sessionNotification(core.activeElapsedMs()),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
            )
            inForeground = true
        } catch (e: RuntimeException) {
            // ForegroundServiceStartNotAllowedException / SecurityException: the session
            // cannot safely continue in the background, so end it.
            core.requestStop(StopReason.SERVICE_UNAVAILABLE)
            stopSelf()
            return START_NOT_STICKY
        }
        if (!core.isSessionActive()) {
            shutdown()
            return START_NOT_STICKY
        }
        acquireWakeLock(core.activeLimitMs())
        return START_NOT_STICKY
    }

    private fun acquireWakeLock(limitMs: Long) {
        if (wakeLock?.isHeld == true) return
        val power = getSystemService(PowerManager::class.java) ?: return
        // Needed so the session timer and output loop keep running with the screen off.
        // Bounded by the session limit plus a margin, and released when the session ends.
        wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "velvet:session").apply {
            setReferenceCounted(false)
            acquire(limitMs + WAKE_LOCK_MARGIN_MS)
        }
    }

    private fun shutdown() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        if (inForeground) {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            inForeground = false
        }
        stopSelf()
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        if (running === this) running = null
        // If the system destroys the service mid-session, end the session rather than run unsupervised.
        VelvetCore.get(this).onServiceDestroyed()
        super.onDestroy()
    }

    companion object {
        private const val WAKE_LOCK_MARGIN_MS = 2L * 60L * 1000L

        @Volatile
        private var running: SessionService? = null

        /** Start the service for an active session. Must be called while the app is in the foreground. */
        fun start(context: Context) {
            ContextCompat.startForegroundService(context, Intent(context, SessionService::class.java))
        }

        /**
         * Stop the service after a session ends. Main thread only. If the service
         * has not reached startForeground yet, onStartCommand sees the session is
         * over and shuts itself down, avoiding a stop-before-startForeground crash.
         */
        fun shutdownIfRunning() {
            running?.let { if (it.inForeground) it.shutdown() }
        }
    }
}
