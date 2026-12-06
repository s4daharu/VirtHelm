package com.s4daharu.virthelm

import java.io.IOException
import java.net.SocketTimeoutException
import javax.net.ssl.SSLHandshakeException

fun main() {
    checkScheduledReadFailures()
    val policy = ScheduledThresholdSamples
    check(policy.nodeCpu("online", 0.75) == 0.75)
    check(policy.nodeCpu("offline", 0) == null)
    check(policy.nodeCpu("", 0.5) == null)
    check(policy.nodeCpu("online", Double.NaN) == null)
    check(policy.nodeCpu("online", 1.01) == null)
    check(policy.nodeCpu("online", "0.75") == null)

    check(ScheduledNodeStateSamples().snapshot() == null)
    val nodes = ScheduledNodeStateSamples()
    nodes.observe("node", "pve1", "node/pve1", "online", 0.25)
    nodes.observe("node", "pve2", "node/pve2", "offline", 0.0)
    nodes.observe("node", "pve3", null, "unknown", 0.0)
    nodes.observe("node", "pve4", "node/pve4", "online", "not a measurement")
    check(nodes.snapshot() == ScheduledNodeState(
        listOf("pve1", "pve2", "pve3", "pve4"),
        listOf("pve2", "pve3"),
        mapOf("pve1" to 0.25),
    ))
    nodes.observe("node", "pve2", "node/pve2", "online", 0.0)
    check(nodes.snapshot() == null)

    val invalidRows = listOf(
        listOf(null, null, null, null), // Not a node object.
        listOf("qemu", "pve2", "node/pve2", "online"),
        listOf("node", 42, "node/42", "online"),
        listOf("node", " pve2 ", "node/pve2", "online"),
        listOf("node", "..", "node/..", "online"),
        listOf("node", "pve2", "node/pve1", "online"),
        listOf("node", "pve2", "node/pve2", null),
        listOf("node", "pve2", "node/pve2", false),
        listOf("node", "pve2", "node/pve2", "unrecognized"),
        listOf("node", "pve1", "node/pve1", null),
    )
    for ((type, name, id, status) in invalidRows) {
        for (badFirst in listOf(false, true)) {
            val samples = ScheduledNodeStateSamples()
            if (!badFirst) samples.observe("node", "pve1", "node/pve1", "online", 0)
            samples.observe(type, name, id, status, null)
            if (badFirst) samples.observe("node", "pve1", "node/pve1", "online", 0)
            check(samples.snapshot() == null)
        }
    }

    check(policy.guestCpu("running", 0, 0.85) == 0.85)
    check(policy.guestCpu("running", null, 0) == 0.0)
    check(policy.guestCpu("stopped", 0, 0) == null)
    check(policy.guestCpu("running", true, 0.8) == null)
    check(policy.guestCpu("running", "1", 0.8) == null)
    check(policy.guestCpu("running", false, Double.POSITIVE_INFINITY) == null)

    check(policy.storageUsage(true, "1", 20L, 100L) == 0.2)
    check(policy.storageUsage(null, null, 0, 100) == 0.0)
    check(policy.storageUsage(0, true, 0, 100) == null)
    check(policy.storageUsage(true, false, 0, 100) == null)
    check(policy.storageUsage("false", null, 0, 100) == null)
    check(policy.storageUsage(true, true, 101, 100) == null)
    check(policy.storageUsage(true, true, 0, 0) == null)
    check(policy.storageUsage(true, true, 1.5, 100) == null)

    val pve1Pools = ScheduledStorageIdentities("pve1")
    check(pve1Pools.claim("local", "pve1") == "local")
    check(pve1Pools.claim("local", null) == null)
    check(pve1Pools.claim("shared", null) == "shared")
    check(ScheduledStorageIdentities("pve2").claim("shared", "pve2") == "shared")
    check(pve1Pools.claim("other", "pve2") == null)
    check(pve1Pools.claim("other", 1) == null)
    check(pve1Pools.claim("other", " pve1 ") == null)
    for (bad in listOf(null, 42, true, "", " local", "local ", "a\nb", "x".repeat(121))) {
        check(pve1Pools.claim(bad, null) == null)
    }
    check(pve1Pools.claim("other", null) == "other")

    fun ScheduledGuestCpuSamples.sample(
        vmid: Any? = 101, kind: Any? = "qemu", node: Any? = "pve1",
        id: Any? = null, cpu: Any? = 0.9, status: Any? = "running",
    ) = observe(kind, node, vmid, id, status, null, cpu)

    val inventory = ScheduledGuestCpuSamples()
    inventory.sample(id = "qemu/101")
    inventory.sample(vmid = 102, cpu = 0.2)
    inventory.sample(kind = "lxc", node = "pve2", cpu = null)
    inventory.sample(node = "pve3", cpu = 0.2)
    check(inventory.snapshot() == mapOf("qemu:pve1:102" to 0.2))

    val duplicateFirstUnusable = ScheduledGuestCpuSamples()
    duplicateFirstUnusable.sample(status = "stopped")
    duplicateFirstUnusable.sample()
    check(duplicateFirstUnusable.snapshot()?.isEmpty() == true)

    // An inconsistent row must not vanish and make a conflicting sample unique.
    for (badSample in listOf<ScheduledGuestCpuSamples.() -> Unit>(
        { sample(node = null) }, { sample(node = " pve1") },
        { sample(node = "..") }, { sample(node = 1) },
        { sample(vmid = "101") }, { sample(vmid = 101.5) },
        { sample(vmid = Double.NaN) }, { sample(vmid = 2147483648L) },
        { sample(id = "qemu/102") }, { sample(id = "lxc/101") },
        { sample(id = 101) }, { sample(kind = "QEMU") },
    )) {
        val invalidFirst = ScheduledGuestCpuSamples()
        invalidFirst.badSample()
        invalidFirst.sample(id = "qemu/101")
        check(invalidFirst.snapshot() == null)
        val invalidLast = ScheduledGuestCpuSamples()
        invalidLast.sample()
        invalidLast.badSample()
        check(invalidLast.snapshot() == null)
    }

    val independentMetrics = ScheduledGuestCpuSamples()
    independentMetrics.sample(cpu = "0.9")
    independentMetrics.sample(vmid = 102, kind = "lxc", id = "lxc/102")
    check(independentMetrics.snapshot() == mapOf("lxc:pve1:102" to 0.9))
    checkScheduledThresholdProgress()
    println("Scheduled threshold sample and progress fixtures passed")
}


