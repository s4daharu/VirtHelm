package com.s4daharu.virthelm

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.util.UUID

internal enum class FenceTrustPolicy(val wire: Int) {
    STRICT(1), UNVERIFIED_PROFILE_EXCEPTION(2),
}

internal enum class FenceGuestKind(val wire: Int) { QEMU(1), LXC(2) }
internal enum class FencePowerAction(val wire: Int) { START(1), SHUTDOWN(2), REBOOT(3), STOP(4) }

/**
 * Test-only derivation for the reserve-only fence. No input attests server
 * identity, credential edition, an unlocked device or command authority.
 * The provider owns the key; this type sees only its fixed-size MAC output.
 */
internal class PowerFenceBinding(private val mac: PowerFenceMac) {
    fun derive(
        lifetimeUuid: String,
        httpsOrigin: String,
        trust: FenceTrustPolicy,
        committedEdition: Long?,
        vmid: Int,
        node: String,
        kind: FenceGuestKind,
        action: FencePowerAction,
    ): OpaquePowerTarget? {
        if (!isLifetimeUuid(lifetimeUuid) ||
            !isExactHttpsOrigin(httpsOrigin) || committedEdition == null || committedEdition < 1 ||
            vmid !in 100..999_999_999 || node.length !in 1..64 || !nodePattern.matches(node) ||
            node == "Unknown" || node.equals("localhost", ignoreCase = true)
        ) return null

        val uuid = UUID.fromString(lifetimeUuid)
        val lifetime = digest("lifetime") {
            writeLong(uuid.mostSignificantBits)
            writeLong(uuid.leastSignificantBits)
        } ?: return null
        // Neither a changed credential/configuration nor a moved or reused
        // guest identity can create a fresh hold for this profile + VMID.
        val hold = digest("hold") {
            write(lifetime)
            writeInt(vmid)
        } ?: return null
        val configuration = digest("configuration") {
            write(lifetime)
            writeAscii(httpsOrigin)
            writeByte(trust.wire)
            writeLong(committedEdition)
        } ?: return null
        val binding = digest("target") {
            write(configuration)
            writeInt(vmid)
            writeAscii(node)
            writeByte(kind.wire)
            writeByte(action.wire)
        } ?: return null
        return OpaquePowerTarget(hold.toLowerHex(), binding.toLowerHex())
    }

    private fun digest(domain: String, fields: DataOutputStream.() -> Unit): ByteArray? = runCatching {
        val bytes = ByteArrayOutputStream()
        DataOutputStream(bytes).use { out ->
            out.write((domainPrefix + domain).toByteArray(Charsets.US_ASCII))
            out.writeByte(0)
            out.fields()
        }
        mac.sign(bytes.toByteArray()).takeIf { it.size == 32 }?.copyOf()
    }.getOrNull()

    private fun DataOutputStream.writeAscii(value: String) {
        val bytes = value.toByteArray(Charsets.US_ASCII)
        // Exact ASCII input is pre-validated. Fields are length-prefixed;
        // UUID words, VMID, policy enum and edition have fixed widths.
        writeShort(bytes.size)
        write(bytes)
    }

    private fun ByteArray.toLowerHex(): String = buildString(size * 2) {
        for (byte in this@toLowerHex) {
            val unsigned = byte.toInt() and 0xff
            append(hex[unsigned ushr 4])
            append(hex[unsigned and 0x0f])
        }
    }

    internal companion object {
        private const val hex = "0123456789abcdef"
        private const val domainPrefix = "virthelm.power-fence.binding.v1/"
        private const val https = "https://"
        private const val maxOriginLength = 267 // scheme + 253 ASCII host bytes + ':' + 5 port digits
        private val uuidPattern =
            Regex("[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}")
        private val nodePattern = Regex("[A-Za-z0-9][A-Za-z0-9_.-]{0,63}")
        private val hostLabelPattern = Regex("[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?")
        private val authorityPattern =
            Regex("(?:[a-z0-9][a-z0-9.-]{0,252}|\\[[0-9a-f:]{2,39}\\]):[1-9][0-9]{0,4}")

        fun isLifetimeUuid(value: String): Boolean =
            value.length == 36 && uuidPattern.matches(value)

        fun isExactHttpsOrigin(value: String): Boolean {
            if (value.length !in 1..maxOriginLength || !value.startsWith(https)) return false
            val authority = value.substring(https.length)
            if (!authorityPattern.matches(authority)) return false
            val separator = authority.lastIndexOf(':')
            val port = authority.substring(separator + 1).toInt()
            if (port > 65535) return false
            val host = authority.substring(0, separator)
            if (host.startsWith('[')) {
                return canonicalIpv6(host.substring(1, host.length - 1))
            }
            val labels = host.split('.')
            if (labels.any { !hostLabelPattern.matches(it) }) return false
            // Reject browser-asymmetric alternate IPv4 spellings. DNS
            // hostnames are lexical only: nothing here performs resolution.
            if (labels.all { label -> label.all { it in '0'..'9' } }) {
                return labels.size == 4 && labels.all { octet ->
                    octet.length <= 3 &&
                        (octet.length == 1 || !octet.startsWith('0')) &&
                        octet.toInt() <= 255
                }
            }
            // The supported DNS spelling has an alphabetic final label.
            // Numeric or hexadecimal-final authorities are ambiguous with
            // legacy IPv4 parsers; they are never mapped to another origin.
            return labels.last().first() in 'a'..'z'
        }

        // Pure lexical IPv6 parsing. Do not use InetAddress, which may consult
        // network or platform resolver policy. Only the lowercase shortest
        // spelling, compressing the leftmost longest zero run, is accepted.
        // Embedded dotted addresses and scope/zone suffixes are unsupported.
        private fun canonicalIpv6(host: String): Boolean {
            val halves = host.split("::", limit = 3)
            if (halves.size > 2) return false
            fun groups(part: String): List<Int>? {
                if (part.isEmpty()) return emptyList()
                return part.split(':').map { group ->
                    if (group.length !in 1..4) return null
                    group.toIntOrNull(16) ?: return null
                }
            }
            val left = groups(halves.first()) ?: return false
            val words = if (halves.size == 1) {
                if (left.size != 8) return false
                left
            } else {
                val right = groups(halves.last()) ?: return false
                val zeros = 8 - left.size - right.size
                if (zeros <= 0) return false
                left + List(zeros) { 0 } + right
            }
            var bestStart = 0
            var bestCount = 0
            var cursor = 0
            while (cursor < words.size) {
                if (words[cursor] != 0) {
                    cursor++
                    continue
                }
                val start = cursor
                while (cursor < words.size && words[cursor] == 0) cursor++
                if (cursor - start > bestCount) {
                    bestStart = start
                    bestCount = cursor - start
                }
            }
            fun format(groups: List<Int>) = groups.joinToString(":") { it.toString(16) }
            val canonical = if (bestCount < 2) format(words) else {
                format(words.take(bestStart)) + "::" + format(words.drop(bestStart + bestCount))
            }
            return host == canonical
        }
    }
}
