# Prepare an incident handoff and review a recovery window

Use these two local tools to prepare the next investigation step without
running a recovery operation.

- **Incidents → Review node timeline → Review handoff** summarizes
  the selected marker, the actual history read and the requested period.
  Review the exact text before copying. It keeps worker and HA outcomes
  separate, omits infrastructure names and raw logs, and cannot establish
  outage onset or cause. See [incident timeline scope](incident-node-timeline.md).
- **Guest → Recovery → Backup evidence → Review recovery window** compares
  reported creation times from an accepted PVE archive list for the selected
  guest and storage with one operator-entered UTC window. Any matching local
  external-test report is attributed separately. It does not estimate actual
  data loss, validate an archive, or select or authorize a restore. See
  [recovery window scope](pve-recovery-window.md).

Neither tool adds a gateway request or changes the live acceptance gates.
