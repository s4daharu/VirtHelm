# Organize saved Proxmox VE connections by site

Open **Settings → Connections**, use the actions menu beside the exact
server address, then choose **Edit site group**. Type a location, customer
or purpose, or choose an existing group. **Save group** changes only a
local label. **Remove group label** leaves the connection and its token
intact. An empty group disappears once no saved connection uses it.

The site filter in Connections and the quick switcher offers **All sites**,
**Ungrouped**, and the assigned group names. In the switcher, the current
connection stays visible as a reference; the site and search filters apply
to the other connections. Selecting a group never connects or switches.
Use the usual **Use connection** button when you intend to switch.

Labels are case-sensitive, at most 40 UTF-16 code units, and may contain
letters, numbers, spaces, dots, dashes and underscores. The app stores
them on this device as optional annotations of saved PVE profile rows.
A legacy row has no label; no migration write or network request is needed.
Only one unambiguous ID, exact canonical HTTPS origin and matching TLS mode
can receive the annotation. Renaming a connection or observing a new PVE
version preserves the label; changing the server identity or deleting and
re-adding the connection does not. Editing a group does not retrieve or
rewrite a credential, test the server, schedule a job or change the active
connection. Labels are not part of portable connection or display settings,
scheduled workers, and PBS presets. They do not grant or imply access.

Group edits are serialized with local profile writes and recheck the
reviewed profile and foreground settings session at dispatch. Grouping
withholds ambiguous or unsupported rows, and does not broaden existing
metadata inspection size limits. No PDM/cluster aggregation or live server
acceptance is implied by this local organizational feature.
