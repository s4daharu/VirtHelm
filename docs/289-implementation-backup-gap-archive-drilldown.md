# Check visible archives from a backup job gap

In **Home → Backup schedules → Guests outside jobs**, a matching current
guest can open **Check visible backups**. This is a separate on-demand,
read-only archive comparison. A gap in configured jobs does not mean the
guest has no backups, and a visible archive does not verify recovery.

The report supplies kind and VMID, not a node. The action is available
only when the complete report can be matched to one exact kind and VMID
in the clean foreground inventory that was current when the report was
requested. The existing storage scan scope supplies the node and
eligible storage. An unmatched, duplicate, moved or template target
cannot open the action. Refreshing the inventory retires the old links;
reload the report to use a new observation. The displayed row, read
session and exact scan scope are checked again on tap and at route
entry. No backup contents are read without the separate user action.

The widget regression covers the exact guest and storage, a kind mismatch,
ambiguous VMID after reload, and reuse of a stale callback. The API and
read-only bounds are unchanged. Live PVE ACL and physical Android
acceptance remain open.
