# Compact phone layouts and guest section navigation

VirtHelm 0.1.80 addresses the responsive detail and layout work noted in the
[physical Android UI review](121-physical-device-ui-review-2026-11-24.md).

- **Guest details:** A fixed section menu lists every tab and marks the
  selected section. It uses the same tab controller as taps and swipes. It
  does not load metrics, permissions, configuration, or recovery data.
- **Home:** A compact snapshot indicator and count summary leave room for
  infrastructure status. Nodes and Storage precede the detailed capacity
  review. Cached, stale, offline, partial and unavailable states remain
  distinguishable; no readings are treated as live or healthy by default.
- **Storage:** List rows prioritize the name, state, percentage and capacity
  without ellipsizing the values. Open Storage details for the complete
  content-type list.
- **Settings and Connections:** Settings are grouped by intent. The connection
  cards separate their TLS status from routine actions and keep the confirmed
  Remove action apart. The same controls and persisted preferences remain.

The widget checks cover access to off-screen guest sections at 200% text,
the Home content order, wrapping storage capacity and full details on narrow
phones, and persisted settings. Local checks passed on pinned Flutter 3.44.4:
526 Flutter tests with coverage, 24 Python tests, formatting, static analysis,
workflow lint and Android runner hardening. No request, mutation or credential policy
changed. The separate guest browsing/filter layout and physical Android
TalkBack verification remain open.
