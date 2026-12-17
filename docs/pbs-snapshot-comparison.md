# Compare two Backup Server recovery points

In **Browse Backup Server → Datastore → Namespace → Backup group →
Snapshots**, select two rows from the loaded result. The inline comparison
shows the earlier and later selected UTC times, their reported verification
and protection, and size where PBS reports it. The elapsed interval is only
the difference between those reported timestamps. **Clear selection** removes
both choices; a selected row can also be removed by itself. Local filters
only change which rows are visible; they do not change the loaded result.

The comparison is limited to that exact datastore, namespace and group
response. A disputed timestamp may remain in the browsing list with its
uncertain fields withheld, but it cannot be selected for comparison.
The bounded scan also withholds a timestamp disputed by a row past the
display limit. An incomplete response stays labeled in the comparison;
omitted or permission-hidden snapshots may exist.

**Not reported** is not the same as explicitly unprotected, and an
unrecognized verification is not a pass or failure. Reported size is not
the amount of space a restore needs. A timestamp gap does not imply
missed backups, and reported verification does not prove an archive can
be restored. The comparison does not choose a “best” recovery point.

Selecting, comparing and clearing issue no requests. Reload, going up,
covering or leaving the browser, app backgrounding, disconnecting, or
rejection of the PBS session retires the comparison. Nothing is saved or exported, and
the browser gains no access to backup contents or restore operations.
The [session-only PBS browser](180-implementation-pbs-browser-preview.md)
and its separate live PBS/Android acceptance gates are unchanged.
