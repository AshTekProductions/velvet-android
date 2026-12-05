package app.velvet.platform

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import app.velvet.core.Cancellable
import app.velvet.core.Scheduler

/**
 * [Scheduler] backed by an Android [Handler]. Time is measured with
 * [SystemClock.elapsedRealtime], which keeps counting in deep sleep, so
 * session limits are correct even if delayed callbacks run late.
 */
class HandlerScheduler(private val handler: Handler) : Scheduler {
    override fun nowElapsedMs(): Long = SystemClock.elapsedRealtime()

    override fun nowWallMs(): Long = System.currentTimeMillis()

    override fun post(task: Runnable) {
        handler.post(task)
    }

    override fun postAtFront(task: Runnable) {
        handler.postAtFrontOfQueue(task)
    }

    override fun postDelayed(delayMs: Long, task: Runnable): Cancellable {
        val wrapper = Runnable { task.run() }
        handler.postDelayed(wrapper, delayMs.coerceAtLeast(0))
        return Cancellable { handler.removeCallbacks(wrapper) }
    }

    override fun isOnSchedulerThread(): Boolean = Looper.myLooper() == handler.looper

    val androidHandler: Handler get() = handler
}
