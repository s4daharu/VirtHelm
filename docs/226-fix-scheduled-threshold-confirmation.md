# Scheduled threshold confirmation stays bounded

VirtHelm 0.1.183 stops increasing the pending sample count after it
reaches a rule’s required count. Extra readings still advance the
elapsed-time check; they cannot by themselves satisfy it. Previously,
more than ten qualifying readings before the duration elapsed could
write a count that Android would reject when reloading the rule state.

An old overflow resets that rule’s pending evidence without clearing an
existing incident. A qualifying sample timestamped before the most recent
sample starts a new pending window, so the app does not combine readings
across a backward wall-clock adjustment. A duplicate timestamp does not
count again. Active rules still require a valid clear sample, including
hysteresis where configured. Scheduling, network requests and notification
policy are unchanged. This does not make the schedule exact or guarantee
monotonic timestamps across forward clock adjustments.

Standalone JVM fixtures in the [scheduled sample check](219-fix-scheduled-threshold-samples.md)
cover excess and duplicate samples, an old persisted count, backward time,
the minimum duration and the clear threshold. Generated-runner checks ensure
the worker uses the same helper for node CPU, guest CPU and storage. Real
WorkManager, physical Android and live PVE remain unverified.
