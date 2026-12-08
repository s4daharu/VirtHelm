# Verify backup reporting identities across bounded responses

The schedule, job inclusion, and unmatched-guest reports check up to
2,048 returned identities before projecting their existing first
128, 200, and 500 entries. A duplicate in the undisplayed tail can
dispute a previously visible job or guest, even if the duplicate's
other fields cannot be read. Independent trustworthy entries remain.
Oversized responses show an explicit warning instead of implying an
empty or verified report.

An inclusion row checks up to 256 volume identities before counting
the first 64 entries. Aliases such as a guest-prefixed identifier and
its bare equivalent dispute the same volume. A volume list over the
scan limit does not show included or excluded counts, while the
independently identified guest can still be shown.

Socket-free parser and narrow, large-text screen fixtures cover the
scan limits, malformed late duplicates, and preservation of independent
rows. No endpoint, permission, archive drill-down requirement, or
mutation guard changes. Live Proxmox and Android acceptance remain open.
