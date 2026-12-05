# Mobile saved connections

VirtHelm 0.1.94 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).
Connections shows the active server separately from other saved servers and
labels partial or last-observed inventory distinctly. Use connection and Test
stay on the cards. Scheduled checks, Edit, and Remove are in the named
per-connection actions menu, with Remove separated and still confirmed.

A connection test result reports server identity and inventory access in
separate sections. An insecure test still requires explicit confirmation and
a response without TLS verification is labeled Server responded, not
Connection verified. Tests and removals won't proceed against a saved target
whose name, endpoint, or TLS mode changed since review. Removing a connection
still does not revoke its server-side token.

No API endpoint, credential handling, permission or TLS verification behavior
was changed. The existing connection test remains read-only.

Local verification on Flutter 3.44.4: 565 Flutter tests, 24 Python tests,
formatting, static analysis, locked dependencies and generated Android runner
checks. Regressions cover per-connection menus and removal review at 320 dp
and 200% text, and rejection of a test after its reviewed endpoint changes.
Physical Android, TalkBack and live Proxmox testing remain separate.
