# Read-only guest filesystem observations

VirtHelm 0.1.171 adds **Guests → running VM → Overview → Guest filesystems**.
It reports the mount point, filesystem type, and guest-agent-reported used
and total bytes when available. Missing byte counts are labeled rather than
shown as zero. The report is not host storage usage or a guarantee of
available space, complete mount coverage, or backup recoverability.

Opening the page, or pressing **Read filesystems**, issues one
`GET /nodes/{node}/qemu/{vmid}/agent/get-fsinfo`. The view is limited to
the reviewed PVE 8.4/9.2 families and one exact running QEMU VM on a
current online node. A session or inventory change, loss of
authentication, or backgrounding clears the observation. Late results
are discarded. Nothing is written back, persisted, copied, or shared.
There is no automatic retry, polling, SSH, shell, or container fallback.

The preview accepts at most 64 rows and displays only mount point, type
and the two capacity fields. Hardware addresses, device details and
privileged-user capacity are ignored. Unusable rows and inconsistent
counts are marked as partial. A denied read, unavailable QEMU agent,
or a missing VM/API is not treated as an empty filesystem list.

- [qemu-server 8.4.10](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu/Agent.pm)
  uses the older `VM.Monitor` check. VirtHelm does not recommend granting
  a broader role to enable this read.
- [qemu-server 9.2.24](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu/Agent.pm)
  uses scoped `VM.GuestAgent.Audit`. Both return the list under
  `data.result`. The [QEMU guest-agent schema](https://www.qemu.org/docs/master/interop/qemu-ga-ref.html)
  defines the optional used/total byte fields and notes that network
  filesystems are not listed.

Synthetic tests exercise the fixed GET, rejected container selection,
missing/malformed metrics, row cap, and stale replies at 320dp/200% text.
Live PVE guest-agent/ACL behavior and Android accessibility are not
verified by these tests.
