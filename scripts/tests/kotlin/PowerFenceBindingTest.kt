package com.s4daharu.virthelm

import java.nio.file.Files
import java.nio.file.Path
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

private const val profile = "11e703c8-69ab-4fc8-9bcd-cc97b1e5f182"
private const val otherProfile = "11e703c8-69ab-4fc8-9bcd-cc97b1e5f183"
private const val origin = "https://lab.invalid:8006"

private fun bindingMac(seed: Byte = 7): PowerFenceMac = PowerFenceMac { input ->
    Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(ByteArray(32) { seed }, "HmacSHA256"))
        doFinal(input)
    }
}

private fun PowerFenceBinding.target(
    uuid: String = profile,
    address: String = origin,
    trust: FenceTrustPolicy = FenceTrustPolicy.STRICT,
    edition: Long? = 7,
    vmid: Int = 123,
    node: String = "pve01",
    kind: FenceGuestKind = FenceGuestKind.QEMU,
    action: FencePowerAction = FencePowerAction.SHUTDOWN,
): OpaquePowerTarget? = derive(uuid, address, trust, edition, vmid, node, kind, action)

private fun runRetainedHoldScenarios(directory: Path) {
    val input = Path.of(checkNotNull(System.getenv("VIRTHELM_FENCE_TEST_SCENARIOS")))
    check(Files.size(input) in 1..512)
    val rows = Files.readAllLines(input, Charsets.US_ASCII).filterNot { it.startsWith("#") }
    check(rows.map { it.substringBefore('\t') }.toSet() ==
        setOf("lost-ack-then-rotate", "lost-ack-unavailable-then-rotate") && rows.size == 2)
    for ((index, row) in rows.withIndex()) {
        val fields = row.split('\t')
        check(fields.size == 5)
        val scenario = fields.first()
        val mac = bindingMac()
        val binding = PowerFenceBinding(mac)
        val original = checkNotNull(binding.target(edition = 7))
        val rotated = checkNotNull(binding.target(edition = 8))
        check(original.holdDigest == rotated.holdDigest && original.bindingDigest != rotated.bindingDigest)
        // Real SQLite commit, with the existing controlled lost-ACK boundary.
        val path = directory.resolve("retained-scenario-$index.db")
        val first = PowerFenceSqliteFixture.newDatabase(
            path, PowerFenceSnapshot.testEmpty(mac), FenceFixtureCut.AFTER_COMMIT,
        ).use { PowerFenceContract(it, mac).reserve(original) }
        val actual = mutableListOf(
            scenario, if (first == FenceReservation.UNAVAILABLE) "not-confirmed" else first.name.lowercase(),
        )
        if (scenario == "lost-ack-unavailable-then-rotate") {
            requireNotNull(PowerFenceSqliteFixture.openExisting(path)).use {
                // Genuine snapshot authentication failure, not a second
                // enrolled domain or an attempt to replace the fixture key.
                val unavailable = PowerFenceContract(it, bindingMac(8))
                actual += unavailable.inspect(original).name.lowercase()
                check(unavailable.reserve(original) == FenceReservation.UNAVAILABLE)
            }
        } else {
            actual += "not-exercised"
        }
        requireNotNull(PowerFenceSqliteFixture.openExisting(path)).use {
            val reopened = PowerFenceContract(it, bindingMac())
            actual += reopened.inspect(rotated).name.lowercase()
            val next = reopened.reserve(rotated)
            actual += if (next == FenceReservation.BLOCKED) "refused" else next.name.lowercase()
            check(PowerFenceSnapshot.decode(requireNotNull(it.readImage()), mac) ==
                mapOf(original.holdDigest to original.bindingDigest))
        }
        check(actual == fields) { "Retained hold scenario $scenario: observed $actual; expected $fields" }
    }
}

