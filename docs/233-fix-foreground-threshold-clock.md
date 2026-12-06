# Restart foreground confirmation after a backward clock step

VirtHelm 0.1.190 restarts a pending foreground alert window when a
qualifying reading is timestamped before its most recent sample.
Previously the pending count and earlier start time were retained,
which could confirm an incident before the new window had elapsed.

The sample count stops at the configured requirement. More readings
can still advance elapsed time, and equal timestamps add neither time
nor samples. Existing active alerts still follow their configured clear
threshold and hysteresis. This matches the pending-window behavior of
[scheduled checks](226-fix-scheduled-threshold-confirmation.md), without
changing scheduling, storage, delivery, or network requests. Forward
clock jumps still are not monotonic-time evidence.

The synthetic rule test covers many qualifying reads, a backward clock
step, an equal timestamp, the new duration boundary and active clearing.
No physical device or live Proxmox test was performed.
