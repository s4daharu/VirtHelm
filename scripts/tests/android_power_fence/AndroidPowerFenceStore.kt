package com.s4daharu.virthelm.fencefixture

import android.content.ContentValues
import android.content.Context
import android.database.DatabaseErrorHandler
import android.database.sqlite.SQLiteDatabase
import android.os.Build
import android.os.UserManager
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.s4daharu.virthelm.PowerFenceMac
import com.s4daharu.virthelm.PowerFenceSnapshot
import com.s4daharu.virthelm.PowerFenceTransactions
import com.s4daharu.virthelm.powerFenceImageLimit
import java.io.File
import java.nio.file.Files
import java.security.KeyStore
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey

private const val keystore = "AndroidKeyStore"
private const val algorithm = "HmacSHA256"

// This type exists only in the separately signed instrumentation fixture. An
// existing case can never initialize, recreate or select a different alias.
internal class AndroidFenceCase private constructor(
    private val file: File,
    private val alias: String,
) {
    companion object {
        fun createNew(context: Context): AndroidFenceCase {
            check(Build.VERSION.SDK_INT >= 28)
            check(context.packageName == fixturePackageName && !context.isDeviceProtectedStorage)
            check(context.getSystemService(UserManager::class.java)?.isUserUnlocked == true)
            val appNoBackup = context.noBackupFilesDir.canonicalFile
            check(appNoBackup.isDirectory)
            val dir = Files.createTempDirectory(appNoBackup.toPath(), "fence-case-").toFile()
            check(dir.canonicalFile.parentFile == appNoBackup)
            val case = AndroidFenceCase(File(dir, "fence.db"), "virthelm.test.fence.v1.${dir.name}")
            check(!keys().containsAlias(case.alias))
            val key = KeyGenerator.getInstance(algorithm, keystore).run {
                init(KeyGenParameterSpec.Builder(case.alias, KeyProperties.PURPOSE_SIGN)
                    .setKeySize(256)
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .build())
                generateKey()
            }
            val mac = macFor(key)
            // Only this explicit fresh, random fixture case may create the file.
            check(case.file.createNewFile())
            checkNotNull(AndroidFenceSql.open(case.file, mac)).use {
                it.initializeFresh(PowerFenceSnapshot.testEmpty(mac))
            }
            return case
        }

        private fun keys(): KeyStore = KeyStore.getInstance(keystore).apply { load(null) }

        private fun macFor(key: SecretKey): PowerFenceMac {
            check(key.format == null) // Opaque provider handle; do not request encoded key bytes.
            return PowerFenceMac { bytes ->
                Mac.getInstance(algorithm).run {
                    init(key)
                    doFinal(bytes)
                }
            }
        }
    }

    fun openExisting(): AndroidFenceSql? = runCatching {
        if (Build.VERSION.SDK_INT < 28) return null
        val key = keys().getKey(alias, null) as? SecretKey ?: return null
        AndroidFenceSql.open(file, macFor(key))
    }.getOrNull()

    // Explicit negative tests on this random fixture namespace only.
    fun removeOwnedFixtureKey() {
        keys().deleteEntry(alias)
        check(!keys().containsAlias(alias))
    }

    fun removeOwnedFixtureDatabase() {
        check(file.delete())
    }
}

// Android API-28-only class. The API-26 runner checks the version before
// resolving or invoking the fixture case. No legacy/default-mode fallback.
internal class AndroidFenceSql private constructor(
    private val file: File,
    private val db: SQLiteDatabase,
    private val corruption: AtomicBoolean,
    val mac: PowerFenceMac,
) : PowerFenceTransactions, AutoCloseable {
    companion object {
        fun open(file: File, mac: PowerFenceMac): AndroidFenceSql? {
            val corruption = AtomicBoolean(false)
            val db = runCatching {
                if (!file.isFile || file.canonicalFile != file.absoluteFile) return null
                SQLiteDatabase.openDatabase(file, SQLiteDatabase.OpenParams.Builder()
                    .setOpenFlags(SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.ENABLE_WRITE_AHEAD_LOGGING)
                    .setJournalMode("WAL")
                    .setSynchronousMode("FULL")
                    .setErrorHandler(DatabaseErrorHandler { corruption.set(true) })
                    .build())
            }.getOrNull() ?: return null
            val store = AndroidFenceSql(file, db, corruption, mac)
            if (store.checkModes()) return store
            runCatching { store.close() }
            return null
        }
    }

    private fun available(): Boolean = db.isOpen && file.isFile && !corruption.get()

    private fun checkModes(): Boolean = runCatching {
        fun pragma(name: String): String? = db.rawQuery("PRAGMA $name", null).use {
            if (it.moveToFirst()) it.getString(0) else null
        }
        available() && pragma("journal_mode") == "wal" && pragma("synchronous") == "2" && available()
    }.getOrDefault(false)

    fun initializeFresh(initial: String) {
        check(checkModes())
        db.beginTransactionNonExclusive()
        try {
            check(checkModes()) // Check the current transaction's writer too.
            db.execSQL("CREATE TABLE fence (id INTEGER PRIMARY KEY CHECK(id=1), " +
                "image BLOB NOT NULL CHECK(typeof(image)='blob' AND length(image) BETWEEN 1 AND $powerFenceImageLimit))")
            db.insertOrThrow("fence", null, ContentValues().apply {
                put("id", 1)
                put("image", initial.toByteArray(Charsets.UTF_8))
            })
            check(available())
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        check(readImage() == initial)
    }

    override fun readImage(): String? = runCatching {
        if (!available()) return null
        db.rawQuery("SELECT CASE WHEN typeof(image)='blob' AND length(image) BETWEEN 1 AND $powerFenceImageLimit " +
            "THEN image END FROM fence WHERE id=1", null).use {
            if (!it.moveToFirst() || it.isNull(0)) return null
            val blob = it.getBlob(0)
            if (!available() || blob.size !in 1..powerFenceImageLimit) return null
            blob.decodeToString(throwOnInvalidSequence = true)
        }
    }.getOrNull()

    override fun compareAndCommit(expected: String, next: String): Boolean = runCatching {
        val bytes = next.toByteArray(Charsets.UTF_8)
        if (bytes.size !in 1..powerFenceImageLimit || !checkModes()) return false
        db.beginTransactionNonExclusive()
        try {
            if (!checkModes() || readImage() != expected || !available()) return false
            val count = db.update("fence", ContentValues().apply { put("image", bytes) }, "id=1", null)
            if (count != 1 || !available()) return false
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        checkModes() && readImage() == next && available()
    }.getOrDefault(false)

    override fun close() {
        db.close()
    }
}