internal fun runPowerFenceBindingTests(directory: Path) {
    val mac = bindingMac()
    val binding = PowerFenceBinding(mac)
    val original = checkNotNull(binding.target()) { "Canonical synthetic input must produce tags." }
    // Independent Python HMAC/struct reference; no implementation helper.
    check(original.holdDigest == "b43f68dcdb35db040e5f055ce820644f110acf77a3ec0b42c2a92fb4e0068a22")
    check(original.bindingDigest == "495ac3da33cd829f7afb744ed9a6ad874d9b420979b1f8dd1d76d49b1e1ec0ee")
    check(original == PowerFenceBinding(bindingMac()).target())
    check(original != PowerFenceBinding(bindingMac(8)).target())
    check(original.holdDigest != original.bindingDigest)

    val changed = listOf(
        binding.target(edition = 8),
        binding.target(address = "https://lab.invalid:443"),
        binding.target(address = "https://other.invalid:8006"),
        binding.target(trust = FenceTrustPolicy.UNVERIFIED_PROFILE_EXCEPTION),
        binding.target(node = "pve02"),
        binding.target(kind = FenceGuestKind.LXC),
        binding.target(action = FencePowerAction.REBOOT),
        binding.target(address = "https://[2001:db8::1]:8006"),
        binding.target(address = "https://192.0.2.1:8006"),
    ).map(::checkNotNull)
    for (target in changed) {
        check(target.holdDigest == original.holdDigest)
        check(target.bindingDigest != original.bindingDigest)
    }
    check(changed.map { it.bindingDigest }.toSet().size == changed.size)
    val differentProfile = checkNotNull(binding.target(uuid = otherProfile))
    val differentVmid = checkNotNull(binding.target(vmid = 124))
    check(differentProfile.holdDigest != original.holdDigest)
    check(differentVmid.holdDigest != original.holdDigest)
    check(differentProfile.bindingDigest != original.bindingDigest)
    check(differentVmid.bindingDigest != original.bindingDigest)

    for (invalid in listOf(
        "", "https://lab.invalid", "http://lab.invalid:8006", "HTTPS://lab.invalid:8006",
        "https://Lab.invalid:8006", "https://lab.invalid.:8006", "https://lab..invalid:8006",
        "https://-lab.invalid:8006", "https://lab_.invalid:8006", "https://lab.invalid:08006",
        "https://lab.invalid:0", "https://lab.invalid:65536", "https://lab.invalid:8006/",
        "https://lab.invalid:8006/api2/json", "https://lab.invalid:8006?q=1",
        "https://lab.invalid:8006#fragment", "https://user@lab.invalid:8006",
        "https://lab.invalid:8006\n", "https://%6cab.invalid:8006",
        "https://é.invalid:8006", "https://192.0.2.01:8006", "https://3232235777:8006",
        "https://0x7f000001:8006", "https://0x7f.0.0.1:8006", "https://lab.123:8006",
        "https://192.0.2.256:8006", "https://[2001:0db8::1]:8006",
        "https://[2001:db8:0:0:0:0:0:1]:8006", "https://[fe80::1%25wlan0]:8006",
        "https://[2001:db8:::1]:8006", "https://${"q".repeat(64)}.invalid:8006",
        "https://${"q".repeat(260)}:8006",
    )) check(binding.target(address = invalid) == null) { "Rejected noncanonical origin accepted." }
    check(binding.target(address = "https://123.lab.invalid:8006") != null)
    check(binding.target(address = "https://[::1]:65535") != null)
    check(binding.target(address = "https://[::]:1") != null)
    check(binding.target(address = "https://[2001:db8::1:0:0:1]:8006") != null)
    check(binding.target(address = "https://[2001:db8:0:0:1::1]:8006") == null)
    for (uuid in listOf("", profile.uppercase(), profile.replace("-4fc8-", "-1fc8-"),
        profile.replace("-9bcd-", "-1bcd-"), "1-1-1-1-1")) {
        check(binding.target(uuid = uuid) == null)
    }
    for (node in listOf("", "Unknown", "localhost", "LOCALHOST", "pve01 ", "n/1",
        "x".repeat(65), "pve\n")) check(binding.target(node = node) == null)
    for (vmid in listOf(-1, 0, 99, 1_000_000_000)) check(binding.target(vmid = vmid) == null)
    for (edition in listOf(null, Long.MIN_VALUE, -1, 0)) check(binding.target(edition = edition) == null)
    check(PowerFenceBinding(PowerFenceMac { error("Unavailable test HMAC") }).target() == null)
    check(PowerFenceBinding(PowerFenceMac { ByteArray(31) }).target() == null)
    check(PowerFenceBinding(PowerFenceMac { ByteArray(33) }).target() == null)
    var invalidCalls = 0
    check(PowerFenceBinding(PowerFenceMac {
        invalidCalls++
        ByteArray(32)
    }).target(address = "http://lab.invalid:8006") == null)
    check(invalidCalls == 0)

    val database = directory.resolve("credential-binding-fence.db")
    PowerFenceSqliteFixture.newDatabase(database, PowerFenceSnapshot.testEmpty(mac)).use {
        check(PowerFenceContract(it, mac).reserve(original) == FenceReservation.RESERVED)
    }
    requireNotNull(PowerFenceSqliteFixture.openExisting(database)).use {
        val reopened = PowerFenceContract(it, bindingMac())
        check(reopened.inspect(original) == FenceObservation.HELD)
        for (target in changed) {
            check(reopened.inspect(target) == FenceObservation.HELD)
            check(reopened.reserve(target) == FenceReservation.BLOCKED)
        }
        check(reopened.inspect(differentProfile) == FenceObservation.CLEAR)
        check(reopened.inspect(differentVmid) == FenceObservation.CLEAR)
        val image = checkNotNull(it.readImage())
        check(PowerFenceSnapshot.decode(image, mac) == mapOf(original.holdDigest to original.bindingDigest))
        check(listOf(profile, origin, "pve01", "SHUTDOWN").none(image::contains))
    }
    runRetainedHoldScenarios(directory)
    println("Power fence binding: canonical tags, hold/config separation, and holds across real SQLite reopen passed.")
}
