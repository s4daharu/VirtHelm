# Withhold Ceph entries when identity checks cannot finish

The pool list used to stop checking identities at its display limit.
A later row claiming the same pool name or ID could leave an earlier
pool and its measurements visible. The scan now checks all rows up to
1,024 while displaying entries only from the first 256. As before,
malformed rows may still make a readable name or ID ambiguous. Independent
pool readings are kept when the identity scan completes.

The OSD view still limits traversal to 1,024 entries across 24 levels.
If there is another entry or a deeper nonempty branch to inspect, no
OSD observations are shown: an uninspected branch could dispute an
earlier ID. The limits still permit a complete tree exactly at the
entry limit. Incomplete scans are labeled as unverified rather than
empty, without altering the other Ceph view or any request scope.

Tests cover late conflicting names and IDs, exact scan limits, a wide
or deep OSD tree with otherwise-readable entries, and the large-text
Ceph detail path through a denied and then an oversized result. Reads
stay explicit, session-bound and read-only. Live Proxmox, restricted
Ceph ACL and physical Android acceptance remain open.
