# QEMU console: opt-in offline preview demo

The [local viewer](343-validation-qemu-fixture-viewer.md) now has a
standalone demo. Nothing is added to standard VirtHelm navigation,
including when a compile-time flag is passed to the standard target.
The dedicated target is off by default and remains off in non-debug
builds. Its Dart code does not open the profile store, read credentials,
use the console exchange, send network traffic or accept guest input.

On the dedicated target, select **Open offline preview**, then
**Load sample**. **Next sample** switches between two generated 64×40
patterns. The page paints them through the same Raw framebuffer decoder
and Flutter raster widget exercised by the [viewer tests](343-validation-qemu-fixture-viewer.md).
**Clear preview**, leaving or covering the route, and losing foreground
close the frame. Returning requires an explicit new load. Old actions
from a cleared, replaced or closed display cannot change its replacement.
The screen reader gets the current sample name and display dimensions or
empty state. Nothing is saved or exported.

## Run the local fixture

From `app/`, with the pinned Flutter SDK and dependencies available:

```sh
flutter test test/qemu_console_fixture_demo_test.dart
flutter test --dart-define=VIRTHELM_OFFLINE_CONSOLE_FIXTURE=true test/qemu_console_fixture_demo_test.dart
```

These run the actual default-off and enabled Dart entry points, plus the
compact-layout, raster and lifecycle fixtures. No emulator, phone or PVE
server is required. For a manual preview, use only a fresh disposable
Android emulator with no existing VirtHelm installation:

```sh
flutter run --debug --target lib/console_fixture_main.dart \
  --dart-define=VIRTHELM_OFFLINE_CONSOLE_FIXTURE=true
```

Do not run or install that target over an existing VirtHelm install. The
Android runner still uses the normal package identity and native
components; this demo does not provide a separate data directory or
neutralize jobs from an existing installation. The host fixtures make no
Android-device, live PVE or production console claim.

**Open terminal preview** is a [separate read-only synthetic sample page](355-validation-guest-terminal-text-preview.md)
within the same gated debug app.
