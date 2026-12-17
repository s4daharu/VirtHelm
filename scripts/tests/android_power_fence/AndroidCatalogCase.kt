package com.s4daharu.virthelm.fencefixture

import android.content.Context
import android.os.Build
import android.os.Process
import android.os.UserManager
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.system.Os
import com.s4daharu.virthelm.CatalogBootstrapPermit
import com.s4daharu.virthelm.CatalogObservation
import com.s4daharu.virthelm.CatalogWitnessState
import com.s4daharu.virthelm.FenceCatalogCodec
import com.s4daharu.virthelm.LegacyFenceProfile
import com.s4daharu.virthelm.PowerFenceCatalog
import com.s4daharu.virthelm.PowerFenceHex
import com.s4daharu.virthelm.PowerFenceMac
import java.io.File
import java.nio.file.Files
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey

internal enum class CatalogArtifact(val file: String? = null) {
    DATABASE("catalog.db"), WITNESS("catalog.witness"), LOCK("catalog.witness.lock"),
    TEMPORARY("catalog.witness.next"), WITNESS_KEY, SQLITE_KEY,
}

internal class AndroidCatalogHandles(
    val sqlite: AndroidFenceSql,
    val witness: AndroidCatalogWitness,
    val codec: FenceCatalogCodec,
) : AutoCloseable {
    val catalog = PowerFenceCatalog(sqlite, witness, codec)
    override fun close() = sqlite.close()
}

