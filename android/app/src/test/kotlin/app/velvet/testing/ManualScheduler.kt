package app.velvet.testing

import app.velvet.core.Cancellable
import app.velvet.core.Scheduler
import java.util.PriorityQueue

/** Deterministic virtual-time scheduler for tests. Single-threaded. */
class ManualScheduler(var wallStartMs: Long = 1_700_000_000_000L) : Scheduler {
    private data class Task(val at: Long, val seq: Long, val runnable: Runnable, var cancelled: Boolean = false)

    private var now = 0L
    private var seq = 0L
    private var frontSeq = Long.MIN_VALUE / 2
    private val queue = PriorityQueue<Task>(compareBy<Task>({ it.at }, { it.seq }))

    override fun nowElapsedMs(): Long = now

    override fun nowWallMs(): Long = wallStartMs + now

    override fun post(task: Runnable) {
        queue.add(Task(now, seq++, task))
    }

    override fun postAtFront(task: Runnable) {
        queue.add(Task(now, frontSeq++, task))
    }

    override fun postDelayed(delayMs: Long, task: Runnable): Cancellable {
        val t = Task(now + delayMs.coerceAtLeast(0), seq++, task)
        queue.add(t)
        return Cancellable { t.cancelled = true }
    }

    override fun isOnSchedulerThread(): Boolean = true

    /** Run everything due now (including tasks they post for "now"). */
    fun runDue() {
        while (true) {
            val next = queue.peek() ?: return
            if (next.at > now) return
            queue.poll()
            if (!next.cancelled) next.runnable.run()
        }
    }

    /** Advance virtual time, running tasks in order as their time arrives. */
    fun advanceBy(ms: Long) {
        val target = now + ms
        while (true) {
            val next = queue.peek()
            if (next == null || next.at > target) break
            queue.poll()
            now = maxOf(now, next.at)
            if (!next.cancelled) next.runnable.run()
        }
        now = target
        runDue()
    }

    fun pendingCount(): Int = queue.count { !it.cancelled }
}
