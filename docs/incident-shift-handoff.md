# Prepare an incident shift handoff

In **Incidents → History**, apply the usual search, period, severity, source and review filters. Choose **Prepare shift handoff** to preview exactly what **Copy handoff** will put on the system clipboard. Opening the preview does not copy anything, contact a server, save a report or send a notification. The device or clipboard manager may retain text after you copy it.

The report counts **locally retained occurrences**, not distinct guests, failures or outages. It states how many retained occurrences match, the selected filter categories, counts by source, severity and review/observation status, and the earliest first and latest last observation in UTC. Time filters use the last observation. A text search is reported only as applied: search terms, connection names, identifiers, occurrence fingerprints, titles, details and logs are never copied.

Only this connection’s bounded on-device History (up to 80 summaries) is considered; saving is best effort, so older, unsaved or unobserved events can be absent. Leaving the observed set is not proof of recovery or a task outcome, and the first/last observations are not an outage interval. Unreadable, conflicting, noncanonical or invalid evidence cannot produce a handoff. The existing History view remains available even if the handoff is unavailable.

The preview requires a validated, unlocked foreground connection. A change of connection, accepted History, filters, route or foreground invalidates it; so does expiry after five minutes or when the first matching occurrence ages out of the period. Return to History and prepare a new preview after expiry.
