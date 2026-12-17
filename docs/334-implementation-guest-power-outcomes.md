# Per-guest power outcome reconciliation

This is a socket-free transition layer for GUEST-023 / AC-07, not a batch
execution feature. It has no gateway, command, poller, retry, persistence or
UI. [Guest power checks](330-implementation-guest-power-checks.md) stay
read-only. A future executor would still need its own live authorization,
approval, per-guest reservation and single-submission guards.

`PowerBatchOutcomes` holds a maximum of ten distinct VMIDs in one profile
and connection generation. Only exact selected guest objects with matching
power state and a completed read check can receive synthetic task evidence.
A missing node's display placeholder, a server-relative `localhost` alias or a
malformed node name cannot identify a target. One row cannot complete a
different row.

- A receipt must match the guest node, VMID, kind and requested action.
  The [PVE UPID format](https://github.com/proxmox/pve-common/blob/master/src/PVE/UPID.pm)
  permits an extra digit in the process start field. Only the standard
  [VM](https://github.com/proxmox/qemu-server/blob/master/src/PVE/API2/Qemu.pm)
  and [container](https://github.com/proxmox/pve-container/blob/master/src/PVE/API2/LXC/Status.pm)
  power worker names are recognized. HA or other unrecognized workers do
  not count as a match.
- Receipt means running, not success. A terminal status must have a clear
  exit result for the exact task. Ambiguous receipts, verification timeout
  or conflicting evidence leave that guest unknown, with no replay path.
- A one-use inventory ticket covers only guests already terminal before the
  read began. A later completion needs another read. The caller must start
  a new authenticated read for that cohort, not reuse an in-flight refresh:
  `fetchedAt` records a result time, not proof of when the request started.
  Supply a clean response or report failure. Missing, stale,
  ambiguous, moved or changed targets stay unknown; the task outcome is
  retained separately. Success requires both an OK task and the expected
  state. Running after reboot is consistent with the task, not proof of a
  new boot. A failed task cannot be promoted by seeing the requested state.

Run `flutter test --no-pub test/guest_power_outcomes_test.dart` in `app/`.
Synthetic fixtures exercise mixed outcomes, all four actions, reconnected
sessions, invalid receipts and late inventory. No live power commands,
HA behavior, process-death recovery or physical Android behavior were tested.
