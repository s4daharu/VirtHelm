# Guest-reported operating system

VirtHelm 0.1.179 adds **Guests → running VM → Overview → Guest OS**.
The guest agent may report an OS name, kernel release or Windows build,
and architecture. The page shows the observation time and omits unavailable
fields. This is guest-reported identification, not the configured VM OS
type, the host OS, or an attestation.

Opening the page or pressing **Read guest OS** issues one
`GET /nodes/{node}/qemu/{vmid}/agent/get-osinfo` for a current running,
non-template VM on an exact online node in a reviewed PVE family.
No shell, fallback route, background polling, automatic retry, write,
or storage of results. Session, foreground, auth and inventory guards
hide obsolete results, including replies that arrive after backgrounding.
Permission, missing API/VM, unavailable agent, and an empty report remain
distinct. The display allows only the bounded `pretty-name` (then `name`),
`kernel-release` and `machine` fields. It discards control/bidi markers.

The [PVE 8.4.10 source](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu/Agent.pm)
uses `VM.Monitor`. The [9.2.24 source](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu/Agent.pm)
checks `VM.GuestAgent.Audit` (or the existing unrestricted alternative).
VirtHelm neither changes nor recommends widening grants. Both return the
report under `data.result`. See the [QEMU guest agent schema](https://www.qemu.org/docs/master/interop/qemu-ga-ref.html#object-guestosinfo-since-2-10)
for the optional fields. Tests exercise the fixed read, bounded parser,
denial and backgrounding at 320dp/200% text. Live 8.4/9.2 and physical
Android acceptance remain open.
