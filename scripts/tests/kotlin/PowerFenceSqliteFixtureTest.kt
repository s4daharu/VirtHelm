package com.s4daharu.virthelm

import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.Path
import java.nio.file.StandardOpenOption.CREATE_NEW
import java.nio.file.StandardOpenOption.WRITE
import java.nio.file.attribute.PosixFilePermissions
import java.security.SecureRandom
import java.util.HexFormat
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

private fun testMac(seed: Byte = 7): PowerFenceMac = PowerFenceMac { bytes ->
    Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(ByteArray(32) { seed }, "HmacSHA256"))
        doFinal(bytes)
    }
}

private fun digest(value: String): String =
    HexFormat.of().formatHex(testMac().sign(value.toByteArray(Charsets.US_ASCII)))

private fun fenceTarget(vmid: Int, config: String = "old") = OpaquePowerTarget(
    digest("hold:synthetic-profile:$vmid"),
    digest("binding:synthetic-profile:$config:n1:qemu:$vmid:shutdown"),
)

private const val fixtureRootEnv = "VIRTHELM_FENCE_TEST_ROOT"
private const val childTokenEnv = "VIRTHELM_FENCE_CHILD_TOKEN"
private const val childMode = "--exercise-cut"

private fun fixtureRoot(): Path {
    val root = Path.of(requireNotNull(System.getenv(fixtureRootEnv)))
    check(root.isAbsolute && root.normalize() == root && root.toRealPath() == root)
    check(Regex("virthelm-fence-jvm[.][A-Za-z0-9]{6}").matches(root.fileName.toString()))
    check(Files.isDirectory(root, NOFOLLOW_LINKS) &&
        Files.getPosixFilePermissions(root, NOFOLLOW_LINKS) == PosixFilePermissions.fromString("rwx------"))
    return root
}

private fun ownedRegularFile(root: Path, file: Path): Boolean =
    Files.isRegularFile(file, NOFOLLOW_LINKS) &&
        Files.getOwner(file, NOFOLLOW_LINKS) == Files.getOwner(root, NOFOLLOW_LINKS) &&
        Files.getAttribute(file, "unix:nlink", NOFOLLOW_LINKS) == 1

private fun cutDatabase(root: Path, cut: FenceFixtureCut): Path {
    check(cut == FenceFixtureCut.BEFORE_COMMIT || cut == FenceFixtureCut.AFTER_COMMIT)
    return root.resolve("kill-${cut.name}.db")
}

private fun authorizedChildPath(root: Path, cut: FenceFixtureCut): Path {
    val token = requireNotNull(System.getenv(childTokenEnv))
    check(Regex("[0-9a-f]{32}").matches(token))
    val permit = root.resolve(".cut-$token")
    check(ownedRegularFile(root, permit) && Files.size(permit) == cut.name.length.toLong() &&
        Files.readString(permit) == cut.name)
    Files.delete(permit) // One use. Failure to consume cannot open SQLite.
    val path = cutDatabase(root, cut)
    check(ownedRegularFile(root, path))
    check(listOf("-wal", "-shm", "-journal").all { suffix ->
        Files.notExists(root.resolve("${path.fileName}$suffix"), NOFOLLOW_LINKS)
    })
    return path
}

private fun childCommand(vararg args: String): ProcessBuilder {
    val javaBin = Path.of(System.getProperty("java.home"), "bin", "java")
    return ProcessBuilder(javaBin.toString(), "-Xmx64m", "-cp",
        System.getProperty("java.class.path"),
        "com.s4daharu.virthelm.PowerFenceSqliteFixtureTestKt",
        *args).redirectErrorStream(true)
}

