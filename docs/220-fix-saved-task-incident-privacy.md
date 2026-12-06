# Saved task incident privacy

VirtHelm 0.1.177 no longer saves raw server exit messages in task incident
history. Proxmox may return free-form error text; truncating it or removing
one task ID does not make it appropriate for long-lived storage. Saved task
incident details now point to Tasks. The incident title, severity, timestamps,
review state and matching behavior remain unchanged. Live task inspection
continues to show the server's error in the active connection.

Older task incident details are hidden as soon as they are read. On launch,
VirtHelm also rewrites the stored details across profiles in the existing
repository write queue. The upgrade is idempotent, does not access the
credential vault and does not rewrite node or rule incidents. This is not a
claim of forensic deletion of old storage blocks or external copies.

The regression tests cover a synthetic server task, new and updated history,
and an application controller startup with legacy data in multiple profiles.
This advances one persistence boundary of AC-12. Live server, physical Android
and independent security verification remain open.
