# Verify snapshot and archive identities beyond the displayed rows

Recovery inventory reads check identities across up to 2,048 returned
entries before exposing information from the first 500. A repeated
snapshot name or backup volume in the undisplayed tail can dispute an
earlier row, even if the peer cannot be decoded as metadata. Other
independent rows remain visible. Larger replies yield no entries and
are identified as too large to verify, not empty.

An archive read with incomplete coverage identifies the first dated
result as the latest visible archive, without claiming it is the newest
on the server. An undated record receives no latest label. These lists
still do not prove data integrity or successful recovery.

Synthetic GET fixtures cover the scan boundary, malformed duplicates
and independent rows. The recovery widget checks the latest-visible
label. Existing snapshot reviews and restore-source preflight still
require their prior evidence; no permissions, requests or mutation
capabilities change. Live Proxmox and physical Android gates remain open.
