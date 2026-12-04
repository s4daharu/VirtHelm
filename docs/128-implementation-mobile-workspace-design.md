# Mobile workspace redesign

Version 0.1.85 uses the same five workspace destinations. Each has a distinct
title, with the active server, inventory freshness and any TLS verification
warning in a separate line that can wrap. Refresh and connection switching
remain available from each destination. The large-text navigation retains
destination names in accessibility semantics as well as a visible current label.

- Home uses clearly separated labels and values in a responsive infrastructure
  summary. It keeps nodes and storage ahead of capacity analysis. Count semantics
  combine the label and value; cached labels and stale-state warnings remain.
- Connection setup names the task directly, shows the current step in text and
  uses a segmented progress track. Choosing a saved server remains explicit.
- Guest, node and storage overviews share one identity hierarchy with wrapping
  names and a separate status row. The details tabs and existing actions stay in
  place.
- Guest search and recent task search have a dedicated clear control. Task
  filter fields stack when space or text scaling makes side-by-side fields too narrow.
- Incident severity counts reflow at large text. Settings sections add scannable
  icons; screen headings, tabs, dialogs and navigation use shared styling across
  light, dark, high-contrast and AMOLED themes.

This is a UI change. It introduces no API calls, new privilege requirements,
storage changes or changes to confirmation, preflight or task reconciliation.
Widget checks use synthetic data; physical Android, TalkBack and live Proxmox
acceptance are separate.

Local validation passed on pinned Flutter 3.44.4: 536 Flutter tests, 24 Python
tests, Dart formatting and analysis, lockfile integrity, repository checks, and
the generated Android runner hardening check. The mobile tests exercise the
five destinations at up to 200% text scaling and keep TLS and snapshot context
visible. Android APK compilation and signing are tracked separately in CI.
