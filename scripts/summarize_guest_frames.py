#!/usr/bin/env python3
"""Compare local VirtHelm benchmark runs; never certify device acceptance."""

import argparse
import json
import sys
from pathlib import Path

MAX_REPORT_BYTES = 8 * 1024 * 1024
MAX_FRAMES = 100_000
MIN_REVIEW_FRAMES = 60
BENCHMARK = {
    "schema": 1,
    "guest_count": 200,
    "mode": "android-profile",
    "exercise": "scroll-search-after-warmup",
}


def _phase(samples, count, refresh_hz):
    if (
        not isinstance(samples, list)
        or len(samples) != count
        or any(type(sample) is not int or not 0 <= sample <= 120_000_000
               for sample in samples)
    ):
        raise ValueError("Expected one bounded integer microsecond value per frame.")
    ordered = sorted(samples)
    rank = (95 * count + 99) // 100
    return {
        "p95_ms": ordered[rank - 1] / 1000,
        "max_ms": ordered[-1] / 1000,
        "over_refresh_budget": sum(v * refresh_hz > 1_000_000 for v in ordered),
        "over_100ms": sum(v > 100_000 for v in ordered),
    }


def summarize(report, refresh_hz):
    if type(refresh_hz) is not int or not 1 <= refresh_hz <= 1000:
        raise ValueError("Refresh rate must be an integer between 1 and 1000 Hz.")
    if not isinstance(report, dict):
        raise ValueError("Expected a benchmark report object.")
    meta = report.get("guest_inventory_benchmark")
    if (
        not isinstance(meta, dict)
        or any(type(meta.get(key)) is not type(value) or meta[key] != value
               for key, value in BENCHMARK.items())
    ):
        raise ValueError("Expected the warmed 200-guest Android profile report (schema 1).")
    frames = report.get("guest_inventory_frames")
    if not isinstance(frames, dict):
        raise ValueError("No frame samples; use guest_inventory_frames.json, not the timeline.")
    count = frames.get("frame_count")
    if type(count) is not int or not 1 <= count <= MAX_FRAMES:
        raise ValueError(f"Frame count must be between 1 and {MAX_FRAMES}.")
    return {
        "frames": count,
        "small_sample": count < MIN_REVIEW_FRAMES,
        "build": _phase(frames.get("frame_build_times"), count, refresh_hz),
        "raster": _phase(frames.get("frame_rasterizer_times"), count, refresh_hz),
    }


def _load_report(path):
    with path.open("rb") as source:
        raw = source.read(MAX_REPORT_BYTES + 1)
    if len(raw) > MAX_REPORT_BYTES:
        raise ValueError("Frame report exceeds 8 MiB.")
    return json.loads(raw)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--refresh-hz", type=int, required=True)
    parser.add_argument("reports", type=Path, nargs="+", help="Frame report JSON files, one per run.")
    args = parser.parse_args(argv)

    runs = []
    for index, path in enumerate(args.reports, start=1):
        try:
            runs.append(summarize(_load_report(path), args.refresh_hz))
        except (OSError, ValueError, RecursionError) as error:
            print(f"Run {index}: {error}", file=sys.stderr)
            return 1

    print(json.dumps({
        "refresh_hz": args.refresh_hz,
        "runs": runs,
        "scope": "Flutter build and raster timings only; not device acceptance.",
    }, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
