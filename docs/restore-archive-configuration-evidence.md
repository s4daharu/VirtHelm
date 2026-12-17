# Opt-in restore archive configuration evidence

Guest → Recovery → Backups can offer **Inspect archive configuration** after
preflight. This is a separate, explicit read. It does not restore, reserve an
ID, verify archive integrity, or establish target isolation, required free
capacity, or recoverability. It is not exported into the handoff or counted
as restore readiness.

## Supported evidence

This uses the version-scoped permissions in
[restore source access evidence](restore-source-access-evidence.md).
The reviewed `GET /nodes/{node}/vzdump/extractconfig?volume=<volid>` contract
is published in pinned [PVE 8.4.1](https://github.com/proxmox/pve-manager/blob/2a5fa54a8503f96d4c7a3e2787e47538b5aae609/PVE/API2/VZDump.pm#L244-L289)
and [PVE 9.2.0](https://github.com/proxmox/pve-manager/blob/b7c212906d08bc7ca3ad76e9e7068b8f3c3df7d7/PVE/API2/VZDump.pm#L249-L290).
The method checks **VM.Backup** on the archive's source VMID and
**Datastore.AllocateSpace** on the source datastore. It may extract metadata
on the server; VirtHelm never calls it automatically or asks for more access.

The option requires the exact app-owned completed read-only preflight for an
online, unique same-node destination and strict-TLS 8.4/9.2 family profile.
Only ordinary dir/NFS/CIFS `vzdump` file archive identities are supported:
QEMU VMA and LXC tar, with their original guest kind and VMID. The selected
and newly observed rows must match, including known creation time and positive
reported file size. A point-in-time matched identity is not a content hash or
protection against an out-of-band change to the same file after re-observation.

The route displays positive top-level declarations only: automatic startup,
network interface, host device/share, LXC mount and hook script. Values,
unknown keys and snapshot sections are never displayed. An empty supported
result means no reviewed declarations were found, not that the backup has no
hazards. The reported compressed/archive size cannot establish restored
capacity, and these declarations do not say what a target configuration will
do.

## Transport and expiry

At most one no-retry GET per approved preflight. The app uses that validated
origin and token, without redirects, TLS fallback or HTTP content
decompression. A raw adapter rejects ranged/encoded or malformed responses
and caps the HTTP body payload at 64 KiB before the client buffers or decodes
it. JSON must contain exactly one literal `data` member with a string; the
configuration is parsed under a second, lower text limit. Non-success bodies
are not read. A current 401 invalidates authenticated evidence; stale replies
are discarded. Fifteen seconds bounds the read. The review expires with
foreground/auth, route/tab, inventory/storage, target or archive changes,
with a one-minute monotonic limit. The application keeps typed advice in the
current screen only: no raw configuration or diagnostics are shown, logged,
persisted, copied or exported.

Socket-free gateway, controller and Guest page fixtures cover the exact GET,
one-shot scope, changed archive metadata, non-200 auth projection, bounded
transport, restricted JSON, typed parsing, withheld raw values and route
retirement. No live archive, restricted-token lab, server resource performance,
physical Android or destructive acceptance was exercised.
