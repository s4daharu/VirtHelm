# Explain scheduled-check timing before opt-in

VirtHelm 0.1.225 puts the inexact timing warning in the Schedule card,
above the opt-in control. Battery settings, network and VPN may delay
checks. The interval control shows requested durations instead of “Every”
labels. The evidence panel still distinguishes the last attempt from the
last complete check; a missing run is not continuous coverage.

A socket-free widget test checks that the warning is visible before opt-in
and that selecting 15 minutes configures the selected connection. The
existing large-text test checks a persisted non-default interval and run
evidence. This advances AC-11 wording coverage without changing WorkManager
constraints, notification permissions, policy, or delivery behavior.
Physical Android timing, battery-policy and notification acceptance remain
open.
