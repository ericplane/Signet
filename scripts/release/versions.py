#!/usr/bin/env python3
"""Check that every Signet release channel uses the same version.

Run `python scripts/release/versions.py` to check all sources. A mismatch exits with
code 1. Add --tag v1.2.3 to check the tag and CHANGELOG.md, or --set 1.2.3 to rewrite
the sources before checking.

The Package value in src/Version.luau supplies Net.Version. Its SemVer must match the
Wally and npm manifests of Signet and SignetGuards, and VERSION in testkit/init.luau:
SignetTest refuses to load beside another Signet. Installation examples for
ericplane/signet and ericplane/signet-guards are checked in README.md and the guides
listed in SNIPPET_FILES. The CLI guide's Rokit pin matters because a release binary
accepts only its own package version.

This script uses tomllib from the Python 3.11+ standard library.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tomllib
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SEMVER = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$")
SNIPPET = re.compile(r"ericplane/signet(?:-guards)?@([0-9A-Za-z.+-]*[0-9A-Za-z])")
SNIPPET_FILES = (
    "README.md",
    "docs/guide/getting-started.md",
    "docs/guide/guards.md",
    "docs/guide/cli.md",
)
WALLY_FILES = ("wally.toml", "guards/wally.toml")
NPM_FILES = ("types/package.json", "types/guards/package.json")
# The Luau files that hold the version, and the name each gives it.
LUAU_FILES = {"src/Version.luau": "Package", "testkit/init.luau": "VERSION"}


@dataclass(frozen=True)
class Source:
    """Records a version with its file and a label for diagnostics."""

    label: str
    path: str
    value: str | None # missing file or key when None


def _read(root: Path, relative: str) -> str | None:
    path = root / relative
    return path.read_text(encoding="utf-8") if path.is_file() else None


def _toml(root: Path, relative: str) -> dict | None:
    text = _read(root, relative)
    return tomllib.loads(text) if text is not None else None


def _luau_value(text: str | None, name: str) -> str | None:
    match = re.search(rf'\b{name}\s*=\s*"([^"]+)"', text or "")
    return match.group(1) if match else None


def sources(root: Path = ROOT) -> list[Source]:
    """Lists all version sources in a stable order, src/Version.luau first."""
    found: list[Source] = []
    for relative, name in LUAU_FILES.items():
        found.append(Source(f"{relative} {name}", relative, _luau_value(_read(root, relative), name)))
    for relative in WALLY_FILES:
        manifest = _toml(root, relative) or {}
        found.append(Source(f"{relative} version", relative, manifest.get("package", {}).get("version")))
    for relative in NPM_FILES:
        manifest = json.loads(_read(root, relative) or "{}")
        found.append(Source(f"{relative} version", relative, manifest.get("version")))
    for relative in SNIPPET_FILES:
        text = _read(root, relative)
        if text is None:
            continue
        for line_number, line in enumerate(text.splitlines(), 1):
            for match in SNIPPET.finditer(line):
                found.append(Source(f"{relative}:{line_number} {match.group(0)}", relative, match.group(1)))
    return found


def changelog_section(text: str, name: str) -> str | None:
    """Returns what stands under the changelog's heading `## name`, or None without one."""
    found = re.search(rf"^## +{re.escape(name)}(?!\S)[^\n]*$(.*?)(?=^## |\Z)", text, flags=re.MULTILINE | re.DOTALL)
    return found.group(1).strip() if found else None


def changelog_problems(root: Path, version: str) -> list[str]:
    """A tagged release needs a `## X.Y.Z` section with text in CHANGELOG.md, which
    becomes the text of the GitHub release, and no entries under `## Unreleased`.
    """
    text = _read(root, "CHANGELOG.md")
    if text is None:
        return ["CHANGELOG.md is missing"]
    problems: list[str] = []
    section = changelog_section(text, version)
    if section is None:
        problems.append(f"CHANGELOG.md has no `## {version}` section")
    elif not section:
        problems.append(f"CHANGELOG.md says nothing under `## {version}`")
    if changelog_section(text, "Unreleased"):
        problems.append("CHANGELOG.md still has entries under `## Unreleased`: move them under the release's heading")
    return problems


def check(root: Path = ROOT, tag: str | None = None) -> tuple[str | None, list[str]]:
    """Returns the agreed version and a list of problems. Any problem leaves the version
    as None.
    """
    problems: list[str] = []
    found = sources(root)
    for source in found:
        if source.value is None:
            problems.append(f"{source.label}: missing")
        elif not SEMVER.match(source.value):
            problems.append(f"{source.label}: {source.value!r} is not a SemVer version")
    expected = found[0].value
    if expected is not None:
        for source in found[1:]:
            if source.value is not None and source.value != expected:
                problems.append(f"{source.label} says {source.value}; src/Version.luau says {expected}")
    if tag is not None:
        wanted = tag[1:] if tag.startswith("v") else tag
        if expected != wanted:
            problems.append(f"release tag {tag} does not match src/Version.luau {expected}")
        problems.extend(changelog_problems(root, wanted))
    return (expected if not problems else None), problems


def _replace_once(text: str, pattern: str, replacement: str, label: str) -> str:
    updated, count = re.subn(pattern, replacement, text, count=1, flags=re.MULTILINE)
    if count != 1:
        raise ValueError(f"could not find the version in {label}")
    return updated


def set_version(version: str, root: Path = ROOT) -> list[str]:
    """Updates version sources in place and returns the paths that changed."""
    if not SEMVER.match(version):
        raise ValueError(f"{version!r} is not a SemVer version")
    patterns = {
        **{relative: rf'(\b{name}\s*=\s*")[^"]+(")' for relative, name in LUAU_FILES.items()},
        **{relative: r'^(version\s*=\s*")[^"]+(")' for relative in WALLY_FILES},
        **{relative: r'^(\s*"version"\s*:\s*")[^"]+(")' for relative in NPM_FILES},
    }
    changed: list[str] = []
    for relative, pattern in patterns.items():
        path = root / relative
        if not path.is_file():
            raise ValueError(f"{relative} is missing")
        text = path.read_text(encoding="utf-8")
        updated = _replace_once(text, pattern, rf"\g<1>{version}\g<2>", relative)
        if updated != text:
            path.write_bytes(updated.encode("utf-8"))
            changed.append(relative)
    for relative in SNIPPET_FILES:
        path = root / relative
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8")
        updated = SNIPPET.sub(lambda match: match.group(0).rsplit("@", 1)[0] + "@" + version, text)
        if updated != text:
            path.write_bytes(updated.encode("utf-8"))
            changed.append(relative)
    return changed


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--tag", help="a release tag (vX.Y.Z or X.Y.Z) that must match")
    parser.add_argument("--set", dest="new_version", metavar="X.Y.Z", help="rewrite every version source first")
    parser.add_argument("--root", type=Path, default=ROOT, help=argparse.SUPPRESS)
    args = parser.parse_args(argv)
    if args.new_version:
        try:
            for relative in set_version(args.new_version, args.root):
                print(f"versions: wrote {relative}")
        except ValueError as error:
            print(f"versions: {error}", file=sys.stderr)
            return 1
    version, problems = check(args.root, args.tag)
    if problems:
        print("versions: out of sync:", file=sys.stderr)
        for problem in problems:
            print(f"  {problem}", file=sys.stderr)
        return 1
    print(f"versions: {len(sources(args.root))} sources agree on {version}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
