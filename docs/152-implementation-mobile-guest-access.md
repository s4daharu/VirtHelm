# Mobile Guest Access review

VirtHelm 0.1.109 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

- Identify the report as the active token’s view of the exact guest ACL path,
  and show the age of the read.
  Distinguish reported privileges from ones absent from the response.
  Malformed rows and display limits can make a report partial.
- Count reviewed and other privileges from the same display catalog, including
  VM.Allocate. Other privilege names remain hidden. Filter to reported
  privileges without requesting data again or changing operation availability.
- Wrap long labels independently of status at large text. Reporting a
  privilege does not enable configuration editing, restore, or any operation.
  The exact-path read, parser, session guards, and server-side checks are unchanged.

Local widget checks cover partial reporting, the VM.Allocate count, filter
behavior at 320 dp and 200% text, and unchanged operation availability.
Physical Android, TalkBack, and live Proxmox verification remain separate.
