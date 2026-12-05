# Mobile Node history comparison

VirtHelm 0.1.112 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

- Node and Guest history now share the same searchable peer picker and paired
  results layout. Node search shows exact eligible names; the picker expires
  when inventory or the connection changes, and picking a peer never reads it.
- Node results show both identities, the matched UTC interval, and per-node
  CPU and memory sample means. The matching algorithm and read-only guards
  are unchanged. An open node sample table hides values after loss of its
  node or connection and does not reopen automatically.

Local regressions cover large text and a simulated keyboard at 320 dp,
explicit reads, preserved guest comparison behavior, and sheet redaction.
Physical Android, TalkBack, and live Proxmox verification remain separate.
