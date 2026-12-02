# Accessible, fail-closed operation reviews

VirtHelm 0.1.79 completes the source-level confirmation follow-up from the
[physical Android UI review](121-physical-device-ui-review-2026-11-24.md).
It covers migration, snapshot deletion and rollback, empty QEMU creation,
unprivileged LXC creation, and full same-node template cloning.

## What changed

- The reviews start at the target and impact, without automatically opening
  the keyboard. The heading and details scroll together; Cancel and the
  guarded submit action remain separate. The snapshot action chooser also
  scrolls on short screens.
- Every review still requires the exact typed snapshot name or VMID. The
  reviewed inventory is bound to the dialog. When it changes or ceases to be
  safe, the review becomes a cancel-only screen with a reason. An already
  typed confirmation never re-arms. Reopen the operation to review fresh
  details and type again. On connection or identity loss, details are
  redacted.
- Migration checks the exact reviewed source and uniquely online destination,
  and provisioning checks local VMID availability. UI gates supplement, not
  replace, the controller's existing server preflight, permission checks,
  single mutation request, task polling and uncertain-outcome handling.

## Verification boundary

Widget regressions cover 320, 360 and 412 dp layouts, enlarged text, opening
the snapshot chooser, wrong or missing typed confirmations, and expiry without
submission or automatic re-arming. Local validation used pinned Flutter 3.44.4: formatting, fatal-info analysis,
523 Flutter tests with coverage, 24 Python tests, workflow lint, and the
generated Android runner checks passed. An Android debug APK was compiled
with ARM64 Flutter libraries and its APK signature verified. No endpoint, dependency,
credential handling, or signing change is included.

Repeat the flow on a signed build with a physical Android device and spoken
TalkBack. Use disposable PVE fixtures for any real mutation. This change is
not physical-device sign-off or a production compatibility claim.
