# Preserve scheduled incidents after incomplete node reads

VirtHelm 0.1.211 does not use malformed or duplicate node rows to open
or clear a scheduled node incident. A reading must identify an exact
node and report one of the
[states from PVE’s node resources](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2Tools.pm):
online, offline, or unknown. An unknown state still counts as a signal,
not a claim that the node is offline. A supplied resource ID must match
its node. A missing CPU sample does not itself invalidate node state.

An incomplete reply updates the attempt outcome but preserves the last
complete check and the prior incident marker, including the legacy
marker until a complete result replaces it. No task or storage checks
use that uncertain node list. The worker schedules, permissions,
notification copy, foreground logic and endpoints are unchanged.
The JVM fixtures cover invalid rows in both orders, duplicates, exact
identity, explicit unknown state and independent CPU samples. Live PVE
ACL and physical WorkManager validation remain open (AC-10/11).
