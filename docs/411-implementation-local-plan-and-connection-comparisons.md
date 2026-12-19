# Compare maintenance notes and saved connection counts

## Node Maintenance worksheet

Mark current worksheet notes as **Plan A**, then edit the existing worksheet
as **Plan B**. Compare notes per visible workload to spot different destinations
or incomplete nominations, including destination swaps hidden by group totals.
The reference belongs to one currently accepted roster and is cleared when
its evidence expires. See the [worksheet scope](397-implementation-maintenance-destination-worksheet.md).
This comparison does not apply a plan, verify fit, or start a migration.

## Saved connections

From a different saved connection, review its locally saved counts beside
the active connection's saved counts. Both sources and observation times are
shown separately. The reveal requires explicit consent and two current,
unambiguous, same-run local observations. It does not switch connections,
refresh either source, or infer that they refer to different physical clusters.
See the [saved-counts scope](393-implementation-saved-offline-counts-preview.md).

Both views are read-only and add no live gateway requests, writes, or
acceptance evidence. Production restore and other gated operations are unchanged.
