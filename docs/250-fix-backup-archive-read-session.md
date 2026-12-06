# Expire backup archive evidence when read access ends

VirtHelm 0.1.207 binds an explicit backup archive read to the validated
connection, a unique guest, and an active backup-capable pool in the
current storage observation. It drops replies and errors from before
a network outage or authentication/configuration change. A failed
storage refresh cannot keep an old pool available for this read.

The Backup page clears loaded archives and expires an open restore
review when that evidence is lost. Recovery does not reload it
automatically. Use Load archives to establish new evidence. Late
restore-plan replies cannot revive a cleared review. This has no
effect on backup jobs, restore execution, requests, permissions,
or credentials; all existing write guards remain unchanged.

Controller and widget fixtures cover loss/recovery, late data and 401
responses, a failed storage refresh, and a restore review that stays
expired after recovery. Physical Android and live ACL tests remain open.
