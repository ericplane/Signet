"""Run the release script tests without external tools.

Use `python -m unittest discover -s scripts/release -p "test_*.py"`.
"""

from __future__ import annotations

import json
import re
import shutil
import struct
import sys
import tempfile
import tomllib
import unittest
import zipfile
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import stage  # noqa: E402
import versions  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
VERSION_FILES = (
    "src/Version.luau",
    "testkit/init.luau",
    "wally.toml",
    "guards/wally.toml",
    "types/package.json",
    "types/guards/package.json",
    "README.md",
    "docs/guide/getting-started.md",
    "docs/guide/guards.md",
    "docs/guide/cli.md",
)


DOC = "--[=[\n @within Example\n Explains the API.\n]=]"


class StripTests(unittest.TestCase):
    def test_standalone_docs_keep_summary(self):
        source = "--!strict\n" + DOC + "\n-- Short summary.\nreturn 1\n"
        packed = stage.strip_api_docs(source)
        self.assertEqual(packed, "--!strict\n-- Short summary.\nreturn 1\n")

    def test_strings_and_ordinary_comments_are_untouched(self):
        values = [
            '"--[=[ @within Fake ]=]"',
            "'escaped \\' --[=[ @within Fake ]=]'",
            "[==[" + DOC + "]==]",
            "`" + DOC + "`",
            '`outer {`nested {"--[=[ @type Fake ]=]"}`} tail`',
            '`braces {({value = "}"}).value} \\` escaped`',
        ]
        source = "--!native\n--!optimize 2\n--!nolint\n-- Short note.\n--[=[Internal note.]=]\n"
        source += "--[==[\n @within UnrelatedBracketStyle\n]==]\n"
        source += "\n".join("local value = " + value for value in values)
        self.assertEqual(stage.strip_api_docs(source), source)

    def test_inline_doc_keeps_a_token_separator(self):
        packed = stage.strip_api_docs("return" + DOC + "1")
        self.assertEqual(packed, "return \n\n\n1")

    def test_adjacent_blocks_and_crlf(self):
        source = (DOC + "\n" + DOC + "\nreturn 1\n").replace("\n", "\r\n")
        packed = stage.strip_api_docs(source)
        self.assertEqual(packed, "return 1\r\n")
        self.assertEqual(stage.strip_api_docs(packed), packed)

    def test_doc_only_sections_do_not_leave_empty_gaps(self):
        source = "local a = 1\n\n" + DOC + "\n\n" + DOC + "\n\nreturn a\n"
        packed = stage.strip_api_docs(source)
        self.assertEqual(packed, "local a = 1\n\nreturn a\n")

    def test_incomplete_input_fails(self):
        for source in ('"unfinished', "[=[unfinished", "--[=[\n @class Example", "`unfinished {value"):
            with self.subTest(source=source), self.assertRaises(ValueError):
                stage.strip_api_docs(source)

    def test_package_copy_strips_api_tags_and_preserves_source(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            original = root / "source.luau"
            staged = root / "package" / "init.luau"
            for tag in ("class", "within", "interface", "type", "function", "method", "prop"):
                with self.subTest(tag=tag):
                    source = f"--!strict\r\n--[=[\r\n @{tag} Example\r\n]=]\r\nreturn 1\r\n".encode()
                    original.write_bytes(source)
                    stage.copy_file(original, staged)
                    self.assertEqual(staged.read_bytes(), b"--!strict\r\nreturn 1\r\n")
                    self.assertEqual(original.read_bytes(), source)


class VersionsTest(unittest.TestCase):
    def setUp(self) -> None:
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        for relative in VERSION_FILES:
            target = self.root / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / relative, target)

    def test_repository_is_in_sync(self) -> None:
        version, problems = versions.check(ROOT)
        self.assertEqual(problems, [])
        self.assertRegex(version or "", versions.SEMVER)

    def test_every_source_is_read(self) -> None:
        labels = [source.label for source in versions.sources(self.root)]
        for expected in ("src/Version.luau Package", "testkit/init.luau VERSION", "wally.toml version",
                         "guards/wally.toml version", "types/package.json version", "types/guards/package.json version"):
            self.assertIn(expected, labels)
        # The installation example in the Guards guide must track the release.
        self.assertTrue(any(label.startswith("docs/guide/guards.md:") and "signet-guards@" in label for label in labels))
        # The CLI accepts only its own package version, so include the guide's Rokit
        # pin.
        self.assertTrue(any(label.startswith("docs/guide/cli.md:") and "ericplane/signet@" in label for label in labels))

    def test_a_single_drift_fails(self) -> None:
        path = self.root / "types" / "package.json"
        manifest = json.loads(path.read_text(encoding="utf-8"))
        manifest["version"] = "9.9.9"
        path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        version, problems = versions.check(self.root)
        self.assertIsNone(version)
        self.assertTrue(any("types/package.json version says 9.9.9" in problem for problem in problems))

    def test_the_testkit_must_name_this_runtime(self) -> None:
        path = self.root / "testkit" / "init.luau"
        path.write_text(path.read_text(encoding="utf-8").replace('VERSION = "', 'VERSION = "9.', 1), encoding="utf-8")
        _, problems = versions.check(self.root)
        self.assertTrue(any(problem.startswith("testkit/init.luau VERSION says 9.") for problem in problems))

    def test_the_guards_package_drifts_like_the_others(self) -> None:
        path = self.root / "guards" / "wally.toml"
        path.write_text(path.read_text(encoding="utf-8").replace('version = "', 'version = "9.', 1), encoding="utf-8")
        _, problems = versions.check(self.root)
        self.assertTrue(any(problem.startswith("guards/wally.toml version says 9.") for problem in problems))

    def test_set_rewrites_everything_and_keeps_formatting(self) -> None:
        before = {relative: (self.root / relative).read_text(encoding="utf-8") for relative in VERSION_FILES}
        changed = versions.set_version("2.3.4-rc.1", self.root)
        self.assertEqual(sorted(changed), sorted(VERSION_FILES))
        (self.root / "CHANGELOG.md").write_bytes(b"## 2.3.4-rc.1\n\nFirst.\n")
        version, problems = versions.check(self.root, "v2.3.4-rc.1")
        self.assertEqual((version, problems), ("2.3.4-rc.1", []))
        for relative in VERSION_FILES:
            after = (self.root / relative).read_text(encoding="utf-8")
            self.assertEqual(len(after.splitlines()), len(before[relative].splitlines()), relative)

    def test_a_tagged_release_is_in_the_changelog(self) -> None:
        version = versions.check(self.root)[0]
        log = self.root / "CHANGELOG.md"
        self.assertIn("CHANGELOG.md is missing", versions.check(self.root, f"v{version}")[1])
        log.write_bytes(b"# Changelog\n\n## Unreleased\n\n- **A change** not yet released.\n\n## 0.0.1\n\nFirst.\n")
        _, problems = versions.check(self.root, f"v{version}")
        self.assertTrue(any(f"no `## {version}` section" in problem for problem in problems), problems)
        self.assertTrue(any("under `## Unreleased`" in problem for problem in problems), problems)
        # Only a tagged release needs a changelog entry.
        self.assertEqual(versions.check(self.root)[1], [])
        log.write_bytes(f"# Changelog\n\n## {version}\n\n## 0.0.1\n\nFirst.\n".encode())
        self.assertEqual(versions.check(self.root, f"v{version}")[1], [f"CHANGELOG.md says nothing under `## {version}`"])
        log.write_bytes(f"# Changelog\n\n## Unreleased\n\n## {version}\n\nFirst.\n".encode())
        self.assertEqual(versions.check(self.root, f"v{version}"), (version, []))

    def test_staging_writes_the_text_of_the_release(self) -> None:
        version = versions.check(self.root)[0]
        log = self.root / "CHANGELOG.md"
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(stage, "ROOT", self.root):
            out = Path(folder) / "out"
            log.write_bytes(b"# Changelog\n\n## Unreleased\n\n- **A change** not yet released.\n")
            report = stage.stage(out, [], False, None)
            self.assertFalse((out / "release-notes.md").exists())
            self.assertIn(f"no text under `## {version}` yet", report.notes[0])
            log.write_bytes(f"# Changelog\n\n## {version}\n\n- **A change**\n  released.\n\n## 0.0.1\n\nOld.\n".encode())
            self.assertEqual(stage.stage(out, [], False, f"v{version}").notes, [])
            self.assertEqual((out / "release-notes.md").read_bytes(), b"- **A change** released.\n")
        workflow = (ROOT / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")
        self.assertIn("--notes-file dist/release-notes.md", workflow)

    def test_the_workflow_publishes_every_package(self) -> None:
        workflow = (ROOT / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")
        wally = [tomllib.loads((ROOT / path).read_text(encoding="utf-8"))["package"]["name"] for path in versions.WALLY_FILES]
        npm = [json.loads((ROOT / path).read_text(encoding="utf-8"))["name"] for path in versions.NPM_FILES]
        for job, scope, names in (("publish-wally", "ericplane", wally), ("publish-npm", "@rbxts", npm)):
            body = workflow.split(f"\n  {job}:\n")[1].split("\n    steps:\n")[0]
            packages = re.search(r"^        package: \[(.+)\]$", body, flags=re.MULTILINE).group(1).split(", ")
            self.assertEqual([f"{scope}/{package}" for package in packages], names, job)

    def test_tag_and_semver_are_checked(self) -> None:
        _, problems = versions.check(self.root, "v0.0.1")
        self.assertTrue(any("release tag" in problem for problem in problems))
        with self.assertRaises(ValueError):
            versions.set_version("1.0", self.root)


class StageHelpersTest(unittest.TestCase):
    def setUp(self) -> None:
        self.dir = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir)

    def test_package_project_is_renamed_and_keeps_run_contexts(self) -> None:
        project = stage.package_project("signet")
        self.assertEqual(project["name"], "signet")
        self.assertIs(project["emitLegacyScripts"], False)
        self.assertEqual(project["tree"], {"$path": "src"})

    def test_the_staged_guards_manifest_ships_its_sources_under_src(self) -> None:
        text = (ROOT / "guards" / "wally.toml").read_text(encoding="utf-8")
        staged = stage.staged_guards_manifest(text)
        self.assertIn(stage.WALLY_INCLUDE, staged)
        self.assertNotIn('include = ["*.luau"', staged)
        self.assertEqual(tomllib.loads(staged)["package"], tomllib.loads(text)["package"] | {
            "include": ["src", "src/**", "default.project.json", "wally.toml", "LICENSE", "README.md"]})
        with self.assertRaisesRegex(stage.StageError, "no include line"):
            stage.staged_guards_manifest('[package]\nname = "a/b"\n')

    def test_only_the_runtime_package_carries_the_notice(self) -> None:
        stage.check_notice({"NOTICE": b""}, "signet", True)
        stage.check_notice({}, "signet-guards", False)
        with self.assertRaisesRegex(stage.StageError, "NOTICE must be"):
            stage.check_notice({}, "signet", True)
        with self.assertRaisesRegex(stage.StageError, "NOTICE must not be"):
            stage.check_notice({"NOTICE": b""}, "signet-guards", False)
        # Every runtime manifest must include NOTICE. That of SignetGuards must omit it.
        self.assertIn("NOTICE", tomllib.loads((ROOT / "wally.toml").read_text(encoding="utf-8"))["package"]["include"])
        self.assertIn("NOTICE", json.loads((ROOT / "types" / "package.json").read_text(encoding="utf-8"))["files"])
        self.assertNotIn("NOTICE", stage.WALLY_INCLUDE)
        # The notice must identify both files it covers.
        notice = (ROOT / "NOTICE").read_text(encoding="utf-8")
        for source in ("src/Security/Poly1305.luau", "src/Security/X25519.luau"):
            self.assertIn(source, notice)
            self.assertIn("rbx-cryptography", (ROOT / source).read_text(encoding="utf-8"))

    def test_the_guards_never_depend_on_signet(self) -> None:
        manifest = tomllib.loads((ROOT / "guards" / "wally.toml").read_text(encoding="utf-8"))
        stage.check_independent(manifest, "guards/wally.toml")
        self.assertEqual(manifest["package"]["realm"], "shared")
        self.assertEqual(manifest["package"]["name"], "ericplane/signet-guards")
        for table in stage.DEPENDENCY_TABLES:
            with self.assertRaisesRegex(stage.StageError, "SignetGuards must declare no dependencies"):
                stage.check_independent(manifest | {table: {"Signet": "ericplane/signet@1.0.0"}}, "x")
        # An empty dependency table declares nothing.
        stage.check_independent(manifest | {"dependencies": {}}, "x")

    def test_staging_the_guards_copies_modules_and_refuses_strays(self) -> None:
        folder = self.dir / "guards"
        folder.mkdir()
        (folder / "init.luau").write_text("return {}\n", encoding="utf-8")
        (folder / "Helper.luau").write_text("return 1\n", encoding="utf-8")
        (folder / "wally.toml").write_text("[package]\n", encoding="utf-8")
        stage.stage_guards(self.dir / "out", "signet-guards", "2.3.4", root=self.dir)
        self.assertEqual(sorted(stage.files_under(self.dir / "out")), [
            "LICENSE", "README.md", "default.project.json", "src/Helper.luau", "src/init.luau"])
        readme = (self.dir / "out" / "README.md").read_text(encoding="utf-8")
        self.assertNotIn("@VERSION", readme)
        self.assertIn("ericplane/signet-guards@2.3.4", readme)
        (folder / "notes.txt").write_text("x", encoding="utf-8")
        with self.assertRaisesRegex(stage.StageError, "unexpected entry in guards/: notes.txt"):
            stage.stage_guards(self.dir / "out2", "signet-guards", "2.3.4", root=self.dir)
        (folder / "notes.txt").unlink()
        (folder / "Sub").mkdir()
        with self.assertRaisesRegex(stage.StageError, "unexpected entry in guards/: Sub"):
            stage.stage_guards(self.dir / "out3", "signet-guards", "2.3.4", root=self.dir)
        (folder / "Sub").rmdir()
        (folder / "init.luau").unlink()
        with self.assertRaisesRegex(stage.StageError, "no init.luau"):
            stage.stage_guards(self.dir / "out4", "signet-guards", "2.3.4", root=self.dir)

    def test_the_main_readme_links_to_the_release(self) -> None:
        import re
        repository = "https://github.com/ericplane/Signet/blob/v2.3.4/"
        stage.write_main_readme(self.dir, "2.3.4")
        links = re.findall(r"\]\(([^)]+)\)", (self.dir / "README.md").read_text(encoding="utf-8"))
        self.assertIn(repository + "docs/guide/index.md", links)
        for link in links:
            self.assertRegex(link, "^(https://|#)")
            if link.startswith(repository):
                self.assertTrue((ROOT / link.removeprefix(repository).partition("#")[0]).is_file(), link)

    def test_the_release_notes_are_the_versions_section(self) -> None:
        log = "\n".join((
            "# Changelog", "", "What the numbers", "mean.", "",
            "## 2.3.4", "", "Read [the", "guide](docs/guide/index.md).", "",
            "- **One** goes", "  on here.", "  - Nested, and", "    wrapped.", "- Two, [elsewhere](https://example.com)", "  or [below](#end).",
            "1. First", "   step.", "", "### Moving", "Run", "this:", "",
            "```sh", "one", "two", "", "three", "```", "And", "read on.", "", "| A | B |", "|---|---|", "| 1 | 2 |", "",
            "## 2.3.3 (older)", "", "The first", "release.", ""))
        self.assertEqual(stage.release_notes(log, "2.3.4"), "\n".join((
            "Read [the guide](https://github.com/ericplane/Signet/blob/v2.3.4/docs/guide/index.md).", "",
            "- **One** goes on here.", "  - Nested, and wrapped.", "- Two, [elsewhere](https://example.com) or [below](#end).",
            "1. First step.", "", "### Moving", "Run this:", "",
            "```sh", "one", "two", "", "three", "```", "And read on.", "", "| A | B |", "|---|---|", "| 1 | 2 |", "")))
        self.assertEqual(stage.release_notes(log, "2.3.3"), "The first release.\n")
        self.assertEqual(stage.release_notes("## 2.3.4+5\n\nBuilt.\n", "2.3.4+5"), "Built.\n")
        for version in ("2.3", "2.3.40", "3.0.0"):
            self.assertIsNone(stage.release_notes(log, version), version)
        self.assertIsNone(stage.release_notes("## 2.3.4\n\n## 2.3.3\n\nOlder.\n", "2.3.4"))

    def test_the_guards_readme_names_every_guard(self) -> None:
        import re
        text = (stage.TEMPLATES / "signet-guards.README.md").read_text(encoding="utf-8")
        source = (ROOT / "guards" / "init.luau").read_text(encoding="utf-8")
        setup = {"For", "Configure", "Reset", "Teleported"} # kit and settings
        guards = [name for name in re.findall(r"^function Guards\.(\w+)", source, re.M) if name not in setup]
        self.assertGreater(len(guards), 10)
        for name in guards:
            self.assertIn(f"`{name}`", text)
        self.assertNotIn("Signet 1.x", text)
        self.assertIn("npm i @rbxts/signet-guards", text)

    def test_the_guards_npm_package_ships_its_types_and_sources(self) -> None:
        package = stage.stage_npm_guards(self.dir, "2.3.4")
        manifest = json.loads((package / "package.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["name"], "@rbxts/signet-guards")
        self.assertTrue((package / manifest["main"]).is_file())
        self.assertTrue((package / manifest["types"]).is_file())
        project = json.loads((package / "default.project.json").read_text(encoding="utf-8"))
        self.assertEqual(project["name"], "SignetGuards")
        self.assertEqual(project["tree"], {"$path": "src"})
        module = (ROOT / "guards" / "init.luau").read_bytes().decode("utf-8")
        self.assertEqual((package / "src" / "init.luau").read_bytes(), stage.strip_api_docs(module).encode("utf-8"))
        self.assertIn("ericplane/signet-guards@2.3.4", (package / "README.md").read_text(encoding="utf-8"))
        self.assertEqual(sorted(stage.files_under(package)), [
            "LICENSE", "README.md", "default.project.json", "index.d.ts", "package.json", "src/init.luau"])

    def test_archive_must_match_the_staging_folder(self) -> None:
        staged = {"wally.toml": b"x", "default.project.json": b'{"name": "a", "tree": {}}', "src/init.luau": b"return 1"}
        archive = self.dir / "ok.zip"
        with zipfile.ZipFile(archive, "w") as bundle:
            bundle.writestr("src/", b"")
            bundle.writestr("src/init.luau", b"return 1")
            bundle.writestr("wally.toml", b"x")
            # Wally can serialise the same project with different key order and spacing.
            bundle.writestr("default.project.json", b'{"tree": {}, "name": "a"}')
        stage.check_archive(archive, staged)
        for bad, message in (({"../evil": b"x"}, "unsafe"), ({"src/init.luau": b"return 2"}, "differs")):
            path = self.dir / "bad.zip"
            with zipfile.ZipFile(path, "w") as bundle:
                for name, content in {**{k: v for k, v in staged.items() if k not in bad}, **bad}.items():
                    bundle.writestr(name, content)
            with self.assertRaisesRegex(stage.StageError, message):
                stage.check_archive(path, staged)
        missing = self.dir / "missing.zip"
        with zipfile.ZipFile(missing, "w") as bundle:
            bundle.writestr("wally.toml", b"x")
        with self.assertRaisesRegex(stage.StageError, "missing"):
            stage.check_archive(missing, staged)

    def test_rbxmx_tree_and_boot_contexts(self) -> None:
        xml = self.dir / "m.rbxmx"
        xml.write_text(
            '<roblox version="4"><Item class="ModuleScript" referent="0"><Properties>'
            '<string name="Name">Signet</string><string name="Source"><![CDATA[return 1\n]]></string></Properties>'
            '<Item class="Script" referent="1"><Properties><string name="Name">Boot</string>'
            '<token name="RunContext">1</token><string name="Source">a</string></Properties></Item>'
            '<Item class="Script" referent="2"><Properties><string name="Name">Boot</string>'
            '<token name="RunContext">2</token><string name="Source">b</string></Properties></Item>'
            "</Item></roblox>",
            encoding="utf-8",
        )
        (model,) = stage.read_rbxmx(xml)
        self.assertEqual((model.name, model.class_name, len(model.children)), ("Signet", "ModuleScript", 2))
        stage.check_boot(model, "m")
        model.children[1].properties["RunContext"] = "0"
        with self.assertRaisesRegex(stage.StageError, "RunContext"):
            stage.check_boot(model, "m")
        sources = []
        for name, text in (("a.luau", "a"), ("b.luau", "b"), ("init.luau", "return 1\r\n")):
            path = self.dir / name
            path.write_bytes(text.encode("utf-8"))
            sources.append(path)
        # XML normalises CRLF to LF, so both checkouts must match the same model.
        stage.check_scripts(model, sources, "m")
        with self.assertRaisesRegex(stage.StageError, "missing"):
            stage.check_scripts(model, sources + [self.dir / "a.luau"], "m")

    def test_rbxm_header(self) -> None:
        path = self.dir / "m.rbxm"
        path.write_bytes(stage.RBXM_MAGIC + struct.pack("<Hii", 0, 3, 42) + bytes(8))
        self.assertEqual(stage.rbxm_instance_count(path), 42)
        path.write_bytes(b"<roblox xmlns")
        with self.assertRaisesRegex(stage.StageError, "not a binary"):
            stage.rbxm_instance_count(path)

    def test_cli_binaries_are_built_for_their_target(self) -> None:
        elf = b"\x7fELF\x02\x01\x01" + bytes(11) + (183).to_bytes(2, "little")
        macho = b"\xcf\xfa\xed\xfe" + (0x01000007).to_bytes(4, "little")
        pe = b"MZ" + bytes(58) + (64).to_bytes(4, "little") + b"PE\0\0" + (0xAA64).to_bytes(2, "little")
        stage.check_machine(elf, "linux-aarch64", "x")
        stage.check_machine(macho, "macos-x86_64", "x")
        stage.check_machine(pe, "windows-aarch64", "x")
        wrong = [(elf, "linux-x86_64"), (macho, "macos-aarch64"), (pe, "windows-x86_64"), (pe, "linux-aarch64")]
        for data, target in wrong + [(b"#!/bin/sh\n", "linux-x86_64")]:
            with self.assertRaisesRegex(stage.StageError, target):
                stage.check_machine(data, target, "x")

    def test_the_github_checksums_name_the_release_assets(self) -> None:
        (self.dir / "github").mkdir()
        (self.dir / "wally").mkdir()
        report = stage.Report()
        for name in ("github/signet-1.0.0-linux-x86_64.zip", "github/Signet.rbxm", "wally/signet.zip"):
            (self.dir / name).write_bytes(name.encode())
            report.artifacts.append(self.dir / name)
        stage.write_checksums(self.dir, "1.0.0", report)
        listed = (self.dir / "github" / "SHA256SUMS").read_text(encoding="utf-8").splitlines()
        names = sorted(line.split("  ")[1] for line in listed)
        self.assertEqual(names, ["Signet.rbxm", "signet-1.0.0-linux-x86_64.zip"])
        self.assertIn("  wally/signet.zip\n", (self.dir / "SHA256SUMS").read_text(encoding="utf-8"))

    def test_clean_dir_refuses_the_repository(self) -> None:
        with self.assertRaises(stage.StageError):
            stage.clean_dir(ROOT)
        with self.assertRaises(stage.StageError):
            stage.clean_dir(ROOT.parent)
        target = stage.clean_dir(self.dir / "out")
        (target / "x").write_text("x")
        self.assertEqual(list(stage.clean_dir(target).iterdir()), [])

    def test_clean_dir_refuses_a_link(self) -> None:
        kept = self.dir / "kept"
        kept.mkdir()
        (kept / "x").write_text("x")
        link = self.dir / "link"
        try:
            link.symlink_to(kept, target_is_directory=True)
        except OSError:
            self.skipTest("this account cannot create links")
        with self.assertRaisesRegex(stage.StageError, "linked"):
            stage.clean_dir(link)
        self.assertEqual((kept / "x").read_text(), "x")


if __name__ == "__main__":
    unittest.main()
