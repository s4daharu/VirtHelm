# Read-only QEMU guest IP addresses

VirtHelm 0.1.135 adds **Guests → select a running VM → Overview → Guest IP
addresses** for the reviewed Proxmox VE 8.4 and 9.2 families. Opening this
screen reads one VM; returning to the page or refreshing cluster inventory
does not automatically poll the guest agent. **Read addresses** repeats the
lookup deliberately.

The screen reports the interface, IPv4/IPv6 address and prefix with a UTC
observation time. Link-local addresses are marked; loopback and unspecified
addresses are omitted. Observed addresses do not prove reachability. The
parser ignores hardware addresses and unrelated fields, caps the number of
interfaces and addresses, marks partial or malformed data, and distinguishes
an empty result from an invalid response. Access denied, an explicitly
reported unavailable guest agent, and an unrecognized/missing API are shown
separately where Proxmox supplies enough evidence. A 404 does not prove
which of the VM or API path was missing.

## Source contract and least privilege

- **PVE 8.4 family:** [qemu-server 8.4.10 source](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu/Agent.pm)
  registers `GET .../agent/network-get-interfaces`, returns the agent result
  under `data.result`, and uses the older `VM.Monitor` check. VirtHelm does
  not ask users to add that broad privilege for this feature.
- **PVE 9.2 family:** [qemu-server 9.2.24 source](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu/Agent.pm)
  keeps the read contract and uses scoped `VM.GuestAgent.Audit`. The feature
  does not need or request `VM.GuestAgent.Unrestricted`.
- Both routes use the existing same-origin TLS gateway, without redirects,
  fallback endpoints, privilege changes, guest commands, host shell, or
  connections to the returned IPs. One request is made per explicit read with
  no automatic agent retry. Missing support on other versions fails closed.

The view requires a validated foreground connection, clean fresh inventory,
one exact running QEMU VM on its original online node, and a unique cluster
VMID. Inventory replacement, guest moves/removal, backgrounding, auth loss or
connection changes clear evidence and discard late replies. Addresses and raw
agent responses are never persisted or sent to notifications. See the
[separate read-only LXC API follow-up](179-implementation-lxc-guest-network.md).

Synthetic tests cover the fixed GET path, TLS redirect configuration, mixed
IPv4/IPv6 and invalid records, data caps, error handling, stale and migrated
VMs, ambiguous VMIDs, backgrounding, same-profile reconnect, and the real
Guest Overview route at 320dp/200% text. The checked upstream source is not
live PVE 8.4/9.2 agent/ACL or physical Android accessibility validation.

Local verification: 667 Flutter tests with coverage, 24 Python tests,
Dart formatting/analysis, generated Android runner and the ARM64 Flutter
bundle passed. Local native APK compilation was blocked at the Gradle
distribution download; hosted Android CI remains the exact-source build gate.
