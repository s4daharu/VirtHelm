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
    checkTaskEvidence()
    println("Scheduled task identity and completion fixtures passed")
}

private fun checkTaskEvidence() {
    val now = 1_800_000_000L
    fun parse(status: Any?, exit: Any?, time: Any?) =
        ScheduledTaskEvidence.parse(status, exit, time, now)

    check(parse("RUNNING", null, null) == ScheduledTaskEvidence(false, null))
    check(parse("OK", null, null) == ScheduledTaskEvidence(false, null))
    check(parse("OK", null, now.toInt()) == ScheduledTaskEvidence(false, now))
    check(parse("stopped", "OK", now) == ScheduledTaskEvidence(false, now))
    check(parse("error", null, now - 1) == ScheduledTaskEvidence(true, now - 1))
    check(parse("stopped", "error", now) == ScheduledTaskEvidence(true, now))
    for (status in listOf(null, "", "unknown", "stopped", 7, false)) {
        check(parse(status, null, now) == null)
    }
    for (time in listOf(now + 1, Long.MAX_VALUE, 0, -1, now.toDouble(), now.toString())) {
        check(parse("OK", null, time) == null)
        check(parse("error", null, time) == null)
    }
    check(parse("error", null, null) == null)
    check(parse("stopped", "unknown", now) == null)
    check(parse("stopped", true, now) == null)
    check(parse("OK", "error", now) == null)
    check(parse("error", "OK", now) == null)
    check(parse("error", "different error", now) == null)
    check(parse("stopped", "RUNNING", now) == null)
    check(parse("error", "error", now) == ScheduledTaskEvidence(true, now))
    check(parse("ok", "OK", now) == ScheduledTaskEvidence(false, now))
}
