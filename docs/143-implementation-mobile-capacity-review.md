# Mobile Capacity review

VirtHelm 0.1.100 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

Home puts the current snapshot outcome first. Elevated readings have
separate metric, resource, percentage and visual indicator lines. When no
reading is elevated, the message is explicitly limited to the sample; missing
and unscanned resources stay unknown. Coverage and limits keeps measured and
missing counts, and the capped-scan label, visible even when collapsed.

The underlying evaluator, threshold, candidate limits, priority order and
five-card limit are unchanged. The section remains read-only, is unavailable
for stale or incomplete reads, and does not aggregate storage, forecast
capacity, add polling or perform any action.

Local verification on Flutter 3.44.4: 575 Flutter and 24 Python tests,
formatting, analysis, locked dependencies and generated Android checks.
The added test checks capped evidence at 320 dp and 200% text and confirms
that a stale transition removes resource details and measurements.
Physical Android, TalkBack and live Proxmox validation remain separate.
