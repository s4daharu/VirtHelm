# Back during a pending PBS read

VirtHelm 0.1.162 keeps **Back** and **Up one level** available while a
read is pending in the session-only [PBS browser](180-implementation-pbs-browser-preview.md).
Before, drilling into a slow namespace or snapshot view disabled Up
and blocked Android Back until the read completed or timed out.

Either action cancels the pending request (including a streaming body),
invalidates its UI sequence, and loads the immediate parent using the
same current PBS session. Late success or failure from the discarded
request cannot overwrite that parent. Only the existing parent load
runs; backing out does not try other namespaces or grant access. This
does not add an API route, retry, persistence, or changes to PVE or PBS.

Socket-free Dio tests exercise cancellation before the response and
midstream. Widget tests at 320 dp and 200% text exercise both navigation
paths and reject late success and failure. Existing tests still verify
the PBS session is discarded on backgrounding. Live PBS 4.2, Android
system navigation and TalkBack remain unverified by these automated tests.
