# Mobile Home workload preview

VirtHelm 0.1.99 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

Home previews up to three non-template workloads and puts favorites from the
active connection first. When more are visible, the preview states how many
are shown. Browse guests opens the existing searchable Guests workspace,
where templates and existing saved views remain available. The Home count
and preview come from a single pass over the current workload snapshot,
without sorting the whole list.

Workload names and identity wrap at large text sizes. Retained snapshots are
labeled and cached rows remain display-only with no actions or details. This
does not change the cache policy, token scope, guest actions, or Proxmox calls.

Local verification on Flutter 3.44.4: 574 Flutter and 24 Python tests,
formatting, analysis, locked dependencies and generated Android checks.
Regressions cover 5,000 synthetic records, favorites and template exclusions,
cached inventory, and the browse action at 320 dp and 200% text.
Physical Android, TalkBack and live Proxmox validation remain separate.
