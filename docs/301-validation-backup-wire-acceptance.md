# Exercise the existing guest backup lifecycle without a server

A socket-free fixture drives the production controller and Dio gateway
for QEMU and LXC under synthetic 8.4 and 9.2 version labels. It checks
the exact configured origin, token, no redirects, fresh guest identity
and state, guest and storage permissions, and the selected same-node
storage. Storage identity conflicts, wrong permission paths and stale
status stop the workflow before submission.

The adapter permits one simulated backup submission with only the
reviewed VMID, storage and snapshot mode. It separately holds the
terminal task reply and the later inventory refresh: neither submission
nor a terminal result alone releases the reservation. Both success and
failure outcomes are represented. A lost reply or a task ID for a
different guest leaves the operation unknown and cannot be replayed
after refresh.

This is simulated controller and transport evidence only, not an
actual backup, archive check, recovery test, or live PVE/Android
acceptance result. The production backup workflow is unchanged.
