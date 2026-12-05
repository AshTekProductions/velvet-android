package app.velvet.core

/** A handle for a scheduled task that can be cancelled before it runs. */
fun interface Cancellable {
    fun cancel()
}

/**
 * Single-threaded task scheduler used by every component of the session core.
 *
 * All session, safety and device-protocol state is confined to the scheduler's
 * thread. This removes the need for locks and makes ordering explicit: a task
 * posted with [postAtFront] (used only for stop requests) runs before anything
 * already queued.
 */
interface Scheduler {
    /** Monotonic milliseconds that keep counting while the device sleeps. */
    fun nowElapsedMs(): Long

    /** Wall-clock milliseconds since the epoch. Used only for display/archive dates. */
    fun nowWallMs(): Long

    fun post(task: Runnable)

    /** Runs [task] before any other queued work. Reserved for stop handling. */
    fun postAtFront(task: Runnable)

    fun postDelayed(delayMs: Long, task: Runnable): Cancellable

    /** True when called from the scheduler thread. */
    fun isOnSchedulerThread(): Boolean
}
