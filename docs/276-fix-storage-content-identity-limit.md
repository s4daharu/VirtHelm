# Check storage content identities before applying the display cap

VirtHelm 0.1.234 checks every row in a storage content response of up to
1,024 rows before displaying at most 256 unique names. A conflicting row
outside the display limit can no longer leave a plausible but ambiguous
installer name or guest volume in the list. A recognizable conflicting
identity is excluded even if its type or VMID metadata is malformed.
Larger responses withhold the whole list and show a distinct size-limit
message rather than a misleading empty result.

The installer and guest volume views keep their existing node, storage,
content filter and foreground scope. There is no paging request, new
permission, data retention, or storage change. The existing GET contracts
are documented in [installer media](191-implementation-storage-installer-media.md)
and [guest volumes](194-implementation-storage-guest-volumes.md).

Synthetic parser checks cover off-screen duplicates, reversed row order,
logical VM volume aliases and the scan boundary. The large-text widget
fixture checks a late oversized result and the explicit limit message when
the user selects the type again. Live storage backend/ACL and physical
Android checks remain open.
