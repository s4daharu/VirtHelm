# Mobile Scheduled checks

VirtHelm 0.1.93 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md)
in Manage connections → Scheduled checks. The screen names the connection
and puts the latest outcome, attempt, complete check and notification before
configuration. Refresh status only reads saved evidence; it does not run a
check. If refreshing fails, available prior evidence is labeled and controls
wait for a successful read. Schedule, check types, delivery and privacy are
separate groups.

The editor keeps valid saved intervals that aren't among the presets. Rule
counts and scheduler configuration now read the saved rules for the selected
connection, not the active connection. A removed or changed endpoint/TLS
configuration cannot reuse an open screen, and a background status read
cannot overlap a configuration write from this screen.

No scheduled cadence, read scope, encryption, permission requirement or
delivery policy is broadened. Android scheduling remains best-effort and not
suitable for critical paging.

Local verification with Flutter 3.44.4: 563 Flutter tests, 24 Python tests,
formatting, static analysis, locked dependencies and generated Android
runner checks. Regressions cover a 320 dp detail at 200% text, a non-preset
interval, failed and in-flight status reads, and exact inactive-profile rule
and token selection. Physical Android and live worker behavior remain unverified.
