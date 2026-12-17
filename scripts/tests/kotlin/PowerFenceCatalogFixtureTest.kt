package com.s4daharu.virthelm

import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.nio.file.StandardOpenOption.CREATE_NEW
import java.nio.file.StandardOpenOption.READ
import java.nio.file.StandardOpenOption.WRITE
import java.security.MessageDigest
import java.util.UUID
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

private fun catalogFixtureMac(seed: Byte): PowerFenceMac = PowerFenceMac {
    Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(ByteArray(32) { seed }, "HmacSHA256"))
        doFinal(it)
    }
}

private fun CatalogWitnessState.wire(): String {
    fun receipt(marker: String, value: CatalogMigrationReceipt): String =
        listOf(marker, value.scope, value.predecessorRevision, value.predecessorDigest,
            value.successorRevision, value.successorDigest, value.rosterDigest).joinToString(":")
    return when (this) {
        is CatalogWitnessState.Virgin -> listOf("v", scope, emptyDigest, rosterDigest).joinToString(":")
        is CatalogWitnessState.Pending -> receipt("p", receipt)
        is CatalogWitnessState.Anchored -> receipt("a", receipt)
    }
}

private fun parseHostWitness(body: String): CatalogWitnessState? {
    val fields = body.split(':')
    val hex = Regex("[0-9a-f]{64}")
    if (fields.size == 4 && fields.first() == "v" && fields.drop(1).all(hex::matches)) {
        return CatalogWitnessState.Virgin(fields[1], fields[2], fields[3])
    }
    if (fields.size != 7 || fields[0] !in setOf("p", "a") ||
        listOf(1, 3, 5, 6).any { !hex.matches(fields[it]) } ||
        fields[2] != "0" || fields[4] != "1") return null
    val receipt = CatalogMigrationReceipt(fields[1], 0, fields[3], 1, fields[5], fields[6])
    return if (fields[0] == "p") CatalogWitnessState.Pending(receipt)
           else CatalogWitnessState.Anchored(receipt)
}

/**
 * Host-test witness only. It has its own file, MAC domain and test key, outside
 * SQLite. Both files remain in the disposable harness and share the same host
 * failure/rollback domain: this does not prove independent rollback protection.
 */
private class HostCatalogWitness(
    private val path: Path,
    private val mac: PowerFenceMac,
) : CatalogWitnessTransactions {
    private val lock = path.resolveSibling("${path.fileName}.lock")
    var refuseFinalBeforeCommit = false
    var loseFinalAcknowledgement = false

    private fun signature(body: String): ByteArray =
        mac.sign(("virthelm/catalog-migration-host-witness/v1\n" + body).toByteArray(Charsets.US_ASCII))

    private fun encode(value: CatalogWitnessState): ByteArray {
        val body = value.wire()
        val hex = java.util.HexFormat.of().formatHex(signature(body))
        return "$body\n$hex".toByteArray(Charsets.US_ASCII)
    }

    override fun read(): CatalogWitnessState? = runCatching {
        if (!Files.isRegularFile(path, NOFOLLOW_LINKS)) return null
        val bytes = Files.newInputStream(path, READ, NOFOLLOW_LINKS).use { it.readNBytes(513) }
        if (bytes.size !in 1..512 || bytes.any { it != 10.toByte() && it.toInt() !in 33..126 }) return null
        val text = bytes.toString(Charsets.US_ASCII)
        if (text.count { it == '\n' } != 1) return null
        val body = text.substringBefore('\n')
        val tag = text.substringAfter('\n')
        if (!Regex("[0-9a-f]{64}").matches(tag) ||
            !MessageDigest.isEqual(signature(body), java.util.HexFormat.of().parseHex(tag))) return null
        parseHostWitness(body)
    }.getOrNull()

    fun provisionVirgin(value: CatalogWitnessState.Virgin) {
        Files.createFile(lock)
        durableCreate(path, encode(value))
        syncDirectory()
    }

    private fun allowedTransition(expected: CatalogWitnessState, next: CatalogWitnessState): Boolean =
        when (expected) {
            is CatalogWitnessState.Virgin -> next is CatalogWitnessState.Pending &&
                next.receipt.scope == expected.scope && next.receipt.predecessorRevision == 0 &&
                next.receipt.predecessorDigest == expected.emptyDigest && next.receipt.successorRevision == 1 &&
                next.receipt.rosterDigest == expected.rosterDigest
            is CatalogWitnessState.Pending -> next == CatalogWitnessState.Anchored(expected.receipt)
            is CatalogWitnessState.Anchored -> false
        }

    override fun compareAndCommit(expected: CatalogWitnessState, next: CatalogWitnessState): Boolean =
        runCatching {
            if (!allowedTransition(expected, next) || !Files.isRegularFile(lock, NOFOLLOW_LINKS)) return false
            FileChannel.open(lock, WRITE).use { channel ->
                channel.lock().use {
                    if (read() != expected) return false
                    if (next is CatalogWitnessState.Anchored && refuseFinalBeforeCommit) return false
                    val pending = path.resolveSibling("${path.fileName}.next")
                    durableCreate(pending, encode(next))
                    // Failure does not remove a potentially committed checkpoint.
                    Files.move(pending, path, ATOMIC_MOVE, REPLACE_EXISTING)
                    syncDirectory()
                    if (next is CatalogWitnessState.Anchored && loseFinalAcknowledgement) return false
                    read() == next
                }
            }
        }.getOrDefault(false)

    private fun durableCreate(file: Path, content: ByteArray) {
        FileChannel.open(file, CREATE_NEW, WRITE).use { channel ->
            val buffer = ByteBuffer.wrap(content)
            while (buffer.hasRemaining()) if (channel.write(buffer) <= 0) throw IOException("No progress")
            channel.force(true)
        }
    }

    private fun syncDirectory() {
        FileChannel.open(path.parent, READ).use { it.force(true) }
    }
}

