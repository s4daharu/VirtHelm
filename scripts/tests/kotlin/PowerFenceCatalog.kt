package com.s4daharu.virthelm

import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

internal class LegacyFenceProfile(
    val id: String,
    val origin: String,
    val trust: FenceTrustPolicy,
)

internal data class CatalogMigrationReceipt(
    val scope: String,
    val predecessorRevision: Int,
    val predecessorDigest: String,
    val successorRevision: Int,
    val successorDigest: String,
    val rosterDigest: String,
)

internal sealed interface CatalogWitnessState {
    data class Virgin(val scope: String, val emptyDigest: String, val rosterDigest: String) : CatalogWitnessState
    data class Pending(val receipt: CatalogMigrationReceipt) : CatalogWitnessState
    data class Anchored(val receipt: CatalogMigrationReceipt) : CatalogWitnessState
}

/** Test-harness authority backed independently from the primary SQLite slot. */
internal interface CatalogWitnessTransactions {
    fun read(): CatalogWitnessState?
    fun compareAndCommit(expected: CatalogWitnessState, next: CatalogWitnessState): Boolean
}

/** Minted by explicit synthetic first-use setup, never by a catalog lookup. */
internal class CatalogBootstrapPermit(private val scope: String, private val rosterDigest: String) {
    private val tried = AtomicBoolean()
    fun consume(scope: String, rosterDigest: String): Boolean =
        this.scope == scope && this.rosterDigest == rosterDigest && tried.compareAndSet(false, true)
}

internal sealed interface CatalogObservation {
    data object Uninitialized : CatalogObservation
    data object Unavailable : CatalogObservation
    class Committed internal constructor(
        val receipt: CatalogMigrationReceipt,
        identities: Map<String, String>,
    ) : CatalogObservation {
        private val lifetimes = identities.toMap()
        fun lifetimeForOpaqueLegacyKey(key: String): String? = lifetimes[key]
    }
}

internal data class CatalogRoster(val source: Map<String, String>, val digest: String)
internal data class CatalogEntry(val configuration: String, val lifetime: String)
internal data class CatalogImage(val revision: Int, val roster: String, val rows: Map<String, CatalogEntry>)

/** Canonical, bounded fixture codec. No production IDs or credentials are read. */
internal class FenceCatalogCodec(private val mac: PowerFenceMac, val scope: String) {
    init {
        require(hex.matches(scope))
    }

    fun emptyImage(): String = checkNotNull(encode(CatalogImage(0, emptyRoster, emptyMap())))

    fun imageDigest(image: String): String? =
        if (boundedAscii(image)) sign("image-fingerprint", image)?.hex() else null

    fun rosterDigest(rows: List<LegacyFenceProfile>): String? = review(rows)?.digest

    fun legacyKey(id: String): String? {
        // Accept only the supported historical app-generated spelling. No
        // trim, reconstruction, duplicate filtering or ID reassignment.
        if (id.length !in 17..28 || !legacy.matches(id) ||
            id.substringAfter('_').toLong() > 2_147_483_646L
        ) return null
        return sign("legacy-id", id)?.hex()
    }

    fun review(rows: List<LegacyFenceProfile>): CatalogRoster? {
        if (rows.size !in 1..maxRows) return null
        val entries = sortedMapOf<String, String>()
        for (row in rows) {
            val key = legacyKey(row.id) ?: return null
            if (key in entries || !PowerFenceBinding.isExactHttpsOrigin(row.origin)) return null
            entries[key] = sign("source-config", "$key\n${row.origin}\n${row.trust.wire}")?.hex()
                ?: return null
        }
        val canonical = entries.entries.joinToString("\n") { "${it.key}:${it.value}" }
        return CatalogRoster(entries.toMap(), sign("reviewed-roster", canonical)?.hex() ?: return null)
    }

