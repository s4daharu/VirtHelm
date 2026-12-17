# Restore-preflight source evidence and offline boundaries

- [Restore preflight source evidence](restore-preflight-source-evidence.md)
  shows the rechecked archive separately from the destination. A matching local
  report remains clearly user-reported, not server verification.
- The [offline restore rehearsal](377-validation-offline-restore-rehearsal.md)
  rejects invalid initial observations. Its tests now distinguish wrong-node,
  wrong-kind, and template candidates from the intended stopped guest, and
  ensure expiry during task tracking cannot be repaired by a late success.

Both changes preserve the app's GET-only preflight. No new API endpoints,
permission changes, persistence formats, restore operations, devices, or live
server tests are part of this checkpoint. The
[release acceptance handoff](278-release-acceptance-handoff.md) still applies.
