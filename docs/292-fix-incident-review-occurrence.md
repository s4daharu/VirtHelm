# Keep incident reviews tied to the displayed occurrence

Acknowledge and Mark as unreviewed now apply only to the occurrence
the operator saw. The identity stays stable over continuous observations
and is replaced when a signal leaves the current view on complete
evidence and later returns, even when the display key and clock time
match. It is in memory only and is never stored with history.

Single actions and filtered batch confirmations also expire across
foreground, connection, authentication and network session changes.
A batch can still acknowledge its unchanged, currently visible subset.
A confirmation that changes nothing tells the operator to review the
current list. Review does not dismiss alerts, change server health or
send a Proxmox request; the alert detection policy is unchanged.

Synthetic ledger, controller and widget tests cover same-time
recurrence, mixed valid and expired selections, an old toggle after
another review and a confirmation left open across background/resume.
Physical device and live acceptance remain open.