    fun encode(image: CatalogImage): String? {
        if (!hex.matches(image.roster) || image.rows.size > maxRows ||
            !validRevision(image.revision, image.roster, image.rows.size) ||
            image.rows.values.map { it.lifetime }.toSet().size != image.rows.size
        ) return null
        val body = buildString {
            append(tag).append(':').append(scope).append(':').append(image.revision).append(':').append(image.roster)
            for ((key, value) in image.rows.toSortedMap()) {
                if (!hex.matches(key) || !hex.matches(value.configuration) ||
                    !PowerFenceBinding.isLifetimeUuid(value.lifetime)
                ) return null
                append('\n').append(key).append(':').append(value.configuration).append(':').append(value.lifetime)
            }
        }
        val signature = sign("catalog-image", body)?.hex() ?: return null
        return "$body\n$signature".takeIf(::boundedAscii)
    }

    fun decode(image: String): CatalogImage? {
        if (!boundedAscii(image)) return null
        val lines = image.split('\n')
        if (lines.size !in 2..(maxRows + 2) || !hex.matches(lines.last())) return null
        val expected = sign("catalog-image", image.substringBeforeLast('\n'))?.hex() ?: return null
        if (!MessageDigest.isEqual(expected.toByteArray(Charsets.US_ASCII), lines.last().toByteArray(Charsets.US_ASCII)))
            return null
        val header = lines.first().split(':')
        if (header.size != 4 || header[0] != tag || header[1] != scope ||
            header[2] !in setOf("0", "1") || !hex.matches(header[3])
        ) return null
        val revision = header[2].toInt()
        val roster = header[3]
        if (!validRevision(revision, roster, lines.size - 2)) return null
        val rows = linkedMapOf<String, CatalogEntry>()
        val lifetimes = mutableSetOf<String>()
        var last = ""
        for (line in lines.subList(1, lines.lastIndex)) {
            val parts = line.split(':')
            if (parts.size != 3 || parts[0] <= last || !hex.matches(parts[0]) ||
                !hex.matches(parts[1]) || !PowerFenceBinding.isLifetimeUuid(parts[2]) ||
                !lifetimes.add(parts[2])
            ) return null
            last = parts[0]
            rows[last] = CatalogEntry(parts[1], parts[2])
        }
        return CatalogImage(revision, roster, rows.toMap())
    }

    private fun sign(domain: String, input: String): ByteArray? = runCatching {
        mac.sign(("virthelm/profile-catalog-fixture/v1/$domain\n$scope\n$input")
            .toByteArray(Charsets.US_ASCII)).takeIf { it.size == 32 }?.copyOf()
    }.getOrNull()

    private fun ByteArray.hex(): String = buildString(size * 2) {
        for (byte in this@hex) {
            val unsigned = byte.toInt() and 0xff
            append(alphabet[unsigned ushr 4]).append(alphabet[unsigned and 15])
        }
    }

    private companion object {
        const val maxRows = 32
        const val tag = "virthelm-profile-catalog-fixture-v1"
        const val alphabet = "0123456789abcdef"
        val emptyRoster = "0".repeat(64)
        val hex = Regex("[0-9a-f]{64}")
        val legacy = Regex("[1-9][0-9]{14,16}_(?:0|[1-9][0-9]{0,9})")

        fun boundedAscii(text: String): Boolean =
            text.length in 1..powerFenceImageLimit && text.all { it == '\n' || it in '!'..'~' }

        fun validRevision(revision: Int, roster: String, count: Int): Boolean =
            (revision == 0 && count == 0 && roster == emptyRoster) ||
                (revision == 1 && count in 1..maxRows && roster != emptyRoster)
    }
}

/**
 * One-shot adoption precursor. An untrusted, missing or pending witness
 * cannot create storage or be recovered/retried by lookup. This contract
 * has no product interface and cannot grant command or release authority.
 */
