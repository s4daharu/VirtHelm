# QEMU console: offline exchange and teardown

The [proxy reply check](329-validation-qemu-console-contract.md) now feeds a
socket-free exchange. It describes, but never sends, two requests:

1. One HTTPS POST intent on the reviewed guest's `vncproxy` path with
   WebSocket preparation. A matching reply allows exactly one upgrade.
2. One WSS GET intent on the same guest's `vncwebsocket` path. The proxy
   port is a separate parameter, never a replacement for the profile's
   TLS port. The host and port are preserved, including IPv6 and explicit
   443. No URL with query data, cookie, password or VNC ticket is built.

See the [8.4.10](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu.pm#L3170)
and [9.2.24](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L3494)
QEMU handlers and [PVE HTTP server](https://github.com/proxmox/pve-http-server/blob/master/src/PVE/APIServer/AnyEvent.pm).
Only a same-authority WSS 101 is an upgrade-shaped observation. Status
alone cannot validate the [WebSocket handshake](https://www.rfc-editor.org/rfc/rfc6455.html#section-4.1),
TLS, permissions or RFB. A real transport is intentionally absent.

Both steps share one ten-second local setup deadline. A clock regression
or stale guest, display, permission or login observation closes the
current handle. The original ticket evidence deadline still applies
after the simulated upgrade. The exchange has no timers: its owner must
supply current observations at each transition, recheck on changes and
expiry, and reset on lock, background, network loss or disposal. Reset
clears ownership before calling the release hook once. Reopening requires
an explicit new attempt, never replaying either intent. Late callbacks
cannot close a replacement or retire its login evidence.

The tests use synthetic responses and a recording release callback.
No standard app route, sign-in, console, WebSocket, device test or
live PVE result is added. The [console RFC](08-console-rfc.md) still gates
all transport and viewer work.

The [offline Raw framebuffer decoder](338-validation-qemu-raw-framebuffer.md)
uses this exchange to scope synthetic pixel updates and revoke old frames.
