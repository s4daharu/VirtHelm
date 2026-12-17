# Replacing a rejected connection token

VirtHelm can offer a credential-only recovery review after the current saved
connection receives an authenticated HTTP 401. Permission denial, a missing
local token and network unavailability are distinct and do not open this
review. The app verifies a new candidate at the same saved HTTPS origin and
certificate policy using version and inventory reads. An unverified
certificate policy must be acknowledged for that exact saved origin.

A reviewed save targets one credential slot. The app checks the saved
configuration and both prior offline snapshots before dispatch. It reads the
same slot once if the store acknowledgement is uncertain; it never retries
the write. The result describes what the local vault reported, not physical
persistence across Android process death. Reopen the app to read the slot
afresh if the current result cannot be used safely.

Automatic resume and network recovery cannot make the saved replacement
active for inventory actions. After a confirmed save, use the explicit
refresh to establish a fresh, eligible inventory. Existing unresolved or
pending guest operations prevent the replacement flow; the flow cannot
resolve, clear or retry their commands. Ordinary operations that depend on
the same credential cannot reuse it while replacement is pending or unknown.

Scheduled checks keep their separately configured native credential. A
foreground token replacement does not copy its token there or disable an
existing schedule. A separately requested native setup must verify that its
own credential observation is still current.

The [Linux SQLite fence fixture](power-fence-sqlite-fixture.md) separately
exercises reserve-before-acknowledgement, concurrent writers and interrupted
commits in a disposable process. It is not wired to the app. Android storage
and Keystore behavior, rollback protection, operation settlement and restore
execution remain outside this checkpoint. See the
[release acceptance handoff](278-release-acceptance-handoff.md).
