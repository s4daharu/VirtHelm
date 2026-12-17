# Private network and VPN guidance in server setup

The **VPN & connection help** dialog is available during server setup,
including after a failed connection test or limited inventory result. It
distinguishes an unavailable private route from a certificate or access
problem. Use a trusted private network or an authorized VPN with a route
to the server. Do not expose the Proxmox administration port to the
internet just to reach it from a phone.

The help is bundled in the app and makes no request. Expanding it does
not alter the endpoint, credentials, TLS verification, or the result of
a connection test. It does not detect or configure VPNs, bypass
certificate checks, or change any saved profile.

Local widget coverage checks setup and error states, unchanged inputs and
TLS policy, no network activity from the guide, and access at 320 dp and
200% text. Live connection and physical accessibility acceptance are separate.
