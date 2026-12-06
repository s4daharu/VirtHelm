# Read-only guest firewall settings

VirtHelm 0.1.157 adds **Guest → Configuration → Firewall settings**.
The page shows the reported guest switch, input and output policies, and
selected MAC/IP and network protocol options. A stopped guest does not
need to be started. Missing and invalid fields are distinct; there are
no assumed defaults, per-interface settings, effective policy, or live
enforcement claims.

The page explicitly reads one `GET /nodes/{node}/{qemu|lxc}/{vmid}/firewall/options`
on open or reload. The [pve-firewall 5.1.1 handler](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/API2/Firewall/VM.pm)
and [6.0.6 handler](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/API2/Firewall/VM.pm)
register the option handler for both VMs and containers and require
`VM.Audit` on `/vms/{vmid}`. Routing is registered by
[QEMU 8.4](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu.pm)
and [9.2](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm),
and by [LXC 8.4](https://github.com/proxmox/pve-container/blob/3799ada6b0f778d6f6bbcb900709d2a59733ba3c/src/PVE/API2/LXC.pm)
and [9.2](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC.pm).
The [older](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/Firewall.pm)
and [newer](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/Firewall.pm)
schemas define optional boolean flags and explicit policy enums. Only
those projected fields are retained in memory.

One unique, visible non-template workload on a current online node is
eligible on the reviewed 8.4 and 9.2 version families. The foreground
session and inventory are rechecked before and after reading. Migration,
refresh, backgrounding, auth loss or reconnect invalidates the old view.
No loading on opening Configuration alone, automatic retry, saved
result, rule or log reads, edits, exports, or new privileges.

Synthetic tests cover QEMU/LXC paths, field projection, migration and
late reply rejection, a denied token, and the user-facing route at
320 dp / 200% text. Live 8.4/9.2 ACL and physical Android/TalkBack
acceptance remain open.
