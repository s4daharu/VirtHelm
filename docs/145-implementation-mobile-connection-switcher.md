# Mobile connection switcher

VirtHelm 0.1.102 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).

The toolbar's connection icon opens a searchable list. The active connection
is separate and cannot be accidentally reactivated. Every saved connection
shows its full name, endpoint and saved TLS policy, so connections with the
same name can be distinguished. Add and Manage remain separate from the
switch action.

On return, the app refuses to switch if the reviewed profile disappeared,
became ambiguous or changed name, endpoint or TLS policy. A change to the
originating connection or session also invalidates the choice. Existing
connection activation, authentication, persistence and TLS behavior are
unchanged.

Local verification on Flutter 3.44.4: 578 Flutter and 24 Python tests,
formatting, analysis, locked dependencies and generated Android checks.
Regressions cover equal names at 320 dp and 200% text, exact endpoint
selection, and rejection when the reviewed endpoint changes.
Physical Android, TalkBack and live Proxmox validation remain separate.
