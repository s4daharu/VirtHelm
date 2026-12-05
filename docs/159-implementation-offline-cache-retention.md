# Offline snapshot retention

VirtHelm 0.1.116 removes unusable offline snapshot values from preferences
on foreground startup, return to the foreground, and when an observed
snapshot reaches its on-screen expiry. Both models now reject reads at the
same inclusive cutoff used by open screens: 24 hours for the identity
snapshot and seven days for counts. They expire independently.

Maintenance scans only the two snapshot namespaces and does not edit opt-in
settings, profile metadata or credentials. It drops expired, future-dated,
or invalid records, including values left by an opt-out or a missing
profile. A queued cleanup inspects the currently stored value after prior
writes complete, so a valid replacement is kept. Storage cleanup is best
effort: reads still fail closed if a platform write fails. This does not
promise background expiry or forensic erasure while the app is stopped.

Synthetic tests inspect the preference keys after foreground startup, resume,
and both visible deadlines. They also cover a refresh queued before cleanup,
independent opt-ins, malformed and orphaned entries, and unrelated settings.
No fields, endpoints, task logs, authorization rules, or live operations are
added. Physical Android persistence and live network acceptance remain open.
