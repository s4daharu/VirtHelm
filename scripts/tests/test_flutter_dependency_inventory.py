"""Offline graph, scope and CLI checks for the dependency report."""
from contextlib import redirect_stderr, redirect_stdout
import hashlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import flutter_dependency_inventory as inventory


def fixture():
    def row(name, kind, source, dependencies):
        return dict(name=name, version="1.2.3", kind=kind, source=source,
                    dependencies=dependencies)

    root = row("virthelm", "root", "root", ["tests", "client"])
    root.update(version="0.1.164+1", directDependencies=["client"], devDependencies=["tests"])
    return {
        "root": "virthelm",
        "packages": [
            root,
            row("client", "direct", "hosted", ["shared"]),
            row("tests", "dev", "sdk", ["test_leaf", "shared"]),
            row("shared", "transitive", "hosted", []),
            row("test_leaf", "transitive", "hosted", []),
        ],
        "sdks": [{"name": "Dart", "version": "3.12.2"},
                 {"name": "Flutter", "version": "3.44.4"}],
    }


class DependencyInventoryTests(unittest.TestCase):
    def test_stable_order_and_scope_includes_shared_runtime_dependency(self):
        graph = fixture()
        lock = b"fixture lock"
        report = inventory.project(graph, lock, "3.44.4")
        self.assertEqual(report["pubspec_lock_sha256"], hashlib.sha256(lock).hexdigest())
        self.assertEqual(report["app"]["version"], "0.1.164+1")
        self.assertEqual(report["scope"], "resolved_flutter_source_dependencies")
        self.assertEqual(
            [(p["name"], p["scope"], p["dependencies"]) for p in report["packages"]],
            [("client", "runtime", ["shared"]),
             ("shared", "runtime", []),
             ("test_leaf", "development", []),
             ("tests", "development", ["shared", "test_leaf"])],
        )
        graph["packages"].reverse()
        graph["sdks"].reverse()
        for row in graph["packages"]:
            row["dependencies"].reverse()
        self.assertEqual(report, inventory.project(graph, lock, "3.44.4"))

    def test_projects_no_local_paths_or_registry_details(self):
        raw = fixture()
        raw["executables"] = [{"path": "/private/synthetic"}]
        raw["packages"][1]["description"] = {"url": "https://synthetic.invalid/"}
        raw["sdks"][0]["path"] = "/private/synthetic"
        text = json.dumps(inventory.project(raw, b"lock", "3.44.4"))
        self.assertNotIn("synthetic", text)
        self.assertNotIn("executables", text)
        self.assertNotIn("description", text)

    def test_rejects_duplicate_missing_or_unreachable_packages(self):
        for change, message in [
            (lambda rows: rows.append(rows[1]), "Duplicate package row"),
            (lambda rows: rows[1]["dependencies"].append("absent"), "missing package"),
            (lambda rows: rows[2]["dependencies"].remove("test_leaf"), "Unreachable package"),
            (lambda rows: rows[0]["devDependencies"].clear(), "Root dependencies"),
        ]:
            with self.subTest(message=message):
                raw = fixture()
                change(raw["packages"])
                with self.assertRaisesRegex(ValueError, message):
                    inventory.project(raw, b"lock", "3.44.4")

    def test_rejects_unpinned_sdk_and_unreviewed_dependency_source(self):
        with self.assertRaisesRegex(ValueError, "does not match"):
            inventory.project(fixture(), b"lock", "3.99.0")
        raw = fixture()
        raw["packages"][1]["source"] = "path"
        with self.assertRaisesRegex(ValueError, "Unreviewed package"):
            inventory.project(raw, b"lock", "3.44.4")

    def test_changed_lock_does_not_emit_a_report(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp)
            lock = app / "pubspec.lock"
            lock.write_bytes(b"old lock")
            (app / ".flutter-version").write_text("3.44.4\n", encoding="utf-8")
            (app / ".dart_tool").mkdir()
            (app / ".dart_tool/package_config.json").write_text("{}", encoding="utf-8")

            def resolve(args, **kwargs):
                self.assertEqual(args, ["dart", "pub", "deps", "--json"])
                self.assertEqual(kwargs["cwd"], app)
                lock.write_bytes(b"new lock")
                return subprocess.CompletedProcess(args, 0, stdout=json.dumps(fixture()).encode())

            out = io.StringIO()
            err = io.StringIO()
            with patch.object(inventory, "APP", app), patch.object(
                subprocess, "run", side_effect=resolve
            ), redirect_stdout(out), redirect_stderr(err):
                self.assertEqual(inventory.main(), 1)
            self.assertEqual(out.getvalue(), "")
            self.assertIn("Pub changed the lockfile", err.getvalue())
