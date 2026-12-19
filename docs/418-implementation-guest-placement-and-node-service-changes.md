# Browse guest placement and compare node service reads

- **Guests → View by reported node** groups the rows matching the current
  filters, including templates. Open a QEMU or LXC entry only when its
  identity and node are unambiguous in the full inventory. Unconfirmed
  placement is not a migration or HA finding. See [guest placement](guest-placement-explorer.md).
- **Node → Inspect → Services → Reload** compares two consecutive complete
  reads of the same exact node. The review separates activity, execution
  and boot changes. A unit seen in only one response is not proof of
  installation, removal or failure. See [node services](185-implementation-node-services.md).

The views reuse foreground observations and retire when their source changes.
Neither adds a server request or control, or establishes physical-device or
live-server acceptance.
