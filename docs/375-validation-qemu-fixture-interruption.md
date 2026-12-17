# QEMU fixture: interruption and explicit restart

This is the offline presentation slice of `CONSOLE-010`. It runs only in the
[opt-in debug fixture](349-validation-qemu-console-demo.md). From **Open offline
preview**, load a sample and choose **Simulate interruption**. That action
invalidates the current frame, clears the display and announces the interrupted
sample. It does not simulate or inspect network state.

**Restart sample** renders the same generated pattern using a new decoder and
frame, with the viewport back at **Fit display**. Only the pattern choice is
kept while interrupted. There is no automatic restart or timer. **Clear
preview**, another route or dialog, backgrounding, and Back discard the pending
restart. Old callbacks cannot restart a cleared sample or change the
replacement, including while a non-opaque dialog covers the preview.

From `app/` with the pinned Flutter toolchain:

```sh
flutter test test/qemu_console_fixture_demo_test.dart test/qemu_console_fixture_view_test.dart
flutter test --dart-define=VIRTHELM_OFFLINE_CONSOLE_FIXTURE=true test/qemu_console_fixture_demo_test.dart
```

The host checks sample rendered pixels after clear and restart, verify stale
ownership and the accessible empty state, and cover the default/opt-in entry.
This is not a PVE reconnection, production console route, credential or guest
input flow, physical Android check, or screen-capture protection.
