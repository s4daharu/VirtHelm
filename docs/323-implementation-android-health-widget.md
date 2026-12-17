# Android home screen summary

Add **VirtHelm summary** from Android’s widget picker. Open **Settings →
Refresh & Home → Home screen widget** after a successful, certificate-verified
inventory read. Sharing is off by default and applies to all instances of this
widget for the current connection session only. Anyone who can see the home
screen can see those counts even when the app itself is locked.

- The widget shows the observation time in UTC, visible nodes online / visible
  nodes, and running / visible non-template guests. These are permission-limited
  observations, not proof of complete coverage or a live health guarantee.
- The only tap is an immutable, explicit launcher intent. It opens the normal
  app entry point, subject to the same app lock, with no resource selection,
  operation, deep link payload, or permission to bypass the gate.
- No independent network access, account credentials, connection IDs, resource
  identifiers, or disk snapshot. The native channel accepts exactly four
  bounded counts and a timestamp. Empty or ambiguous node inventories,
  malformed guest rows, stale or future inventory, and late observations
  spanning a background transition are not published.
- Opt-out, connection changes (including same-profile reconnects), removal of
  the active profile, loss of network or authorization, and engine detach clear
  sharing. The previous engine cannot publish after replacement. Normal app
  backgrounding leaves the already shared observation visible.
- Counts expire 30 minutes after observation. Every render checks both wall
  time and monotonic age; only a fresh foreground reading can renew the
  summary. Android can delay a redraw during sleep or after process death,
  and the launcher can keep the previous display until then. The time stays
  visible; remove the widget if immediate removal cannot be confirmed.

## Validation boundary

The synthetic channel, settings, and Kotlin fixtures check scope changes,
expiry and count limits, missing/invalid values, stale callbacks and the
large-text opt-in control. Generated-runner checks cover receiver declaration,
layout and native source installation. Test launcher placement and resizing,
TalkBack, credential cancellation and unlock, switching connections, process
death, idle redraw timing and device reboot on Android before claiming
physical acceptance. This does not establish live PVE compatibility.

[Android widget provider and update guidance](https://developer.android.com/develop/ui/views/appwidgets)
