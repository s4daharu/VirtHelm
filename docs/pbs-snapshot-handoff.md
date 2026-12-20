# Prepare a handoff from one reported PBS point

In **Browse Backup Server → Datastore → Namespace → Backup group →
Snapshots**, expand one timestamp, then choose **Prepare recovery-point
handoff**. Review the temporary text before choosing **Copy handoff**.
Opening a snapshot or preview does not touch the clipboard. Copy writes
only the visible preview; the handoff never reads clipboard contents, and the
device may retain copied text.

The handoff includes the reported UTC snapshot time, the reported PBS
verification result, and the reported protection field, with unknowns
labeled separately. It contains no addresses, datastore or namespace
names, guest or group identifiers, paths, credentials, encryption details,
raw server text, or logs. A timestamp alone is not a snapshot identifier:
the receiving operator must independently confirm the intended site,
datastore, namespace and backup group before matching it. The preview
separates suggested archive-access and isolated recovery checks from
what PBS actually reported. VirtHelm has not inspected or tested the
archive and does not establish recoverability.

Partial or disputed results cannot be handed off. Changing the selected
snapshot or local filters, reloading or leaving the list, covering the
browser, backgrounding, or losing app-lock access or the PBS session
retires the preview and any held action. A clipboard write already started with an explicit tap
cannot be recalled. VirtHelm does not save the handoff or send it to
anyone; copying hands only the reviewed text to the device clipboard.
The existing [read-only snapshot scope](180-implementation-pbs-browser-preview.md)
and its live-server and device acceptance gates are unchanged.
