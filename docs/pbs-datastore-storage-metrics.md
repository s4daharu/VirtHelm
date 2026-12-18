# Read PBS datastore storage metrics

Open **Browse Backup Server → a datastore → Read storage metrics** to inspect
one visible datastore. For a filesystem datastore, the numbers describe the
underlying local filesystem, not space owned exclusively by the datastore.
For an S3 datastore, they refer to the **local cache filesystem**, not the S3
bucket. Available bytes can be zero on a valid, positive-size filesystem.
Reserved space means used and available need not add up to total.

On explicit S3 backends a separate section shows reported transferred bytes
and GET, HEAD, PUT, POST and DELETE request counts. These are activity, not a
bucket inventory, remaining capacity, rate, accounting interval, bill,
replication result, or recovery/health check.

One explicit, normal-session read is made:
`GET /api2/json/admin/datastore/{selected-store}/status`, with no query/body,
no verbose snapshot enumeration, and no configuration, S3 or credential
lookup. The server binds the response to the requested path; it normally
does not echo a store ID. A conflicting unexpected store field is rejected.

The reviewed handler supplies full local filesystem statistics with store-root
Datastore.Audit **or** Datastore.Backup. Root Datastore.Read alone or eligible
namespace-only access can instead yield three zeros under HTTP 200; without
qualifying access, the handler returns 403. VirtHelm shows unavailable
capacity for this zero triplet, unknown backend, absent/malformed counts or
an inconsistent triplet. It does not claim a specific privilege or retry
with broader access. It will not disclose optional store-wide S3 activity
where local capacity was withheld or unusable. Traffic is shown only with
an explicit S3 backend, usable local evidence, and seven valid counters.
Values outside the exact nonnegative integer bound (2⁵³ − 1) are withheld.
Only the typed projection is retained temporarily. No writes or persistence;
leaving the scope or session discards the result.

Source contract: upstream PBS **4.2.8-1** [status and permission handling](https://github.com/pve-loong64-port/proxmox-backup/blob/78f77d53718b351bebacfa4f56f85134616e0b02/src/api2/admin/datastore.rs#L650-L743)
and [matching datastore status/S3 counter types](https://github.com/proxmox/proxmox-rs/blob/9a7a5c8de7613904f3a4c292c07c7695f33e9323/pbs-api-types/src/datastore.rs#L1721-L1787).
See also the [official storage guide](https://pbs.proxmox.com/docs/storage.html).
Typed response, scope, redaction, cancellation and large-text widget fixtures
are local evidence only; live PBS 4.2 ACL and actual Android checks remain open.
