# Customize Home and review guest power workers

- **Home → Customize Home** previews a different order for Nodes, Workloads
  and Storage. Only **Save order** changes the device preference; canceling
  a preview leaves it unchanged. Fixed status, incident, warning and
  navigation elements stay in place. See [Home preview order](home-preview-order.md).
- **Guest → Overview → Review power worker history** shows corroborated
  completed workers for the displayed guest type, node and VMID, using the
  authorized recent history already loaded. Worker results do not establish
  guest identity across VMID reuse, current power state, or why an incident
  occurred. See [guest power worker history](guest-power-worker-timeline.md).

Neither workflow sends a new server request or changes server state.
Physical-device and live-server acceptance are not implied.
