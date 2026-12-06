# Hide rejected offline caches while erasure is queued

An accepted authentication failure now rejects local reads of both
offline snapshots immediately. Reselecting the same profile while
offline cannot redisplay the old counts or guest list while a prior
preferences operation holds the write queue. Other profiles' snapshots
are unaffected.

The in-process guard stays in place if an erasure fails, and clears for
each cache only on successful erasure or replacement by a newer valid
observation. An older asynchronous write cannot clear a newer rejection.
The existing configuration scope still guards which data is erased.
There is no new persisted data, endpoint, permission or consent change.
Durability across process death after a platform write failure is not
established.

A credential-free regression pauses the write queue, reselects the
rejected profile offline, and verifies that neither cache is readable
while persisted entries still exist. It also checks a peer profile
and confirms the rejected profile can store and read fresh snapshots
after cleanup. Physical Android storage and live ACL testing remain open.
A second fixture holds an old write through rejection, forces both
erasures to fail, and verifies that only fresh cache replacements
restore each kind independently.
