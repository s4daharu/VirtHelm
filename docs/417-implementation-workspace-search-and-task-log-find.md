# Find a workspace or a line in a task log

- **Global Search** shows matching workspaces separately from resources. Choose
  Browse guests, Task history, Incident center, App settings, or Connections.
  Typing or submitting text does not dispatch a command, switch connections,
  or request more server data. The original live search session and inventory
  freshness checks still apply. See [Global Search](327-implementation-global-inventory-search.md).
- **Task details → Find in loaded log** searches the current page for a literal,
  case-sensitive string. Step between matching lines to see their reported
  line numbers and nearby displayed rows. Unreadable pages are not zero
  matches; partial pages cannot establish absence. Find does not load further
  pages, retain its query, or export logs. To search another page, leave Find,
  change pages, then reopen it. See [task log pages](55-implementation-f09-task-log-pages.md).

Neither workflow adds a server endpoint, changes server state, or establishes
live-server or physical-device acceptance.
