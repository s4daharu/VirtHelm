# PVE ticket attempt lifecycle: offline guard

VirtHelm 0.1.281 adds a local state machine for the planned foreground
ticket transport. It binds one attempt to an exact profile, HTTPS origin
(including port), realm-qualified account, connection generation and
network epoch. It refuses profiles with certificate verification disabled.
The caller must still enforce verified TLS and disallow redirects.

Each password or TOTP reply is accepted at most once. Only a recognized
first-factor TOTP challenge permits the caller to request a second step.
A response from a replaced attempt cannot affect the new attempt, even on
the same profile. Cancelling the attempt also retires a pending TOTP step.
A two-minute monotonic deadline spans both steps; it is a local cutoff,
not a claim about PVE ticket expiry. Non-200 responses terminate the
attempt, a second challenge cannot rearm it, and nothing is retried.

The guard holds only attempt identity, scope and timing. It never retains
passwords, OTPs, tickets, CSRF tokens or response bodies. The future
controller must pass current scope at every completion, reset on
background/disposal and connection changes, and validate response origin
and HTTP status independently. A `completeTicket` result describes reply
shape, not authentication, authorization or an active session.

The terminal step of a complete reply can be matched by offline contract
checks. The guard retains the same non-secret scope and opaque step, not
the reply. Only that exact step matches, not the preceding challenge.
Matching does not extend the deadline. Cancellation, reset, a new attempt,
scope drift or expiry invalidate it. This is not a session lifetime.

Synthetic tests exercise replacement, cancellation, duplicate replies,
scope drift, redirects, denied responses, and expiry. No authentication
requests, UI, cookie transport, SSH, or console are enabled. Live PVE 8.4
and 9.2 evidence and the [console RFC gates](08-console-rfc.md) still apply.
