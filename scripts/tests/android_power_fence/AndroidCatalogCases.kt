package com.s4daharu.virthelm.fencefixture

import android.content.Context
import com.s4daharu.virthelm.CatalogMigrationReceipt
import com.s4daharu.virthelm.CatalogObservation
import com.s4daharu.virthelm.CatalogWitnessState
import com.s4daharu.virthelm.FenceGuestKind
import com.s4daharu.virthelm.FencePowerAction
import com.s4daharu.virthelm.FenceTrustPolicy
import com.s4daharu.virthelm.LegacyFenceProfile
import com.s4daharu.virthelm.PowerFenceBinding
import java.util.concurrent.CountDownLatch
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

/** No user/device data: every fixture namespace is freshly generated and private. */
internal object AndroidCatalogCases {
    private const val legacyA = "1797531200000000_416"
    private const val legacyB = "1797531200000001_222"
    private const val origin = "https://saved-a.invalid:8006"
    private val rows = listOf(
        LegacyFenceProfile(legacyA, origin, FenceTrustPolicy.STRICT),
        LegacyFenceProfile(legacyB, "https://saved-b.invalid:443", FenceTrustPolicy.STRICT),
    )

    fun run(context: Context) {
        exactReopen(context)
        oneWriter(context)
        cutAndReopen(context)
        damagedMembersDoNotRecreate(context)
    }

    private fun exactReopen(context: Context) = AndroidCatalogCase.createNew(context, rows).use { case ->
        val altered = listOf(LegacyFenceProfile(legacyA, origin, FenceTrustPolicy.UNVERIFIED_PROFILE_EXCEPTION), rows.last())
        val committed = checkNotNull(case.openExisting()).use {
            check(it.catalog.open(rows) == CatalogObservation.Uninitialized)
            check(it.catalog.initialize(rows + rows.first(), case.permit) == CatalogObservation.Unavailable)
            check(it.catalog.initialize(altered, case.permit) == CatalogObservation.Unavailable)
            check(it.catalog.initialize(rows.reversed(), case.permit) is CatalogObservation.Committed)
            val result = it.catalog.open(rows) as CatalogObservation.Committed
            check(result.receipt.predecessorRevision == 0 && result.receipt.successorRevision == 1)
            check(it.catalog.initialize(rows, case.permit) == CatalogObservation.Unavailable)
            check(it.catalog.open(altered) == CatalogObservation.Unavailable)
            val image = checkNotNull(it.sqlite.readImage())
            check(!image.contains(legacyA) && !image.contains(origin))
            result
        }
        checkNotNull(case.openExisting()).use {
            val later = it.catalog.open(rows) as CatalogObservation.Committed
            val opaque = checkNotNull(it.codec.legacyKey(legacyA))
            val lifetime = checkNotNull(later.lifetimeForOpaqueLegacyKey(opaque))
            check(lifetime == committed.lifetimeForOpaqueLegacyKey(opaque) && later.receipt == committed.receipt)
            val other = checkNotNull(later.lifetimeForOpaqueLegacyKey(checkNotNull(it.codec.legacyKey(legacyB))))
            val binder = PowerFenceBinding(it.sqlite.mac)
            fun bind(uuid: String, edition: Long) = checkNotNull(binder.derive(
                uuid, origin, FenceTrustPolicy.STRICT, edition, 101, "n1",
                FenceGuestKind.QEMU, FencePowerAction.SHUTDOWN,
            ))
            check(bind(lifetime, 1).holdDigest == bind(lifetime, 2).holdDigest)
            check(bind(lifetime, 1).bindingDigest != bind(lifetime, 2).bindingDigest)
            check(bind(lifetime, 1).holdDigest != bind(other, 2).holdDigest)
            val anchored = CatalogWitnessState.Anchored(later.receipt)
            val virgin = CatalogWitnessState.Virgin(
                later.receipt.scope, later.receipt.predecessorDigest, later.receipt.rosterDigest,
            )
            check(!it.witness.compareAndCommit(anchored, virgin))
            // Independent still-current witness rejects a different, validly authenticated primary.
            check(it.sqlite.compareAndCommit(checkNotNull(it.sqlite.readImage()), it.codec.emptyImage()))
            check(it.catalog.open(rows) == CatalogObservation.Unavailable)
        }
    }

