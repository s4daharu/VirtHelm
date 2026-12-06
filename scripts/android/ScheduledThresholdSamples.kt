package com.s4daharu.virthelm

internal object ScheduledThresholdSamples {
    private fun cpuFraction(value: Any?): Double? =
        (value as? Number)?.toDouble()?.takeIf { it.isFinite() && it in 0.0..1.0 }

    private fun flag(value: Any?): Boolean? = when (value) {
        is Boolean -> value
        is Number -> when (value.toDouble()) {
            1.0 -> true
            0.0 -> false
            else -> null
        }
        is String -> when (value.trim().lowercase()) {
            "1", "true" -> true
            "0", "false" -> false
            else -> null
        }
        else -> null
    }

    fun nodeCpu(status: String, cpu: Any?): Double? =
        if (status.trim().lowercase() == "online") cpuFraction(cpu) else null

    fun guestCpu(status: String, template: Any?, cpu: Any?): Double? =
        if (status.trim().lowercase() == "running" && flag(template) != true) {
            cpuFraction(cpu)
        } else {
            null
        }

    fun storageUsage(enabled: Any?, active: Any?, used: Any?, total: Any?): Double? {
        if (flag(enabled) == false || flag(active) == false) return null
        val usedBytes = (used as? Number)?.toDouble() ?: return null
        val totalBytes = (total as? Number)?.toDouble() ?: return null
        if (
            !usedBytes.isFinite() || !totalBytes.isFinite() ||
            usedBytes < 0.0 || totalBytes <= 0.0 || usedBytes > totalBytes ||
            usedBytes % 1.0 != 0.0 || totalBytes % 1.0 != 0.0
        ) return null
        return usedBytes / totalBytes
    }
}

internal class ScheduledStorageIdentities(private val node: String) {
    private val seen = mutableSetOf<String>()

    fun claim(rawStorageId: Any?, reportedNode: Any?): String? {
        val id = rawStorageId as? String ?: return null
        if (
            id.isEmpty() || id.length > 120 || id != id.trim() ||
            id.any { it.code < 0x20 || it.code == 0x7f } ||
            (reportedNode != null && reportedNode != node)
        ) return null
        return id.takeIf { seen.add(it) }
    }
}

internal class ScheduledGuestCpuSamples {
    private val seenVmids = mutableMapOf<Int, String>()
    private val readings = mutableMapOf<String, Double>()

    fun observe(vmid: Int, identity: String, sample: Double?) {
        val previous = seenVmids.put(vmid, identity)
        if (previous != null) {
            // The VMID is ambiguous even if the second row has no CPU sample.
            readings.remove(previous)
        } else if (sample != null) {
            readings[identity] = sample
        }
    }

    fun snapshot(): Map<String, Double> = readings.toMap()
}

internal data class ThresholdRuleRuntimeState(
    val pendingSamples: Int,
    val active: Boolean,
    val pendingSinceMs: Long = 0L,
    val lastSampleMs: Long = 0L,
)

internal object ScheduledThresholdProgress {
    fun restore(
        pendingSamples: Int,
        active: Boolean,
        pendingSinceMs: Long,
        lastSampleMs: Long,
    ): ThresholdRuleRuntimeState {
        require(pendingSamples >= 0 && pendingSinceMs >= 0 && lastSampleMs >= 0)
        require(lastSampleMs == 0L || lastSampleMs >= pendingSinceMs)
        if (pendingSamples > 10) {
            // Older builds kept incrementing while waiting for the duration.
            return ThresholdRuleRuntimeState(pendingSamples = 0, active = active)
        }
        return ThresholdRuleRuntimeState(pendingSamples, active, pendingSinceMs, lastSampleMs)
    }

    fun advance(
        previous: ThresholdRuleRuntimeState,
        sample: Double,
        thresholdPercent: Int,
        consecutiveSamples: Int,
        hysteresisPercent: Int,
        minimumDurationSeconds: Int,
        nowMs: Long,
    ): ThresholdRuleRuntimeState {
        if (previous.active) {
            val clearPercent = thresholdPercent - hysteresisPercent
            val shouldResolve =
                if (hysteresisPercent == 0) {
                    sample < thresholdPercent / 100.0
                } else {
                    sample <= clearPercent / 100.0
                }
            return if (shouldResolve) {
                ThresholdRuleRuntimeState(pendingSamples = 0, active = false)
            } else {
                previous.copy(
                    pendingSamples = 0,
                    pendingSinceMs = 0L,
                    lastSampleMs = 0L,
                )
            }
        }

        if (sample < thresholdPercent / 100.0) {
            return ThresholdRuleRuntimeState(pendingSamples = 0, active = false)
        }

        val samples: Int
        val sinceMs: Long
        val lastSampleMs: Long
        if (
            previous.pendingSamples == 0 || previous.pendingSinceMs <= 0L ||
            nowMs < previous.lastSampleMs
        ) {
            samples = 1
            sinceMs = nowMs
            lastSampleMs = nowMs
        } else if (nowMs > previous.lastSampleMs) {
            // More samples cannot satisfy the separate duration requirement.
            samples = (previous.pendingSamples + 1).coerceAtMost(consecutiveSamples)
            sinceMs = previous.pendingSinceMs
            lastSampleMs = nowMs
        } else {
            samples = previous.pendingSamples
            sinceMs = previous.pendingSinceMs
            lastSampleMs = previous.lastSampleMs
        }

        val elapsedMs = lastSampleMs - sinceMs
        val durationMs = minimumDurationSeconds * 1000L
        return if (samples >= consecutiveSamples && elapsedMs >= durationMs) {
            ThresholdRuleRuntimeState(pendingSamples = 0, active = true)
        } else {
            ThresholdRuleRuntimeState(
                pendingSamples = samples,
                active = false,
                pendingSinceMs = sinceMs,
                lastSampleMs = lastSampleMs,
            )
        }
    }
}