private const val legacyA = "1797531200000000_416"
private const val legacyB = "1797531200000001_222"
private const val aOrigin = "https://saved-a.invalid:8006"
private const val bOrigin = "https://saved-b.invalid:443"
private val fixtureRows = listOf(
    LegacyFenceProfile(legacyA, aOrigin, FenceTrustPolicy.STRICT),
    LegacyFenceProfile(legacyB, bOrigin, FenceTrustPolicy.STRICT),
)

private class CatalogCase(parent: Path, name: String, scope: String = "c".repeat(64)) {
    val directory = Files.createDirectory(parent.resolve("catalog-$name"))
    val db = directory.resolve("catalog.db")
    val witnessFile = directory.resolve("witness")
    val witness = HostCatalogWitness(witnessFile, catalogFixtureMac(31))
    val codec = FenceCatalogCodec(catalogFixtureMac(12), scope)
    val source = checkNotNull(codec.rosterDigest(fixtureRows))
    val permit = CatalogBootstrapPermit(scope, source)
    fun virgin(cut: FenceFixtureCut = FenceFixtureCut.NONE): PowerFenceSqliteFixture {
        witness.provisionVirgin(CatalogWitnessState.Virgin(
            codec.scope, checkNotNull(codec.imageDigest(codec.emptyImage())), source,
        ))
        return PowerFenceSqliteFixture.newDatabase(db, codec.emptyImage(), cut)
    }

    fun open(storage: PowerFenceTransactions = object : PowerFenceTransactions {
        override fun readImage(): String? = null
        override fun compareAndCommit(expected: String, next: String): Boolean =
            error("Lookup cannot create storage")
    }): CatalogObservation = PowerFenceCatalog(storage, witness, codec).open(fixtureRows)
}

