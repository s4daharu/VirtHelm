# ProxMobo comparison and VirtHelm implementation order

Reviewed 2026-12-05 against ProxMobo's [Android listing](https://play.google.com/store/apps/details?id=com.halliharp.proxmobo),
[product documentation](https://proxmobo.app/docs/intro), and
[iOS release notes](https://apps.apple.com/us/app/proxmobo-proxmox-ve-pbs/id6447794447).
These are developer-reported capabilities, not a hands-on review. Items
found only in the iOS notes are inspiration, not claims about Android.
This document orders gaps in the [VirtHelm roadmap](32-delivery-epics-sequencing.md);
it does not change release gates or mark any of these proposals implemented.

## What is already covered

| ProxMobo capability | VirtHelm 0.1.134 baseline |
|---|---|
| VM and container lists, search, resource readings and power controls | Covered in source: separate VM/LXC browsing, filtered saved views, metrics and guarded guest power controls. No rewrite needed. |
| Recent tasks and logs | Covered in source: filtered task list, bounded on-demand logs and exact session-to-server task correlation. The visible history is not authoritative or exhaustive. |
| Backup and snapshot workflows | Partly covered: snapshots, one-off PVE backup, archive evidence and restore preflight. Direct PBS, verified restore execution, and broader snapshot changes remain open. |
| Ceph monitoring | Partly covered: reported health, raw capacity and object counts. Per-pool and OSD views are a separate read-only follow-up; no repair or placement controls. |
| Notifications | Foreground and opted-in scheduled Android checks exist. They are not instant server push; webhook delivery is a distinct optional integration. |

## Prioritize the useful Android gaps

The [QEMU](178-implementation-qemu-guest-network.md) and [LXC](179-implementation-lxc-guest-network.md)
guest IP previews implement the first slice in source. The [read-only PBS
browser](180-implementation-pbs-browser-preview.md) now has a session-only
preview. Live acceptance and saved profiles remain open. The [app-lock
foundation](181-implementation-local-security-foundation.md) supplies screen
protection and an unlock diagnostic. The [later app-lock preview](322-implementation-android-app-lock-preview.md)
gates foreground access after explicit enrollment in flagged builds, while
the [Android widget](323-implementation-android-health-widget.md) shares only
opted-in, timestamped anonymous counts. Physical acceptance remains open.

| Order | Candidate and roadmap owner | First acceptance slice |
|---|---|---|
| 1 | **Guest IP addresses** (GUEST-04) | Add an on-demand **Guest → Network** view for one current QEMU VM. Show reported IPv4/IPv6 with interface, prefix, source and observation time. Check the QEMU Guest Agent read contract and ACL on PVE 8.4/9.2. Distinguish unavailable agent, unsupported version, denied permission and no addresses. Bound the response and test migration, guest disappearance and late replies. No automatic scanning, guest commands, network access to the guest, background polling or persistence. |
| 2 | **Read-only PBS browser** (ECO-01/02) | Separate PBS profile, trust decision and scoped token; datastore → namespace → backup group → snapshot. Handle pagination, empty and denied states separately. No fallback to PVE credentials, no file download/restore/delete/prune, and no verification claim based solely on backup presence. Validate PBS 4.2 separately. |
| 3 | **Android app lock and home-screen widget** (SEC-05, UX-08) | Treat device unlock as local privacy, not Proxmox login. Prototype OS-backed unlock and background re-lock with credential fallback; test process death and profile switching. Then add an opt-in health-summary widget from a previously observed allowlisted snapshot, with age/empty state and unlock on tap. No credentials, private resource identifiers, actions or independent network traffic in the first widget. |
| 4 | **QEMU graphical console, then guest terminal** (GUEST-08, SEC-03) | Review ticket login and TOTP separately from biometric unlock. Prove certificate/origin binding, short-lived and non-persistent console secrets, guest-scoped permissions, and teardown on lock/profile switch. Start with one QEMU guest console in a disposable 8.4/9.2 lab, then consider VM serial and LXC terminal after separate evidence. Test touch, IME, special keys and TalkBack. Host shell and SPICE remain separate gated decisions. |
| 5 | **Chart point inspection, guest notes and Ceph detail** (UX-06, GUEST-04, INF-03) | [Touch and keyboard point inspection](182-implementation-history-point-inspection.md) implemented for node, guest, and storage history using existing sampled values and timestamps. [Read-only guest notes](183-implementation-guest-notes.md) show a bounded, plain-text current description on demand; Markdown and editing remain excluded. [Read-only Ceph pool and OSD summaries](184-implementation-ceph-detail.md) now have a bounded preview with separate empty and denied states; remediation remains excluded. These can progress independently of the console. |

### Defer or adapt

- **Do not add a shell fallback for LXC:** ProxMobo [documents a node-shell approach](https://proxmobo.app/docs/tutorial-basics/ip-addresses).
  VirtHelm instead uses [the reviewed read-only API](179-implementation-lxc-guest-network.md).
  Leave unsupported runtime addresses unavailable. If configured addresses
  are surfaced later, label them as configuration, not live addresses.
- **Node CPU/disk temperatures:** investigate a documented telemetry source
  with stable sensor identifiers and explicit missing/unsupported states before
  promising it. Do not add host-shell or SSH collection as a shortcut.
- **Webhook push:** design an opt-in, self-hosted relay RFC after local
  notification work. Require revocation, deduplication, privacy controls and
  a clear offline/delivery model before development; no mandatory cloud
  account or privileged PVE access for notifications.
- **Cloudflare Access:** iOS release notes mention reverse-proxy authentication.
  Treat it as optional compatibility research; no untrusted custom headers,
  cross-origin credential forwarding or weakened TLS.
- **General VM/LXC editing, storage/remediation and restore execution:**
  preserve existing review, revalidation and recovery requirements. Do not
  ship generic writers just for feature parity.

Upstream technical references for the first two slices: [QEMU agent API source](https://github.com/proxmox/qemu-server/blob/master/src/PVE/API2/Qemu/Agent.pm),
[Proxmox VE API viewer](https://pve.proxmox.com/pve-docs/api-viewer/index.html),
and the [PBS API viewer](https://pbs.proxmox.com/docs/api-viewer/index.html).
An upstream development branch shows a candidate contract, not verified
behavior for a shipped server version. Use version-specific contracts,
synthetic regressions and disposable live fixtures before promoting a feature.
