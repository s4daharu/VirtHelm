# 200-guest Android acceptance benchmark

VirtHelm 0.1.152 adds a reproducible device trace for AC-15, separate from
the app shipped to users. The benchmark renders the same guest list
widget with 200 deterministic VM/container rows across three synthetic
nodes. Its only gateway serves in-memory inventory; all other gateway
methods reject. It needs no server, real credentials, existing VirtHelm
data or setting changes. It does not publish benchmark results or run
any operator actions.

The driver scrolls a populated list, checks that the first row leaves
the viewport, returns to search and narrows to workload 173, then clears
search and checks the full list again. The host smoke test runs the same
steps without timing; Android profile mode records a timeline. Host
widget execution is not proof of timing on a real phone.

## Run on a dedicated Android test device

Use Flutter 3.44.4, Java 17, the Android SDK, and an authorized device with
USB debugging. Use a disposable or QA phone for formal acceptance. The
runner is generated in a separate Dart package with application ID
`com.s4daharu.virthelm_guest_benchmark`; it does not replace VirtHelm.
Run one build at a time with local resource caps. The benchmark keeps its
own dependency lock; the resolver applies the checked-out app version
without refreshing third-party packages.

```sh
cd benchmarks/guest_inventory
bash prepare_android.sh
flutter devices
ionice -c3 nice -n 19 taskset -c 0-2 flutter drive --profile --no-pub \
  -d 'YOUR_DEVICE_ID' \
  --driver=test_driver/guest_inventory_driver.dart \
  --target=integration_test/guest_inventory_test.dart
(cd android && ./gradlew --stop)
```

The driver writes `build/guest_inventory_trace.json`. Its
`guest_inventory_trace` field is the Flutter timeline; retain it or extract
that field as a standalone trace for analysis. See
[Flutter's profile-mode integration tracing guide](https://docs.flutter.dev/cookbook/testing/integration/profiling).
Run once to warm up and three times to record; save the trace before each
subsequent run overwrites it. Record the source commit, phone model,
Android version, refresh rate, font scale, and test mode. Review
build/raster frame durations and obvious UI stalls against the
[release-gate targets](33-test-acceptance-release-gates.md). System load
and driver pauses are not application stalls. A pass on one fast phone
is not evidence for the reference midrange device.

For warmed build/raster metrics and repeatable per-run p95 summaries,
use [frame report mode](203-validation-guest-frame-reports.md).

Repeat large-text and spoken traversal manually; this benchmark neither
uses TalkBack nor checks the live Proxmox ACL matrix. Until a measured
physical-device result is recorded, AC-15 remains open.
