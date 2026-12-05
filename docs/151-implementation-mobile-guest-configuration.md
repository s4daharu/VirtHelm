# Mobile Guest Configuration review

VirtHelm 0.1.108 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

- Search configuration by field name, key, or value after an explicit load.
  Matches are computed on the phone from already reviewed fields. They do not
  send requests or search withheld fields. Neither the query nor result is saved
  by VirtHelm, and keyboard suggestions and personalized learning are disabled.
- Keep the totals for reviewed, withheld, and malformed fields separate from
  the match count. Show the read age and distinguish no reviewed fields from
  no matches. Long values wrap under Compute, Platform & boot, Storage, and Network.
- Refresh remains explicit and configuration remains read-only. The backend
  allowlist, bounds, credential handling, and connection guards are unchanged.

Local widget checks cover search with a simulated keyboard at 320 dp and
200% text, and redaction on connection change. Physical Android, TalkBack,
and live Proxmox verification remain separate.
