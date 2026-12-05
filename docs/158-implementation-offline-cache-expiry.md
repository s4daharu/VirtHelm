# Offline cache expiry

VirtHelm 0.1.115 enforces the existing offline cache lifetimes on every
display surface, even if the app stays open without refreshing.

- An active screen drops saved guest and node identities at 24 hours and saved
  aggregate counts at seven days. The two caches expire separately. If the
  identity snapshot expires first, eligible aggregate counts may still display.
- A single foreground deadline redraws Home, lists, and cached details.
  Replacing a snapshot cancels its old deadline. Resuming checks age again.
  Future timestamps cannot display or later reappear without a new read.
- Expiry requires no network requests and does not change stored fields,
  opt-in settings, the retention limits, or live operation checks.
  Existing source-level auth, connection and cache-removal guards remain.

Synthetic checks cover distinct deadlines, background/resume, clock checks,
and open cached navigation. Live Proxmox and physical Android network checks
remain separate.
