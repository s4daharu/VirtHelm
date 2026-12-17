package com.s4daharu.virthelm.fencefixture

import android.os.Process
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.StructStat
import com.s4daharu.virthelm.CatalogWitnessDomain
import com.s4daharu.virthelm.CatalogWitnessEnvelope
import com.s4daharu.virthelm.CatalogWitnessState
import com.s4daharu.virthelm.CatalogWitnessTransactions
import com.s4daharu.virthelm.PowerFenceMac
import com.s4daharu.virthelm.catalogWitnessAllows
import java.io.File
import java.io.FileDescriptor
import java.nio.channels.FileChannel
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.StandardOpenOption.READ
import java.nio.file.StandardOpenOption.WRITE

internal enum class WitnessCut { NONE, BEFORE_FINAL_RENAME, AFTER_FINAL_RENAME, DIRECTORY_SYNC_REFUSED }

/** An Android fixture counterpart, not a freshness or recovery authority. */
internal class AndroidCatalogWitness(
    private val directory: CatalogOwnedDirectory,
    mac: PowerFenceMac,
    private val cut: WitnessCut,
) : CatalogWitnessTransactions {
    private val envelope = CatalogWitnessEnvelope(mac, CatalogWitnessDomain.ANDROID)
    private val lock = directory.path("catalog.witness.lock")
    private val record = directory.path("catalog.witness")
    private val temporary = directory.path("catalog.witness.next")

    fun provisionVirgin(value: CatalogWitnessState.Virgin) {
        check(directory.current())
        createExclusiveRegular(lock, byteArrayOf())
        createExclusiveRegular(record, checkNotNull(envelope.encode(value)))
        directory.sync()
        check(read() == value)
    }

    override fun read(): CatalogWitnessState? = underLock {
        if (cut == WitnessCut.DIRECTORY_SYNC_REFUSED || !isAbsent(temporary)) return@underLock null
        // A successful rename alone does not prove the directory entry is durable.
        // A later observer may flush and examine exact bytes, but never rename,
        // regenerate or remove anything to make a read succeed.
        directory.sync()
        readRecord()
    }

    override fun compareAndCommit(expected: CatalogWitnessState, next: CatalogWitnessState): Boolean =
        underLock {
            if (!catalogWitnessAllows(expected, next) || cut == WitnessCut.DIRECTORY_SYNC_REFUSED ||
                !isAbsent(temporary) || readRecord() != expected
            ) return@underLock false
            val content = envelope.encode(next) ?: return@underLock false
            createExclusiveRegular(temporary, content)
            if (next is CatalogWitnessState.Anchored && cut == WitnessCut.BEFORE_FINAL_RENAME) return@underLock false
            check(directory.current() && isOwnedRegular(Os.lstat(record)))
            Os.rename(temporary, record)
            if (next is CatalogWitnessState.Anchored && cut == WitnessCut.AFTER_FINAL_RENAME) return@underLock false
            directory.sync()
            isAbsent(temporary) && readRecord() == next
        } == true

    private fun readRecord(): CatalogWitnessState? = withFile(
        record, OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or OsConstants.O_NONBLOCK or OsConstants.O_CLOEXEC,
    ) { descriptor ->
        val stat = Os.fstat(descriptor)
        if (!isOwnedRegular(stat) || !sameInode(stat, Os.lstat(record)) ||
            stat.st_size !in 1..CatalogWitnessEnvelope.maxBytes.toLong()
        ) return@withFile null
        val buffer = ByteArray(CatalogWitnessEnvelope.maxBytes + 1)
        var length = 0
        while (length < buffer.size) {
            val count = Os.read(descriptor, buffer, length, buffer.size - length)
            if (count == 0) break
            length += count
        }
        if (length.toLong() != stat.st_size || !sameInode(stat, Os.lstat(record))) return@withFile null
        envelope.decode(buffer.copyOf(length))
    }

    private fun <T> underLock(action: () -> T?): T? = runCatching {
        // POSIX locks may be process-wide. Do not open or close a competing
        // descriptor for the same lock inode while a fixture thread owns one.
        synchronized(processMutex) {
            if (!directory.current()) return@synchronized null
            val before = Os.lstat(lock)
            if (!isOwnedRegular(before) || before.st_size != 0L) return@synchronized null
            FileChannel.open(File(lock).toPath(), READ, WRITE, NOFOLLOW_LINKS).use { channel ->
                val owner = channel.tryLock() ?: return@synchronized null
                owner.use {
                    if (!owner.isValid || !directory.current() || !sameInode(before, Os.lstat(lock))) {
                        return@synchronized null
                    }
                    val value = action()
                    if (!directory.current() || !sameInode(before, Os.lstat(lock))) null else value
                }
            }
        }
    }.getOrNull()

    companion object {
        private val processMutex = Any()
    }
}

