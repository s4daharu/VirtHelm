# Node incident timeline

In **Incidents → Needs review** or **Acknowledged**, choose **Review node
timeline** on a current node-state signal or a node CPU rule signal. The
review marks when inventory reported the node state, or when the foreground
CPU rule originally triggered. Neither time identifies when an outage or
resource problem began. Task, guest, storage, saved and scheduled signals are
not anchors in this review. A current foreground guest CPU rule has a
[separate comparison around its latest usable sample](guest-power-worker-timeline.md#compare-a-current-guest-cpu-sample), not its original trigger.

Retargeting a rule or changing its detection settings withholds its old
timeline marker, even if the incident remains in the inbox or the previous
setting is restored. An ambiguous node roster also withholds the marker;
a later clean roster cannot repair evidence from an earlier observation.
Samples collected across a rule edit or an ambiguous roster do not
corroborate an original trigger. This does not change how the inbox retains
signals.

The review compares completed worker intervals with the inclusive 15-minute
window on either side of that marker, using only the accepted recent Tasks
read for the same exact inventory and node. It shows independently reported
UTC start and end times and typed worker result labels. Adjacent activity is
not proof of cause; an HA worker accepting a request does not verify placement.
A window can extend beyond the read time, and bounded, permission-filtered
or malformed history cannot show that no other work occurred. Missing,
ambiguous or inconsistent intervals cannot become worker evidence.

The review does not fetch data, navigate to a worker, display raw worker
identities or exits, or persist the comparison. A retired occurrence or
replaced read, app background or lock, lost scope, or covering route closes
the review instead of rebinding it. Existing incident acknowledgement and
detail links are unchanged. Device and live acceptance remain separate.

### Hand off an incident investigation

Choose **Review handoff** within the timeline to preview the exact text. The
brief includes the UTC marker and requested window, the history read time,
counts of comparable worker results, coverage limits and a suggested next
check. It counts ordinary OK, non-OK and unknown results separately from HA
request acceptance or unconfirmed HA outcomes. It never asserts placement,
a failure rate, an outage start or a cause. The read may predate the end
of the requested window. Rejected same-node rows are counted across the
loaded history, not as known events inside the window.

Only **Copy handoff** writes that text to the device clipboard, which may
display or retain it. The brief includes times but no node or worker names,
task identifiers, operation labels, raw exits, logs, addresses or credentials.
VirtHelm neither saves nor sends it. Closing the preview discards it. The
same timeline-expiry rules revoke it; losing scope does not recall a copy
already authorized and sent to the operating system. Preview and copy make
no network requests and perform no server operations.
