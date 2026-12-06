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

/** A usable task status with an optional, non-future completion time. */
internal data class ScheduledTaskEvidence(val failed: Boolean, val endTimeSeconds: Long?) {
    companion object {
        fun parse(
            rawStatus: Any?,
            rawExitStatus: Any?,
            rawEndTime: Any?,
            observedAtSeconds: Long,
        ): ScheduledTaskEvidence? {
            val status = (rawStatus as? String)?.trim()?.takeIf { it.isNotEmpty() }
                ?: return null
            if (status.equals("running", ignoreCase = true)) {
                return ScheduledTaskEvidence(failed = false, endTimeSeconds = null)
            }
            if (status.equals("unknown", ignoreCase = true)) return null
            val explicitExit = when (rawExitStatus) {
                null -> null
                is String -> rawExitStatus.trim().takeIf { it.isNotEmpty() }
                else -> return null
            }
            if (explicitExit != null && !status.equals("stopped", ignoreCase = true) &&
                status != explicitExit &&
                !(status.equals("OK", ignoreCase = true) && explicitExit.equals("OK", ignoreCase = true))
            ) {
                return null
            }
            val exit = explicitExit ?: status
            if (exit.equals("stopped", ignoreCase = true) ||
                exit.equals("running", ignoreCase = true) ||
                exit.equals("unknown", ignoreCase = true)
            ) {
                return null
            }
            val endTime = when (rawEndTime) {
                null -> null
                is Int -> rawEndTime.toLong()
                is Long -> rawEndTime
                else -> return null
            }
            if (endTime != null && (endTime <= 0L || endTime > observedAtSeconds)) {
                return null
            }
            val failed = !exit.equals("OK", ignoreCase = true)
            if (failed && endTime == null) return null
            return ScheduledTaskEvidence(failed, endTime)
        }
    }
}
