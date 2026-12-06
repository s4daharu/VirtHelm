import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import summarize_guest_frames as frames


def report(build, raster):
    return {
        "guest_inventory_benchmark": dict(frames.BENCHMARK),
        "guest_inventory_frames": {
            "frame_count": len(build),
            "frame_build_times": build,
            "frame_rasterizer_times": raster,
        },
    }


class GuestFrameSummaryTests(unittest.TestCase):
    def test_uses_separate_nearest_rank_percentiles_and_explicit_units(self):
        result = frames.summarize(report(
            [180000, 17000, 16667, 16666] + [2000] * 16,
            [9000] * 19 + [8000],
        ), 60)
        self.assertEqual(result["frames"], 20)
        self.assertTrue(result["small_sample"])
        self.assertEqual(result["build"], {
            "p95_ms": 17.0, "max_ms": 180.0,
            "over_refresh_budget": 3, "over_100ms": 1,
        })
        self.assertEqual(result["raster"], {
            "p95_ms": 9.0, "max_ms": 9.0,
            "over_refresh_budget": 0, "over_100ms": 0,
        })

    def test_exact_budget_is_not_over_budget(self):
        result = frames.summarize(report([10_000, 100_000] * 30, [10_001] * 60), 100)
        self.assertFalse(result["small_sample"])
        self.assertEqual(result["build"]["over_refresh_budget"], 30)
        self.assertEqual(result["build"]["over_100ms"], 0)
        self.assertEqual(result["raster"]["over_refresh_budget"], 60)

    def test_rejects_timeline_empty_short_non_integer_and_bad_metadata(self):
        bad_meta = report([1], [1])
        bad_meta["guest_inventory_benchmark"]["schema"] = True
        for value in [
            [],
            {"guest_inventory_trace": {"traceEvents": []}},
            bad_meta,
            report([], []),
            report([1, 2], [1]),
            report([True], [1]),
            report([1], [0.25]),
            report([1], [-1]),
            report([1], [120_000_001]),
        ]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                frames.summarize(value, 60)

    def test_rejects_invalid_refresh_rate_and_large_input(self):
        for refresh in [False, 0, -1, 1001]:
            with self.subTest(refresh=refresh), self.assertRaises(ValueError):
                frames.summarize(report([1], [1]), refresh)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            path.write_bytes(b"{} ")
            with patch.object(frames, "MAX_REPORT_BYTES", 2):
                with self.assertRaisesRegex(ValueError, "exceeds"):
                    frames._load_report(path)

    def test_comparison_keeps_runs_distinct_and_rejects_invalid_batch(self):
        with tempfile.TemporaryDirectory() as tmp:
            a, b = (Path(tmp) / name for name in ("a.json", "b.json"))
            a.write_text(json.dumps(report([15000], [2000])), encoding="utf-8")
            b.write_text(json.dumps(report([22000], [3000])), encoding="utf-8")
            out = io.StringIO()
            args = ["--refresh-hz", "60", str(a), str(b)]
            with contextlib.redirect_stdout(out):
                self.assertEqual(frames.main(args), 0)
            result = json.loads(out.getvalue())
            self.assertEqual([r["build"]["p95_ms"] for r in result["runs"]], [15.0, 22.0])
            self.assertIn("not device acceptance", result["scope"])
            b.write_text("{", encoding="utf-8")
            out, err = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                self.assertEqual(frames.main(args), 1)
            self.assertEqual(out.getvalue(), "")
            self.assertIn("Run 2:", err.getvalue())


if __name__ == "__main__":
    unittest.main()
