# Expire storage history when the read session ends

VirtHelm 0.1.198 binds on-demand storage history to a validated read
session and one uniquely visible node/storage pair. A network outage
or authentication/configuration change invalidates the existing read
even if the selected connection does not change. Late results and
failures from the old read cannot replace newer history.

The chart, comparison and sample table no longer show the expired data.
The Capacity page remains usable for the overview, and recovery requires
a new tap on Load history. No new requests are made automatically.
Storage metrics remain memory-only. No API contract, mutation capability,
permissions, or forecasting logic changed.

Synthetic controller tests cover delayed data and authentication errors
after network recovery. Widget tests cover loaded data disappearing,
recovery without automatic loading, and a late result after a new request.
No physical Android or live Proxmox testing was performed.
