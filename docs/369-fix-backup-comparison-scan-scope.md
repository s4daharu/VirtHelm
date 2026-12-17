# Distinguish incomplete backup comparisons and stop obsolete reads

The [read-only guest archive view](90-implementation-guest-backup-archive-read.md)
compares accessible backup storage for the current exact guest. The existing
Dio archive parser already records both a truncated result and a reached
scan limit when its wire-scan cap is reached. Comparison now classifies any
inventory marked incomplete, including a standalone scan-limit flag, as
partial rather than treating its visible results as complete.

A partial comparison with no visible match now says **No matching archive
confirmed** and explains that matching archives may exist outside the check.
A fully read empty comparison remains **No matching archive visible**.
Neither result certifies archive integrity, absence elsewhere, or ability
to restore.

Leaving or covering the comparison expires its view and stops it from
starting the next pair of storage reads. An already-running request may
finish, but its comparison result is discarded. Reopening explicitly allows
a new review for the current guest and storage observation. Current-session
authentication-loss handling still applies to an in-flight response.

Synthetic tests cover the standalone scan-limit marker, partial versus
complete empty results, and both Back and covering the comparison while
reads are in flight. This adds no endpoint, permission, write, or live
PVE 8.4/9.2 or physical Android verification.
