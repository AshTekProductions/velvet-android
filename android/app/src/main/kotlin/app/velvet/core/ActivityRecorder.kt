package app.velvet.core

import kotlin.math.roundToInt

/**
 * Records the output level actually commanded to the device, one bucket per
 * second, bounded by the 60-minute hard limit. Produces the archive graph
 * from real data only.
 */
class ActivityRecorder(private val bucketMs: Long = 1000L) {
    private val capacity = (SafetyController.ABSOLUTE_MAX_SESSION_MS / bucketMs).toInt() + 2
    private val sums = LongArray(capacity)
    private val counts = IntArray(capacity)
    private var lastBucket = -1
    private var peak = 0

    fun reset() {
        sums.fill(0)
        counts.fill(0)
        lastBucket = -1
        peak = 0
    }

    /** Record [percent] (0..100) observed at [elapsedMs] since session start. */
    fun record(elapsedMs: Long, percent: Int) {
        val bucket = (elapsedMs.coerceAtLeast(0) / bucketMs).toInt().coerceAtMost(capacity - 1)
        val value = percent.coerceIn(0, 100)
        sums[bucket] += value.toLong()
        counts[bucket] += 1
        if (bucket > lastBucket) lastBucket = bucket
        if (value > peak) peak = value
    }

    val peakPercent: Int get() = peak

    /** Average across recorded buckets; buckets without samples are excluded. */
    fun averagePercent(): Int {
        var total = 0.0
        var filled = 0
        for (i in 0..lastBucket) {
            if (counts[i] > 0) {
                total += sums[i].toDouble() / counts[i]
                filled++
            }
        }
        return if (filled == 0) 0 else (total / filled).roundToInt()
    }

    /**
     * Downsample to at most [maxPoints] values. Each point is the mean of the
     * buckets it covers; empty buckets carry the previous value forward because
     * the device holds its last commanded level.
     */
    fun downsample(maxPoints: Int): Pair<List<Int>, Long> {
        if (lastBucket < 0) return Pair(emptyList(), bucketMs)
        val bucketCount = lastBucket + 1
        val perPoint = ((bucketCount + maxPoints - 1) / maxPoints).coerceAtLeast(1)
        val result = ArrayList<Int>((bucketCount + perPoint - 1) / perPoint)
        var carried = 0.0
        var i = 0
        while (i < bucketCount) {
            val end = minOf(i + perPoint, bucketCount)
            var total = 0.0
            for (b in i until end) {
                if (counts[b] > 0) carried = sums[b].toDouble() / counts[b]
                total += carried
            }
            result.add((total / (end - i)).roundToInt())
            i = end
        }
        return Pair(result, bucketMs * perPoint)
    }
}
