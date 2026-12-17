# Keep snapshot rollback and deletion confirmation current

The existing QEMU/LXC rollback and deletion dialogs still require the
snapshot name. Approval now reads the live field again rather than relying
on a previously enabled button. The approval control of a covered dialog
cannot approve the operation or dismiss the route above it. Once the dialog sees that it was
covered, confirmation expires and the operator must open a new review.

Guest detail also checks that its original route and session are still
current both before showing the confirmation and before handing an approval
to the existing controller. Existing guest, snapshot, inventory, and
confirmation-block checks still apply. Nothing changes the controller's
server preflight, task handling, endpoints, or options. This is separate
from the [snapshot creation guard](361-fix-snapshot-create-review-scope.md).

Synthetic widget tests cover a stored button callback after the name changes,
a route covering the confirmation, and a route covering Guest detail as
approval returns. An explicitly reopened valid review can still dispatch.
The shared rollback and deletion dialog keeps its 320/360/412dp layout
coverage. No live PVE 8.4/9.2 or physical Android testing was performed.
