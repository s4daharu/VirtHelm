# History point inspection

VirtHelm 0.1.139 lets operators inspect the plotted samples in node CPU and
memory, guest CPU and memory, and storage usage history. Tap the chart or
select **Inspect readings**, then step backward or forward with the labeled
buttons or left/right keyboard arrows. The value is shown as a percentage and
the timestamp is explicitly UTC. The marker identifies the selected sample;
the timestamp comes from that sample, not an interpolation. The data table
remains available.

Inspection reuses the loaded, session-scoped time series. It makes no requests,
adds no persistent data, and does not change any Proxmox permissions or
operations. The selection resets when the chart response or timeframe
changes, or when its profile, resource, or request becomes invalid. Chart
responses without paired timestamps do not offer point selection.

Synthetic widget tests cover touch and keyboard selection with irregular
timestamps, large text, refresh and invalidation, and passive charts.
Physical Android, TalkBack and the live PVE 8.4/9.2 acceptance matrix remain
open.

Local verification with pinned Flutter 3.44.4: 689 Flutter tests, clean
analysis and formatting, documentation/source/premium checks, 24 Python
delivery tests, generated Android runner hardening checks, and a successful
ARM64 Dart release compile. Full Android APK packaging remains a hosted CI
check.
