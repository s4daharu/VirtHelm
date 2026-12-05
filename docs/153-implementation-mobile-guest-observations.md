# Mobile Guest Metrics and I/O observations

VirtHelm 0.1.110 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

- Performance history shows the requested range, time of the read, response
  limits and sample coverage by metric. Zero is a real reading; an absent
  metric does not get a synthetic sample. History and comparison stay opt-in.
- Charts are hidden if the guest is no longer visible. An open data table expires
  when its guest or connection becomes unavailable. It cannot resume on its own.
- The I/O tab shows when cumulative byte totals were observed. It labels
  refreshing, partial, and last-observed readings, and distinguishes zero bytes
  from a counter not returned. The totals are not transfer rates.

Local widget checks cover a data table at 320 dp and 200% text, loss and return
of its guest, stale I/O counters, and zero versus unavailable readings. No
Proxmox endpoint, operation, or permission logic changes. Physical Android,
TalkBack, and live Proxmox verification remain separate.
