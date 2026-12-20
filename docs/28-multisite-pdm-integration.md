# Multi-Site, Multiple Profiles and Proxmox Datacenter Manager (PDM)
Multi-profile is core and **direct PVE** remains default. Native PDM support is an optional separately authenticated future adapter, not a thin wrapper around PVE calls.

## Supported connection concepts
1. **PVE profile:** endpoint + verified TLS trust + least-privilege PVE token or user ticket, cluster UUID/name evidence, local alias.
2. **PBS profile:** separately validated API and datastore scope; may be referenced by PVE storage but its credentials are never inherited.
3. **PDM profile:** native PDM API/permissions only after compatibility evidence; PDM 1.1 released 2026-05-28 with centralized remote health, guest operations, snapshots and Ceph dashboards.
4. **Optional relay registration:** independent self-hosted endpoint with per-device revocable keys; no inherited PVE root token.

## Multi-site UX
Profiles grouped by customer/location/purpose; color accents are secondary to explicit names. A universal read-only dashboard may aggregate non-sensitive summaries when allowed. Any mutation must leave cross-site view and display one exact profile, node and resource with fresh data. No global bulk delete, mass node restart or cross-tenant copy-paste.

## Data isolation invariant
Every request, cached record, task and notification is keyed by (profileId, origin, backendKind, sessionGeneration). Switching profiles invalidates old providers, cancels in-flight futures and discards old UI actions. Same VMID in two sites is **never** the same entity. Secret lookup uses opaque credential handle; do not serialize secrets into general profile models. No token forwarding across origin/reverse proxy redirects.

## PDM 1.1 feature candidates
- cross-remote read-only site and guest inventory, centralized tasks, Ceph overview;
- read-only snapshot views and resource status;
- PDM-provided guest actions only with its **own** permissions, precise endpoint version and server state;
- site topology and personalized site views;
- avoid duplicating PDM account/subscription/automatic-install provisioning before full research and safety review.

## Secure onboarding
Manual HTTPS URL + verified certificate; optional QR onboarding only if code is produced by a **trusted on-site process** and contains no long-lived plain token by default. Reject untrusted QR redirect URLs and local LAN discovery that silently connects. Permissions and trust summary must be intelligible before save.

## Device migration
Optional export of aliases, layouts, filters, favorited IDs and rules **without secrets**. Encrypted credential transfer requires a separate design with user-managed key and reversible test; never let Android device backups silently sync private API secrets. Allow profile delete that purges associated cache and registrations.

## PDM test plan
Compare remote inventory with direct PVE source, test unavailable site, stale PDM replication, partial permissions and revoked token. Prove PDM and PVE identities cannot collide and that actions route to the correct backend. PDM version independence: supporting PVE 9.2 does not guarantee PDM 1.1 compatibility.

## Sources
- PDM official docs: https://pdm.proxmox.com/docs/
- PDM 1.1 announcement: https://proxmox.com/en/about/company-details/press-releases/proxmox-datacenter-manager-1-1

### Implemented: transfer one guest filter between local saved-view lists
In **Guests → Saved guest views → Transfer a filter preset**, choose a saved view to preview its status, guest type and sort. **Copy preset** explicitly copies only those three options and a format version. View names/IDs, connection aliases/addresses and workload data are not part of the code. Views containing search text, node/tag/pool restrictions, Favorites-only, or Favorites-first sorting are ineligible; change the ordinary view first if you want a different filter. Nothing is silently dropped.

To import, manually paste the code and enter a unique name on this device. **Preview import** shows the exact options, destination connection, and new name. **Add saved view** adds to that connection only; it does not replace or activate a view. Unknown versions/options, extra data, duplicate names, a full or ambiguous roster, and stale reviews are refused. Lock, background, navigation cover and connection changes retire this review. A local platform write already dispatched before access changed may finish for its original destination only. If the local write is not confirmed, the last confirmed saved-view list stays visible and another transfer is blocked until a regular saved-view edit succeeds or the app is restarted. Transfer refuses legacy labels with invisible or layout-changing characters and labels that are indistinguishable after normalization; ordinary saved views are not edited.

The v1 code has four slash-separated pieces: literal `virthelm:guest-filter:v1`, status (`all`, `running`, `stopped`, `templates`), guest type (`all`, `qemu`, `lxc`), and sort (`name`, `vmid`, `cpu`, `memory`). This feature makes no API, credential or automatic clipboard-read requests. It does not export other saved views, profile configuration, credentials, or the separate display-settings format.
