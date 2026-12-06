# Foreground alerts require current evidence

VirtHelm 0.1.173 no longer counts a foreground refresh toward threshold
alerts or incident-history updates if the app left that foreground session
or the inventory observation expired while the remaining reads were
pending. A delayed low reading is not enough to clear an active alert.
The next eligible refresh may clear it only if the rule's existing
conditions are met.

An interrupted sample sequence restarts confirmation. This includes a
failed inventory refresh, leaving the foreground, observed network loss,
or authentication loss. Active incidents are retained, not reset. The
change does not add a network request or change scheduled Android checks,
threshold values, notification settings, or authorization policy.

Synthetic controller tests hold a supplemental read while the inventory
expires or the foreground session changes, then check a fresh read.
A separate test confirms a failed inventory poll breaks the sequence of
consecutive samples. This advances AC-10 foreground coverage only; live
network, device lifecycle and Android background evidence remain open.
