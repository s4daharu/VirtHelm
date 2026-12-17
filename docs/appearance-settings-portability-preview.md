# Export and review appearance settings

The first format (`virthelm-ui-settings`, version 1) contains only the
app theme, high contrast, reduced motion, and visibility of node metrics.
It contains no server or profile information, credentials or trust settings,
saved records, notification settings, or refresh policy.

Open **Settings → Appearance & accessibility → Export or preview
settings**, with or without an active connection. Copy the JSON from the
export panel or paste a version 1 export and select **Preview differences**.
The page shows each changed value beside the current one. Pasting,
previewing, copying, and closing the page do not change any preferences.

Select **Apply** on a particular setting to save that setting only. There
is no Apply all. After any attempt, preview again before applying another
change. A stale comparison or a save already in progress can't start
another write. A queued approval is dropped if the review is covered, closes,
or loses foreground or unlock before the write starts, even if the review
is shown again before the queue clears. Closing the page discards its input
and comparison; it does not cancel a write already handed to local storage.

When a write can't be confirmed, the app tries one local read-back
without retrying the write. If the read also fails, the state is
unconfirmed; a fresh preview must successfully read current settings
before making another change. No connection, server action, notification,
or health-widget update is requested by this import workflow.

Documents over 2 KiB, missing, extra, repeated or incorrectly typed fields,
invalid JSON, and unsupported versions are rejected without partial previews
or raw decoder errors. Rejected input is cleared from the editor. This
format is not a connection profile migration or backup.
