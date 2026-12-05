# Android local security foundation

VirtHelm 0.1.138 adds two controls to **Settings → Security & privacy**.
Neither changes how VirtHelm signs in to Proxmox or accesses its token vault.

- **Screen capture protection** is off by default and applies device-wide
  within VirtHelm, not to one connection. Android’s secure-window flag blocks
  supported screen captures and recent-app previews. The native activity
  restores the setting before Flutter renders. A failed save does not clear
  the current window protection. This is not an app lock and does not prevent
  someone photographing the screen.
- **Test device unlock** runs on Android 11 and newer when a secure device
  lock is configured. Android prompts for a strong biometric or the phone’s
  lock-screen credential. The test passes only after the approved prompt
  authorizes a one-use encryption operation with an Android Keystore key.
  It tests a disposable random challenge, not a PVE/PBS credential. Cancelling,
  invalidating or failing the prompt does not report success. The test does
  not enable automatic locking or alter existing access.

The native preference stores only a screen-protection flag. The unlock
diagnostic stores no challenge, ciphertext, local PIN, or profile credentials.
It requests no camera, fingerprint data, network operation or cluster action.
The app uses [Android's protected-window API](https://developer.android.com/reference/android/view/WindowManager.LayoutParams#FLAG_SECURE)
and [Android's per-operation authentication contract](https://developer.android.com/identity/sign-in/biometric-auth#auth-per-use-keys).
Other Android/OEM capture paths and physical device behavior are not certified.

## Gate before automatic app lock

Treat this as the first SEC-05 slice and not as shipped automatic app lock.
The next slice must hold routes, notifications and sensitive content behind a
foreground unlock gate on both cold start and resume. It must not mistake a
system prompt lifecycle event for a successful unlock. Confirm a supported,
explicit recovery path after device credentials change or a key is invalidated
without silently disabling an opted-in lock. Keep PVE authentication, the
credential vault and already-consented background checks separate.

Before enabling that policy, test real phone credentials and cancellation,
process death, task-switcher capture, lock-screen notification taps, activity
recreation and a 200%/TalkBack walkthrough. Verify on API 30+ with device
credential only and with a strong biometric, and verify the unsupported
state on API 26–29. Independent security review remains a release gate.

Local validation: 686 Flutter tests with coverage, 24 Python tests, Dart
formatting/analysis, generated Android hardening, standalone Kotlin compilation
of the native bridge against the Android SDK and Flutter embedding, and an
ARM64 Flutter bundle. The local Gradle distribution download blocked the
APK build; hosted Android CI remains the full native build gate.
