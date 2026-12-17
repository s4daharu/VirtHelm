package com.s4daharu.virthelm.fencefixture

import android.app.Activity
import android.app.Instrumentation
import android.content.Context
import android.os.Build
import android.os.Bundle
import com.s4daharu.virthelm.FenceObservation
import com.s4daharu.virthelm.FenceReservation
import com.s4daharu.virthelm.OpaquePowerTarget
import com.s4daharu.virthelm.PowerFenceContract
import com.s4daharu.virthelm.PowerFenceHex

internal const val fixturePackageName = "com.s4daharu.virthelm.fencefixture"

class FenceInstrumentation : Instrumentation() {
    override fun onCreate(arguments: Bundle?) {
        super.onCreate(arguments)
        start()
    }

    override fun onStart() {
        val result = Bundle()
        try {
            val target = targetContext
            check(target.packageName == fixturePackageName)
            if (Build.VERSION.SDK_INT < 28) {
                // SQLite OpenParams cannot request explicit WAL/FULL on 26–27.
                // Do not resolve the API-28 fixture class or open a key/file.
                result.putString("fence-result", "UNSUPPORTED_API_26_27")
                finish(Activity.RESULT_FIRST_USER, result)
                return
            }
            AndroidFenceCases.run(target)
            AndroidCatalogCases.run(target)
            result.putString("fence-result", "PASSED")
            finish(Activity.RESULT_OK, result)
        } catch (failure: Exception) {
            // No paths, provider diagnostics, key aliases or raw data go in the result.
            result.putString("fence-result", "FAILED_${failure.javaClass.simpleName}")
            finish(Activity.RESULT_CANCELED, result)
        }
    }
}

// Loaded only after the runtime support gate; never built into the main app.
private object AndroidFenceCases {
    fun run(context: Context) {
        val fixture = AndroidFenceCase.createNew(context)
        val target = fixture.target("configuration1")
        val sameVmidNewConfig = fixture.target("configuration2")
        check(target.holdDigest == sameVmidNewConfig.holdDigest)
        check(target.bindingDigest != sameVmidNewConfig.bindingDigest)
        checkNotNull(fixture.openExisting()).use {
            val fence = PowerFenceContract(it, it.mac)
            check(fence.inspect(target) == FenceObservation.CLEAR)
            check(fence.reserve(target) == FenceReservation.RESERVED)
            check(fence.reserve(sameVmidNewConfig) == FenceReservation.BLOCKED)
        }
        checkNotNull(fixture.openExisting()).use {
            val fence = PowerFenceContract(it, it.mac)
            check(fence.inspect(sameVmidNewConfig) == FenceObservation.HELD)
            // A valid SQLite row is not an authenticated snapshot.
            check(it.compareAndCommit(checkNotNull(it.readImage()), "unverified fixture bytes"))
            check(fence.inspect(target) == FenceObservation.UNAVAILABLE)
            check(fence.reserve(target) == FenceReservation.UNAVAILABLE)
        }
        val noKey = AndroidFenceCase.createNew(context)
        noKey.removeOwnedFixtureKey()
        check(noKey.openExisting() == null)
        val noDb = AndroidFenceCase.createNew(context)
        noDb.removeOwnedFixtureDatabase()
        check(noDb.openExisting() == null)
    }

    private fun AndroidFenceCase.target(configuration: String): OpaquePowerTarget =
        checkNotNull(openExisting()).use {
            fun mac(message: String): String =
                PowerFenceHex.encode(it.mac.sign(message.toByteArray(Charsets.UTF_8)))
            OpaquePowerTarget(
                mac("fixture/profile-vmid/v1\nsynthetic-profile\n101"),
                mac("fixture/exact-binding/v1\nsynthetic-profile\n101\n$configuration\nn1\nqemu\nshutdown"),
            )
        }
}
