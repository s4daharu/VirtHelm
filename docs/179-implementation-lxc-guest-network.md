# Read-only LXC guest IP addresses

VirtHelm 0.1.136 extends **Guests → Overview → Guest IP addresses** to running
LXC containers on the reviewed Proxmox VE 8.4 and 9.2 families. It shows the
reported interface, IPv4/IPv6 address and prefix, and UTC observation time.
It does not read static configuration as if it were a runtime observation.

The client sends one origin-bound GET to the container interfaces API:
[pve-container 5.3.6 on the 8.4 family](https://github.com/proxmox/pve-container/blob/3799ada6b0f778d6f6bbcb900709d2a59733ba3c/src/PVE/API2/LXC.pm#L2794)
and [pve-container 6.1.29 on the 9.2 family](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC.pm#L3200).
Both source contracts check `VM.Audit` at the selected guest scope. VirtHelm
does not open the host shell, require SSH or QEMU Guest Agent, contact the
reported IP addresses, change ACLs, or retry using another endpoint.

The LXC API returns an interface list directly in `data`. In its structured
address rows, the family is `inet` or `inet6`; the QEMU API's nested
`data.result` and `ipv4`/`ipv6` shape remain separate. The parser ignores
legacy address strings and hardware-address fields, respects per-response
bounds, and does not treat a null or malformed result as an empty list.
Loopback and unspecified addresses remain hidden. LXC permission errors
never become guest-agent errors.

The view keeps the [QEMU lookup's guardrails](178-implementation-qemu-guest-network.md):
explicit reads only, validated foreground connection, fresh clean inventory,
exact node/type/VMID, and no persisted network details. Network/auth changes,
backgrounding, inventory replacement and reconnections invalidate readings.
Reusing an old VMID for a guest of the other type cannot transfer the route or
its results.

Synthetic tests cover both API contracts, no shell/alternate requests,
legacy and null responses, same-VMID type reuse, and both Guest Overview
flows at 320dp/200% text. Live 8.4/9.2 restricted-ACL fixtures and physical
Android accessibility remain separate gates.

Local verification: 673 Flutter tests with coverage, 24 Python tests,
Dart format/analyze, generated runner checks and the ARM64 Flutter bundle.
The Gradle download blocked the local APK build; hosted Android CI is the
native build gate.
