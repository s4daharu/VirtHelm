# Exact individual power evidence and uncertainty follow-up

The [individual power validation matrix](263-validation-guest-power-version-matrix.md)
distinguishes an exact direct worker receipt from worker outcome and a
later matching observation of the original guest. A malformed, mismatched,
replayed or unverified delegated receipt is an uncertain result, not a clean
rejection or a reason to repeat the operation. Existing post-request evidence
can corroborate only the same current non-template guest on one exact online
node, within the same authenticated foreground session as the worker status
read.
A malformed or denied status, missing worker or expired check does not
corroborate an outcome or trigger a follow-up inventory read. The read-only
Tasks inspector applies the same strict worker-status check to an exact
locally tracked receipt while keeping permitted other-operator task reads.

On the original Guest route, the
[local follow-up](guided-power-review-checklist.md) keeps worker evidence
separate from guest observation and explains when evidence is unavailable.
An uncertain request can have no Tasks row. A matching guest state alone is
not proof about that command. The follow-up does not fetch, retry, unlock,
submit or retain an operation across sessions.

No new endpoint or live capability was added. These checks do not establish
crash-durable power reservations, verified HA transition semantics, live
compatibility or restore readiness. The
[release acceptance handoff](278-release-acceptance-handoff.md) remains in
force.