internal class PowerFenceCatalog(
    private val sqlite: PowerFenceTransactions,
    private val witness: CatalogWitnessTransactions,
    private val codec: FenceCatalogCodec,
    private val mintLifetime: () -> UUID = UUID::randomUUID,
) {
    fun open(rows: List<LegacyFenceProfile>): CatalogObservation = runCatching {
        val reviewed = codec.review(rows) ?: return CatalogObservation.Unavailable
        val expectedEmpty = codec.emptyImage()
        val predecessor = codec.imageDigest(expectedEmpty) ?: return CatalogObservation.Unavailable
        val anchor = witness.read() ?: return CatalogObservation.Unavailable
        val stored = sqlite.readImage() ?: return CatalogObservation.Unavailable
        when (anchor) {
            is CatalogWitnessState.Virgin ->
                if (anchor == CatalogWitnessState.Virgin(codec.scope, predecessor, reviewed.digest) &&
                    stored == expectedEmpty && witness.read() == anchor
                ) CatalogObservation.Uninitialized else CatalogObservation.Unavailable
            is CatalogWitnessState.Pending -> CatalogObservation.Unavailable
            is CatalogWitnessState.Anchored -> {
                val successor = codec.imageDigest(stored) ?: return CatalogObservation.Unavailable
                val expected = CatalogMigrationReceipt(codec.scope, 0, predecessor, 1, successor, reviewed.digest)
                val parsed = codec.decode(stored) ?: return CatalogObservation.Unavailable
                if (anchor.receipt != expected || parsed.revision != 1 || parsed.roster != reviewed.digest ||
                    parsed.rows.mapValues { it.value.configuration } != reviewed.source ||
                    witness.read() != anchor || sqlite.readImage() != stored
                ) return CatalogObservation.Unavailable
                CatalogObservation.Committed(expected, parsed.rows.mapValues { it.value.lifetime })
            }
        }
    }.getOrDefault(CatalogObservation.Unavailable)

    fun initialize(rows: List<LegacyFenceProfile>, permit: CatalogBootstrapPermit): CatalogObservation = runCatching {
        val reviewed = codec.review(rows) ?: return CatalogObservation.Unavailable
        val before = codec.emptyImage()
        val predecessor = codec.imageDigest(before) ?: return CatalogObservation.Unavailable
        val priorAnchor = CatalogWitnessState.Virgin(codec.scope, predecessor, reviewed.digest)
        if (witness.read() != priorAnchor || sqlite.readImage() != before ||
            !permit.consume(codec.scope, reviewed.digest)
        ) return CatalogObservation.Unavailable
        val adopted = reviewed.source.mapValues { (_, configuration) ->
            CatalogEntry(configuration, mintLifetime().toString())
        }
        val next = codec.encode(CatalogImage(1, reviewed.digest, adopted)) ?: return CatalogObservation.Unavailable
        val successor = codec.imageDigest(next) ?: return CatalogObservation.Unavailable
        val receipt = CatalogMigrationReceipt(codec.scope, 0, predecessor, 1, successor, reviewed.digest)
        val pending = CatalogWitnessState.Pending(receipt)
        // Anchor intent is durable before touching SQLite. Any interruption in
        // either store leaves a pending/unavailable result, not virgin state.
        if (codec.review(rows)?.digest != reviewed.digest ||
            !witness.compareAndCommit(priorAnchor, pending) || witness.read() != pending ||
            !sqlite.compareAndCommit(before, next) || sqlite.readImage() != next ||
            codec.review(rows)?.digest != reviewed.digest ||
            !witness.compareAndCommit(pending, CatalogWitnessState.Anchored(receipt))
        ) return CatalogObservation.Unavailable
        // A separate exact read of both stores, not either writer's ACK alone.
        val reopened = open(rows)
        if (reopened is CatalogObservation.Committed && reopened.receipt == receipt) reopened
        else CatalogObservation.Unavailable
    }.getOrDefault(CatalogObservation.Unavailable)
}
