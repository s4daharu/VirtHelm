# QEMU graphical console: offline Raw framebuffer state

The [socket-free QEMU exchange](335-validation-qemu-console-exchange.md)
can now decode synthetic pixels. It requires the exact same-authority
upgrade intent, current guest review and in-scope ticket evidence before
accepting a fixture's dimensions, pixel format or display bytes. This is
not a WebSocket or RFB sign-in. Fixtures start after the handshake boundary.

This slice follows [RFC 6143 pixel format](https://www.rfc-editor.org/rfc/rfc6143.html#section-7.4),
[FramebufferUpdate](https://www.rfc-editor.org/rfc/rfc6143.html#section-7.6.1)
and [Raw encoding](https://www.rfc-editor.org/rfc/rfc6143.html#section-7.7.1).
It accepts only 32-bit little-endian TrueColor pixels with RGB channel
shifts of 16, 8 and 0. The unused byte is ignored; pixels are exposed as
opaque ARGB. Other formats, encodings, messages and resize fail closed.
The caller must supply the negotiated dimensions and format; the fixture
does not perform or validate that negotiation.

Frames are bounded to 1920×1080. The decoder limits each fragment to
64 KiB and each update to 64 rectangles and one framebuffer's worth of
pixels, including overlap. It can accept fragments split at any byte or
multiple messages in one fragment. It publishes only after an entire
update. Unchanged regions keep their previous pixels or start black.
Two reusable pixel buffers stay in sync by copying only changed rows
after the first frame. There is no unbounded stream queue or frame history.

Frame views are read-only and revocable. A later complete update revokes
its predecessor. Reset, scope invalidation, malformed data or an explicit
close wipes both buffers and pending bytes, and revokes the current view
before the release hook runs. Late fragments do not affect a replacement
intent. The owner must continue to recheck scope and signal teardown on
stream end, loss of connectivity, lock or background.

The fixture checks byte-split headers and pixels, multiple updates in one
fragment, overlap and row stride, unsupported messages and limits, and
publication and revocation through the full synthetic proxy/upgrade/close
sequence. No production route, platform rendering, live transport,
credential handling, input or clipboard is added. Live PVE 8.4/9.2 and
physical Android acceptance remain gated.

The [local viewer fixture](343-validation-qemu-fixture-viewer.md) paints
these synthetic frames without mounting a route in the app.
