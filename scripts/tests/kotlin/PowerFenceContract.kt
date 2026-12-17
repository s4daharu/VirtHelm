package com.s4daharu.virthelm

import java.security.MessageDigest

// Test-only, Android-independent candidate contract. Inputs are already
// domain-separated digests; there is no dispatch, lease, reset, or release API.
internal data class OpaquePowerTarget(val holdDigest: String, val bindingDigest: String)

internal enum class FenceObservation { CLEAR, HELD, UNAVAILABLE }
internal enum class FenceReservation { RESERVED, BLOCKED, FULL, UNAVAILABLE }

internal fun interface PowerFenceMac {
    fun sign(bytes: ByteArray): ByteArray
}

internal interface PowerFenceTransactions {
    fun readImage(): String?
    fun compareAndCommit(expected: String, next: String): Boolean
}

internal const val powerFenceImageLimit = 16 * 1024
private const val maxHolds = 32
private val hexDigest = Regex("[0-9a-f]{64}")
// Shared only by the standalone fixtures. java.util.HexFormat needs Android 34.
internal object PowerFenceHex {
    private const val digits = "0123456789abcdef"

    fun encode(bytes: ByteArray): String = buildString(bytes.size * 2) {
        for (byte in bytes) {
            val value = byte.toInt() and 0xff
            append(digits[value ushr 4])
            append(digits[value and 15])
        }
    }

    fun decode(text: String): ByteArray? {
        if (text.length % 2 != 0) return null
        return ByteArray(text.length / 2) { index ->
            val high = digits.indexOf(text[index * 2])
            val low = digits.indexOf(text[index * 2 + 1])
            if (high < 0 || low < 0) return null
            ((high shl 4) or low).toByte()
        }
    }
}

internal class PowerFenceContract(
    private val store: PowerFenceTransactions,
    private val mac: PowerFenceMac,
) {
    fun inspect(target: OpaquePowerTarget): FenceObservation {
        if (!target.isValid()) return FenceObservation.UNAVAILABLE
        val snapshot = current()?.second ?: return FenceObservation.UNAVAILABLE
        return if (snapshot.containsKey(target.holdDigest)) FenceObservation.HELD
        else FenceObservation.CLEAR
    }

    fun reserve(target: OpaquePowerTarget): FenceReservation {
        if (!target.isValid()) return FenceReservation.UNAVAILABLE
        val (before, holds) = current() ?: return FenceReservation.UNAVAILABLE
        if (holds.containsKey(target.holdDigest)) return FenceReservation.BLOCKED
        if (holds.size == maxHolds) return FenceReservation.FULL
        val next = PowerFenceSnapshot.encode(holds + (target.holdDigest to target.bindingDigest), mac)
            ?: return FenceReservation.UNAVAILABLE
        return if (runCatching { store.compareAndCommit(before, next) }.getOrDefault(false)) {
            FenceReservation.RESERVED
        } else FenceReservation.UNAVAILABLE
    }

    private fun current(): Pair<String, Map<String, String>>? = runCatching {
        val text = store.readImage() ?: return null
        val snapshot = PowerFenceSnapshot.decode(text, mac) ?: return null
        text to snapshot
    }.getOrNull()

    private fun OpaquePowerTarget.isValid(): Boolean =
        hexDigest.matches(holdDigest) && hexDigest.matches(bindingDigest)
}

internal object PowerFenceSnapshot {
    // This format is reserve-only: revision counts the committed holds. Every
    // field, including revision and the complete ordered roster, is MACed.
    private const val tag = "virthelm-power-fence-fixture-v1"
    private const val domain = "snapshot/v1\n"

    // Only the explicit disposable fixture creator calls this, never reader/reserve.
    fun testEmpty(mac: PowerFenceMac): String = checkNotNull(encode(emptyMap(), mac))

    fun encode(holds: Map<String, String>, mac: PowerFenceMac): String? {
        if (holds.size > maxHolds ||
            holds.any { (key, binding) -> !hexDigest.matches(key) || !hexDigest.matches(binding) }
        ) return null
        val data = buildString {
            append(tag).append(':').append(holds.size)
            for ((key, binding) in holds.toSortedMap()) append('\n').append(key).append(':').append(binding)
        }
        val signature = sign(data, mac) ?: return null
        return "$data\n${PowerFenceHex.encode(signature)}".takeIf { it.length <= powerFenceImageLimit }
    }

    fun decode(image: String, mac: PowerFenceMac): Map<String, String>? {
        if (image.length !in 1..powerFenceImageLimit) return null
        val lines = image.split('\n')
        if (lines.size !in 2..(maxHolds + 2) ||
            lines.first() != "$tag:${lines.size - 2}" ||
            !hexDigest.matches(lines.last())
        ) return null
        val signature = sign(image.substringBeforeLast('\n'), mac) ?: return null
        val recorded = PowerFenceHex.decode(lines.last()) ?: return null
        if (!MessageDigest.isEqual(signature, recorded)) return null
        val holds = linkedMapOf<String, String>()
        var previous = ""
        for (line in lines.subList(1, lines.lastIndex)) {
            val digest = line.substringBefore(':')
            val binding = line.substringAfter(':', "")
            if (digest <= previous || !hexDigest.matches(digest) || !hexDigest.matches(binding)) return null
            previous = digest
            holds[digest] = binding
        }
        return holds
    }

    private fun sign(payload: String, mac: PowerFenceMac): ByteArray? = runCatching {
        mac.sign((domain + payload).toByteArray(Charsets.UTF_8)).takeIf { it.size == 32 }
    }.getOrNull()
}
