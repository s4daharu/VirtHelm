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
