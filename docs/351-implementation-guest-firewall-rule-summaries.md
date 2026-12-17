# Review configured guest firewall rule summaries

Open **Guest → Configuration → Firewall settings → Read guest rules**.
This explicit read is separate from the guest settings, node rules and
Datacenter rules. Denial does not erase the guest's current options.
A stopped guest can be inspected without starting it. Templates are
not eligible.

The list shows the reported rule position, direction, configured action,
and enable flag. It does not retain source or destination addresses,
ports, interfaces, comments, group names or digests. Group references
are neither named nor expanded. Missing and unrecognized values remain
distinct; no default policy, match outcome, or live enforcement is inferred.

## Reviewed server contract

The QEMU controllers for [8.4](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu.pm#L1489-L1494)
and [9.2](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L1757-L1762)
mount the VM firewall. The LXC controllers for [8.4](https://github.com/proxmox/pve-container/blob/3799ada6b0f778d6f6bbcb900709d2a59733ba3c/src/PVE/API2/LXC.pm#L79-L83)
and [9.2](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC.pm#L148-L152)
mount the CT firewall. The [5.1.1 firewall package](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/API2/Firewall/VM.pm#L280-L321)
and [6.0.6 firewall package](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/API2/Firewall/VM.pm#L292-L333)
mount VMRules and CTRules as their respective rules lists. Both versions'
[GET list code](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/API2/Firewall/Rules.pm#L79-L121)
and [newer GET list code](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/API2/Firewall/Rules.pm#L158-L197)
return configured, zero-based rule positions. The handlers check
`VM.Audit` on `/vms/{vmid}`
([5.1.1](https://github.com/proxmox/pve-firewall/blob/acf164bbedea0b12e7ca96ace196d682fa6cb079/src/PVE/Firewall.pm#L1863-L1866),
[6.0.6](https://github.com/proxmox/pve-firewall/blob/9480dd1739669a1abb3551d42922c2691967ea8f/src/PVE/Firewall.pm#L1973-L1976)).
The read uses exactly `GET /nodes/{node}/{qemu|lxc}/{vmid}/firewall/rules`
without query parameters. The node in the route is not evidence that
a node-local enforcement engine was queried.

## Scope and limits

The active token is used only on the reviewed 8.4 and 9.2 version
families, for a unique non-template guest and its one exact online node
in the captured foreground inventory. Display placeholders, localhost
aliases and nodes with conflicting normalized names are rejected, not
rewritten. Scope is rechecked before sending and before accepting any
result. Inventory refresh, migration observed in inventory, connection
or foreground change, or authentication loss clears the prior
observation and rejects late results. A dismissed rule control can
neither initiate a new request nor show a response. No extra permissions, mutations,
background reads, retries, persistence or exports are introduced.

The shared projection checks up to 1,024 rows and drops all occurrences
of repeated positions before showing up to 128. Invalid, clipped or
oversized observations are distinguished from an empty list.

Synthetic fixtures cover exact QEMU and LXC paths, malformed and
permission-denied replies, no retry, identity rejection, late auth loss
after an observed move, and 320 dp / 200% text interaction and expiry.
Live PVE 8.4/9.2 ACL and physical Android/TalkBack remain unverified.
