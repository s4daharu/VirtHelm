# Mobile restore planning

VirtHelm 0.1.89 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md)
in Guest → Recovery. A labeled Plan restore button replaces the icon-only
entry on each archive. The form separates the source archive and connection
from the same-node destination. VMID validation is independent of storage
selection and rejects the source VMID before making a request.

The read-only preflight stays within reach while scrolling the form. Storage
options remain inline. If the inventory, archive listing, session or storage
choices change, an open review expires and must be reopened. Results and errors
appear beside the selected archive, not after the complete archive list. A
blocked result leads with the reason and distinguishes a check that did not
pass from one that did. Compressed archive size is not a restored-disk estimate.

Same-node, alternate-VMID planning remains GET-only and point-in-time. No
restore submission, overwrite, cross-node restore, authorization change, or
new Proxmox request is introduced.

Local verification with Flutter 3.44.4: 554 Flutter tests with coverage, 24
Python tests, formatting, analysis, dependency lockfile, repository checks,
and generated Android runner hardening. Regressions include 320 dp with 200%
text and an open keyboard, exact destination selection, stale click rejection,
archive reload during preflight, and blocked evidence beside its source.
Physical Android, TalkBack, and live Proxmox verification remain separate.
