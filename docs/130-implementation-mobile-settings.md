# Mobile Settings navigation

VirtHelm 0.1.87 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).
Settings now starts with a short index: workspace, preferences, and app
information. Manage connections still opens directly; the appearance and Home
rows summarize the current theme and refresh interval.

- Appearance, Home and refresh, notifications, offline data, security, and
  About each have their own scrollable view. The pinned Back control and
  Android Back return to the index without losing the scroll position.
- Incident alerts group foreground delivery, maintenance silence, lock-screen
  privacy, and help into separate cards. The index calls out active maintenance
  silence. The screen explains where to find per-connection scheduled checks.
- Offline and notification settings identify the connection they affect. Without
  an active connection, per-connection controls are disabled, while device
  lock-screen privacy remains editable. A quiet-hours dialog opened before a
  connection change or reconnect cannot save to the new session.
- Settings remains within its tab, so a notification can take the user directly
  to Incidents without an extra Settings route over it. License and connection
  screens retain their existing navigation.

The redesign does not change credential storage, PVE requests, authorization,
worker configuration, or preference formats. Physical Android, TalkBack, and
live Proxmox acceptance remain separate.

Local checks with Flutter 3.44.4 passed: 546 Flutter tests with coverage, 24
Python tests, formatting, analysis, locked dependencies, repository checks,
and generated Android runner hardening. Widget tests exercise every section at
200% text on 320–412 dp viewports, Android Back, the licenses route, incident
notification navigation, and refusing a stale quiet-hours edit after reconnect.
Test renders used synthetic data, not a phone or live server.
