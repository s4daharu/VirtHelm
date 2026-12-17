# Dated backup recovery-point history

In **Guest → Recovery → Backups**, expand **Recovery-point history**
after loading archives on a storage. It summarizes distinct reported
creation times from the current exact-guest archive list: the oldest
and newest dated points, and the longest observed interval with its UTC
endpoints. If intervals tie, the earliest is shown. Zero or one distinct
dated point does not produce an interval.

The summary is bounded to the first 500 rows. Exact duplicate volume
dates collapse, volumes with conflicting dates are excluded, and absent,
nonpositive or future dates are not used. Multiple archives with the
same creation time represent one dated point for this summary. Incomplete
lists, exclusions or the local row bound make it a partial view even
when a gap can be calculated.

These are intervals between reported archive dates, not evidence of
missed jobs, a retention audit, backup integrity, or recovery-point
guarantees. Only the current listing is used: refreshing or changing
storage or losing the existing read scope withdraws the card. Expanding
the card neither reads PVE/PBS nor writes anything, and does not enable
restore. See [archive read scope](90-implementation-guest-backup-archive-read.md).
