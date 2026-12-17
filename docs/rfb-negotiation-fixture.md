# Dormant RFB 3.8 negotiation boundaries

This host fixture is not a console or an authenticated session. It uses the
existing default-off `VIRTHELM_OFFLINE_CONSOLE_FIXTURE` build flag, but no
application, diagnostic viewer, or proxy exchange constructs it. It emits
no protocol bytes and has no endpoint, socket, credentials, security
negotiation, input, or clipboard support.

- **Server offer inspection.** The selected subset of [RFC 6143 §7.1](https://www.rfc-editor.org/rfc/rfc6143.html#section-7.1)
  accepts the exact 3.8 banner and recognizes only an offer containing the
  single RFC type 2. This is a shape check, not a selection or approval of
  VNC authentication. It irreversibly stops before any challenge or
  SecurityResult. Older or unknown versions, failure lists, `None`, mixed
  or duplicate offers, unmodeled extensions and trailing handshaking bytes
  are rejected. No downgrade, fallback or error-string parsing is provided.
- **Separate synthetic ServerInit sample.** A different, fresh session
  starts with fixture bytes at the [ServerInit](https://www.rfc-editor.org/rfc/rfc6143.html#section-7.3.2)
  boundary. This parser checks its fixed-size header, skips at most 1 KiB of
  desktop-name bytes without keeping or displaying them, and reuses the
  [existing Raw framebuffer](338-validation-qemu-raw-framebuffer.md) for
  pixel-format, dimension, message, rectangle, encoding and publication
  limits. No ServerInit or frame can follow offer inspection on the same
  session, regardless of later byte contents. When synthetic bytes are
  split or coalesced, only a complete valid update can publish a frame.

An opaque session token can be claimed once by either fixture. The owner
supplies current scope observations, including route, foreground, lock,
authentication and network conditions, before a new fragment or frame is
accepted. Progress never extends the ten-second monotonic fixture window;
clock regression, scope retirement, malformed bytes and explicit teardown
clear parser state and revoke published frames. Foreign input or teardown
does not sample or change the current session. There is no timer; a caller
must recheck scope on external changes and retire on stream end.

From `app/`, run
`flutter test --no-pub test/rfb_negotiation_fixture_test.dart` for default-off
checks and rerun with `--dart-define=VIRTHELM_OFFLINE_CONSOLE_FIXTURE=true`
for the synthetic framing and teardown cases. No live console is validated.
A real PVE-to-RFB authentication binding, verified transport, installed
version/ACL evidence, Android and security review remain gated by the
[console RFC](08-console-rfc.md).
