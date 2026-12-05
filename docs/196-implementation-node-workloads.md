# Browse workloads on one node

VirtHelm 0.1.153 adds **Node → Overview → Browse workloads**. It shows
the VMs and containers assigned to that node in the current inventory.
Search by workload name, VMID, node, tag or pool, or filter to VMs or
containers. Templates stay in Guests and do not count as workloads.
Counts and states are visible to the current token, not independent
cluster totals or proof of application health.

The list uses only the current foreground inventory for the exact node,
profile and connection generation. It makes no extra request and keeps
no offline copy. Missing, stale, malformed or temporarily refreshing
inventory does not yield a misleading empty list. If a workload moves,
it is removed from the old node on refresh. A tap from a replaced
snapshot cannot open the old target. Tapping a current row opens the
existing guest details; all action checks there are unchanged.

Synthetic coverage checks node separation, templates, VM/container and
VMID filtering, no extra request, migration during the view, and stale
row rejection at 320dp and 200% text. Physical Android/TalkBack and live
8.4/9.2 acceptance remain open.
