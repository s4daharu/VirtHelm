# 200-guest Android frame reports

VirtHelm 0.1.160 adds a measurement mode to the
[isolated 200-guest benchmark](195-implementation-guest-benchmark.md).
It does not change the production app's behaviour. The profile-mode
fixture warms up with one scroll/search exercise, then repeats it
while Flutter records build and raster frame durations. The driver
writes `build/guest_inventory_frames.json`, separate from the timeline.
The existing trace mode is unchanged when the flag is omitted.

On an authorized Android test phone, run the command in the benchmark
runbook with one extra flag:

```sh
--dart-define=VIRTHELM_FRAME_REPORT=true
```

Save the JSON after each run, or the next run will overwrite it. For
comparison, use the same source build, phone, refresh setting, and
text scale. Record those settings and Android version alongside the
three runs; don't include the phone's serial number or account details.
If the display changes refresh rates, use a fixed rate for comparison
or treat the count over the stated budget as only a reference.

From the checkout root:

```sh
python3 scripts/summarize_guest_frames.py --refresh-hz 60 \
  run-1.json run-2.json run-3.json
```

The summary preserves each run separately. It reports frame count,
nearest-rank p95 and maximum in milliseconds, and counts strictly
above the refresh budget and 100 ms, separately for build and raster.
Fewer than 60 samples are marked as a small sample to review. The tool
rejects an empty report, timeline input, mismatched frame counts and
invalid samples rather than printing plausible numbers.

These are Flutter phase timings, not end-to-end input latency, actual
dropped-frame counts, or total UI jank. The summary cannot verify the
hardware or distinguish a device from an emulator. Keep AC-15 open
until timings and manual accessibility evidence are recorded on the
agreed reference phone. Host tests cover the workload and report
math, not phone performance.
