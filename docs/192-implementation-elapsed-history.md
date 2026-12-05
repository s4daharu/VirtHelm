# Plot history readings by elapsed time

VirtHelm 0.1.149 corrects the time axis on guest CPU/memory, node
CPU/memory and storage usage history. Previously, every pair of readings
was drawn the same distance apart, even if samples were missing or
arrived irregularly. A continuous line also crossed gaps with no data.

- Points now sit at the original UTC timestamp's position between the first
  and last usable readings. The selected request window is not a promise
  that both ends or every interval in that window returned usable data.
- A dot is an observation. No line or filled area implies intermediate
  readings. Tap the plot to select the nearest observation by elapsed time.
  The keyboard controls and data table still expose the original readings
  and timestamps, including readings with coincident times.
- Readings without a chronological time axis are explicitly shown in sample
  order. Identical timestamps have one centered time position and stay
  individually reachable through the reading controls or table.

This is presentation-only. It changes no request, timeout, RRD parser,
forecast, authorization, storage or background behavior. Synthetic widget
regressions cover irregular time spacing and selection, coincident times,
nonchronological fallback, narrow large-text layout, and stale scope. Live
8.4/9.2 and Android/TalkBack acceptance remain open.
