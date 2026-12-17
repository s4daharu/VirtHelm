# QEMU fixture: fit, zoom, and local pan

This is the offline presentation slice of `CONSOLE-007`. Use **Open offline
preview** and **Load sample** in the existing [opt-in debug fixture](349-validation-qemu-console-demo.md).
The normal VirtHelm entry, default-off flag, and live console gates are unchanged.

**Fit display** keeps the display centered without stretching it. **Zoom to 2×**
doubles the fitted rectangle, not the original source dimensions. The labeled
direction buttons pan in local steps from center to edge or back; the
corresponding direction becomes unavailable at each edge. An axis too small
to pan stays centered, and the renderer calculates the fit and clip against the
current viewport size on each layout. Zoom status reports the view position.
There is no gesture capture on the raster. The controls do not send touch,
keyboard, clipboard, or any other guest events.

Zoom and pan use the display's existing revocable image. They do not create a new
frame, initiate another decode, retain a raster copy, or keep a setting across
samples. Returning to fit resets the pan. A sample change, clear, routing to a
different page or dialog, backgrounding, or Back resets the viewport and follows
the existing raster-revocation rules; stale actions cannot change a replacement.

From `app/` with the pinned Flutter toolchain:

```sh
flutter test test/qemu_console_fixture_demo_test.dart test/qemu_console_fixture_view_test.dart
flutter test --dart-define=VIRTHELM_OFFLINE_CONSOLE_FIXTURE=true test/qemu_console_fixture_demo_test.dart
```

These are host widget/semantics and rendered pixel checks on generated color
patterns. They do not establish Android TalkBack or device behavior, transport
readiness, live PVE compatibility, or production console availability.
