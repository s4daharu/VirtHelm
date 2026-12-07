# Exercise the existing migration lifecycle without a server

The synthetic fixture drives VirtHelm’s production controller and Dio
gateway without opening a socket. It covers both QEMU and LXC under
8.4 and 9.2 fixture labels. These labels are not live server evidence.

The adapter requires the configured origin and token, redirect blocking,
the exact source permission and preflight reads, a live status check,
and one correctly scoped simulated submission. The existing payload
distinction between a running QEMU VM and a running LXC container is
checked, including the absence of unreviewed options.

The fixture holds task completion and destination inventory separately.
A running task is not success, and even a successful final task leaves
the operation locked until the later inventory refresh reconciles it.
Wrong permission paths, a refused destination, and stale source state
prevent submission. A lost reply remains unknown and cannot be replayed
after refresh. No production app behavior, permissions, or supported
migration modes change. Live ACL, mutations, and physical acceptance
remain open.
