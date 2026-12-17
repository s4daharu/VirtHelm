package com.s4daharu.virthelm

import com.sun.jna.Callback
import com.sun.jna.Library
import com.sun.jna.Native
import com.sun.jna.Pointer
import com.sun.jna.ptr.PointerByReference
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.Path
import java.util.HexFormat

// Tests only: call the real host SQLite C library using the JNA jar already
// shipped by the installed Gradle toolchain. Nothing is linked into the APK.
internal interface HostSqlite : Library {
    interface Row : Callback {
        fun invoke(ignored: Pointer?, count: Int, values: Pointer, columns: Pointer?): Int
    }

    fun sqlite3_open_v2(path: String, result: PointerByReference, flags: Int, vfs: String?): Int
    fun sqlite3_exec(db: Pointer, sql: String, row: Row?, ignored: Pointer?, error: Pointer?): Int
    fun sqlite3_close_v2(db: Pointer): Int
}

internal enum class FenceFixtureCut { NONE, BEFORE_COMMIT, AFTER_COMMIT }

internal class PowerFenceSqliteFixture private constructor(
    private val handle: Pointer,
    private val cut: FenceFixtureCut,
    private val onCut: () -> Unit,
) : PowerFenceTransactions, AutoCloseable {
    private var closed = false

    companion object {
        private val api: HostSqlite by lazy { Native.load("libsqlite3.so.0", HostSqlite::class.java) }
        private const val readWrite = 0x00000002 // SQLITE_OPEN_READWRITE, never CREATE.
        private val hex = HexFormat.of()

        fun newDatabase(path: Path, empty: String, cut: FenceFixtureCut = FenceFixtureCut.NONE): PowerFenceSqliteFixture {
            // The fixture alone creates a file. Existing or lost state must use
            // openExisting; no errors or missing rows trigger this initializer.
            Files.createFile(path)
            val db = checkNotNull(open(path, cut) {})
            try {
                check(db.scalar("PRAGMA journal_mode=WAL") == "wal")
                check(db.configureAndVerify())
                check(db.execute("CREATE TABLE fence (id INTEGER PRIMARY KEY CHECK(id=1), " +
                    "image BLOB NOT NULL CHECK(typeof(image)='blob' AND length(image) BETWEEN 1 AND $powerFenceImageLimit))"))
                check(db.execute("INSERT INTO fence VALUES (1,${literal(empty)})"))
                check(db.readImage() == empty)
                return db
            } catch (e: Exception) {
                db.close()
                throw e
            }
        }

        fun openExisting(path: Path): PowerFenceSqliteFixture? =
            attachCutProcess(path, FenceFixtureCut.NONE) {}

        fun attachCutProcess(
            path: Path,
            cut: FenceFixtureCut,
            onCut: () -> Unit,
        ): PowerFenceSqliteFixture? {
            val db = open(path, cut, onCut) ?: return null
            if (db.configureAndVerify()) return db
            db.close()
            return null
        }

        private fun open(path: Path, cut: FenceFixtureCut, onCut: () -> Unit): PowerFenceSqliteFixture? {
            if (!Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS)) return null
            val result = PointerByReference()
            val code = api.sqlite3_open_v2(path.toAbsolutePath().toString(), result, readWrite, null)
            val native = result.value ?: return null
            if (code == 0) return PowerFenceSqliteFixture(native, cut, onCut)
            api.sqlite3_close_v2(native)
            return null
        }

        private fun literal(image: String): String =
            "X'${hex.formatHex(image.toByteArray(Charsets.UTF_8))}'"
    }

    private fun configureAndVerify(): Boolean =
        execute("PRAGMA busy_timeout=3000") &&
            scalar("PRAGMA journal_mode") == "wal" &&
            execute("PRAGMA synchronous=FULL") &&
            scalar("PRAGMA synchronous") == "2"

    override fun readImage(): String? = scalar(
        "SELECT CASE WHEN typeof(image)='blob' AND length(image) BETWEEN 1 AND $powerFenceImageLimit " +
            "THEN hex(image) END FROM fence WHERE id=1",
    )?.let { encoded ->
        if (encoded.length > 2 * powerFenceImageLimit) return null
        runCatching { hex.parseHex(encoded).decodeToString(throwOnInvalidSequence = true) }.getOrNull()
    }

    override fun compareAndCommit(expected: String, next: String): Boolean {
        if (expected.length !in 1..powerFenceImageLimit ||
            next.length !in 1..powerFenceImageLimit ||
            scalar("PRAGMA journal_mode") != "wal" ||
            scalar("PRAGMA synchronous") != "2" ||
            !execute("BEGIN IMMEDIATE")
        ) return false
        var committed = false
        try {
            // Compare exact bytes in the same real write transaction, not an
            // in-memory preflight. A raced caller may not rebase automatically.
            if (readImage() != expected || !replaceForFixture(next)) return false
            if (cut == FenceFixtureCut.BEFORE_COMMIT) {
                onCut()
                return false
            }
            if (!execute("COMMIT")) return false
            committed = true
            if (cut == FenceFixtureCut.AFTER_COMMIT) {
                onCut()
                return false
            }
            return readImage() == next
        } finally {
            if (!committed) execute("ROLLBACK")
        }
    }

    // Only this harness can damage its own snapshot; not an adapter operation.
    fun replaceForFixture(image: String): Boolean =
        execute("UPDATE fence SET image=${literal(image)} WHERE id=1")

    private fun execute(sql: String): Boolean = !closed && api.sqlite3_exec(handle, sql, null, null, null) == 0

    private fun scalar(sql: String): String? {
        if (closed) return null
        var calls = 0
        var value: String? = null
        val reader = object : HostSqlite.Row {
            override fun invoke(ignored: Pointer?, count: Int, values: Pointer, columns: Pointer?): Int {
                calls++
                value = if (count == 1) values.getPointer(0)?.getString(0) else null
                return 0
            }
        }
        return if (api.sqlite3_exec(handle, sql, reader, null, null) == 0 && calls == 1) value else null
    }

    override fun close() {
        if (closed) return
        closed = true
        check(api.sqlite3_close_v2(handle) == 0)
    }
}
