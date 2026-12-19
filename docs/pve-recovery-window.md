# Compare archive creation times to an incident

In **Guest → Recovery → Backups**, load the archives for one storage. Under
**Backup evidence → Review recovery window**, enter a UTC incident date/time
and a lookback of 1 to 43,200 whole minutes (30 days). The incident must not
be later than the archive observation. The worksheet shows both UTC endpoints,
the number of visible archive creation times inside the inclusive window, and
the interval from each creation to the incident. Different archives at the
same time remain separate. Edit either input to discard the previous result.

The source is one complete PVE response with at most 500 unambiguous, dated,
exact-guest archives. Only flat vzdump archives and exact PBS VM/CT snapshot volume paths are supported; ambiguous or unrecognized paths withhold the entire comparison. The worksheet displays each candidate's exact volume,
not the basename alone. Any matching local report is shown on *that* volume,
with its operator-reported date and outcome. That report can postdate the
incident: it is not evidence available at the time of the incident. A missing
record means there is no matching report visible on this device. No report is
copied between versions of an archive or between different connections.

Creation time is not necessarily the time of the data inside the archive.
No candidate is recommended, no window establishes actual data loss, and an
empty window says nothing about other storage or hidden archives. There is no
new request, export, persistence, restore preflight or restore submission.
The worksheet requires a fresh reading to reopen after leaving; route cover,
backgrounding, refresh, changed source or lost read access retire the view.
A local fixture test does not establish runtime compatibility, archive
integrity, successful recovery, or a met recovery-point objective.

See [archive evidence](backup-evidence-scope.md) and
[exact local report coverage](restore-test-coverage-review.md).
