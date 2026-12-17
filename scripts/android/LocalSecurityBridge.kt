package com.s4daharu.virthelm

import android.app.Activity
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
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
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pauseEpoch = 0L
    private var curtain: FrameLayout? = null
    private var contentAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
    private var pausedDuringPrompt = false
    private var pendingPolicy: String? = null
    private var policyExpires = 0L
    private var promptTimeout: Runnable? = null

    private fun appLockEnabled(): Boolean? = runCatching {
        activity.getSharedPreferences(PREFS, Activity.MODE_PRIVATE).getBoolean(APP_LOCK, false)
    }.getOrNull()

    // There is no unrestricted setter. The one-use authorization is bound to
    // the exact prompt and expires on pause, a new request, close or timeout.
    private fun commitPolicy(action: String?): Boolean {
        val approved = pendingPolicy
        pendingPolicy = null
        if (closed || action == null || action != approved ||
            action !in setOf("enable", "disable") || SystemClock.elapsedRealtime() > policyExpires ||
            activity.isDestroyed || activity.isFinishing
        ) return false
        val enabled = action == "enable"
        if (appLockEnabled() != !enabled) return false
        val saved = runCatching {
            val prefs = activity.getSharedPreferences(PREFS, Activity.MODE_PRIVATE)
            if (!prefs.edit().putBoolean(APP_LOCK, enabled).commit()) {
                // Android can change the in-memory map before a disk failure.
                // Keep protection on rather than accepting an uncertain write.
                prefs.edit().putBoolean(APP_LOCK, true).commit()
                false
            } else {
                true
            }
        }.getOrDefault(false)
        if (!saved) {
            applyScreenProtection(activity, true)
            return false
        }
        restoreScreenProtection(activity)
        return appLockEnabled() == enabled
    }

    fun coverOnPause() {
        pauseEpoch++
        pendingPolicy = null
        pausedDuringPrompt = pending != null
        if (closed || curtain != null || appLockEnabled() == false) return
        val decor = activity.window.decorView as? ViewGroup ?: return
        val content = activity.findViewById<View>(android.R.id.content)
        content?.let {
            contentAccessibility = it.importantForAccessibility
            it.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        }
        curtain = FrameLayout(activity).apply {
            setBackgroundColor(android.graphics.Color.BLACK)
            isClickable = true
            isFocusableInTouchMode = true
            decor.addView(this, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            requestFocus()
        }
    }

    fun revealAfterFlutterFrame() {
        val cover = curtain ?: return
        val epoch = pauseEpoch
        fun current() = !closed && epoch == pauseEpoch && curtain === cover
        fun requestSafeFrame() {
            if (!current()) return
            channel?.invokeMethod("coverForResume", pausedDuringPrompt, object : MethodChannel.Result {
                override fun success(value: Any?) {
                    if (value != true) return
                    cover.postOnAnimation {
                        if (current()) {
                            (cover.parent as? ViewGroup)?.removeView(cover)
                            curtain = null
                            activity.findViewById<View>(android.R.id.content)?.importantForAccessibility =
                                contentAccessibility
                        }
                    }
                }
                override fun error(code: String, message: String?, details: Any?) {}
                override fun notImplemented() {}
            })
        }
        requestSafeFrame()
        // A cold or recreated engine can miss the first channel message. Retry
        // once. No timer or button may directly reveal an unverified surface.
        cover.postDelayed({ requestSafeFrame() }, 1_000L)
        cover.postDelayed({
            if (current() && cover.childCount == 0) {
                val retry = Button(activity).apply {
                    text = "Retry VirtHelm startup"
                    setOnClickListener {
                        if (!closed && curtain === cover && activity.hasWindowFocus() &&
                            !activity.isFinishing && !activity.isDestroyed
                        ) activity.recreate()
                    }
                }
                cover.addView(retry, FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    Gravity.CENTER,
                ))
                retry.requestFocus()
            }
        }, 4_000L)
    }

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
                    "testDeviceUnlock" -> authenticate(result, "test")
                    "appLockEnabled" -> result.success(appLockEnabled())
                    "verifyAppLock" -> {
                        val action = call.argument<String>("action")
                        val enabled = appLockEnabled()
                        when {
                            action == "enable" && enabled == false -> authenticate(result, action)
                            (action == "disable" || action == "open") && enabled == true ->
                                authenticate(result, action)
                            else -> result.success("unavailable")
                        }
                    }
                    "commitAppLock" -> result.success(commitPolicy(call.argument<String>("action")))
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun screenProtected(): Boolean =
        activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0

    private fun setScreenProtected(enabled: Boolean): Boolean {
        if (!enabled && appLockEnabled() != false) return false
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

    private fun authenticate(result: MethodChannel.Result, action: String) {
        if (closed || pending != null || !activity.hasWindowFocus() || !canProbe()) {
            result.success("unavailable")
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.success("unavailable")
            return
        }
        pendingPolicy = null
        val sequence = ++probeSequence
        val started = SystemClock.elapsedRealtime()
        val initialEpoch = pauseEpoch
        pending = result
        val signal = CancellationSignal()
        cancellation = signal
        promptTimeout = Runnable {
            if (pending != null && sequence == probeSequence) {
                finishProbe(sequence, "unavailable")
                signal.cancel()
            }
        }.also { mainHandler.postDelayed(it, PROMPT_MS) }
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
                .setTitle(when (action) {
                    "open" -> "Unlock VirtHelm"
                    "enable" -> "Enable VirtHelm app lock"
                    "disable" -> "Disable VirtHelm app lock"
                    else -> "Test device unlock"
                })
                .setSubtitle(if (action == "test") "Does not enable app lock" else "Verify with Android")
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
                        val credential = auth.authenticationType ==
                            BiometricPrompt.AUTHENTICATION_RESULT_TYPE_DEVICE_CREDENTIAL
                        val current = !activity.isDestroyed && !activity.isFinishing &&
                            SystemClock.elapsedRealtime() - started in 0L..PROMPT_MS &&
                            (pauseEpoch == initialEpoch || (credential && pauseEpoch == initialEpoch + 1))
                        if (!proof || !current) {
                            finishProbe(sequence, "unavailable")
                            return
                        }
                        if (action == "enable" || action == "disable") {
                            pendingPolicy = action
                            policyExpires = SystemClock.elapsedRealtime() + 5_000L
                        }
                        finishProbe(sequence, if (credential && action != "test") "deviceCredential" else "verified")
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
        promptTimeout?.let { mainHandler.removeCallbacks(it) }
        promptTimeout = null
        cancellation = null
        dropProbeKey()
        result.success(status)
    }

    // The throwaway alias protects only a random challenge and never wraps,
    // replaces or migrates PVE/PBS secrets. Diagnostic prompts cannot enroll.
    fun close() {
        closed = true
        pendingPolicy = null
        promptTimeout?.let { mainHandler.removeCallbacks(it) }
        promptTimeout = null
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
        private const val APP_LOCK = "app_lock"
        private const val PROMPT_MS = 90_000L
        private const val PROTECT_SCREEN = "protect_screen"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val PROBE_KEY = "virthelm.local_unlock_probe_v1"

        private fun authenticators(): Int =
            BiometricManager.Authenticators.BIOMETRIC_STRONG or
                BiometricManager.Authenticators.DEVICE_CREDENTIAL

        fun restoreScreenProtection(activity: Activity) {
            val enabled = runCatching {
                val prefs = activity.getSharedPreferences(PREFS, Activity.MODE_PRIVATE)
                prefs.getBoolean(APP_LOCK, false) || prefs.getBoolean(PROTECT_SCREEN, false)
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
