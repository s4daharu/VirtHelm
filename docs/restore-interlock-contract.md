# Disabled restore interlock contract

This is an offline, alternate-VMID coordinator and storage contract, not the
[restore feature](26-backup-disaster-recovery-pbs.md). Nothing in the app calls
it. It does not verify a server identity, manage Android storage, send a
request, reconcile an operation, clean up a guest, or expose an unlock.

- A future trusted identity provider must independently bind the same cluster
  token across reconnects, profiles and verified aliases. A session token must
  change whenever that authenticated connection or its authoritative scope
  changes. Neither a hostname nor a caller-invented token proves cluster
  identity. If this cannot be sourced safely, restore remains disabled.
- Confirm the exact alternate VMID once. An owner-scoped, in-memory
  confirmation is consumed before asynchronous work. Independent ready
  observations must match the same scope and full plan, and have advancing
  sequence numbers before and after the durable acknowledgement. The plan
  fingerprint must bind the exact archive and its identity, guest kind, node
  and target storage. These values are supplied evidence, not transport
  attestation. A short local monotonic window and immediate scope check guard
  the inert callback; the window is not a real-server allowance.
- The in-memory coordinator serializes nothing across processes. Its injected
  adapter must atomically compare the committed predecessor and publish the
  exact next image and its independent monotonic anchor, or fence incomplete
  state. Returning a durable acknowledgement requires survival of reopen.
  An unknown result is never an acknowledgement. It retires the current
  coordinator, and an adapter must either expose the durable hold or keep
  subsequent opens unavailable until uncertainty is independently resolved.
  An adapter unable to preserve that distinction cannot be wired in.
- The bounded, append-only ledger holds at most 32 keyed claim digests for a
  cluster-wide target VMID. It holds claims through failures, restarts and
  inconclusive outcomes; it has no release or eviction path. No profile,
  cluster token, session token, exact VMID, archive, task log or credentials
  are stored. The image marker binds the key to this ledger domain. A separate
  trusted anchor binds the exact image digest and revision to the domain.
  Matching an image hash alone does not authenticate it, and core cannot
  protect against simultaneous rollback of the primary and a compromised
  anchor. Missing, inconsistent, over-capacity or malformed storage is never
  initialized or repaired by the coordinator. Future first-use provisioning,
  key management, crash durability, and recovery need separate design.
- Even with acknowledgement and reloaded trusted state, the only action is
  a synchronous injected host-test callback that returns a nominal inert
  marker, not a future. It may not schedule work or produce operational side
  effects. A synchronous exception does not release the hold. A matching
  post-acknowledgement read is not
  a server reservation; another actor with direct access might still use the
  target. No live restore, request/response shapes, rollback, data integrity,
  application recovery or production acceptance is established.

Run `flutter test --no-pub test/restore_interlock_test.dart` in `app/`.
The host tests use an in-memory primary and a separately faultable monotonic
anchor. They exercise contract failures and in-flight races, not Android
process death, device persistence, a live Proxmox connection or recovery.
The [release acceptance gates](278-release-acceptance-handoff.md) are unchanged.
