# Local evidence for snapshot confirmation

VirtHelm 0.1.224 adds socket-free UI fixtures for the snapshot portion of
AC-08, covering the real review dialog with QEMU and LXC test guests.

For both rollback and deletion, each test checks that the dialog names the
snapshot, guest, node and connection and displays the applicable data-loss
warning. Empty, partial and wrong-case names cannot approve. Canceling after
entering the right name does not approve. A change in the reviewed observation
after the button renders, but before the tap, expires the review; reopening and
confirming again is required. The fixture captures dialog decisions only and
does not send a write.

The existing controller and gateway fixtures still separately check current
guest identity, stopped and non-RAM rollback constraints, required privileges,
and mutation/task handling. No runtime permission, review or write behavior
changes. Restore execution, live destructive tests on supported server versions,
and physical Android acceptance remain open.
