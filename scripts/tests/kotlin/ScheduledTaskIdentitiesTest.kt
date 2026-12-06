package com.s4daharu.virthelm

fun main() {
    val window = ScheduledTaskIdentities("pve1")
    val first = "UPID:pve1:1:2:3:vzdump:101:test@pve:"
    val next = "UPID:pve1:1:2:4:worker::test@pve:"
    check(window.claim(first, "pve1") == first)
    check(window.claim(first, null) == null)
    check(window.claim(first.replace("pve1", "pve2"), "pve1") == null)
    check(window.claim(next, "pve2") == null)
    check(window.claim(next, 1) == null)
    check(window.claim(next, null) == next)
    check(window.claim(next.replace(":1:", ":not-hex:"), null) == null)
    check(window.claim(next.trimEnd(':'), null) == null)
    check(window.claim(next.replace("worker", "work er"), null) == null)
    check(window.claim(next.replace("worker", "w".repeat(512)), null) == null)
    check(window.claim(null, null) == null)

    val bounded = ScheduledTaskIdentities("pve1")
    repeat(ScheduledTaskIdentities.MAX_ROWS) { index ->
        val upid = "UPID:pve1:1:2:${index.toString(16)}:worker::test@pve:"
        check(bounded.claim(upid, "pve1") == upid)
    }
    check(bounded.claim("UPID:pve1:1:2:ff:worker::test@pve:", "pve1") == null)
    println("Scheduled task identity fixtures passed")
}
