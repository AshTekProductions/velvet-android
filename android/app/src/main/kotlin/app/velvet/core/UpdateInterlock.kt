package app.velvet.core

/**
 * Mutual exclusion between starting a session and running a software update.
 * Starting a session and beginning an update are each atomic under one lock, so
 * neither can slip in between the other's check and action.
 */
class UpdateInterlock {
    private val lock = Any()

    @Volatile var updateInProgress: Boolean = false
        private set

    /** Fails if [sessionActive] reports a session; otherwise marks an update in progress. */
    fun tryBeginUpdate(sessionActive: () -> Boolean): Boolean = synchronized(lock) {
        if (sessionActive()) {
            false
        } else {
            updateInProgress = true
            true
        }
    }

    fun endUpdate() {
        synchronized(lock) { updateInProgress = false }
    }

    /** Runs [start] unless an update is in progress. */
    fun startSession(start: () -> StartResult): StartResult = synchronized(lock) {
        if (updateInProgress) StartResult.Refused(StartRefusal.UPDATE_IN_PROGRESS) else start()
    }
}
