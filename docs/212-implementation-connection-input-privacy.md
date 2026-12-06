# Connection input privacy

VirtHelm 0.1.169 masks a revealed Proxmox API token again when the app
loses foreground focus or you leave the credential step. Returning with
the setup screen open keeps the unsaved input but requires another tap
to reveal it. This does not change connection checks, saved-token
handling, or the Android credential vault.

For both Proxmox VE and Backup Server, the address, token ID and secret
fields ask the Android keyboard not to learn from their input and disable
suggestions and autocorrect. The Backup Server token stays masked at all
times; its existing session-only behavior remains unchanged. The keyboard
request is the [Flutter Android IME setting](https://api.flutter.dev/flutter/material/TextField/enableIMEPersonalizedLearning.html),
not a guarantee about third-party keyboard behavior. Existing PVE
autofill and intentional paste still work as before.

A masked value is not an app lock or screenshot protection. A user can
still explicitly reveal the PVE token while editing. For screen capture
protection, use [Settings → Security & privacy](181-implementation-local-security-foundation.md).
Synthetic widget checks cover re-masking on focus loss and leaving the
credential step, preserving the draft, and the PVE/PBS keyboard options.
Physical Android, keyboard and task-switcher behavior remain unverified.
