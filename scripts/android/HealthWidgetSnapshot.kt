package com.s4daharu.virthelm

/** Only these numeric values may travel to a home-screen host. Never persist a session. */
internal class HealthWidgetSnapshot private constructor(
    val observedAtMs: Long,
    val onlineNodes: Int,
    val totalNodes: Int,
    val runningGuests: Int,
    val totalGuests: Int,
    private val receivedAtElapsedMs: Long,
    private val initialAgeMs: Long,
) {
    fun remainingMs(now: Long, elapsed: Long): Long {
        if (now < observedAtMs || elapsed < receivedAtElapsedMs) return 0L
        val age = maxOf(now - observedAtMs, elapsed - receivedAtElapsedMs + initialAgeMs)
        return (LIFETIME_MS - age).coerceAtLeast(0L)
    }

    companion object {
        const val LIFETIME_MS = 30 * 60 * 1000L
        private const val FRESH_MS = 2 * 60 * 1000L

        fun parse(raw: Any?, now: Long, elapsed: Long): HealthWidgetSnapshot? {
            val map = raw as? Map<*, *> ?: return null
            if (map.size != 5) return null
            val observedAt = map["observedAtMs"] as? Long ?: return null
            val online = map["onlineNodes"] as? Int ?: return null
            val nodes = map["totalNodes"] as? Int ?: return null
            val running = map["runningGuests"] as? Int ?: return null
            val guests = map["totalGuests"] as? Int ?: return null
            if (observedAt <= 0 || observedAt > now || now - observedAt >= FRESH_MS ||
                nodes !in 1..2048 || online !in 0..nodes ||
                guests !in 0..100000 || running !in 0..guests
            ) return null
            return HealthWidgetSnapshot(
                observedAt, online, nodes, running, guests, elapsed, now - observedAt,
            )
        }
    }
}
