# Require unique archive evidence for restore planning

VirtHelm 0.1.206 omits every copy of a repeated volume ID in a
[guest-scoped backup archive read](90-implementation-guest-backup-archive-read.md).
A malformed copy counts toward ambiguity, so it cannot leave another
copy looking unique. Independent valid volumes remain visible; the
existing ignored-record count tells the reader coverage is incomplete.

Read-only restore preflight can no longer confirm the source archive
from a locally truncated response, even when one copy was retained.
A missing or ambiguous source is shown as unconfirmed, not as proof
that the backup disappeared. The archive limit, GET routes and
permissions are unchanged. No restore action is introduced.

Credential-free fixtures cover duplicates, malformed peers, usable
independent archives, and a selected archive in a truncated response.
Live Proxmox and device validation remain open.
