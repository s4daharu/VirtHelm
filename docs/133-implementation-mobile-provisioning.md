# Mobile guest provisioning

VirtHelm 0.1.90 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md)
across empty QEMU VM creation, unprivileged LXC creation, and full same-node
template cloning. Forms label destination and resource sections and explain the
operation's limits. Review stays in a fixed footer above the keyboard, with a
short reason when the form cannot proceed. Long field guidance can wrap.

The typed VMID review emphasizes the exact target and preserves existing
connection/TLS warnings. LXC review now shows the selected start-at-boot value.
The review cannot re-arm after expiry. The flow, storage rules, permissions,
server preflights, and task submission are otherwise unchanged; no new server
request or guest action was added.

Local verification: 555 Flutter tests on pinned Flutter 3.44.4, 24 Python tests,
formatting, static analysis, locked dependencies, repository and generated
Android runner checks. Widget coverage includes a 320 dp form at 200% text,
a simulated keyboard inset, LXC boot-policy review, and expired confirmations.
Physical Android, TalkBack and live Proxmox acceptance remain separate.
