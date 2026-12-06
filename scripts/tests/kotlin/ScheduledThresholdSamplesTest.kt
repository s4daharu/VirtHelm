package com.s4daharu.virthelm

fun main() {
    val policy = ScheduledThresholdSamples
    check(policy.nodeCpu("online", 0.75) == 0.75)
    check(policy.nodeCpu("offline", 0) == null)
    check(policy.nodeCpu("", 0.5) == null)
    check(policy.nodeCpu("online", Double.NaN) == null)
    check(policy.nodeCpu("online", 1.01) == null)
    check(policy.nodeCpu("online", "0.75") == null)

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

    val inventory = ScheduledGuestCpuSamples()
    inventory.observe(101, "qemu:pve1:101", 0.9)
    inventory.observe(102, "qemu:pve1:102", 0.2)
    inventory.observe(101, "lxc:pve2:101", null)
    inventory.observe(101, "qemu:pve3:101", 0.2)
    check(inventory.snapshot() == mapOf("qemu:pve1:102" to 0.2))

    val duplicateFirstUnusable = ScheduledGuestCpuSamples()
    duplicateFirstUnusable.observe(101, "qemu:pve1:101", null)
    duplicateFirstUnusable.observe(101, "qemu:pve1:101", 0.9)
    check(duplicateFirstUnusable.snapshot().isEmpty())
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
