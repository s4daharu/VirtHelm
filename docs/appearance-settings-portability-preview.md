# Appearance settings portability preview

The first format (`virthelm-ui-settings`, version 1) contains only the
app theme, high contrast, reduced motion, and visibility of node metrics.
It contains no server or profile information, credentials or trust settings,
saved records, notification settings, or refresh policy.

Open **Settings → Appearance & accessibility → Export or preview
settings**, with or without an active connection. The review page offers
a selectable JSON export and a paste-only comparison. Proposed values
appear next to current settings without applying anything. The page reports
identical settings as unchanged. Editing the input or changing the current
settings clears outdated comparisons. The page does not write settings,
connect to a server, or activate an alert or refresh.

Documents over 2 KiB, missing, extra, repeated or incorrectly typed fields,
invalid JSON, and unsupported versions are rejected without partial previews
or raw decoder errors. Rejected input is cleared from the editor. The first
version is deliberately not a connection profile migration or backup format.

The Settings route passes only the four approved local preferences to the
review page. Closing the page discards its input and comparison. No apply
path is provided.
