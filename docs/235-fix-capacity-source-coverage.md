# Keep fresh memory evidence when storage is unavailable

VirtHelm 0.1.192 keeps the **Home → Capacity review** memory readings
when the foreground inventory is fresh and complete but storage was
denied, incomplete, or unavailable. Previously a storage problem hid
both sources. The panel explicitly says **Storage not assessed** and
does not use last-observed storage, even when retained elsewhere in Home.
The storage read must be complete and belong to the current inventory
observation to count in capacity review.

Stale or incomplete foreground inventory still blocks the panel, and
the top-five ranking, per-node scope, and snapshot-only caveats are
unchanged. No new calls, polling, aggregation, or actions were added.

Widget coverage checks the transition from current storage to unavailable
and back without losing usable memory evidence. Controller coverage
checks that a storage response invalidated by network loss cannot become
current. No live PVE or physical Android validation was performed.