/** Created only by the compile-separated self-targeting instrumentation. */
internal class AndroidCatalogCase private constructor(
    private val context: Context,
    private val paths: CatalogOwnedDirectory,
    private val scope: String,
) : AutoCloseable {
    private val primaryAlias = "virthelm.test.catalog.sqlite.v1.${paths.dir.name}"
    private val witnessAlias = "virthelm.test.catalog.witness.v1.${paths.dir.name}"
    private var ownsPrimary = false
    private var ownsWitness = false
    private var issuedPermit: CatalogBootstrapPermit? = null
    val permit: CatalogBootstrapPermit get() = checkNotNull(issuedPermit)

    fun openExisting(cut: WitnessCut = WitnessCut.NONE): AndroidCatalogHandles? = runCatching {
        if (!allowedContext(context) || !paths.current()) return null
        val witness = AndroidCatalogWitness(paths, readKey(witnessAlias) ?: return null, cut)
        if (witness.read() == null) return null
        val mac = readKey(primaryAlias) ?: return null
        val file = paths.path("catalog.db")
        if (!isOwnedRegular(Os.lstat(file))) return null
        val db = AndroidFenceSql.open(File(file), mac) ?: return null
        AndroidCatalogHandles(db, witness, FenceCatalogCodec(mac, scope))
    }.getOrNull()

    fun observe(rows: List<LegacyFenceProfile>, cut: WitnessCut = WitnessCut.NONE): CatalogObservation =
        openExisting(cut)?.use { it.catalog.open(rows) } ?: CatalogObservation.Unavailable

    fun ownedArtifactExists(artifact: CatalogArtifact): Boolean {
        check(allowedContext(context) && paths.current())
        return artifact.file?.let { !isAbsent(paths.path(it)) } ?: keys().containsAlias(alias(artifact))
    }

    fun removeOwnedArtifact(artifact: CatalogArtifact) {
        check(allowedContext(context) && paths.current())
        if (artifact.file != null) Os.remove(paths.path(artifact.file))
        else keys().deleteEntry(alias(artifact))
    }

    fun aliasWitnessToOwnedLock() {
        check(allowedContext(context) && paths.current())
        removeOwnedArtifact(CatalogArtifact.WITNESS)
        Os.symlink(paths.path("catalog.witness.lock"), paths.path("catalog.witness"))
    }

    private fun provision(rows: List<LegacyFenceProfile>) {
        check(allowedContext(context) && paths.current() && issuedPermit == null)
        // These aliases are minted only in this explicit synthetic case, never
        // looked up-and-recreated. A key whose creation failed is not adopted.
        val primaryKey = createKey(primaryAlias)
        ownsPrimary = true
        val primary = asMac(primaryKey)
        val codec = FenceCatalogCodec(primary, scope)
        val roster = checkNotNull(codec.rosterDigest(rows))
        val witnessKey = createKey(witnessAlias)
        ownsWitness = true
        val file = paths.path("catalog.db")
        createExclusiveRegular(file, byteArrayOf())
        checkNotNull(AndroidFenceSql.open(File(file), primary)).use {
            it.initializeFresh(codec.emptyImage())
        }
        AndroidCatalogWitness(paths, asMac(witnessKey), WitnessCut.NONE).provisionVirgin(CatalogWitnessState.Virgin(
            scope, checkNotNull(codec.imageDigest(codec.emptyImage())), roster,
        ))
        paths.sync()
        syncDirectory(paths.root)
        // Do not publish authority until both members were initialized and flushed.
        issuedPermit = CatalogBootstrapPermit(scope, roster)
    }

    private fun alias(artifact: CatalogArtifact): String = when (artifact) {
        CatalogArtifact.SQLITE_KEY -> primaryAlias
        CatalogArtifact.WITNESS_KEY -> witnessAlias
        else -> error("Not a key artifact")
    }

    override fun close() {
        // Only this case's fixed names and generated aliases, never a scan.
        if (!allowedContext(context) || !paths.current()) return
        if (ownsPrimary) keys().deleteEntry(primaryAlias)
        if (ownsWitness) keys().deleteEntry(witnessAlias)
        for (name in listOf("catalog.witness.next", "catalog.witness", "catalog.witness.lock",
            "catalog.db-journal", "catalog.db-shm", "catalog.db-wal", "catalog.db")) {
            val file = paths.path(name)
            if (!isAbsent(file)) Os.remove(file)
        }
        check(paths.current())
        Os.remove(paths.dir.path)
    }

    companion object {
        private const val provider = "AndroidKeyStore"
        private const val hmac = "HmacSHA256"

        fun createNew(context: Context, rows: List<LegacyFenceProfile>): AndroidCatalogCase {
            check(allowedContext(context))
            val root = context.noBackupFilesDir.canonicalFile
            check(root.isDirectory)
            val dir = Files.createTempDirectory(root.toPath(), "catalog-case-").toFile()
            val paths = CatalogOwnedDirectory(root, dir)
            val scope = PowerFenceHex.encode(ByteArray(32).also(SecureRandom()::nextBytes))
            return AndroidCatalogCase(context, paths, scope).also {
                try {
                    it.provision(rows)
                } catch (failure: Exception) {
                    runCatching { it.close() }
                    throw failure
                }
            }
        }

        private fun allowedContext(context: Context): Boolean =
            Build.VERSION.SDK_INT >= 28 && context.packageName == fixturePackageName &&
                context.applicationInfo.uid == Process.myUid() && !context.isDeviceProtectedStorage &&
                context.getSystemService(UserManager::class.java)?.isUserUnlocked == true

        private fun keys(): KeyStore = KeyStore.getInstance(provider).apply { load(null) }

        private fun createKey(alias: String): SecretKey {
            check(!keys().containsAlias(alias))
            return KeyGenerator.getInstance(hmac, provider).run {
                init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                    .setKeySize(256).setDigests(KeyProperties.DIGEST_SHA256).build())
                generateKey()
            }
        }

        private fun readKey(alias: String): PowerFenceMac? =
            (keys().getKey(alias, null) as? SecretKey)?.let(::asMac)

        private fun asMac(key: SecretKey): PowerFenceMac {
            check(key.format == null) // Do not call getEncoded or export a key.
            return PowerFenceMac { input ->
                Mac.getInstance(hmac).run { init(key); doFinal(input) }
            }
        }
    }
}
