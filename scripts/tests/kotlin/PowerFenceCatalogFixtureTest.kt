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
import java.util.UUID
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

private fun catalogFixtureMac(seed: Byte): PowerFenceMac = PowerFenceMac {
    Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(ByteArray(32) { seed }, "HmacSHA256"))
        doFinal(it)
    }
}

/**
 * Host-test witness only. It has its own file, MAC domain and test key, outside
 * SQLite. Both files remain in the disposable harness and share the same host
 * failure/rollback domain: this does not prove independent rollback protection.
 */
private class HostCatalogWitness(
    private val path: Path,
    mac: PowerFenceMac,
) : CatalogWitnessTransactions {
    private val lock = path.resolveSibling("${path.fileName}.lock")
    var refuseFinalBeforeCommit = false
    var loseFinalAcknowledgement = false

    private val envelope = CatalogWitnessEnvelope(mac, CatalogWitnessDomain.HOST)

    override fun read(): CatalogWitnessState? = runCatching {
        if (!Files.isRegularFile(path, NOFOLLOW_LINKS)) return null
        val bytes = Files.newInputStream(path, READ, NOFOLLOW_LINKS).use {
            it.readNBytes(CatalogWitnessEnvelope.maxBytes + 1)
        }
        envelope.decode(bytes)
    }.getOrNull()

    fun provisionVirgin(value: CatalogWitnessState.Virgin) {
        Files.createFile(lock)
        durableCreate(path, checkNotNull(envelope.encode(value)))
        syncDirectory()
    }

    override fun compareAndCommit(expected: CatalogWitnessState, next: CatalogWitnessState): Boolean =
        runCatching {
            if (!catalogWitnessAllows(expected, next) || !Files.isRegularFile(lock, NOFOLLOW_LINKS)) return false
            FileChannel.open(lock, WRITE).use { channel ->
                channel.lock().use {
                    if (read() != expected) return false
                    if (next is CatalogWitnessState.Anchored && refuseFinalBeforeCommit) return false
                    val pending = path.resolveSibling("${path.fileName}.next")
                    durableCreate(pending, checkNotNull(envelope.encode(next)))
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

private fun checkWitnessEnvelope() {
    val android = CatalogWitnessEnvelope(catalogFixtureMac(61), CatalogWitnessDomain.ANDROID)
    val host = CatalogWitnessEnvelope(catalogFixtureMac(61), CatalogWitnessDomain.HOST)
    val scope = "a".repeat(64)
    val before = "b".repeat(64)
    val roster = "c".repeat(64)
    val next = "d".repeat(64)
    val virgin = CatalogWitnessState.Virgin(scope, before, roster)
    val golden = ("v:$scope:$before:$roster\n" +
        "8b963ed8ce2a753c2a65098ca8da605a3c07e27abe15c32ab615101e1337708e").toByteArray()
    check(android.decode(golden) == virgin) { "Android witness must authenticate the canonical domain golden" }
    check(android.encode(virgin)?.contentEquals(golden) == true)
    check(host.decode(golden) == null)
    check(CatalogWitnessEnvelope(catalogFixtureMac(62), CatalogWitnessDomain.ANDROID).decode(golden) == null)
    check(android.decode(golden + byteArrayOf(10)) == null)
    check(android.decode(ByteArray(CatalogWitnessEnvelope.maxBytes + 1)) == null)
    fun signedBody(body: String): ByteArray =
        "$body\n${java.util.HexFormat.of().formatHex(catalogFixtureMac(61).sign(
            "virthelm/catalog-migration-android-witness/v1\n$body".toByteArray(Charsets.US_ASCII)))}".toByteArray()
    check(android.decode(signedBody("a:$scope:00:$before:1:$next:$roster")) == null)
    check(android.decode(signedBody("p:$scope:0:$before:2:$next:$roster")) == null)
    val receipt = CatalogMigrationReceipt(scope, 0, before, 1, next, roster)
    val pending = CatalogWitnessState.Pending(receipt)
    val anchored = CatalogWitnessState.Anchored(receipt)
    check(android.decode(checkNotNull(android.encode(anchored))) == anchored)
    check(catalogWitnessAllows(virgin, pending))
    check(!catalogWitnessAllows(virgin, CatalogWitnessState.Pending(receipt.copy(rosterDigest = next))))
    check(!catalogWitnessAllows(virgin, CatalogWitnessState.Pending(receipt.copy(successorRevision = 2))))
    check(catalogWitnessAllows(pending, anchored))
    check(!catalogWitnessAllows(pending, CatalogWitnessState.Anchored(receipt.copy(successorDigest = roster))))
    check(!catalogWitnessAllows(virgin, anchored) && !catalogWitnessAllows(anchored, virgin))
}

internal fun runPowerFenceCatalogTests(directory: Path) {
    checkWitnessEnvelope()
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
