# Mobile node and storage details

VirtHelm 0.1.91 continues the [mobile workspace redesign](128-implementation-mobile-workspace-design.md).
Node and Storage details use equal-width tabs at ordinary text sizes. On small
screens with large text, the tabs can scroll and a section menu gives direct
access to both sections and identifies the selected one. Swipe navigation and
the existing refresh action remain available.

Storage Overview and Capacity history use the same capacity presentation.
The current or last-observed reading is labeled separately from historical
samples. Available space is shown only when the server reports it; it is not
inferred from the difference between used and total. History identifies the
exact node or storage and is still loaded only on request. When the target is
no longer in inventory, history hides its charts and does not offer a load
action. Profile and connection-generation redaction is unchanged.

This is a presentation change, with no new network request, permission change,
persistent data or server action.

Local verification with Flutter 3.44.4: 557 Flutter tests, 24 Python tests,
formatting, static analysis, locked dependencies and Android runner hardening.
Regressions exercise both section menus at 320 dp and 200% text, reported
available space, last-observed labeling, and unavailable targets.
Phone, TalkBack and live Proxmox checks remain separate.