private fun checkScheduledThresholdProgress() {
    fun next(previous: ThresholdRuleRuntimeState, at: Long, fraction: Double = 0.9) =
        ScheduledThresholdProgress.advance(
            previous = previous,
            sample = fraction,
            thresholdPercent = 80,
            consecutiveSamples = 3,
            hysteresisPercent = 5,
            minimumDurationSeconds = 60,
            nowMs = at,
        )

    var state = ThresholdRuleRuntimeState(pendingSamples = 0, active = false)
    state = next(state, 1000L)
    check(next(state, 1000L) == state)
    for (second in 2L..20L) {
        state = next(state, second * 1000L)
        check(state.pendingSamples <= 3 && !state.active)
    }
    check(state.pendingSamples == 3 && state.pendingSinceMs == 1000L)
    val active = next(state, 61000L)
    check(active.active && active.pendingSamples == 0)
    check(next(active, 62000L, 0.76).active)
    check(!next(active, 62000L, 0.75).active)

    for (wasActive in listOf(false, true)) {
        val restored = ScheduledThresholdProgress.restore(11, wasActive, 1000L, 12000L)
        check(restored == ThresholdRuleRuntimeState(pendingSamples = 0, active = wasActive))
    }
    check(runCatching { ScheduledThresholdProgress.restore(-1, false, 0, 0) }.isFailure)
    check(runCatching { ScheduledThresholdProgress.restore(2, false, 20, 10) }.isFailure)
    check(ScheduledThresholdProgress.restore(2, false, 10, 20).pendingSamples == 2)

    val restarted = next(state, 10000L)
    check(restarted.pendingSamples == 1 && restarted.pendingSinceMs == 10000L)
    check(restarted.lastSampleMs == 10000L && !restarted.active)
    check(!next(next(restarted, 20000L), 69000L).active)
    check(next(next(restarted, 20000L), 70000L).active)
}

private fun checkScheduledReadFailures() {
    val evidence = listOf(
        "node_seen",
        readOptionalScheduledEvidence(onReadFailure = { "task_read_failed" }) {
            throw SocketTimeoutException("fixture")
        },
        readOptionalScheduledEvidence(onReadFailure = { "guest_cpu_read_failed" }) {
            throw SSLHandshakeException("fixture")
        },
        readOptionalScheduledEvidence(onReadFailure = { error("not reached") }) {
            "storage_seen"
        },
    )
    check(evidence == listOf("node_seen", "task_read_failed", "guest_cpu_read_failed", "storage_seen"))

    check(readOptionalScheduledEvidence(onReadFailure = { "storage_usage_read_failed" }) {
        throw IOException("invalid response")
    } == "storage_usage_read_failed")

    val stale = IllegalStateException("stale configuration")
    check(runCatching {
        readOptionalScheduledEvidence(onReadFailure = { "unexpected fallback" }) { throw stale }
    }.exceptionOrNull() === stale)
}
