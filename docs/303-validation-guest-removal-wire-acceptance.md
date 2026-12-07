# Exercise the existing stopped-guest removal safeguards without a server

A socket-free fixture drives the production controller and Dio gateway
with QEMU and LXC under synthetic 8.4 and 9.2 labels. It requires the
configured origin and API token, disables redirects, and distinguishes
fresh inventory, exact guest permission and live stopped-state checks.
A changed name, an unrelated permission path or a restarted guest stops
before submission.

The fixture permits exactly one simulated removal request with no
optional parameters or body. It holds terminal task completion and
inventory reconciliation separately, checks that the VMID remains
reserved until both are available, and observes either a removed guest
after success or a retained guest after failure. A lost reply or task ID
for an unrelated guest remains unknown and cannot be replayed after
refresh.

No real deletion, server access or production workflow change was made.
This does not validate live backend behavior, storage or HA conditions,
or physical Android confirmation and accessibility.
