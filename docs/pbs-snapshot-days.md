# Browse reported PBS snapshot times by UTC day

In **Browse Backup Server → Datastore → Namespace → Backup group →
Snapshots**, open **Browse by UTC day**. Enter the first UTC date of a
seven-day window, then choose **Show seven days**. When timestamps are
reported, the suggested window ends on the latest reported date (or starts
on January 1, 1970 at the lower boundary). An empty response does not
supply a suggested date. A date with reported
points opens a chronological list of their exact UTC times. **Show more
times** reveals the next 20 from that day without reading PBS again.

The index uses the whole accepted response for that group, not just the
first page or rows matching the snapshot search, verification or encryption
filters. Midnight belongs to the new UTC day. A zero means only that no
row with that date appeared in this response. The token may not see other
points. This is not a schedule, a list of missed backups or proof that a
snapshot can be restored.

A partial, over-limit or ambiguous response cannot support daily totals:
ordinary browsing remains available but the index withholds all counts.
Reload, changing group, leaving or covering the browser, backgrounding, or
loss of the scoped session clears the index. The week, daily selection
and timestamps are not saved, copied or exported. The feature uses the
[existing read-only scoped snapshot list](180-implementation-pbs-browser-preview.md)
and requests no new endpoint or permission. Synthetic validation does not
replace live PBS or physical Android acceptance.
