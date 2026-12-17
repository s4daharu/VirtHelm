# Android foreground app lock (SEC-05 preview)

The [device unlock diagnostic](181-implementation-local-security-foundation.md)
is still available without enrollment. New app-lock enrollment is **off in
standard builds** pending Android and independent security review. A reviewed
lab build can opt in with `--dart-define=VIRTHELM_APP_LOCK_PREVIEW=true`.
The flag only controls enrollment. An existing lock is still enforced and
can be removed after verification, including on returning to a standard build.

## Operator flow

On Android 11+ with a secure device lock, open **Settings → Security & privacy
→ App lock** in the preview. Confirm the change, then verify with a strong
biometric or the system screen lock. Both enrollment and removal require a
fresh Android prompt. VirtHelm has no app PIN or bypass. Capture protection
is forced on while enrolled and reverts to its separate setting on removal.

Unlock before viewing connections after restart, losing foreground focus or
changing the active profile. Open routes, dialogs and draft form input close
when the gate takes over. Notification taps wait for an unlocked foreground;
opening from the launcher or widget does not grant access. This protects the
local interactive interface, **not** remote Proxmox authentication, access to
a compromised device or someone who knows the current device credential.
Scheduled checks, external notifications, widgets, previously submitted jobs
and credential storage are independent. Locking does not revoke tokens,
cancel remote jobs, or discard the controller's operation safety state.

## Recovery and scope

If enrollment fails, check the reported policy rather than assuming success.
If unlock fails, retry with the current secure Android credential. After
screen-lock removal, set a secure screen lock in Android settings and retry.
Every verification uses a fresh Keystore challenge, so no prior challenge key
or captured biometric is needed. The policy remains enabled during failure;
an unreadable policy blocks access. If Flutter cannot acknowledge a safe
frame on resume, the native privacy cover retries once, then offers a
non-destructive activity restart. It never uncovers a private frame on a
timeout. On persistent OS failures, restore device support before retrying.

The bridge requires a matching [BiometricPrompt](https://developer.android.com/reference/android/hardware/biometrics/BiometricPrompt)
per-operation [Keystore](https://developer.android.com/reference/android/security/keystore/KeyGenParameterSpec.Builder)
cipher result. Only an explicit device-credential proof may span one Android
credential-activity round trip. A pause, stale profile, closed activity,
timeout or cancelled biometric does not count as proof. Native policy updates
need a one-use action-bound authorization. No grant, nonce, biometric, local
PIN or ciphertext is persisted. The device stores a policy flag separately
from the token vault, not a new encryption layer over profile credentials.

## Validation boundary

Synthetic coverage exercises startup before vault access, cancel/retry, stale
proofs, disabled-policy notification delivery, restart, profile changes,
discarded dialogs, capture protection controls and 320 dp at 200% text.
Kotlin compilation and delivery checks do not prove Android prompt behavior.
Keep normal enrollment gated until real credential-only and strong-biometric
phones, Android 8–10 unsupported states, credential rotation, process death,
multi-window, task switcher, notification entry, TalkBack and independent
security review pass. No live PVE or PBS mutation is required by this feature.
