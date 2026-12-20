# Browse guest volumes on one storage

VirtHelm 0.1.151 adds **Storage → Overview → Guest volumes**. Choose
**VM volumes** or **Container volumes**, if advertised by the selected
active and enabled storage. Opening the view does not fetch content. Installer media
stays a separate choice.

The app uses only `GET /nodes/{node}/storage/{storage}/content` with an
explicit `content=images` or `content=rootdir` filter. The pinned
[pve-storage 8.3.9](https://github.com/proxmox/pve-storage/blob/9aab8f6f52b314fda5e2aceef6472ffd21b7d5b3/src/PVE/API2/Storage/Content.pm#L19-L170)
and [pve-storage 9.1.26](https://github.com/proxmox/pve-storage/blob/3ac027fd9fcd8fdfe6bb3acb1e4b58e8cd1cfde8/src/PVE/API2/Storage/Content.pm#L22-L190)
index handlers scope access to the selected storage and apply per-volume
ACLs. The gateway never retries with an unfiltered listing, an alternate
endpoint or additional permissions. Proxmox may perform its normal storage
connection/activation check while listing volumes; VirtHelm does not send
an activation or configuration request.

The [bounded view](276-fix-storage-content-identity-limit.md) shows up to 256
entries per explicit read, with only a recognized logical volume basename
and optional exact reported size.
It does not display backend paths, owner fields, notes, parent volumes,
RAM state or reported used bytes. Duplicate or conflicting identities and
unsupported backend naming are marked partial rather than guessed. A
reported size is not allocated space, and an empty result does not mean
there are no volumes. The app does not infer attachment, guest ownership,
orphan status, or deletion eligibility.

Same-name storage on another node cannot provide the result. The page
expires when its exact observation is replaced or becomes invalid due to
session, authorization, network or foreground changes. No volume content
or metadata is stored or altered. Synthetic tests cover filters, naming,
missing size, partial/denied states, scoped stale results and 320 dp at
200% text. Live 8.4/9.2 restricted-ACL/backend and physical Android checks
remain open.

## Match reported guest IDs

After a complete VM or container volume read, **Match reported guest IDs**
compares an explicit integer guest ID in a returned volume row with the same
kind and ID in the separately loaded guest inventory. The review names the
exact storage and node, shows separate UTC observation times, and gives the
inventory's reported node for a match. A template remains labeled as a
template. A missing ID, an ID of another kind, and an ID not in the loaded
inventory are different results. A name alone is not evidence of an ID.

This uses the scoped volume read and original foreground inventory/storage
deadline. The report is withheld if those observations or their identities
are partial or ambiguous. A cover, parent-tab or owner change, lock,
backgrounding, reload, clock regression or scope expiry retires the review.
Explicitly reload the volume list to re-arm in a valid scope. System Back
returns to the catalog. This is not attachment, ownership, storage access
across nodes, orphan detection, deletion eligibility, or a live acceptance
check. No additional request, operation, copy, export or save is introduced.
