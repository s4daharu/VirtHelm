# Mobile Guest history comparison

VirtHelm 0.1.111 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

- Search eligible peers by name, VMID, or node, with same-node peers first.
  The picker shows full identities and expires on inventory/session changes.
  Selecting or searching does not load history; Compare remains explicit.
- Results show the matched UTC interval and the exact guest identities with
  CPU and memory means. This remains a matched-sample comparison, not a
  capacity estimate, placement recommendation, or forecast.

Eligibility, guarantees on ambiguous identities, and the matching algorithm
are unchanged. Local widget checks cover the search with a simulated keyboard
at 320 dp and 200% text, expired selection, and explicit same/cross-node reads.
Physical Android, TalkBack, and live Proxmox verification remain separate.
