# Keep conflicting task results unknown

VirtHelm 0.1.197 no longer treats a separate exit result as an override
when a recent Proxmox task already reports a terminal result. The two
results must agree; `OK` is recognized without regard to case. Both
archived result-only rows and stopped rows with a separate result
remain supported. A running row still reports running, not its exit field.

In foreground Tasks, a conflicting row remains inspectable but shows
Unknown. It does not create a failed-task incident or present a backup
task as successful. In scheduled checks, conflicting evidence makes the
check incomplete, preserving the previous task alert state and saved marker.
No API requests, permissions, cadence, or delivery rules changed.

A synthetic gateway test covers task labels, incident inclusion, and the
latest backup result. Kotlin fixtures cover matching and conflicting
results in the scheduled parser. Live Proxmox and Android WorkManager
runtime were not tested.
