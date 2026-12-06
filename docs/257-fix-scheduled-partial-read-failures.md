# Preserve independent scheduled observations after read failures

VirtHelm 0.1.214 marks a failed optional task, guest CPU or storage
request incomplete without discarding earlier valid node observations.
Later independent requests can still contribute evidence. Transport,
oversized-response and JSON-decoding failures use the existing
component-specific outcomes. Unexpected errors still fail closed.

An incomplete run does not move **Last complete check** forward. A
failed task read cannot advance its watermark or clear its incident;
unavailable CPU or storage samples do not clear active rules. Any new
incident from a successful component uses the existing generic
notification rules for incomplete runs. The node read remains a
prerequisite. Each request and the final write still check the saved
configuration; schedules, permissions and URLs are unchanged.

JVM fixtures cover timeout, TLS and response errors, unaffected
independent evidence, and propagation of the stale-configuration
guard. This does not replace physical WorkManager or live PVE
validation (AC-10/11).
