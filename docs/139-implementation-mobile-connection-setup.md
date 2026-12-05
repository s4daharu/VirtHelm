# Mobile connection setup

VirtHelm 0.1.96 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

Setup and editing keep the current step's action above the keyboard.
Verification presents one primary action at a time: Test first, then Save
only after successful inventory access. A successful test can be repeated
explicitly; returning to an earlier step requires a new test. Testing and
saving have separate progress and error messages.

The test reports HTTPS server identity separately from inventory access.
A response with certificate verification disabled is never labeled
Connection verified. Inventory 401 and 403 results give different next
steps and cannot enable Save. The review still shows the exact normalized
origin and the credential choice without showing the secret.

No connection API, credential storage, TLS policy, or persistence behavior
was changed. The explicit insecure confirmation remains required both at
test and save, and saving still rechecks the configuration.

Local verification on Flutter 3.44.4: 567 Flutter and 24 Python tests,
formatting, static analysis, locked dependencies and generated Android
hardening checks. The setup regression covers 320 dp at 200% text with
keyboard insets, auth and permission failures, and stale test invalidation.
Physical Android, TalkBack and live Proxmox validation remain separate.
