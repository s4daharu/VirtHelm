# Synthetic PVE and PBS isolation acceptance

VirtHelm 0.1.163 adds socket-free regressions for the implemented
PVE/PBS portion of AC-14. They exercise both production Dio gateways.
There is no change to the app's connection behavior or permissions.

Both synthetic services use the same hostname and token ID but distinct
HTTPS ports and secrets. The PVE VM and PBS backup group both use ID
101. Each adapter accepts only that service's exact GET routes, origin,
and expected authorization, including a PBS version probe without any
authorization. The probes run concurrently; the PVE VM and PBS group
are still parsed independently.

In separate scenarios PVE and PBS return 401. The rejected service's
client is closed, and the other still reads using its own credentials
and route. Requests are counted to reject retries or fallback routes.
Cookies, CSRF headers, redirects and write methods are not accepted by
these fixtures.

The responses are authored test data, not captured server responses.
This covers the wire requests assembled by Dio and client lifetimes,
not Android storage, live TLS, ACLs or production compatibility. PDM,
saved PBS profiles, live multi-service acceptance and independent
security review remain open.
