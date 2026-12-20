# Incident history and reported PBS prune rules

## Keep saved occurrences distinct

Incident History no longer treats retained Earlier items as fresh evidence.
Repeated foreground refreshes or review of another incident cannot add a
second copy of an already closed occurrence and crowd out older history.
A complete foreground observation can close an absent signal; a partial
observation cannot. A genuinely reappearing signal gets a new occurrence.
The app does not merge existing records or reconstruct previously discarded
records. Leaving the observed view is not proof of recovery.

## Inspect a reported prune job configuration

In **Browse Backup Server → datastore → Read prune jobs**, inspect the
retention rules for a visible job. The app distinguishes omitted, reported
and invalid configuration instead of filling in defaults. The display
uses the existing scoped read. See [configured PBS prune retention](pbs-prune-retention-rules.md)
for source, limits and the difference between the namespace anchor and
additional namespace levels. This workflow does not run a prune or
predict deletions. A later [two-job comparison](pbs-prune-retention-rules.md#compare-two-visible-policies) compares reported settings from the same read, not the resulting retention.

These changes do not establish recovery, effective retention, archive
integrity, or readiness for a production server. There is no new endpoint,
background read, schema or operation permission change.
