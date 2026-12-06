# Expire guest performance history when read access ends

VirtHelm 0.1.200 binds guest performance reads to a validated
connection session and a single cluster VMID with the exact expected
node and guest type. A conflicting VMID does not become a selectable
history target. Network loss, authentication loss or a configuration
change clears the graph, open data table, and peer comparison. A late
reply or old authentication error cannot affect the recovered session.

The user explicitly loads history again after recovery. Same-node and
cross-node comparison still require the original fresh inventory and
matching, eligible observations. No permissions, writes, background
reads, persistence, or API contracts changed.

Synthetic controller and widget tests cover read loss and recovery,
delayed data or authentication results, ambiguous VMIDs, an open
sample table and a cross-node peer response. No live or physical tests.
