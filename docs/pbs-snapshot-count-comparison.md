# Compare the counts from two PBS reads

In **Browse Backup Server → Datastore → Namespace → Backup group →
Snapshots**, expand **Compare reported snapshot counts**. The first number
comes from the selected row in the Groups response. The second counts the
distinct timestamp rows in the first Snapshots response for that same
datastore, namespace and backup group. It includes rows outside local
filters and past the current page.

These are separate reads. Authorization, the visible data or the state of
the group can differ between them. Matching counts do not prove complete
coverage, and differing counts do not establish missing or deleted
backups. A reported zero is valid; an omitted, disputed or unsafe count
is not zero. Partial, ambiguous or over-limit group or snapshot results
withhold the comparison without changing ordinary browsing. When PBS
includes a datastore or namespace field in a group row, an explicit
null or contradictory value also withholds counts; omitting those
optional fields does not.

Reload drops the comparison instead of reusing the older group count. To
compare again, go up to the group list (which re-reads it) and reopen the
group. Leaving, covering, disconnecting or backgrounding retires the
session. This view does not request another read, preserve names or
counts outside the active scope, change permissions, or modify PBS. See
[the scoped browser](180-implementation-pbs-browser-preview.md) and
[duplicate handling](230-fix-pbs-duplicate-group-counts.md). Synthetic
tests do not replace live or physical Android acceptance.
