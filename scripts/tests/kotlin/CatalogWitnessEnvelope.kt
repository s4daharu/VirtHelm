package com.s4daharu.virthelm

import java.security.MessageDigest

internal enum class CatalogWitnessDomain(val separator: String) {
    HOST("virthelm/catalog-migration-host-witness/v1"),
    ANDROID("virthelm/catalog-migration-android-witness/v1"),
}

/** Shared by disposable fixtures. Neither domain is a freshness authority. */
internal class CatalogWitnessEnvelope(
    private val mac: PowerFenceMac,
    private val domain: CatalogWitnessDomain,
) {
    fun encode(value: CatalogWitnessState): ByteArray? {
        fun receipt(marker: String, value: CatalogMigrationReceipt) =
            listOf(marker, value.scope, value.predecessorRevision, value.predecessorDigest,
                value.successorRevision, value.successorDigest, value.rosterDigest).joinToString(":")
        val body = when (value) {
            is CatalogWitnessState.Virgin -> listOf("v", value.scope, value.emptyDigest, value.rosterDigest)
                .joinToString(":")
            is CatalogWitnessState.Pending -> receipt("p", value.receipt)
            is CatalogWitnessState.Anchored -> receipt("a", value.receipt)
        }
        // Validate shape on the writer too, including fixed revisions, before signing.
        if (parseBody(body) != value) return null
        val tag = sign(body) ?: return null
        return "$body\n${PowerFenceHex.encode(tag)}".toByteArray(Charsets.US_ASCII)
    }

    fun decode(bytes: ByteArray): CatalogWitnessState? {
        if (bytes.size !in 1..maxBytes || bytes.any { it != 10.toByte() && it.toInt() !in 33..126 }) return null
        val text = bytes.toString(Charsets.US_ASCII)
        if (text.count { it == '\n' } != 1) return null
        val body = text.substringBefore('\n')
        val tag = text.substringAfter('\n')
        if (!hex.matches(tag)) return null
        if (!MessageDigest.isEqual(sign(body) ?: return null, PowerFenceHex.decode(tag) ?: return null)) return null
        return parseBody(body)
    }

    private fun sign(body: String): ByteArray? = runCatching {
        mac.sign("${domain.separator}\n$body".toByteArray(Charsets.US_ASCII)).takeIf { it.size == 32 }
    }.getOrNull()

    private fun parseBody(body: String): CatalogWitnessState? {
        val fields = body.split(':')
        if (fields.size == 4 && fields[0] == "v" && fields.drop(1).all(hex::matches)) {
            return CatalogWitnessState.Virgin(fields[1], fields[2], fields[3])
        }
        if (fields.size != 7 || fields[0] !in setOf("p", "a") ||
            listOf(1, 3, 5, 6).any { !hex.matches(fields[it]) } ||
            fields[2] != "0" || fields[4] != "1"
        ) return null
        val receipt = CatalogMigrationReceipt(fields[1], 0, fields[3], 1, fields[5], fields[6])
        return if (fields[0] == "p") CatalogWitnessState.Pending(receipt)
               else CatalogWitnessState.Anchored(receipt)
    }

    companion object {
        const val maxBytes = 512
        private val hex = Regex("[0-9a-f]{64}")
    }
}

internal fun catalogWitnessAllows(expected: CatalogWitnessState, next: CatalogWitnessState): Boolean =
    when (expected) {
        is CatalogWitnessState.Virgin -> next is CatalogWitnessState.Pending &&
            next.receipt.scope == expected.scope && next.receipt.predecessorRevision == 0 &&
            next.receipt.predecessorDigest == expected.emptyDigest && next.receipt.successorRevision == 1 &&
            next.receipt.rosterDigest == expected.rosterDigest
        is CatalogWitnessState.Pending -> next == CatalogWitnessState.Anchored(expected.receipt)
        is CatalogWitnessState.Anchored -> false
    }
