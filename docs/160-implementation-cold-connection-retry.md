# Retry a saved connection after a cold-start timeout

VirtHelm 0.1.117 lets the user retry a saved connection from the app bar or
pull to refresh when its initial version request failed with a classified
transport error. Previously the app showed cached data or an error but
Refresh did nothing because there was no active gateway.

- The app bar says **Retry connection** when that path is available, the Home error
  card offers the same action, and the app bar says
  **Checking connection** while checking the saved server. Inventory reads
  wait for the version check and the active profile/generation to match.
- Repeated taps during the version check do not open another session or
  start an early inventory request. No guest actions are replayed.
- Auth/TLS errors do not enable this retry, and Android's confirmed offline
  state still blocks a request. Existing automatic default-network recovery
  and the live-inventory write guard remain in place.

The synthetic Flutter test exercises the Home app-bar action after an
initial timeout, a held version response, repeated refresh and read-only
recovery. Companion tests check profile switching during a held version response,
auth/TLS rejection, and default-network loss.
Physical Android Wi-Fi/VPN and real Proxmox acceptance remain open.
