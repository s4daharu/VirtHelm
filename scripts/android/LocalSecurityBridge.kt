package com.s4daharu.virthelm

import android.app.Activity
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator

internal class LocalSecurityBridge(private val activity: Activity) {
    private var channel: MethodChannel? = null
    private var pending: MethodChannel.Result? = null
    private var cancellation: CancellationSignal? = null
    private var probeSequence = 0L
    private var closed = false

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "com.s4daharu.virthelm/local_security").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "screenProtected" -> result.success(screenProtected())
                    "setScreenProtected" -> {
                        val enabled = call.argument<Boolean>("enabled")
                        if (enabled == null || !setScreenProtected(enabled)) {
                            result.error("not_applied", "Could not save screen protection.", null)
                        } else {
                            result.success(screenProtected())
                        }
                    }
                    "probeAvailable" -> result.success(canProbe())
                    "testDeviceUnlock" -> testDeviceUnlock(result)
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun screenProtected(): Boolean =
        activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0

    private fun setScreenProtected(enabled: Boolean): Boolean {
        val saved = runCatching {
            activity.getSharedPreferences(PREFS, Activity.MODE_PRIVATE)
                .edit().putBoolean(PROTECT_SCREEN, enabled).commit()
        }.getOrDefault(false)
        if (!saved) return false
        applyScreenProtection(activity, enabled)
        return screenProtected() == enabled
    }

    private fun canProbe(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        return runCatching {
            val keyguard = activity.getSystemService(KeyguardManager::class.java)
            val biometrics = activity.getSystemService(BiometricManager::class.java)
            keyguard?.isDeviceSecure == true &&
                biometrics?.canAuthenticate(authenticators()) == BiometricManager.BIOMETRIC_SUCCESS
        }.getOrDefault(false)
    }

    private fun testDeviceUnlock(result: MethodChannel.Result) {
        if (closed || pending != null || !activity.hasWindowFocus() || !canProbe()) {
            result.success("unavailable")
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.success("unavailable")
            return
        }
        val sequence = ++probeSequence
        pending = result
        val signal = CancellationSignal()
        cancellation = signal
        runCatching {
            dropProbeKey()
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
            generator.init(
                KeyGenParameterSpec.Builder(PROBE_KEY, KeyProperties.PURPOSE_ENCRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setUserAuthenticationRequired(true)
                    .setUserAuthenticationParameters(
                        0,
                        KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
                    )
                    .build(),
            )
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, generator.generateKey())
            val prompt = BiometricPrompt.Builder(activity)
                .setTitle("Test device unlock")
                .setSubtitle("Does not enable app lock")
                .setAllowedAuthenticators(authenticators())
                .setConfirmationRequired(true)
                .build()
            prompt.authenticate(
                BiometricPrompt.CryptoObject(cipher),
                signal,
                activity.mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                        if (closed || sequence != probeSequence || pending == null) return
                        val proof = runCatching {
                            check(auth.cryptoObject?.cipher === cipher)
                            val nonce = ByteArray(32).also { SecureRandom().nextBytes(it) }
                            cipher.doFinal(nonce).isNotEmpty()
                        }.getOrDefault(false)
                        finishProbe(sequence, if (proof) "verified" else "unavailable")
                    }

                    override fun onAuthenticationError(code: Int, message: CharSequence) {
                        val cancelled = code == BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED ||
                            code == BiometricPrompt.BIOMETRIC_ERROR_CANCELED
                        finishProbe(sequence, if (cancelled) "cancelled" else "unavailable")
                    }
                },
            )
        }.onFailure { finishProbe(sequence, "unavailable") }
    }

    private fun finishProbe(sequence: Long, status: String) {
        if (sequence != probeSequence) return
        val result = pending ?: return
        pending = null
        cancellation = null
        dropProbeKey()
        result.success(status)
    }

    // The probe has no effect on access. Its throwaway alias protects only a
    // random challenge. It never wraps, replaces or migrates PVE/PBS secrets.
    fun close() {
        closed = true
        probeSequence++
        val result = pending
        pending = null
        cancellation?.cancel()
        cancellation = null
        if (result != null) dropProbeKey()
        result?.success("cancelled")
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun dropProbeKey() {
        runCatching {
            KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }.deleteEntry(PROBE_KEY)
        }
    }

    companion object {
        private const val PREFS = "virthelm_local_display_v1"
        private const val PROTECT_SCREEN = "protect_screen"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val PROBE_KEY = "virthelm.local_unlock_probe_v1"

        private fun authenticators(): Int =
            BiometricManager.Authenticators.BIOMETRIC_STRONG or
                BiometricManager.Authenticators.DEVICE_CREDENTIAL

        fun restoreScreenProtection(activity: Activity) {
            val enabled = runCatching {
                activity.getSharedPreferences(PREFS, Activity.MODE_PRIVATE)
                    .getBoolean(PROTECT_SCREEN, false)
            }.getOrDefault(true)
            applyScreenProtection(activity, enabled)
        }

        private fun applyScreenProtection(activity: Activity, enabled: Boolean) {
            val flag = WindowManager.LayoutParams.FLAG_SECURE
            if (enabled) {
                activity.window.addFlags(flag)
            } else {
                activity.window.clearFlags(flag)
            }
        }
    }
}
