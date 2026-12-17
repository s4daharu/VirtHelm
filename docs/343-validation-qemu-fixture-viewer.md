# QEMU console viewer: local raster fixture

The `QemuConsoleFixtureView` widget displays a synthetic
[Raw framebuffer](338-validation-qemu-raw-framebuffer.md) using a real
Flutter image. It is not mounted in standard VirtHelm navigation. The
[standalone demo](349-validation-qemu-console-demo.md) uses only
generated test patterns and an explicit debug opt-in. The display keeps
the source aspect ratio, letterboxes over black, and exposes a single
screen-reader label with display dimensions or a clear status. It has
no interactive guest controls.

The widget accepts one revocable frame at a time. It makes a bounded
detached RGBA upload copy, clears that copy once the engine buffer is
created, and [disposes the image handle](https://api.flutter.dev/flutter/dart-ui/Image/dispose.html)
on revocation, replacement, cover, background or removal, as appropriate.
It does not keep a backlog of frame copies. A decode still in flight
cannot publish an obsolete result, and no new decode starts until it
finishes. The custom painter never draws a revoked frame. On revocation,
the next scheduled paint clears the raster even if the parent did not
rebuild. Frames already retired by this view cannot be replayed when
returning from a dialog or background. The owning console fixture still
must revoke its frame on lock or loss of scope; the widget does not own
the exchange or promise platform screenshot/cache protection.

Flutter fixtures sample actual RGBA colors in the compact 320dp layout
with 200% text scaling, check the accessibility status and cleared
surface, and use controlled image completions to check replacement and
unmount disposal. Additional checks exercise background/TickerMode and
an actual non-opaque Navigator dialog. No live WebSocket, credentials,
production viewer route, keyboard, pointer, clipboard, screenshot/export action
or host shell is enabled. Physical Android and both live PVE lab gates
remain unchanged.