/** A random in-package case; no path can be supplied by instrumentation arguments. */
internal class CatalogOwnedDirectory(val root: File, val dir: File) {
    private val inode = Os.lstat(dir.path)
    init { check(current()) }

    fun current(): Boolean = runCatching {
        val present = Os.lstat(dir.path)
        dir.parentFile == root && dir.canonicalFile == dir && sameInode(present, inode) &&
            OsConstants.S_ISDIR(present.st_mode) && present.st_uid == Process.myUid() &&
            present.st_mode and 0x3f == 0
    }.getOrDefault(false)

    fun path(name: String): String {
        require(name in setOf("catalog.db", "catalog.db-wal", "catalog.db-shm", "catalog.db-journal",
            "catalog.witness", "catalog.witness.lock", "catalog.witness.next"))
        return File(dir, name).path
    }

    fun sync() {
        check(current())
        syncDirectory(dir)
        check(current())
    }
}

internal fun isOwnedRegular(stat: StructStat): Boolean =
    OsConstants.S_ISREG(stat.st_mode) && stat.st_uid == Process.myUid() &&
        stat.st_nlink == 1L && stat.st_mode and 0x3f == 0

private fun sameInode(a: StructStat, b: StructStat): Boolean =
    a.st_dev == b.st_dev && a.st_ino == b.st_ino

internal fun isAbsent(path: String): Boolean = try {
    Os.lstat(path)
    false
} catch (error: ErrnoException) {
    if (error.errno != OsConstants.ENOENT) throw error
    true
}

internal fun createExclusiveRegular(path: String, bytes: ByteArray) = withFile(
    path, OsConstants.O_WRONLY or OsConstants.O_CREAT or OsConstants.O_EXCL or
        OsConstants.O_NOFOLLOW or OsConstants.O_CLOEXEC, 0x180, // 0600
) { descriptor ->
    check(isOwnedRegular(Os.fstat(descriptor)))
    var offset = 0
    while (offset < bytes.size) {
        val count = Os.write(descriptor, bytes, offset, bytes.size - offset)
        check(count > 0)
        offset += count
    }
    Os.fsync(descriptor)
}

internal fun syncDirectory(directory: File) {
    val before = Os.lstat(directory.path)
    check(OsConstants.S_ISDIR(before.st_mode) && before.st_uid == Process.myUid())
    // O_DIRECTORY is not a public Android constant. Verify the opened
    // non-followed descriptor and the path are the exact owned directory.
    withFile(directory.path, OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or
        OsConstants.O_NONBLOCK or OsConstants.O_CLOEXEC) { descriptor ->
        val opened = Os.fstat(descriptor)
        check(OsConstants.S_ISDIR(opened.st_mode) && sameInode(before, opened))
        Os.fsync(descriptor)
        check(sameInode(opened, Os.lstat(directory.path)))
    }
}

private fun <T> withFile(path: String, flags: Int, mode: Int = 0, action: (FileDescriptor) -> T): T {
    val descriptor = Os.open(path, flags, mode)
    try {
        return action(descriptor)
    } finally {
        Os.close(descriptor)
    }
}
