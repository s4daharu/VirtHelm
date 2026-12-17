# QEMU graphical console: offline proxy reply contract

This is a socket-free check, not a console. It accepts one synthetic
`POST /nodes/{node}/qemu/{vmid}/vncproxy` reply for a running non-template
VM, with the exact completed [ticket step](317-validation-pve-ticket-attempt-lifecycle.md),
current scope, reviewed version, guest identity and display rechecked at
completion. A clean `VM.Console` hint is required on that user's exact
`/vms/{vmid}` path. Incomplete evidence is not a denial. The server must
enforce the permission. No API-token fallback is supported.

The reviewed [qemu-server 8.4.10](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu.pm#L2835-L2896)
and [9.2.24](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L3159-L3220)
handlers can route a serial display through the same endpoint. The local
review therefore requires an explicit plain `std`, `virtio`, `cirrus` or
`vmware` display, optionally prefixed by `type=`. Defaults, options,
serial terminals, SPICE and forwarded workers are deliberately excluded.
The source snapshots are not captures of installed systems.

Only a 200 JSON envelope with the six reviewed fields can match. Check
the full account, same-node `vncproxy` [worker identity](https://github.com/proxmox/pve-common/blob/master/src/PVE/UPID.pm),
VMID, port 5900–5999, bounded [VNC ticket](https://github.com/proxmox/pve-access-control/blob/master/src/PVE/AccessControl.pm)
and its exact [eight-character password](https://github.com/proxmox/pve-common/blob/master/src/PVE/Ticket.pm)
prefix. The returned certificate is checked only for presence and size,
never used as trust material. Nothing verifies a signature or opens a
connection. The guard returns only a coarse result. The [offline exchange](335-validation-qemu-console-exchange.md)
can also use the validated port, never the credential fields. A current 401 retires
matching login evidence; stale responses cannot invalidate a replacement.

Synthetic tests cover both version labels, malformed fields, a colon in
the password, challenge versus completed login, denied access, stale
observations, cancellation, duplicates and a local ten-second cutoff.
The caller is responsible for fresh foreground observations and reset on
lock, background, loss of connectivity or disposal. No live transport,
rendering, input, or UI is enabled. The [console RFC](08-console-rfc.md)
still requires verified-TLS ticket/MFA evidence, both installed API
viewers, live ACL/expiry tests, security review and Android testing.
