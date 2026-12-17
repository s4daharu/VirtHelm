# Filter saved Incidents History by last observation

In Incidents → History, use **Last observed** to show Any time,
Past 24 hours, or Past 7 days. A time-limited view includes records whose
last observation falls between the cutoff and now, including both
endpoints. It excludes timestamps in the future. The filter combines
with the existing search, severity, and source filters.

It applies only to saved History, not Needs review or Acknowledged.
The saved-history total stays the same, and changing the selection does not
change or acknowledge an incident, save a preference, or send a request.
The History clear-filters action restores Any time along with the other
filters.

Synthetic tests cover the exact time boundaries and future timestamps,
the History-only behavior, combined filters, and controls that wrap at
320dp with 200% text. Physical Android accessibility remains unverified.