private fun killAtSqliteBoundary(root: Path, cut: FenceFixtureCut) {
    val token = HexFormat.of().formatHex(ByteArray(16).also { SecureRandom().nextBytes(it) })
    val permit = root.resolve(".cut-$token")
    Files.writeString(permit, cut.name, CREATE_NEW, WRITE)
    val child = childCommand(childMode, cut.name).apply {
        environment()[childTokenEnv] = token
    }.start()
    val executor = Executors.newSingleThreadExecutor()
    try {
        check(executor.submit<String> { child.inputStream.bufferedReader().readLine() }
            .get(8, TimeUnit.SECONDS) == "boundary") { "Child did not reach its SQLite boundary" }
        check(child.isAlive && Files.notExists(permit, NOFOLLOW_LINKS))
        child.destroyForcibly()
        check(child.waitFor(5, TimeUnit.SECONDS) && child.exitValue() != 0)
    } finally {
        if (child.isAlive) child.destroyForcibly()
        executor.shutdownNow()
        Files.deleteIfExists(permit)
    }
}

fun main(args: Array<String>) {
    if (args.isNotEmpty()) {
        check(args.size == 2 && args[0] == childMode)
        val cut = FenceFixtureCut.valueOf(args[1])
        val path = authorizedChildPath(fixtureRoot(), cut)
        requireNotNull(PowerFenceSqliteFixture.attachCutProcess(path, cut) {
            println("boundary")
            System.out.flush()
            System.`in`.read() // Only a fixture child; parent kills at this exact boundary.
        }).use { PowerFenceContract(it, testMac()).reserve(fenceTarget(101)) }
        error("Expected the fixture parent to kill the process")
    }
    val allBytes = ByteArray(256) { it.toByte() }
    val encoded = PowerFenceHex.encode(allBytes)
    check(encoded == HexFormat.of().formatHex(allBytes))
    check(PowerFenceHex.decode(encoded)?.contentEquals(allBytes) == true)
    for (malformed in listOf("0", "AB", " g", "K0")) {
        check(PowerFenceHex.decode(malformed) == null)
    }
    val directory = fixtureRoot()
    val mac = testMac()
    val target = fenceTarget(101)
    val file = directory.resolve("reserve.db")

    check(PowerFenceSqliteFixture.openExisting(file) == null)
    check(!Files.exists(file))
    PowerFenceSqliteFixture.newDatabase(file, PowerFenceSnapshot.testEmpty(mac)).use { connection ->
        val fence = PowerFenceContract(connection, mac)
        check(fence.inspect(target) == FenceObservation.CLEAR)
        check(fence.reserve(OpaquePowerTarget("raw-profile:101", "https://synthetic.invalid")) ==
            FenceReservation.UNAVAILABLE)
        check(fence.reserve(target) == FenceReservation.RESERVED)
        check(fence.reserve(fenceTarget(101, "reconfigured")) == FenceReservation.BLOCKED)
        check(fence.inspect(fenceTarget(101, "reconfigured")) == FenceObservation.HELD)
        check(PowerFenceContract(connection, testMac(8)).inspect(target) == FenceObservation.UNAVAILABLE)
        val raw = requireNotNull(connection.readImage())
        check(!raw.contains("synthetic") && !raw.contains("shutdown") && !raw.contains("101:"))
    }
    requireNotNull(PowerFenceSqliteFixture.openExisting(file)).use { connection ->
        val fence = PowerFenceContract(connection, mac)
        check(fence.inspect(target) == FenceObservation.HELD)
        for (vmid in 102..132) check(fence.reserve(fenceTarget(vmid)) == FenceReservation.RESERVED)
        check(fence.reserve(fenceTarget(133)) == FenceReservation.FULL)
        for (vmid in 101..132) check(fence.inspect(fenceTarget(vmid)) == FenceObservation.HELD)
        val image = requireNotNull(connection.readImage())
        // Preserve a structurally valid SQLite BLOB but change the authenticated body.
        check(connection.replaceForFixture(image.replaceFirst(digest("hold:synthetic-profile:101"), "a".repeat(64))))
        check(fence.inspect(target) == FenceObservation.UNAVAILABLE)
        check(fence.reserve(fenceTarget(133)) == FenceReservation.UNAVAILABLE)
    }

    for (cut in FenceFixtureCut.entries.filter { it != FenceFixtureCut.NONE }) {
        val path = directory.resolve("${cut.name}.db")
        PowerFenceSqliteFixture.newDatabase(path, PowerFenceSnapshot.testEmpty(mac), cut).use {
            val fence = PowerFenceContract(it, mac)
            check(fence.reserve(target) == FenceReservation.UNAVAILABLE)
        }
        requireNotNull(PowerFenceSqliteFixture.openExisting(path)).use {
            val expected = if (cut == FenceFixtureCut.BEFORE_COMMIT) FenceObservation.CLEAR
                else FenceObservation.HELD
            check(PowerFenceContract(it, mac).inspect(target) == expected)
        }
    }

    val direct = directory.resolve("direct-child.db")
    PowerFenceSqliteFixture.newDatabase(direct, PowerFenceSnapshot.testEmpty(mac)).close()
    for (mode in listOf(direct.toString(), childMode)) {
        val unauthorized = childCommand(mode, FenceFixtureCut.BEFORE_COMMIT.name).apply {
            environment().remove(childTokenEnv)
        }.start()
        try {
            check(unauthorized.waitFor(4, TimeUnit.SECONDS) && unauthorized.exitValue() != 0) {
                "Direct child invocation reached the SQLite boundary"
            }
            check(!unauthorized.inputStream.bufferedReader().readText().contains("boundary"))
        } finally {
            if (unauthorized.isAlive) {
                unauthorized.destroyForcibly()
                unauthorized.waitFor(5, TimeUnit.SECONDS)
            }
        }
    }

    for (cut in listOf(FenceFixtureCut.BEFORE_COMMIT, FenceFixtureCut.AFTER_COMMIT)) {
        val path = cutDatabase(directory, cut)
        PowerFenceSqliteFixture.newDatabase(path, PowerFenceSnapshot.testEmpty(mac)).close()
        killAtSqliteBoundary(directory, cut)
        requireNotNull(PowerFenceSqliteFixture.openExisting(path)).use {
            val expected = if (cut == FenceFixtureCut.BEFORE_COMMIT) FenceObservation.CLEAR
                else FenceObservation.HELD
            check(PowerFenceContract(it, mac).inspect(target) == expected)
        }
    }

    val raced = directory.resolve("concurrent.db")
    PowerFenceSqliteFixture.newDatabase(raced, PowerFenceSnapshot.testEmpty(mac)).use { first ->
        requireNotNull(PowerFenceSqliteFixture.openExisting(raced)).use { second ->
            val old = CountDownLatch(2)
            fun align(backend: PowerFenceSqliteFixture) = object : PowerFenceTransactions by backend {
                override fun readImage(): String? {
                    val beforeWrite = backend.readImage()
                    old.countDown()
                    check(old.await(4, TimeUnit.SECONDS))
                    return beforeWrite
                }
            }
            val pool = Executors.newFixedThreadPool(2)
            try {
                val left = pool.submit<FenceReservation> {
                    PowerFenceContract(align(first), mac).reserve(target)
                }
                val right = pool.submit<FenceReservation> {
                    PowerFenceContract(align(second), mac).reserve(target)
                }
                val responses = listOf(left.get(8, TimeUnit.SECONDS), right.get(8, TimeUnit.SECONDS))
                check(responses.count { it == FenceReservation.RESERVED } == 1)
                check(responses.count { it == FenceReservation.UNAVAILABLE } == 1)
                check(PowerFenceContract(second, mac).inspect(target) == FenceObservation.HELD)
            } finally {
                pool.shutdownNow()
            }
        }
    }
    val unavailable = directory.resolve("unreadable.db")
    val damaged = "not a SQLite database".toByteArray()
    Files.write(unavailable, damaged)
    check(PowerFenceSqliteFixture.openExisting(unavailable) == null)
    check(Files.readAllBytes(unavailable).contentEquals(damaged))
    runPowerFenceBindingTests(directory)
    runPowerFenceCatalogTests(directory)
    println("Power fence fixture: real SQLite reserve, reopen, malformed denial, boundary failures, Linux child-process interruption and concurrent CAS passed.")
}
