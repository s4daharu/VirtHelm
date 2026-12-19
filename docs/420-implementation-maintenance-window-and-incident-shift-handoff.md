# Plan backup maintenance windows and hand off incident observations

- **Home → Backup schedules → Plan a maintenance window** checks a bounded
  future UTC window against the next start reported for each enabled job.
  It does not expand recurrence rules or establish a conflict-free window.
  See [maintenance window agenda](pve-maintenance-window-agenda.md).
- **Incidents → History → Prepare shift handoff** previews a count-only
  summary for the selected filters and local retained occurrence history.
  Only **Copy handoff** writes to the clipboard. No search terms, resource
  identifiers, details, or logs appear in the summary. See
  [incident shift handoff](incident-shift-handoff.md).

Neither view adds a server request or changes server state. Physical-device
and live-server acceptance are not implied.
