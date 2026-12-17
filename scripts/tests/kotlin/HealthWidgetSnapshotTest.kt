package com.s4daharu.virthelm

fun main() {
    val now = 1778000000000L
    val sinceBoot = 300000L
    val raw = mapOf<String, Any>(
        "observedAtMs" to now - 10000,
        "onlineNodes" to 3,
        "totalNodes" to 4,
        "runningGuests" to 9,
        "totalGuests" to 11,
    )
    val snapshot = checkNotNull(HealthWidgetSnapshot.parse(raw, now, sinceBoot))
    check(snapshot.onlineNodes == 3 && snapshot.totalNodes == 4)
    check(snapshot.runningGuests == 9 && snapshot.totalGuests == 11)
    val remaining = HealthWidgetSnapshot.LIFETIME_MS - 10000
    check(snapshot.remainingMs(now, sinceBoot) == remaining)
    check(snapshot.remainingMs(now, sinceBoot + remaining) == 0L)
    check(snapshot.remainingMs(now + remaining, sinceBoot) == 0L)
    check(snapshot.remainingMs(now - 10001, sinceBoot) == 0L)
    check(snapshot.remainingMs(now, 1L) == 0L)
    check(HealthWidgetSnapshot.parse(raw - "onlineNodes", now, sinceBoot) == null)
    for (invalid in listOf(
        "profile" to "private",
        "runningGuests" to 12,
        "runningGuests" to 0.5,
        "runningGuests" to -1,
        "totalGuests" to 100001,
        "totalNodes" to 0,
        "totalNodes" to 2049,
        "onlineNodes" to 5,
        "observedAtMs" to -1L,
        "observedAtMs" to now + 1,
        "observedAtMs" to now - HealthWidgetSnapshot.LIFETIME_MS,
        "observedAtMs" to now - 120000,
    )) {
        check(HealthWidgetSnapshot.parse(raw + invalid, now, sinceBoot) == null)
    }
    println("Health widget privacy, count and expiry fixtures passed.")
}
