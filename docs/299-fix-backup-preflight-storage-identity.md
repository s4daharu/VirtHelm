# Verify exact storage identity before starting an existing guest backup

The final backup preflight now interprets the node's storage response using
the same identity rules as the fleet storage inventory. An explicit
different node is not evidence about the requested node. Duplicate pool
IDs are withheld entirely, including a matching row paired with an inactive,
wrong-node, or whitespace-padded row. A pool with no explicit node field
still belongs to the node-scoped response. Independent valid pools are
retained and must still be active, enabled and backup-capable.

The existing controller rejects a selected pool missing from this fresh
list before checking storage permissions or submitting the backup. The API
endpoint, request budget, permissions, mode and task tracking do not
change. Synthetic gateway tests verify both row orders; existing controller
tests verify no submission when the selected pool cannot be revalidated.
This does not test live PVE storage behavior or certify backup recovery.
