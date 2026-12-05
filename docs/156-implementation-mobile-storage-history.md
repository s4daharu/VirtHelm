# Mobile Storage history coverage

VirtHelm 0.1.113 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

- Storage history separates the current per-node capacity snapshot from
  the requested historical range. The chart reports how many retained
  observations have a usable capacity ratio and how many were unplottable.
  Malformed rows and local truncation are reported separately.
- Real zero utilization can be plotted; a missing or invalid ratio cannot.
  An open table expires if its exact storage or connection is lost and does
  not resume automatically. The table header scrolls at large text, while
  Close stays visible. History remains on-demand and read-only.
- Storage change and runway calculations, along with their evidence gates
  and interpretation limits, are unchanged.

Local checks cover mixed storage data and table expiry at 320 dp and 200% text.
Physical Android, TalkBack, and live Proxmox verification remain separate.
