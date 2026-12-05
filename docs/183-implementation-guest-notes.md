# Read-only guest notes

VirtHelm 0.1.140 adds **Guest → Configuration → Guest notes** for visible,
non-template VMs and containers on the reviewed PVE 8.4 and 9.2 families.
Opening the page explicitly reads the current description. A stopped guest
does not need to be started. The ordinary Configuration view still withholds
descriptions and other unreviewed fields.

## Contract and boundaries

One `GET /nodes/{node}/{qemu|lxc}/{vmid}/config?current=1` per open or
Reload. No retry on network failure, pending or snapshot notes, editing,
Markdown, web content, clickable URLs, clipboard action, persistence, or
export. Only the optional string `description` reaches the notes model.
Plain text keeps line breaks and caps output at 4,096 code points and 80
lines. Control characters and direction overrides are removed. The UI
distinguishes empty, denied, failed, and invalidated readings.

Review references: QEMU
[8.4.10 config GET](https://github.com/proxmox/qemu-server/blob/5ccd363e5908aa5a7b969797babdff1df5159475/src/PVE/API2/Qemu.pm#L1700)
and [9.2.24 config GET](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/API2/Qemu.pm#L1989);
LXC [5.3.6 config GET](https://github.com/proxmox/pve-container/blob/3799ada6b0f778d6f6bbcb900709d2a59733ba3c/src/PVE/API2/LXC/Config.pm#L25)
and [6.1.29 config GET](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/API2/LXC/Config.pm#L25).
The four handlers check guest-scoped `VM.Audit` and support `current`.
The field is documented in the
[VM schema](https://github.com/proxmox/qemu-server/blob/2f13e34784c5e0fee0df5d7e9669e732f57ef359/src/PVE/QemuServer.pm#L373)
and [container schema](https://github.com/proxmox/pve-container/blob/44a1c931b6e66ce55b75e49b0daf0028d8426e88/src/PVE/LXC/Config.pm#L628).

Exact guest and authenticated connection scope are checked before and after
the read. Leaving the page, backgrounding, reconnecting, a changed
inventory observation, or loss of validated authorization hides and drops
the response. The view is not a secrets manager: operators should not store
tokens or passwords in server notes.

Synthetic tests check method/path and current-only options, markup and
control handling, a stopped target, scope reuse, denial and background
redaction, including the widget path at 320 dp and 200% text. Live PVE
8.4/9.2 ACL and physical Android/TalkBack acceptance remain open.
