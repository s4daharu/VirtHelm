# Find loaded Backup Server jobs by configured namespace

The search box in the read-only [verification job list](352-implementation-pbs-verification-job-summaries.md)
and [prune job list](358-implementation-pbs-prune-job-summaries.md) now
matches the visible job ID or configured namespace, including the displayed
**Root namespace** label. Matching ignores case and surrounding query
whitespace. Job status and scheduling text are not searchable by this field.

Search is local to loaded rows for the current datastore view and includes
matches beyond the initially displayed page, subject to the existing load
limits. Other browser search behavior, session scoping, and read-only
endpoints are unchanged. Typing and clearing the query do not send requests.

Synthetic widget cases cover both job lists, a namespace after the first
page, case-insensitive partial lookup, root namespace and ID lookup, and
unchanged request counts. This does not establish live PBS 4.2 or physical
Android acceptance.
