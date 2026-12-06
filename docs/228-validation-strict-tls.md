# AC-01: independently verify trust and hostname

VirtHelm 0.1.185 extends the desktop Flutter loopback fixture for the default
strict TLS connection. A temporary CA signs a certificate with a DNS SAN for
`localhost` only. The same HTTPS listener is used for all three checks:

| Client trust | Requested host | Expected outcome |
|---|---|---|
| Default trust store (no fixture CA) | `localhost` | Reject the unknown CA. |
| Test context trusting the fixture CA | `127.0.0.1` | Reject the unmatched IP. |
| Test context trusting the fixture CA | `localhost` | Read the synthetic version successfully. |

Both rejected connections report a certificate failure without delivering an
HTTP request or scheduling an application retry. Only the accepted connection
sends the synthetic token. The trusted test contexts use the normal certificate
and hostname checks; no allow-invalid callback, global trust changes or real
server credentials are used. The existing opt-in origin-scope and redirect
regression remains in place.

Run `flutter test test/pve_tls_test.dart` from `app/` after bootstrap. The
fixture requires OpenSSL and local loopback sockets. This is desktop runtime
evidence, not Android system trust-store, private-CA installation, expired-leaf,
physical-device or independent security acceptance. Runtime connection policy
and API scope did not change.
