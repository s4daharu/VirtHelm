# Review matching local restore-test records

In **Guest → Recovery → Backup evidence**, expand **Restore-test coverage**
after loading archives from the selected storage in **Backups**. VirtHelm
shows how many listed archives have an exact matching external test
record on this device. That includes reports of failed restores; report
presence is not a success outcome.

When an observation can identify one newest archive, the view shows
whether that archive has a matching report and, if so, the outcome
reported by the operator. If multiple different archives have the same
newest creation time, it shows coverage for those archives without
picking one result. A report for an older archive is not applied to a
newer one, even when the older archive was tested more recently.
The existing summary of the most recent local report remains separate.

**Review archives without a report** opens a temporary read-only filter in
**Backups** for the same accepted listing. It does not load archives from
other storage or look up previously seen volume paths. **Show all archives**
closes the filter. A missing local record does not mean no test was run.

The review requires a complete foreground list with unique exact guest
archive identities and usable creation times no later than the observation.
Empty, unavailable and indeterminate observations do not yield an estimate.
Starting an inventory refresh, changing storage or losing the existing
archive-read scope retires the review. A new archive read is needed to
review coverage again. No endpoint, saved setting, background work or restore
capability is added.

See [existing archive scope](backup-evidence-scope.md),
[external report matching](328-implementation-restore-test-reports.md),
and the [operator workflow ledger](381-operator-workflow-readiness.md).
Synthetic fixtures do not establish server compatibility, archive integrity
or production restore readiness.
