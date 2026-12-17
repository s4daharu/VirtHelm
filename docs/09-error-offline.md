# API Errors, Offline Handling, Concurrency and Task State

## Structured error taxonomy
`NetworkOffline`, `DnsFailure`, `ConnectTimeout`, `ReadTimeout`, `TlsUntrusted`, `TlsNameMismatch`, `AuthenticationExpiredOrInvalid` (401), `PermissionDenied` (403), `NotFoundOrMoved` (404), `ConflictOrLocked`, `ValidationError` (4xx), `ServerError` (5xx), `MalformedResponse`, `UnsupportedFeature`, `TaskFailed`, `TaskUnknown`, `Cancelled`.

Not every PVE response is a conventional HTTP code; map safely from HTTP status, API envelope and documented PVE error text. Don't render upstream raw HTML. Avoid assuming 404 means missing guest when permission filters, migration or node selection may differ.

## Retry policy
| Operation | Automatic retry? | Policy |
|---|---|---|
| GET version/list/status | Yes, bounded | backoff with jitter, network aware, cap attempts |
| GET task status | Yes, bounded until TTL | poll at e.g. 2s then 5s; stop on terminal, cancel, session expiry |
| POST guest lifecycle | **No** | unknown outcome on timeout, verify state/history before offering resend |
| Ticket renewal/login | No blind loop | explicit session state with user interaction for MFA |
| TLS/cert mismatch | **Never automatically** | strict profiles refuse connection; guided trust remediation; only explicit per-profile insecure onboarding may bypass per [TLS option](40-profile-tls-option.md) |

## State machines
Connection: `unconfigured -> checkingTLS -> validatingAuth -> ready | partialAccess | offline | failed`. Switching profile cancels requests and clears scope-specific screen data.

Mutation: `confirming -> submitting -> taskPending(UPID) -> taskSucceeded | taskFailed | outcomeUnknown`. Do not use an optimistic “VM is running” update as the sole indicator; reconcile authoritative state after task completion.

## Offline policy
The Android default-network observer is a **hint**, not a server reachability test. Loss of the default network blocks mutations, pauses foreground timers and requires a fresh authenticated read before actions re-enable. An unknown observer state never clears this guard after confirmed loss. See [Android connectivity](54-implementation-p0-android-connectivity.md).

Cache non-sensitive summaries optionally, with timestamp and cluster ID. Surface stale chips and disable mutations. Cache deletes on profile deletion, auth revocation, or sign out. No background polling worker or notification service in MVP; Android battery/doze constraints are not circumvented. Manual refresh remains available.

### Clear a saved connection's offline data

In **Manage connections**, open the saved connection's menu, choose **Clear offline data**, and confirm its name and server. This works without connecting, including for an inactive profile. It removes only that profile's cached overview and guest list from this device. The connection, token, favorites, alerts, live inventory, and both offline settings stay unchanged. If caching is enabled, a new successful refresh can fill the cache again; a refresh already under way cannot.

If the device does not confirm both removals, VirtHelm stops displaying the old snapshots in the current session but does not claim they were erased from disk. Open a fresh review to try again.

## Instrumentation
Log coarse timings, anonymized identifiers where possible and error class **without** Authorization, cookies, response bodies, task log lines, hostnames or guest names by default. Diagnostics require explicit opt-in and preview/redaction.
