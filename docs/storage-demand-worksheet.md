# Model demand on one storage pool

Open a pool in **Storage → Overview → Model storage demand**. Enter quantities and per-item sizes for VM disks, container volumes, or additional copies. Each line uses the MiB or GiB you select; a quantity of zero excludes it. An optional hypothetical reserve uses its own unit.

**Calculate** compares component demand plus the reserve to `avail` on that exact node and storage ID. Zero reported available is meaningful. A matching ID on another node contributes no bytes, even if a pool is flagged shared. Space is never inferred from total minus used. The UTC timestamp identifies the owning inventory refresh, not a server-guaranteed instant of measurement.

A positive difference is a surplus in this arithmetic only; a negative difference is a shortfall. Nothing is allocated, reserved, copied, saved, or sent. Results do not predict space at execution time, verify provisioning/restore feasibility, incorporate quotas, or account for filesystem/backend behavior.

### Evidence and limits

- Requires an accepted, complete foreground inventory and associated storage read, an exactly identified online node, a uniquely owned active pool that is not explicitly disabled, and an exact nonnegative available-byte count. Missing or malformed evidence, duplicate/alias identities or a partial read withhold this worksheet. Other storage views retain their ordinary behavior.
- Three fixed component types; at most six decimal digits for quantities and twelve for sizes/reserve. Arithmetic uses binary MiB and GiB and verifies the whole result is within 0–9,007,199,254,740,991 bytes. Values are not rounded or truncated to make a scenario pass.
- Editing an input clears the prior result. Refresh, access or owner changes, covering the worksheet, leaving its originating tab, backgrounding, locking, and the original foreground observation deadline retire it. Return to Overview and open a current observation to start again. There is no worksheet history and no network request to open or calculate one.
