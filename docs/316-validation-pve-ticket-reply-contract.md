# PVE ticket reply contract: local foundation only

VirtHelm 0.1.280 adds a socket-free classifier for the JSON reply to
`POST /api2/json/access/ticket`. It separates an apparent complete ticket
from a first-factor reply advertising TOTP, another second-factor reply,
and an invalid reply. A first-factor reply remains a challenge even when
it contains a CSRF value. An apparent full reply requires the requested
realm-qualified username in both locations, a bounded ticket, and a
well-formed CSRF value. The first slice accepts a conservative ASCII
username subset and rejects unknown full-ticket shapes. The result is
only an enum; it retains no response, usernames, or secrets, and decoding
errors do not escape the classifier.

Synthetic fixtures are not signed artifacts and have no real credentials.
A matching shape does not prove the signature, expiry, realm, ACLs or
even that the reply was received over HTTPS. No login request, MFA
submission, saved password, cookie, WebSocket, SSH or shell is exposed
by the app. API-token profiles are unchanged.

This slice follows the upstream [access-ticket handler](https://github.com/proxmox/pve-access-control/blob/master/src/PVE/API2/AccessControl.pm),
[Wire format](https://github.com/proxmox/pve-common/blob/master/src/PVE/Ticket.pm)
and [first-factor handling](https://github.com/proxmox/pve-manager/blob/master/www/manager6/window/LoginWindow.js).
These are upstream source references, not captures from PVE 8.4 or 9.2.

The [offline attempt lifecycle](317-validation-pve-ticket-attempt-lifecycle.md)
now fences stale replies and allows one explicit TOTP step. It is not
a live transport.

For authorized operators, the [lab probe](318-validation-pve-ticket-lab-probe.md)
collects redacted password and TOTP outcomes without exporting tickets.

## Next implementation gate

1. Compare redacted password-only, TOTP, unsupported factor, denied and
   expired replies from dedicated, least-privilege users on disposable
   PVE 8.4 and 9.2. Record the exact build and realm without recording the
   password, signed challenge, TOTP, ticket or CSRF.
2. Add a separate memory-only transport once the contract is confirmed.
   Require authenticated HTTPS without the API-token profile's optional
   TLS exception. Refuse redirects and replay, bind the flow to one
   origin/account/attempt, and retire it on cancellation, background,
   expiry or profile replacement. Keep an unsupported factor unsupported.
3. Prove scoped ticket reads, 401 cleanup and no credential leakage
   before opening the separate [guest console RFC](08-console-rfc.md).
   Test live permissions and Android behavior before enabling a UI.
