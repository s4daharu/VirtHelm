# Foreground threshold sample validity

VirtHelm 0.1.175 uses CPU readings from exactly one online node or one
running, non-template guest with an unambiguous cluster VMID. Missing
and non-finite CPU values are not readings. A zero reported for an
offline node or stopped guest neither starts nor clears a CPU alert.

Foreground storage rules use the reported used/total byte counts,
without clamping contradictory counts to 100%. Disabled or inactive
storage and impossible counts do not qualify. If a sample is unusable,
the app keeps an already active alert unresolved and resets any
in-progress confirmation. A later valid reading can clear it under the
existing threshold rule.

Synthetic tests cover offline and stopped resources, templates,
duplicate VMIDs, non-finite CPU, disabled/inactive storage and
used bytes exceeding capacity. The existing UI capacity summaries
and scheduled Android checks are unchanged. Live and physical device
acceptance remain open.
