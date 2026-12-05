# Mobile alert-rule review

VirtHelm 0.1.92 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md)
in Incidents → Threshold rules. The editor puts the target first and separates
trigger, recovery, and severity. Add or Save stays in view while the form
scrolls. The recovery text distinguishes strictly below the threshold from
at or below the configured clear point, matching the existing evaluator.

The editor keeps the permitted 1–100% threshold range and preserves the
exact saved duration, including values outside the presets. Saved rules can
be edited when their target is not in the current overview, even if it is
empty. The list describes supported scheduled checks without implying they
are automatically enabled. A connection scope change hides the editor and
open target picker and blocks saving.

The change adds no reads, automation, permissions or server mutations.
Foreground evaluation, scheduled synchronization, and rule storage format
are unchanged. Saving configuration does not count as a live sample.

Local verification on Flutter 3.44.4: 560 Flutter tests, 24 Python tests,
formatting, static analysis, locked dependencies and generated Android
runner hardening. Widget regressions cover editing a saved unseen target with
a non-preset duration, 320 dp at 200% text, and connection-scope redaction.
Phone, TalkBack and live Proxmox checks remain separate.
