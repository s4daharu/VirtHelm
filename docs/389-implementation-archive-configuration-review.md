# Read-only archive configuration evidence

After a supported restore preflight, an operator can explicitly inspect the
configuration returned for the reviewed backup volume. The app keeps and
shows only an allowlist of positive declarations, not configuration text or
values. One scoped, no-retry GET uses strict TLS, checks response framing and
limits bytes and time before decoding. Revoking the review or losing
authentication stops the operation and removes stale evidence.

The [archive evidence contract](restore-archive-configuration-evidence.md)
describes the selection and response margins. Observations do not establish
archive integrity, available capacity, target isolation, restore permission
or readiness. Restore execution is unchanged and disabled.

The separate [catalog initialization fixture](power-fence-catalog-initialization-fixture.md)
exercises local authenticated first-use and loss handling. It does not migrate
production connections, enable durable operation holds, or establish rollback
protection.
