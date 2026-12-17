# Guest terminal eligibility and lifecycle: offline fixtures only

Nothing opens a terminal in VirtHelm. These tests model guest devices,
not host access or a shell command. There is no request, URL builder,
socket, native bridge, clipboard, transcript, or app entry point.
The [graphical console must pass its own acceptance gates first](177-plan-proxmobo-feature-parity.md).

## Which device is a candidate?

Use a current, clean inventory and an unlocked foreground context.
A candidate must be a running, non-template guest on the 8.4 or 9.2
version lines. Reject configuration locks, conflicting template flags
and changes to the observed server version. Check effective
`VM.Console` permission at exactly `/vms/{vmid}` for the same ticket user.
Unknown or incomplete evidence is different from a complete list without
that privilege. An API-token profile is not ticket evidence.

- **QEMU:** select one of `serial0` through `serial3`. That specific
  device must be configured as `socket`. A host serial device, a display
  label or another working port is not a substitute.
- **LXC:** require an explicit `cmode` and matching device. The fixture
  accepts `tty` with an integer count of 1–6, or `console` with the device
  explicitly enabled (integer 1). It does not infer omitted defaults or
  accept the direct, no-login `shell` mode.

These conservative choices follow the upstream [QEMU terminal handler](https://github.com/proxmox/qemu-server/blob/master/src/PVE/API2/Qemu.pm),
[serial device selection](https://github.com/proxmox/qemu-server/blob/master/src/PVE/CLI/qm.pm),
[LXC terminal handler](https://github.com/proxmox/pve-container/blob/master/src/PVE/API2/LXC.pm)
and [container configuration](https://github.com/proxmox/pve-container/blob/master/src/PVE/LXC/Config.pm).
They are not version-specific captures. Even a matching device does not
establish a login prompt, working guest console, or Bash availability.

## What the tests exercise

Only the [matching completed ticket step](317-validation-pve-ticket-attempt-lifecycle.md)
can start a fixture. Its original two-minute local deadline still applies.
One explicit synthetic acknowledgment permits subsequent frame checks.
Recheck the current account, connection generation, network epoch, origin,
profile, guest identity, device and eligibility at each step. A replaced
session's callbacks cannot open, write to, or close its replacement.

Only byte counts are kept, not payloads. Local test limits are 1 KiB per
input frame and 32 KiB total input, 64 KiB per output frame and 1 MiB total
output. An empty or over-budget active frame ends the fixture. These are
not wire-format limits or a terminal emulator.

The fixture assumes the caller provides current, same-user, same-guest
configuration and permission evidence. A future controller must invalidate
both ticket and terminal state on lock, background, logout, disposal and
connection changes. No caller or production transport is wired.
The [console RFC](08-console-rfc.md) still requires verified TLS, genuine
user login and MFA, disposable PVE 8.4 and 9.2 permission, device and
expiry checks, independent security review and Android input, lifecycle
and accessibility testing before any live terminal work is enabled.

The [synthetic text preview](355-validation-guest-terminal-text-preview.md)
is a separate debug fixture. This eligibility guard still never passes
its payloads to a renderer.
