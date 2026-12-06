package com.s4daharu.virthelm

/** Identities in one bounded, node-scoped scheduled task response. */
internal class ScheduledTaskIdentities(private val node: String) {
    companion object {
        const val MAX_ROWS = 20
        private val hex = Regex("^[0-9A-Fa-f]+$")
    }

    private val seen = HashSet<String>()

    fun claim(rawUpid: Any?, reportedNode: Any?): String? {
        val upid = rawUpid as? String ?: return null
        if (node.isEmpty() || node != node.trim() ||
            (reportedNode != null && reportedNode != node) ||
            upid.length > 512 || upid.any { it.isWhitespace() || it.isISOControl() } ||
            seen.size >= MAX_ROWS
        ) {
            return null
        }
        val parts = upid.split(':')
        if (parts.size != 9 || parts[0] != "UPID" || parts[1] != node ||
            !(2..4).all { hex.matches(parts[it]) } ||
            parts[5].isEmpty() || parts[7].isEmpty() || parts[8].isNotEmpty()
        ) {
            return null
        }
        return upid.takeIf { seen.add(it) }
    }
}
