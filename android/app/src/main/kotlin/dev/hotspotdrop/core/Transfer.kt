package dev.hotspotdrop.core

import java.util.ArrayDeque

/** Progress and speed of one file in one direction. MB means 1,000,000 bytes throughout. */
class Transfer(val id: String, val name: String, val size: Long, val incoming: Boolean, startAt: Long = 0) {
    private var bytes = startAt
    private var moved = 0L
    private var firstAt = 0L
    private var lastAt = 0L
    private var paused = 0L
    private var done = false

    /** Files chosen together on the iPhone share a batch. */
    @Volatile var batch: String = id

    private val samples = ArrayDeque<LongArray>()

    @Synchronized
    fun add(count: Long) {
        val now = System.nanoTime()
        if (firstAt == 0L) firstAt = now
        else if (now - lastAt > STALL_NS) paused += now - lastAt
        lastAt = now
        bytes += count
        moved += count
    }

    /** Takes back bytes from a piece that was cut off, since that piece will be sent again. */
    @Synchronized
    fun undo(count: Long) {
        bytes -= count
        moved -= count
    }

    /** Moves to [position], for downloads that restart or continue part-way through. */
    @Synchronized
    fun seek(position: Long) {
        bytes = position
        done = false
        firstAt = 0L
        paused = 0L
        moved = 0L
        samples.clear()
    }

    @Synchronized
    fun complete() {
        done = true
    }

    /** Called about twice a second by the UI. */
    @Synchronized
    fun snapshot(): Map<String, Any> {
        val now = System.nanoTime()
        samples.addLast(longArrayOf(now, moved))
        while (samples.size > 2 && now - samples.first()[0] > WINDOW_NS) samples.removeFirst()
        val oldest = samples.first()
        val current = if (now > oldest[0]) rate(moved - oldest[1], now - oldest[0]) else 0.0
        val state = when {
            done -> "done"
            lastAt == 0L || now - lastAt > STALL_NS -> "waiting"
            else -> "active"
        }
        return mapOf(
            "id" to id,
            "name" to name,
            "size" to size,
            "bytes" to bytes,
            "incoming" to incoming,
            "state" to state,
            "mbps" to if (state == "active") current.coerceAtLeast(0.0) else 0.0,
            "batch" to batch,
            "moved" to moved,
            "from" to firstAt / 1e9,
            "to" to lastAt / 1e9,
            "paused" to paused / 1e9,
        )
    }

    private fun rate(count: Long, nanos: Long) = if (nanos > 0) count * 1000.0 / nanos else 0.0

    private companion object {
        const val WINDOW_NS = 2_000_000_000L
        const val STALL_NS = 3_000_000_000L
    }
}
