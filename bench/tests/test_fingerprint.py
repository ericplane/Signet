"""Capture identity must change for runtime, adapter and dependency changes."""
import hashlib
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from fingerprint import fingerprint, stamp  # noqa: E402


class FingerprintTests(unittest.TestCase):
    def test_source_identity_matches_build_sync_and_inputs_cover_harness(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            files = {"src/init.luau": "return {}\n", "default.project.json": "{}\n",
                     "bench.project.json": "{}\n", "bench/src/Adapter.luau": "return 1\n",
                     "bench/vendor/Dependency.luau": "return 2\n", "lune/bench-run.luau": "return 3\n"}
            for name, content in files.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(content, encoding="utf-8", newline="")
            original = fingerprint(root)
            source = ["default.project.json", "src/init.luau"]
            rows = "".join(hashlib.sha1((root / name).read_bytes()).hexdigest() + "  " + name + "\n" for name in source)
            self.assertEqual(original["SourceHash"], hashlib.sha1(rows.encode()).hexdigest()[:12])
            self.assertEqual(original["InputsSha256"], fingerprint(root)["InputsSha256"])
            (root / "bench/src/Adapter.luau").write_text("return 4\n", encoding="utf-8")
            adapter = fingerprint(root)
            self.assertEqual(original["SourceHash"], adapter["SourceHash"])
            self.assertNotEqual(original["InputsSha256"], adapter["InputsSha256"])
            (root / "src/new.luau").write_text("return 5\n", encoding="utf-8")
            self.assertNotEqual(adapter["SourceHash"], fingerprint(root)["SourceHash"])

    def test_stamp_is_the_small_record_the_place_reads(self):
        data = {"SourceHash": "abc", "InputsSha256": "def", "CreatedUtc": "now", "FileSha256": {"a": "b"}}
        self.assertEqual(stamp(data), {"SourceHash": "abc", "InputsSha256": "def", "CreatedUtc": "now"})


if __name__ == "__main__":
    unittest.main()
