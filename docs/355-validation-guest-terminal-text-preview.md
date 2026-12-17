# Guest terminal: synthetic read-only text preview

**Open terminal preview** is available only inside the
[default-off debug fixture target](349-validation-qemu-console-demo.md).
Load a sample to read Unicode text or switch to a sample containing
literal control markers. The normal VirtHelm app does not import this
route. The page generates its own fixed bytes and has no user input,
clipboard, commands, capture/export, host shell, profile, ticket,
backend connection or transport.

The preview accepts fragmented [UTF-8](https://www.rfc-editor.org/rfc/rfc3629.html#section-3)
in memory. The reader publishes nothing until the snapshot is complete
and valid. LF and CRLF delimit lines. A bare CR, tabs, escape bytes,
direction controls, Unicode default-ignorable characters and other
nonprinting categories render as visible `[U+XXXX]` character labels.
An escape sequence is not interpreted: the escape byte is labeled and
the printable remainder stays plain text. There are no clickable links
or selectable terminal text.

The local ceiling is 1 KiB per fragment, 16 KiB overall, 32 lines and
160 visible Unicode scalars per line, including label expansion. These
are fixture limits, not terminal protocol limits. Invalid or incomplete
UTF-8 and excess output retire the whole sample without showing a
partial result. The reader clears its mutable storage on close; the
viewer drops the detached display text on the next rebuild. This is
not a claim about securely erasing immutable framework strings or
preventing platform screenshots.

Switching or clearing a sample, route cover (including a non-opaque
dialog), Back and losing foreground clear the active sample.
Returning requires an explicit load. Previously-issued controls cannot
change a replacement. The user-facing status exposes plain output
through semantics and wraps at compact widths. The viewer is deliberately
separate from the [eligibility and frame-count fixture](331-validation-guest-terminal-fixture.md).

From `app/` with pinned Flutter and dependencies already available:

```sh
flutter test test/guest_terminal_fixture_text_test.dart test/guest_terminal_fixture_view_test.dart
flutter test --dart-define=VIRTHELM_OFFLINE_CONSOLE_FIXTURE=true test/guest_terminal_fixture_view_test.dart
```

The fixtures cover fragmented bytes, bounds and malformed inputs, both
build-flag values, 320dp/200% text with screen-reader semantics, and
navigation/background cleanup. No device or server was used. Live
transport, terminal input and Android acceptance remain gated.