    private fun oneWriter(context: Context) = AndroidCatalogCase.createNew(context, rows).use { case ->
        checkNotNull(case.openExisting()).use { a ->
            checkNotNull(case.openExisting()).use { b ->
                val virgin = a.witness.read() as CatalogWitnessState.Virgin
                val start = CountDownLatch(1)
                fun worker(handle: AndroidCatalogHandles, digest: String): FutureTask<Boolean> = FutureTask {
                    check(start.await(15, TimeUnit.SECONDS))
                    val pending = CatalogWitnessState.Pending(CatalogMigrationReceipt(
                        virgin.scope, 0, virgin.emptyDigest, 1, digest.repeat(64), virgin.rosterDigest,
                    ))
                    handle.witness.compareAndCommit(virgin, pending)
                }
                val first = worker(a, "1")
                val second = worker(b, "2")
                Thread(first).start()
                Thread(second).start()
                start.countDown()
                val results = listOf(first.get(15, TimeUnit.SECONDS), second.get(15, TimeUnit.SECONDS))
                check(results.count { it } == 1)
                check(a.witness.read() is CatalogWitnessState.Pending)
                check(a.catalog.open(rows) == CatalogObservation.Unavailable)
            }
        }
    }

    private fun cutAndReopen(context: Context) {
        AndroidCatalogCase.createNew(context, rows).use { case ->
            checkNotNull(case.openExisting(WitnessCut.BEFORE_FINAL_RENAME)).use {
                check(it.catalog.initialize(rows, case.permit) == CatalogObservation.Unavailable)
                check(it.sqlite.readImage() != it.codec.emptyImage())
            }
            // No fallback to the previous witness, even if it is authentic.
            check(case.observe(rows) == CatalogObservation.Unavailable)
            check(case.ownedArtifactExists(CatalogArtifact.TEMPORARY))
        }
        AndroidCatalogCase.createNew(context, rows).use { case ->
            checkNotNull(case.openExisting(WitnessCut.AFTER_FINAL_RENAME)).use {
                check(it.catalog.initialize(rows, case.permit) == CatalogObservation.Unavailable)
            }
            check(case.observe(rows, WitnessCut.DIRECTORY_SYNC_REFUSED) == CatalogObservation.Unavailable)
            check(!case.ownedArtifactExists(CatalogArtifact.TEMPORARY))
            // A different handle must flush and verify the exact durable pair.
            check(case.observe(rows) is CatalogObservation.Committed)
        }
    }

    private fun damagedMembersDoNotRecreate(context: Context) {
        for (artifact in listOf(CatalogArtifact.DATABASE, CatalogArtifact.WITNESS, CatalogArtifact.LOCK,
            CatalogArtifact.WITNESS_KEY, CatalogArtifact.SQLITE_KEY)) {
            AndroidCatalogCase.createNew(context, rows).use { case ->
                checkNotNull(case.openExisting()).use {
                    check(it.catalog.initialize(rows, case.permit) is CatalogObservation.Committed)
                }
                case.removeOwnedArtifact(artifact)
                check(case.observe(rows) == CatalogObservation.Unavailable)
                check(!case.ownedArtifactExists(artifact))
            }
        }
        AndroidCatalogCase.createNew(context, rows).use { case ->
            checkNotNull(case.openExisting()).use {
                check(it.catalog.initialize(rows, case.permit) is CatalogObservation.Committed)
            }
            case.aliasWitnessToOwnedLock()
            check(case.observe(rows) == CatalogObservation.Unavailable)
        }
    }
}
