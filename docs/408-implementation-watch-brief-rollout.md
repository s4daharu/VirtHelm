# Watch Brief rollout

This rolls the selected Watch Brief visual direction into the normal app.
The previous [pilot](402-implementation-watch-brief-pilot.md) and
[inventory extension](405-implementation-watch-brief-inventory-lists.md)
are the historical checkpoints, not the boundaries of the current theme.

## Visual system

The app uses warm paper in light mode, neutral charcoal in dark mode,
and a black canvas in AMOLED mode. Slate supports factual evidence,
copper draws attention, and destructive states remain separately labeled.
Views keep system text scaling, written statuses, reachable controls,
and high-contrast preferences. Production routes and standard dialogs
inherit the same top-level theme rather than reserving it for a few tabs.
Before unlock on a cold start, the lock screen follows system appearance
until the saved in-app theme can be loaded safely. Android permission and
biometric dialogs use their system appearance.

## Surface coverage

- Home, Incidents, Browse Nodes and Guests retain the established
  Watch Brief treatment.
- Tasks uses a flatter worker activity layout. The original filters,
  history, action entry points and scope checks remain.
- Node and Guest details use a clearer hierarchy for identity, metrics,
  evidence and related actions. Individual pages and subflows inherit
  the same theme.
- Settings, connection, storage, backup and PBS screens share the visual
  system without loosening their permissions, confirmations or input
  validation. Secondary routes inherit the shared controls and palette
  instead of each defining its own theme.

This is a presentation change, not a new operational capability. Existing
role checks, stale-data guards, network requests, persistence, and release
acceptance stay separate. The default-off synthetic console and terminal
fixtures are not a production rollout.
