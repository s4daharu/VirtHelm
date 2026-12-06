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
    println("Scheduled threshold sample fixtures passed")
}