internal fun runPowerFenceCatalogTests(directory: Path) {
    val valid = CatalogCase(directory, "valid")
    val receipt = valid.virgin().use { db ->
        val catalog = PowerFenceCatalog(db, valid.witness, valid.codec)
        check(catalog.open(fixtureRows) == CatalogObservation.Uninitialized) {
            "An explicit signed virgin witness and exact primary must be recognizable"
        }
        check(catalog.initialize(fixtureRows + fixtureRows.first(), valid.permit) == CatalogObservation.Unavailable)
        val edited = listOf(LegacyFenceProfile(legacyA, "https://edited.invalid:8006", FenceTrustPolicy.STRICT),
            fixtureRows.last())
        check(catalog.initialize(edited, valid.permit) == CatalogObservation.Unavailable)
        val changedTrust = listOf(LegacyFenceProfile(legacyA, aOrigin, FenceTrustPolicy.UNVERIFIED_PROFILE_EXCEPTION),
            fixtureRows.last())
        check(catalog.initialize(changedTrust, valid.permit) == CatalogObservation.Unavailable)
        check(catalog.initialize(fixtureRows, CatalogBootstrapPermit("b".repeat(64), valid.source)) ==
            CatalogObservation.Unavailable)
        check(catalog.open(fixtureRows) == CatalogObservation.Uninitialized)
        val committed = catalog.initialize(fixtureRows.reversed(), valid.permit) as CatalogObservation.Committed
        check(committed.receipt.scope == valid.codec.scope &&
            committed.receipt.predecessorRevision == 0 && committed.receipt.successorRevision == 1 &&
            committed.receipt.predecessorDigest == valid.codec.imageDigest(valid.codec.emptyImage()) &&
            committed.receipt.successorDigest == valid.codec.imageDigest(checkNotNull(db.readImage())) &&
            committed.receipt.rosterDigest == valid.source)
        check(catalog.initialize(fixtureRows, valid.permit) == CatalogObservation.Unavailable)
        check(catalog.open(edited) == CatalogObservation.Unavailable)
        check(catalog.open(changedTrust) == CatalogObservation.Unavailable)
        val newLegacyId = listOf(
            LegacyFenceProfile("1797531200000000_417", aOrigin, FenceTrustPolicy.STRICT),
            fixtureRows.last(),
        )
        check(catalog.open(newLegacyId) == CatalogObservation.Unavailable)
        val image = checkNotNull(db.readImage())
        check(listOf(legacyA, legacyB, aOrigin, bOrigin).none(image::contains))
        committed.receipt
    }
    requireNotNull(PowerFenceSqliteFixture.openExisting(valid.db)).use { db ->
        val freshWitnessHandle = HostCatalogWitness(valid.witnessFile, catalogFixtureMac(31))
        val freshCodec = FenceCatalogCodec(catalogFixtureMac(12), valid.codec.scope)
        val reopened = PowerFenceCatalog(db, freshWitnessHandle, freshCodec).open(fixtureRows) as CatalogObservation.Committed
        check(reopened.receipt == receipt)
        val first = checkNotNull(reopened.lifetimeForOpaqueLegacyKey(checkNotNull(freshCodec.legacyKey(legacyA))))
        val second = checkNotNull(reopened.lifetimeForOpaqueLegacyKey(checkNotNull(freshCodec.legacyKey(legacyB))))
        check(first != second)
        val binding = PowerFenceBinding(catalogFixtureMac(51))
        fun hold(uuid: String, edition: Long) = checkNotNull(binding.derive(
            uuid, aOrigin, FenceTrustPolicy.STRICT, edition, 123, "pve1",
            FenceGuestKind.QEMU, FencePowerAction.SHUTDOWN,
        ))
        check(hold(first, 1).holdDigest == hold(first, 2).holdDigest)
        check(hold(first, 1).bindingDigest != hold(first, 2).bindingDigest)
        check(hold(first, 1).holdDigest != hold(second, 1).holdDigest)
        val initializedWitness = valid.witness.read() as CatalogWitnessState.Anchored
        val oldWitness = CatalogWitnessState.Virgin(freshCodec.scope, receipt.predecessorDigest, valid.source)
        check(!valid.witness.compareAndCommit(initializedWitness, oldWitness)) {
            "Witness API must not republish an initialized state as virgin."
        }
        val image = checkNotNull(db.readImage())
        check(db.replaceForFixture(freshCodec.emptyImage()))
        check(PowerFenceCatalog(db, freshWitnessHandle, freshCodec).open(fixtureRows) ==
            CatalogObservation.Unavailable)
        // Test-only fault cleanup. The candidate does not repair a catalog.
        check(db.replaceForFixture(image))
        check(PowerFenceCatalog(db, HostCatalogWitness(valid.witnessFile, catalogFixtureMac(32)), freshCodec)
            .open(fixtureRows) == CatalogObservation.Unavailable)
        check(PowerFenceCatalog(db, freshWitnessHandle, FenceCatalogCodec(catalogFixtureMac(13), valid.codec.scope))
            .open(fixtureRows) == CatalogObservation.Unavailable)
    }
    Files.delete(valid.db)
    check(valid.open() == CatalogObservation.Unavailable && Files.notExists(valid.db))
    check(valid.witness.read() is CatalogWitnessState.Anchored)
    Files.delete(valid.witnessFile)
    check(valid.open() == CatalogObservation.Unavailable && Files.notExists(valid.witnessFile))

    val changedDuringReview = CatalogCase(directory, "edited-at-mint")
    changedDuringReview.virgin().use { storage ->
        val mutableRows = fixtureRows.toMutableList()
        val catalog = PowerFenceCatalog(storage, changedDuringReview.witness, changedDuringReview.codec) {
            mutableRows[0] = LegacyFenceProfile(legacyA, "https://new-config.invalid:8006", FenceTrustPolicy.STRICT)
            UUID.randomUUID()
        }
        check(catalog.initialize(mutableRows, changedDuringReview.permit) == CatalogObservation.Unavailable)
        check(changedDuringReview.witness.read() is CatalogWitnessState.Virgin) {
            "A roster edited before committing must not arm the migration."
        }
        check(storage.readImage() == changedDuringReview.codec.emptyImage())
    }

    for (cut in listOf(FenceFixtureCut.BEFORE_COMMIT, FenceFixtureCut.AFTER_COMMIT)) {
        val broken = CatalogCase(directory, cut.name.lowercase())
        broken.virgin(cut).use {
            val catalog = PowerFenceCatalog(it, broken.witness, broken.codec)
            check(catalog.initialize(fixtureRows, broken.permit) == CatalogObservation.Unavailable)
        }
        val pending = broken.witness.read() as CatalogWitnessState.Pending
        requireNotNull(PowerFenceSqliteFixture.openExisting(broken.db)).use { reopened ->
            val digest = broken.codec.imageDigest(checkNotNull(reopened.readImage()))
            val expected = if (cut == FenceFixtureCut.BEFORE_COMMIT) pending.receipt.predecessorDigest
                           else pending.receipt.successorDigest
            check(digest == expected)
            val catalog = PowerFenceCatalog(reopened, broken.witness, broken.codec)
            check(catalog.open(fixtureRows) == CatalogObservation.Unavailable)
            check(catalog.initialize(fixtureRows, CatalogBootstrapPermit(broken.codec.scope, broken.source)) ==
                CatalogObservation.Unavailable)
            check(broken.witness.read() == pending)
        }
    }

    val corrupt = CatalogCase(directory, "corrupt")
    corrupt.virgin().use {
        check(PowerFenceCatalog(it, corrupt.witness, corrupt.codec)
            .initialize(fixtureRows, corrupt.permit) is CatalogObservation.Committed)
        val originalWitness = Files.readString(corrupt.witnessFile)
        Files.writeString(corrupt.witnessFile, originalWitness.replaceFirst("a:", "v:"))
        check(corrupt.open(it) == CatalogObservation.Unavailable)
        val altered = checkNotNull(it.readImage()).replaceFirst(corrupt.codec.scope, "d".repeat(64))
        check(it.replaceForFixture(altered))
        Files.writeString(corrupt.witnessFile, originalWitness)
        check(corrupt.open(it) == CatalogObservation.Unavailable)
    }

    val missingVirgin = CatalogCase(directory, "virgin-no-primary")
    missingVirgin.virgin().close()
    Files.delete(missingVirgin.db)
    check(missingVirgin.open() == CatalogObservation.Unavailable)
    check(missingVirgin.witness.read() is CatalogWitnessState.Virgin)

    val refusesAnchor = CatalogCase(directory, "no-final")
    refusesAnchor.virgin().use {
        refusesAnchor.witness.refuseFinalBeforeCommit = true
        val catalog = PowerFenceCatalog(it, refusesAnchor.witness, refusesAnchor.codec)
        check(catalog.initialize(fixtureRows, refusesAnchor.permit) == CatalogObservation.Unavailable)
        check(refusesAnchor.witness.read() is CatalogWitnessState.Pending)
        check(catalog.open(fixtureRows) == CatalogObservation.Unavailable)
    }
    val lostFinal = CatalogCase(directory, "lost-final")
    lostFinal.virgin().use {
        lostFinal.witness.loseFinalAcknowledgement = true
        check(PowerFenceCatalog(it, lostFinal.witness, lostFinal.codec)
            .initialize(fixtureRows, lostFinal.permit) == CatalogObservation.Unavailable)
        check(lostFinal.witness.read() is CatalogWitnessState.Anchored)
    }
    requireNotNull(PowerFenceSqliteFixture.openExisting(lostFinal.db)).use {
        check(lostFinal.open(it) is CatalogObservation.Committed)
    }
    println("Catalog fixture: authenticated first use, exact roster, real SQLite and separate witness failure/reopen passed.")
}
