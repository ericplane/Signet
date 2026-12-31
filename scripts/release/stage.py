#!/usr/bin/env python3
"""Stage and validate every Signet release artifact without publishing anything.

Run `python scripts/release/stage.py` to build into .cache/release. The output folder
is emptied first. Choose another with --out dist, select targets with --only
wally,npm or skip optional validation with --no-validate. Release workflows use --tag
v1.0.0 to check the tag. Run --smoke-cli dist --target macos-aarch64 on the target
platform to check a staged CLI.

Wally stages ericplane/signet and ericplane/signet-guards under wally/. Each package
has src/, default.project.json, wally.toml, LICENSE and README.md, and the two zip
archives contain what Wally publishes. The npm/ folder holds @rbxts/signet and
@rbxts/signet-guards with package.json and index.d.ts from types/ and types/guards/
beside the same sources, project, licence and README. Running npm pack produces two
.tgz files.

The runtime on each channel also carries NOTICE because src/Security adapts MIT code
whose licence must accompany each copy. SignetGuards contains none of that code. Rojo
uses the project name for a folder with default.project.json. Wally links look up
that folder by package name, so Wally projects take their package names. Keeping
emitLegacyScripts false preserves the Boot scripts' Server and Client RunContexts.

GitHub assets under github/ include Signet.rbxm, Signet.rbxmx, SignetGuards.rbxm and
SignetTest.rbxm, which ships nowhere else. Each signet-<version>-<target>.zip holds the
Rokit CLI for ericplane/signet, LICENSE and a NOTICE naming Lune. SHA256SUMS lists
digests and manifest.json also records sizes. release-notes.md, the text of the GitHub
release, is this version's section of CHANGELOG.md.

Validation failures exit with code 1. Check versions, SignetGuards' lack of
dependencies, Wally file lists and archive contents and npm dry runs against staging.
With roblox-ts installed under types/test and Node available, check the staged types
too. Compare model sources and Boot contexts and match binary and XML instance counts.
A scratch game then installs the Wally archives with SignetTest.rbxm next to Signet.

All CLI targets must carry the same bytecode. The native binary must report the
pinned Lune version and reproduce the source CLI's cli/smoke.lock.json exactly. CI
repeats this check on each target platform.

The script uses the Python 3.11+ standard library. ROJO, WALLY and LUNE override the
rokit.toml pins in ~/.rokit/tool-storage. PATH supplies missing tools, npm and Node.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import tomllib
import xml.etree.ElementTree as ElementTree
import zipfile
from collections import Counter
from collections.abc import Iterable
from dataclasses import dataclass, field
from pathlib import Path, PurePosixPath

sys.path.insert(0, str(Path(__file__).resolve().parent))
import versions  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
TEMPLATES = Path(__file__).resolve().parent / "templates"
TARGETS = ("wally", "npm", "rbxm", "cli")
TOOL_ENV = {"rojo": "ROJO", "wally": "WALLY", "lune": "LUNE"}
RUN_CONTEXT = {"Legacy": "0", "Server": "1", "Client": "2"}
RBXM_MAGIC = b"<roblox!\x89\xff\r\n\x1a\n"


class StageError(Exception):
    """Reports a staging or validation failure in the release log."""


def require(condition: bool, message: str) -> None:
    if not condition:
        raise StageError(message)


# Tools and files --------------------------------------------------------------


def tool(name: str) -> str:
    """Looks for the pinned tool in Rokit's storage before trying PATH, as
    lune/lib/Tools.luau does.
    """
    override = os.environ.get(TOOL_ENV.get(name, ""), "")
    if override:
        return override
    rokit = ROOT / "rokit.toml"
    if rokit.is_file():
        spec = tomllib.loads(rokit.read_text(encoding="utf-8")).get("tools", {}).get(name)
        match = re.fullmatch(r"([^/]+)/[^@]+@(.+)", spec or "")
        if match:
            exe = name + (".exe" if os.name == "nt" else "")
            candidate = Path.home() / ".rokit" / "tool-storage" / match.group(1).lower() / name / match.group(2) / exe
            if candidate.is_file():
                return str(candidate)
    found = shutil.which(name)
    require(found is not None, f"{name} not found (install it with rokit, or set {TOOL_ENV.get(name, name.upper())})")
    return found  # type: ignore[return-value]


def run(command: list[str], cwd: Path = ROOT) -> str:
    try:
        result = subprocess.run(command, cwd=cwd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    except OSError as error:
        raise StageError(f"`{command[0]}` could not start: {error}") from error
    if result.returncode != 0:
        raise StageError(f"`{' '.join(command)}` failed ({result.returncode}):\n{result.stdout}{result.stderr}")
    return result.stdout


def clean_dir(path: Path) -> Path:
    """Empties the output directory. Refuses the repository itself, its ancestors and a
    link, whose target would be emptied instead.
    """
    linked = path.is_symlink() or (hasattr(os.path, "isjunction") and os.path.isjunction(path))
    require(not linked, f"refusing a linked output path: {path}")
    path = path.resolve()
    require(path != ROOT and path not in ROOT.parents, f"refusing to empty {path}")
    if path.exists():
        shutil.rmtree(path)
    path.mkdir(parents=True)
    return path


API_TAG = re.compile(r"(?m)^\s*@(class|within|interface|type|function|method|prop)\s+\S")
LONG_OPEN = re.compile(r"\[(=*)\[")


def long_end(source, start):
    opening = LONG_OPEN.match(source, start)
    if not opening:
        return None
    closing = "]" + opening[1] + "]"
    end = source.find(closing, opening.end())
    if end < 0:
        raise ValueError("Unterminated long string or comment")
    return end + len(closing)


def quoted_end(source, start):
    quote = source[start]
    i = start + 1
    while i < len(source):
        if source[i] == "\\":
            i += 2
        elif source[i] == quote:
            return i + 1
        elif quote == "`" and source[i] == "{":
            i = interpolation_end(source, i + 1)
        else:
            i += 1
    raise ValueError("Unterminated quoted string")


def comment_end(source, start):
    end = long_end(source, start + 2)
    if end is not None:
        return end
    end = source.find("\n", start)
    return len(source) if end < 0 else end


def interpolation_end(source, start):
    depth = 1
    i = start
    while i < len(source):
        if source.startswith("--", i):
            i = comment_end(source, i)
        elif source[i] in "\"'`":
            i = quoted_end(source, i)
        elif source[i] == "[" and (end := long_end(source, i)) is not None:
            i = end
        else:
            if source[i] == "{":
                depth += 1
            elif source[i] == "}":
                depth -= 1
                if depth == 0:
                    return i + 1
            i += 1
    raise ValueError("Unterminated string interpolation")


def api_blocks(source):
    """Find API comments without treating markers inside strings as documentation."""
    i = 0
    while i < len(source):
        if source.startswith("--", i):
            end = comment_end(source, i)
            if source.startswith("--[=[", i) and API_TAG.search(source[i + 5:end - 3]):
                yield i, end
            i = end
        elif source[i] in "\"'`":
            i = quoted_end(source, i)
        elif source[i] == "[" and (end := long_end(source, i)) is not None:
            i = end
        else:
            i += 1


def strip_api_docs(source):
    pieces = []
    cursor = 0
    for start, end in api_blocks(source):
        line_start = source.rfind("\n", 0, start) + 1
        line_end = source.find("\n", end)
        line_end = len(source) if line_end < 0 else line_end + 1
        standalone = not source[line_start:start].strip() and not source[end:line_end].strip()
        if standalone:
            start, end = line_start, line_end
            # Avoid empty gaps where several documentation-only blocks stood.
            while end < len(source):
                next_end = source.find("\n", end)
                next_end = len(source) if next_end < 0 else next_end + 1
                if source[end:next_end].strip():
                    break
                end = next_end
            replacement = ""
        else:
            # Inline blocks keep separators and line positions.
            replacement = " " + "".join(re.findall(r"\r\n|\n|\r", source[start:end]))
        pieces.extend((source[cursor:start], replacement))
        cursor = end
    pieces.append(source[cursor:])
    return "".join(pieces)


def copy_file(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    if source.suffix == ".luau":
        staged = strip_api_docs(source.read_bytes().decode("utf-8"))
        destination.write_bytes(staged.encode("utf-8"))
    else:
        shutil.copyfile(source, destination)


SOURCE_SUFFIXES = (".luau", ".json") # Luau modules and Rojo model files


def copy_tree(source: Path, destination: Path) -> None:
    """Reject links and files outside the allowed Luau and JSON suffixes so stray files
    cannot ship unnoticed.
    """
    for path in sorted(source.rglob("*")):
        require(not path.is_symlink(), f"linked source file: {path}")
        if path.is_file():
            require(path.suffix in SOURCE_SUFFIXES, f"unexpected file in {source.name}/: {path.relative_to(ROOT)}")
            copy_file(path, destination / path.relative_to(source))


def write_json(path: Path, value: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes((json.dumps(value, indent=2) + "\n").encode("utf-8"))


def files_under(root: Path) -> dict[str, bytes]:
    """Returns file bytes by relative path below `root` using forward slashes."""
    found: dict[str, bytes] = {}
    for path in sorted(root.rglob("*")):
        require(not path.is_symlink(), f"linked staged path: {path}")
        if path.is_file():
            found[path.relative_to(root).as_posix()] = path.read_bytes()
    return found


def package_project(name: str) -> dict:
    """Gives the repository's default.project.json the package name that Wally links
    expect.
    """
    project = json.loads((ROOT / "default.project.json").read_text(encoding="utf-8"))
    require(project.get("tree", {}).get("$path") == "src", "default.project.json must sync src/")
    require(project.get("emitLegacyScripts") is False, 'default.project.json must keep "emitLegacyScripts": false')
    project["name"] = name
    return project


def full_links(text: str, version: str) -> str:
    """Pages outside the repository need links back to it. Expand relative links to the
    files under the version's tag.
    """
    return re.sub(r"\]\((?!https?://|#)", f"](https://github.com/ericplane/Signet/blob/v{version}/", text)


def write_main_readme(destination: Path, version: str) -> None:
    text = (ROOT / "README.md").read_text(encoding="utf-8")
    (destination / "README.md").write_bytes(full_links(text, version).encode("utf-8"))


def stage_guards(package: Path, project_name: str, version: str, root: Path = ROOT) -> None:
    """Stage what the Wally and npm packages of SignetGuards share. Reject unexpected
    files and subfolders in guards/ so nothing goes missing silently.
    """
    for path in sorted((root / "guards").iterdir()):
        require(path.is_file() and not path.is_symlink() and (path.suffix == ".luau" or path.name == "wally.toml"),
                f"unexpected entry in guards/: {path.name}")
        if path.suffix == ".luau":
            copy_file(path, package / "src" / path.name)
    require((package / "src" / "init.luau").is_file(), "guards/ has no init.luau")
    write_json(package / "default.project.json", package_project(project_name) | {"tree": {"$path": "src"}})
    copy_file(ROOT / "LICENSE", package / "LICENSE")
    readme = (TEMPLATES / "signet-guards.README.md").read_text(encoding="utf-8")
    require("@VERSION" in readme, "templates/signet-guards.README.md lost its @VERSION placeholder")
    (package / "README.md").write_bytes(readme.replace("@VERSION", "@" + version).encode("utf-8"))


def staged_guards_manifest(text: str) -> str:
    """Keeps the Wally metadata and rewrites include for staged sources under src/."""
    manifest, count = re.subn(r"^include\s*=.*$", WALLY_INCLUDE, text, count=1, flags=re.MULTILINE)
    require(count == 1, "guards/wally.toml has no include line")
    return "# Staged by scripts/release/stage.py from guards/wally.toml (sources under src/).\n" + manifest


def check_notice(staged: dict[str, bytes], label: str, runtime: bool) -> None:
    """Only the runtime contains the adapted src/Security code that requires NOTICE."""
    require(("NOTICE" in staged) == runtime, f"{label}: NOTICE must {'be' if runtime else 'not be'} in the package")


DEPENDENCY_TABLES = ("dependencies", "server-dependencies", "dev-dependencies", "peerDependencies")


def check_independent(manifest: dict, label: str) -> None:
    """SignetGuards never requires Signet, so its manifests must declare no dependencies."""
    declared = sorted(table for table in DEPENDENCY_TABLES if manifest.get(table))
    require(not declared, f"{label}: SignetGuards must declare no dependencies, found {declared}")


def difference(listed: Iterable[str], staged: Iterable[str]) -> str:
    listed_set, staged_set = set(listed), set(staged)
    extra, missing = sorted(listed_set - staged_set), sorted(staged_set - listed_set)
    return f"{len(extra)} unexpected {extra[:8]}, {len(missing)} missing {missing[:8]}"


@dataclass
class Report:
    artifacts: list[Path] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)


# Wally ------------------------------------------------------------------------

WALLY_INCLUDE = 'include = ["src", "src/**", "default.project.json", "wally.toml", "LICENSE", "README.md"]'


def stage_wally(out: Path, version: str) -> list[Path]:
    signet = out / "wally" / "signet"
    copy_tree(ROOT / "src", signet / "src")
    write_json(signet / "default.project.json", package_project("signet"))
    for name in ("wally.toml", "LICENSE", "NOTICE"):
        copy_file(ROOT / name, signet / name)
    write_main_readme(signet, version)

    guards = out / "wally" / "signet-guards"
    stage_guards(guards, "signet-guards", version)
    manifest = staged_guards_manifest((ROOT / "guards" / "wally.toml").read_text(encoding="utf-8"))
    check_independent(tomllib.loads(manifest), "guards/wally.toml")
    (guards / "wally.toml").write_bytes(manifest.encode("utf-8"))
    return [signet, guards]


def validate_wally(package: Path, version: str, report: Report) -> None:
    manifest = tomllib.loads((package / "wally.toml").read_text(encoding="utf-8"))["package"]
    require(manifest["version"] == version, f"{package.name}: wally.toml version {manifest['version']}")
    require(manifest["realm"] == "shared", f"{package.name}: realm must be shared")
    short_name = manifest["name"].split("/", 1)[1]
    project = json.loads((package / "default.project.json").read_bytes())
    require(project["name"] == short_name, f"{package.name}: default.project.json must be named {short_name!r}")
    staged = files_under(package)
    require({"default.project.json", "wally.toml", "LICENSE", "README.md", "src/init.luau"} <= staged.keys(),
            f"{package.name}: missing package files")
    check_notice(staged, package.name, short_name == "signet")

    wally = tool("wally")
    listed = set()
    # Run inside the package so Wally lists relative paths such as .\src\init.luau.
    for line in run([wally, "package", "--list", "--project-path", "."], cwd=package).splitlines():
        line = line.strip().replace("\\", "/")
        if not line:
            continue
        relative = line[2:] if line.startswith("./") else line
        if (package / relative).is_file():
            listed.add(relative)
    require(listed == staged.keys(), f"{package.name}: wally lists differently: {difference(listed, staged.keys())}")

    archive = package.parent / f"{short_name}-{version}.zip"
    archive.unlink(missing_ok=True)
    run([wally, "package", "--project-path", str(package), "--output", str(archive)])
    check_archive(archive, staged)
    report.artifacts.append(archive)
    report.notes.append(f"wally {manifest['name']}@{version}: {len(staged)} files (wally package --list, archive verified)")


def check_archive(archive: Path, staged: dict[str, bytes]) -> None:
    """Check safe relative paths and complete archive contents. Compare the project as
    JSON and all other files byte for byte.
    """
    seen: set[str] = set()
    with zipfile.ZipFile(archive) as bundle:
        for entry in bundle.infolist():
            name = entry.filename.rstrip("/")
            path = PurePosixPath(name)
            require(bool(name) and "\\" not in name and not path.is_absolute() and ".." not in path.parts,
                    f"{archive.name}: unsafe path {entry.filename!r}")
            require(not stat.S_ISLNK(entry.external_attr >> 16), f"{archive.name}: link {name}")
            if entry.is_dir():
                continue
            require(name not in seen, f"{archive.name}: duplicate {name}")
            seen.add(name)
            require(name in staged, f"{archive.name}: unexpected file {name}")
            content = bundle.read(entry)
            if name == "default.project.json":
                # Wally serialises the project again with sorted keys and the package
                # name.
                same = json.loads(content) == json.loads(staged[name])
            else:
                same = content == staged[name]
            require(same, f"{archive.name}: {name} differs from the staging folder")
    require(seen == staged.keys(), f"{archive.name}: missing {sorted(staged.keys() - seen)}")


SMOKE_DEFINE = """--!strict
-- Consumer smoke (scripts/release/stage.py): the archives installed the way `wally install` lays them out.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
-- SignetGuards is server only; signet lock runs the Server realm.
if game:GetService("RunService"):IsServer() then
\tlocal Guards = require(ReplicatedStorage.Packages.SignetGuards) :: any
\tassert(type(Guards.Cooldown) == "function", "SignetGuards did not load")
end
local t = Net.T
return Net.Define("Smoke", {
\tHit = Net.ToServer({ target = t.Instance.BasePart, damage = t.U16 }, { RateLimit = "Action" }),
\tScore = Net.ToClient(t.U32),
\tPlace = Net.ToServer({ id = t.Uuid, facing = t.Rotation() }),
})
"""


def smoke_game(out: Path, version: str, report: Report) -> None:
    """Install the release in a scratch game as the guide says: Wally's _Index folders and
    link modules, and SignetTest.rbxm next to the Signet link. `signet lock` loads a
    define through the links, and `signet fuzz` runs it with that SignetTest.
    """
    lune = tool("lune")
    game = clean_dir(out / ".checks" / "game")
    for name, module in (("signet", "Signet"), ("signet-guards", "SignetGuards")):
        folder = f"ericplane_{name}@{version}"
        with zipfile.ZipFile(out / "wally" / f"{name}-{version}.zip") as bundle:
            bundle.extractall(game / "Packages" / "_Index" / folder / name)
        link = f'return require(script.Parent._Index["{folder}"]["{name}"])\n'
        (game / "Packages" / f"{module}.lua").write_text(link, encoding="utf-8")
    shutil.copyfile(out / "github" / "SignetTest.rbxm", game / "SignetTest.rbxm")
    (game / "shared").mkdir()
    (game / "shared" / "Smoke.luau").write_text(SMOKE_DEFINE, encoding="utf-8")
    write_json(game / "default.project.json", {
        "name": "SmokeGame",
        "tree": {
            "$className": "DataModel",
            "ReplicatedStorage": {
                "$className": "ReplicatedStorage",
                "Packages": {"$path": "Packages", "SignetTest": {"$path": "SignetTest.rbxm"}},
                "Shared": {"$path": "shared"},
            },
        },
    })
    project, lock_path = ["--project", str(game / "default.project.json")], game / "signet.lock.json"
    run([lune, "run", "cli/signet", "lock", *project, "--out", str(lock_path)])
    lock = json.loads(lock_path.read_text(encoding="utf-8"))
    require(lock.get("Signet") == version, f"smoke game: the installed package reports {lock.get('Signet')}")
    paths = sorted(entry["Path"] for entry in lock.get("Defines", {}).get("Smoke", {}).get("Entries", []))
    require(paths == ["Hit", "Place", "Score"], f"smoke game: unexpected lock entries {paths}")
    fuzzed = run([lune, "run", "cli/signet", "fuzz", *project, "--paths", "Smoke.Place", "--cases", "20"])
    require("20 accepted" in fuzzed, f"smoke game: SignetTest.rbxm did not fuzz Smoke.Place:\n{fuzzed}")
    report.notes.append("smoke game: Wally's layout and SignetTest.rbxm next to Signet passed signet lock and fuzz")


# npm --------------------------------------------------------------------------


def stage_npm(out: Path, version: str) -> Path:
    package = out / "npm" / "signet"
    manifest = json.loads((ROOT / "types" / "package.json").read_text(encoding="utf-8"))
    copy_file(ROOT / "types" / "package.json", package / "package.json")
    copy_file(ROOT / "types" / "index.d.ts", package / "index.d.ts")
    copy_tree(ROOT / "src", package / "src")
    # Rojo uses the Signet project in node_modules/@rbxts/signet to preserve Boot
    # RunContexts. The roblox-ts check resolves imports through that project.
    copy_file(ROOT / "default.project.json", package / "default.project.json")
    for name in ("LICENSE", "NOTICE"):
        copy_file(ROOT / name, package / name)
    write_main_readme(package, version)
    for entry in manifest.get("files", []):
        require((package / entry).exists(), f"types/package.json files entry {entry!r} was not staged")
    return package


def stage_npm_guards(out: Path, version: str) -> Path:
    package = out / "npm" / "signet-guards"
    types = ROOT / "types" / "guards"
    manifest = json.loads((types / "package.json").read_text(encoding="utf-8"))
    copy_file(types / "package.json", package / "package.json")
    copy_file(types / "index.d.ts", package / "index.d.ts")
    # As with @rbxts/signet, roblox-ts resolves the import through the project. Its name
    # must match the model.
    stage_guards(package, "SignetGuards", version)
    check_independent(manifest, "types/guards/package.json")
    for entry in manifest.get("files", []):
        require((package / entry).exists(), f"types/guards/package.json files entry {entry!r} was not staged")
    return package


def validate_npm(package: Path, version: str, report: Report, name: str = "@rbxts/signet") -> None:
    manifest = json.loads((package / "package.json").read_text(encoding="utf-8"))
    require(manifest["name"] == name, f"npm name {manifest['name']}")
    require(manifest["version"] == version, f"npm version {manifest['version']}")
    require((package / manifest["main"]).is_file(), f"npm main {manifest['main']} is missing")
    require((package / manifest["types"]).is_file(), f"npm types {manifest['types']} is missing")
    require(manifest.get("publishConfig", {}).get("access") == "public", "a scoped package needs publishConfig.access public")
    npm = shutil.which("npm")
    require(npm is not None, "npm not found on PATH")
    packed = json.loads(run([npm, "pack", "--dry-run", "--json"], cwd=package))
    listed = {entry["path"].replace("\\", "/") for entry in packed[0]["files"]}
    staged = files_under(package)
    check_notice(staged, name, name == "@rbxts/signet")
    require(listed == staged.keys(), f"npm pack lists differently: {difference(listed, staged.keys())}")
    tarball = packed[0]["filename"]
    run([npm, "pack", "--pack-destination", str(package.parent)], cwd=package)
    report.artifacts.append(package.parent / tarball)
    report.notes.append(f"npm {name}@{version}: {len(staged)} files (npm pack --dry-run verified)")
    if name != "@rbxts/signet":
        # The main package's types/test run checks the declarations of SignetGuards too.
        return
    gate = ROOT / "types" / "test"
    node = shutil.which("node")
    if (gate / "node_modules" / "roblox-ts").is_dir() and node:
        run([node, str(gate / "check.mjs"), "--package", str(package)], cwd=gate)
        report.notes.append("npm: the roblox-ts check (tsc and roblox-ts) passed against the staged package")
    else:
        report.notes.append("npm: roblox-ts check skipped (run `npm install` in types/test to include it)")


# Models -----------------------------------------------------------------------


@dataclass
class Item:
    class_name: str
    name: str
    properties: dict[str, str]
    children: list["Item"]

    def child(self, name: str, class_name: str | None = None) -> "Item":
        for child in self.children:
            if child.name == name and (class_name is None or child.class_name == class_name):
                return child
        raise StageError(f"{self.name} has no {class_name or 'child'} {name!r}")

    def walk(self):
        yield self
        for child in self.children:
            yield from child.walk()


def read_rbxmx(path: Path) -> list[Item]:
    def convert(element: ElementTree.Element) -> Item:
        properties = {}
        block = element.find("Properties")
        for prop in block if block is not None else []:
            properties[prop.get("name", "")] = prop.text or ""
        children = [convert(child) for child in element.findall("Item")]
        return Item(element.get("class", ""), properties.get("Name", ""), properties, children)

    root = ElementTree.parse(path).getroot()
    return [convert(element) for element in root.findall("Item")]


def rbxm_instance_count(path: Path) -> int:
    data = path.read_bytes()
    require(data[:14] == RBXM_MAGIC, f"{path.name} is not a binary Roblox model")
    version, _classes, instances = struct.unpack_from("<Hii", data, 14)
    require(version == 0, f"{path.name}: unknown binary format version {version}")
    return instances


def _source_digest(source: bytes) -> str:
    # XML parsing converts CRLF to LF. Normalise working copies the same way.
    return hashlib.sha256(source.replace(b"\r\n", b"\n")).hexdigest()


def check_scripts(model: Item, files: list[Path], label: str) -> None:
    """Check that every source occurs as often in the model as in the repository after
    normalising CRLF to LF.
    """
    shipped = Counter(
        _source_digest(item.properties.get("Source", "").encode("utf-8"))
        for item in model.walk()
        if item.class_name in ("ModuleScript", "Script", "LocalScript")
    )
    expected = Counter(_source_digest(path.read_bytes()) for path in files)
    require(shipped == expected,
            f"{label}: {sum((shipped - expected).values())} unexpected and {sum((expected - shipped).values())} missing script sources")


def check_boot(package: Item, label: str) -> None:
    boots = [child for child in package.children if child.name == "Boot" and child.class_name == "Script"]
    contexts = sorted(boot.properties.get("RunContext", RUN_CONTEXT["Legacy"]) for boot in boots)
    require(contexts == [RUN_CONTEXT["Server"], RUN_CONTEXT["Client"]],
            f"{label}: Boot scripts must be RunContext Server and Client (got {contexts}); is emitLegacyScripts false?")


def check_signet_package(package: Item, label: str) -> None:
    require(package.class_name == "ModuleScript", f"{label}: Signet must be a ModuleScript")
    for name in ("Core", "Schema", "Version", "Remotes"):
        package.child(name)


def build(project: Path, output: Path) -> Path:
    output.parent.mkdir(parents=True, exist_ok=True)
    run([tool("rojo"), "build", str(project), "--output", str(output)])
    require(output.is_file(), f"rojo did not write {output}")
    return output


def flat_model(name: str, folder: str, github: Path, checks: Path) -> tuple[Path, int]:
    """Build a flat folder's project. Check the root ModuleScript's name and all Luau
    sources, then return the model path and instance count.
    """
    project = ROOT / f"{folder}.project.json"
    binary = build(project, github / f"{name}.rbxm")
    xml = build(project, checks / f"{name}.rbxmx")
    (root,) = read_rbxmx(xml)
    require(root.name == name and root.class_name == "ModuleScript", f"{name}.rbxm root must be the {name} ModuleScript")
    check_scripts(root, sorted((ROOT / folder).glob("*.luau")), f"{name}.rbxm")
    count = sum(1 for _ in root.walk())
    require(rbxm_instance_count(binary) == count, f"{name}.rbxm and its rbxmx twin differ in size")
    return binary, count


def stage_models(out: Path, report: Report) -> None:
    github = out / "github"
    checks = out / ".checks"
    src_luau = sorted((ROOT / "src").rglob("*.luau"))

    signet_xml = build(ROOT / "default.project.json", github / "Signet.rbxmx")
    signet_bin = build(ROOT / "default.project.json", github / "Signet.rbxm")
    (signet,) = read_rbxmx(signet_xml)
    require(signet.name == "Signet", f"Signet.rbxmx root is named {signet.name!r}")
    check_signet_package(signet, "Signet.rbxmx")
    check_boot(signet, "Signet.rbxmx")
    check_scripts(signet, src_luau, "Signet.rbxmx")
    count = sum(1 for _ in signet.walk())
    require(rbxm_instance_count(signet_bin) == count, f"Signet.rbxm holds {rbxm_instance_count(signet_bin)} instances, the rbxmx {count}")

    guards, guards_count = flat_model("SignetGuards", "guards", github, checks)
    testkit, testkit_count = flat_model("SignetTest", "testkit", github, checks)
    report.artifacts += [signet_bin, signet_xml, guards, testkit]
    report.notes.append(
        f"github: Signet.rbxm / .rbxmx ({count} instances, Boot RunContexts verified), "
        f"SignetGuards.rbxm ({guards_count}), SignetTest.rbxm ({testkit_count})"
    )


# CLI --------------------------------------------------------------------------

# Cover every Lune release platform. Rokit uses the OS and architecture in the archive
# name and looks inside for the repository's binary, signet or signet.exe.
CLI_TARGETS = ("linux-x86_64", "linux-aarch64", "macos-x86_64", "macos-aarch64", "windows-x86_64", "windows-aarch64")
# Lune appends the bytecode, its length as a big-endian u64 and this marker to the
# executable.
LUNE_MAGIC = b"cr3sc3nt"
ZIP_TIME = (1980, 1, 1, 0, 0, 0)
# Windows on ARM and macOS can run x86_64 code, so a smoke run can miss a mislabelled
# binary. Check ELF e_machine, Mach-O cputype or PE Machine for each target.
CLI_MACHINES = {
    "linux-x86_64": ("ELF", 62),
    "linux-aarch64": ("ELF", 183),
    "macos-x86_64": ("Mach-O", 0x01000007),
    "macos-aarch64": ("Mach-O", 0x0100000C),
    "windows-x86_64": ("PE", 0x8664),
    "windows-aarch64": ("PE", 0xAA64),
}

CLI_SMOKE_DEFINE = """--!strict
-- CLI smoke (scripts/release/stage.py): a release binary reads the repository's package.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T
return Net.Define("Smoke", {
\tHit = Net.ToServer({ target = t.Instance.BasePart, damage = t.U16 }, { RateLimit = "Action" }),
\tScore = Net.ToClient(t.U32),
\tBuy = Net.Call({ item = t.U8 }, t.Bool),
})
"""


def cli_exe(target: str) -> str:
    return "signet.exe" if target.startswith("windows-") else "signet"


def cli_archive(out: Path, version: str, target: str) -> Path:
    return out / "github" / f"signet-{version}-{target}.zip"


def lune_version() -> str:
    spec = tomllib.loads((ROOT / "rokit.toml").read_text(encoding="utf-8"))["tools"]["lune"]
    return spec.rsplit("@", 1)[1]


def host_target() -> str:
    system = {"win32": "windows", "darwin": "macos"}.get(sys.platform, "linux")
    machine = platform.machine().lower()
    arch = {"amd64": "x86_64", "x64": "x86_64", "arm64": "aarch64"}.get(machine, machine)
    return f"{system}-{arch}"


def executable_machine(data: bytes) -> tuple[str, int] | None:
    """Returns the format and machine of an ELF, thin 64-bit Mach-O or PE executable."""
    if data[:4] == b"\x7fELF" and len(data) >= 20:
        return "ELF", int.from_bytes(data[18:20], "little" if data[5] == 1 else "big")
    if data[:4] == b"\xcf\xfa\xed\xfe" and len(data) >= 8:
        return "Mach-O", int.from_bytes(data[4:8], "little")
    if data[:2] == b"MZ" and len(data) >= 64:
        header = int.from_bytes(data[60:64], "little")
        if data[header : header + 4] == b"PE\0\0":
            return "PE", int.from_bytes(data[header + 4 : header + 6], "little")
    return None


def check_machine(data: bytes, target: str, label: str) -> None:
    found, (form, machine) = executable_machine(data), CLI_MACHINES[target]
    shown = f"{found[0]} machine {found[1]:#x}" if found else "no known executable format"
    require(found == (form, machine), f"{label}: {shown}, not {target}'s ({form} machine {machine:#x})")


def check_builder(lune: str) -> None:
    """Lune builds against the running executable locally and downloads its own version
    for other platforms. Check the builder's version first.
    """
    line = run([lune, "--version"]).strip()
    require(line == f"lune {lune_version()}", f"`{lune} --version` printed {line!r}; rokit.toml pins {lune_version()}")


def write_zip(archive: Path, members: list[tuple[str, bytes, int]]) -> None:
    """Fixed timestamps, Unix modes and entry order make the archive reproducible. Rokit
    reads the executable bit.
    """
    archive.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive, "w") as bundle:
        for name, data, mode in members:
            info = zipfile.ZipInfo(name, date_time=ZIP_TIME)
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | mode) << 16
            bundle.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)


def stage_cli(out: Path, version: str) -> list[Path]:
    """Lune caches other platforms' executables under ~/.lune/target/<target> without a
    version. Clear those entries so lune build downloads the pinned version before
    appending the CLI packed by lune/pack-cli.
    """
    lune = tool("lune")
    check_builder(lune)
    work = clean_dir(out / ".checks" / "cli")
    packed = work / "signet.luau"
    run([lune, "run", "lune/pack-cli", "--", str(packed)])
    notice = (TEMPLATES / "signet-cli.NOTICE").read_text(encoding="utf-8")
    require("@LUNE" in notice, "templates/signet-cli.NOTICE lost its @LUNE placeholder")
    notice = notice.replace("@LUNE", lune_version()).encode("utf-8")
    archives = []
    for target in CLI_TARGETS:
        exe = cli_exe(target)
        # Lune 0.11 can write windows-x86_64exe without a dot.
        for name in (target, target + "exe", target + ".exe"):
            (Path.home() / ".lune" / "target" / name).unlink(missing_ok=True)
        binary = work / target / exe
        binary.parent.mkdir()
        run([lune, "build", str(packed), "--output", str(binary), "--target", target])
        archive = cli_archive(out, version, target)
        write_zip(archive, [(exe, binary.read_bytes(), 0o755), ("LICENSE", (ROOT / "LICENSE").read_bytes(), 0o644),
                            ("NOTICE", notice, 0o644)])
        archives.append(archive)
    return archives


def cli_smoke_game() -> tuple[Path, Path]:
    """Keep the scratch game under .cache so the relative package path works for any
    output folder. Return the folder and project file for the game with one define.
    """
    (ROOT / ".cache").mkdir(exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="cli-smoke-", dir=ROOT / ".cache"))
    game = work / "game"
    (game / "shared").mkdir(parents=True)
    (game / "shared" / "Smoke.luau").write_bytes(CLI_SMOKE_DEFINE.encode("utf-8"))
    package = os.path.relpath(ROOT / "default.project.json", game).replace("\\", "/")
    write_json(game / "default.project.json", {
        "name": "CliSmoke",
        "tree": {
            "$className": "DataModel",
            "ReplicatedStorage": {
                "$className": "ReplicatedStorage",
                "Packages": {"$className": "Folder", "Signet": {"$path": package}},
                "Shared": {"$path": "shared"},
            },
        },
    })
    return work, game / "default.project.json"


def smoke_cli(dist: Path, version: str, target: str) -> str:
    """Run the staged binary on its target platform. Check that signet version reports
    the pinned Lune, signet lock reproduces dist/cli/smoke.lock.json byte for byte
    and signet check accepts it. Return the version line.
    """
    archive, expected = cli_archive(dist, version, target), dist / "cli" / "smoke.lock.json"
    require(archive.is_file(), f"cli {target}: no {archive} (stage.py stages it)")
    require(expected.is_file(), f"cli {target}: no {expected} (stage.py writes it when it validates)")
    with zipfile.ZipFile(archive) as bundle:
        require(cli_exe(target) in bundle.namelist(), f"cli {target}: {archive.name} holds no {cli_exe(target)}")
        data = bundle.read(cli_exe(target))
    check_machine(data, target, f"cli {target}: {archive.name}")
    work, project = cli_smoke_game()
    try:
        exe, lock = work / cli_exe(target), work / "signet.lock.json"
        exe.write_bytes(data)
        exe.chmod(0o755)
        line = run([str(exe), "version"]).strip()
        prefix = f"signet {version} (Lune {lune_version()}+"
        require(line.startswith(prefix), f"cli {target}: `signet version` printed {line!r}, not {prefix!r}...")
        run([str(exe), "lock", "--project", str(project), "--out", str(lock)])
        require(lock.read_bytes() == expected.read_bytes(), f"cli {target}: the binary's lock differs from {expected}")
        run([str(exe), "check", "--project", str(project), "--lock", str(lock)])
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return line


def validate_cli(out: Path, version: str, archives: list[Path], report: Report) -> None:
    trailers = set()
    for target, archive in zip(CLI_TARGETS, archives):
        exe = cli_exe(target)
        with zipfile.ZipFile(archive) as bundle:
            names = [entry.filename for entry in bundle.infolist()]
            require(names == [exe, "LICENSE", "NOTICE"], f"{archive.name}: holds {names}")
            require(bundle.getinfo(exe).external_attr >> 16 & 0o777 == 0o755, f"{archive.name}: {exe} is not 0755")
            data = bundle.read(exe)
        check_machine(data, target, f"{archive.name}: {exe}")
        require(data.endswith(LUNE_MAGIC), f"{archive.name}: {exe} is not a Lune standalone binary")
        size = int.from_bytes(data[-16:-8], "big")
        trailers.add(data[-16 - size:])
    require(len(trailers) == 1, "the CLI binaries carry different bytecode")

    expected = out / "cli" / "smoke.lock.json"
    expected.parent.mkdir(parents=True, exist_ok=True)
    work, project = cli_smoke_game()
    try:
        run([tool("lune"), "run", "cli/signet", "lock", "--project", str(project), "--out", str(expected)])
    finally:
        shutil.rmtree(work, ignore_errors=True)
    lock = json.loads(expected.read_text(encoding="utf-8"))
    paths = sorted(entry["Path"] for entry in lock.get("Defines", {}).get("Smoke", {}).get("Entries", []))
    require(lock.get("Signet") == version and paths == ["Buy", "Hit", "Score"], f"cli: unexpected smoke lock {lock}")
    host = host_target()
    line = smoke_cli(out, version, host) if host in CLI_TARGETS else f"no binary for {host}"
    report.notes.append(f"cli: {len(archives)} binaries, one bytecode; {host}: {line}, its lock the source CLI's")


# Release manifest -------------------------------------------------------------

# Lines that begin a block of their own and never go on with the line before.
BLOCK = re.compile(r"\s*(?:[-*+] |\d+[.)] |#{1,6} |[>|]|```)")


def unwrapped(text: str) -> str:
    """Puts every paragraph and list item on one line. Outside a repository's files GitHub
    can show each line break of the source, which would tear wrapped text apart.
    """
    lines: list[str] = []
    fenced = goes_on = False
    for line in text.split("\n"):
        if goes_on and not fenced and line.strip() and not BLOCK.match(line):
            lines[-1] += " " + line.strip()
            continue
        lines.append(line)
        fence = line.lstrip().startswith("```")
        fenced ^= fence
        goes_on = bool(line.strip()) and not fence and not line.startswith("#")
    return "\n".join(lines)


def release_notes(changelog: str, version: str) -> str | None:
    """Returns the text of the GitHub release, or None while the changelog has no section
    for the version.
    """
    section = versions.changelog_section(changelog, version)
    return full_links(unwrapped(section), version) + "\n" if section else None


def write_checksums(out: Path, version: str, report: Report) -> None:
    rows = []
    for artifact in sorted(set(report.artifacts)):
        digest = hashlib.sha256(artifact.read_bytes()).hexdigest()
        rows.append({"path": artifact.relative_to(out).as_posix(), "bytes": artifact.stat().st_size, "sha256": digest})
    (out / "SHA256SUMS").write_bytes("".join(f"{row['sha256']}  {row['path']}\n" for row in rows).encode("utf-8"))
    # GitHub assets sit side by side. Use bare filenames so sha256sum --check works in
    # the download folder.
    github = [row for row in rows if row["path"].startswith("github/")]
    if github:
        listed = "".join(f"{row['sha256']}  {row['path'].removeprefix('github/')}\n" for row in github)
        (out / "github" / "SHA256SUMS").write_bytes(listed.encode("utf-8"))
    write_json(out / "manifest.json", {"version": version, "artifacts": rows})


def stage(out: Path, targets: list[str], validate: bool, tag: str | None) -> Report:
    version, problems = versions.check(ROOT, tag)
    require(not problems, "versions out of sync:\n  " + "\n  ".join(problems))
    assert version is not None
    out = clean_dir(out)
    report = Report()
    if "wally" in targets:
        for package in stage_wally(out, version):
            if validate:
                validate_wally(package, version, report)
    if "npm" in targets:
        package, guards = stage_npm(out, version), stage_npm_guards(out, version)
        if validate:
            validate_npm(package, version, report)
            validate_npm(guards, version, report, "@rbxts/signet-guards")
    if "rbxm" in targets:
        stage_models(out, report)
    if validate and "wally" in targets and "rbxm" in targets:
        smoke_game(out, version, report)
    if "cli" in targets:
        archives = stage_cli(out, version)
        report.artifacts += archives
        if validate:
            validate_cli(out, version, archives, report)
    shutil.rmtree(out / ".checks", ignore_errors=True)
    write_checksums(out, version, report)
    notes = release_notes((ROOT / "CHANGELOG.md").read_text(encoding="utf-8"), version)
    if notes:
        (out / "release-notes.md").write_bytes(notes.encode("utf-8"))
    else:
        report.notes.append(f"no release-notes.md: CHANGELOG.md has no text under `## {version}` yet")
    return report


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--out", type=Path, default=ROOT / ".cache" / "release", help="staging folder (emptied first)")
    parser.add_argument("--only", help=f"comma-separated targets ({', '.join(TARGETS)})")
    parser.add_argument("--tag", help="release tag that must match the version (vX.Y.Z)")
    parser.add_argument("--no-validate", action="store_true", help="stage without validating")
    parser.add_argument("--smoke-cli", type=Path, metavar="DIST", help="only run DIST's signet binary for --target")
    parser.add_argument("--target", choices=CLI_TARGETS, help="with --smoke-cli: the platform (default: this one)")
    args = parser.parse_args(argv)
    if args.smoke_cli:
        target = args.target or host_target()
        try:
            version, problems = versions.check(ROOT, args.tag)
            require(not problems and version is not None, "versions out of sync:\n  " + "\n  ".join(problems))
            line = smoke_cli(args.smoke_cli, version, target)
        except StageError as error:
            print(f"stage: FAILED: {error}", file=sys.stderr)
            return 1
        print(f"stage: cli {target}: {line}; its lock is the source CLI's and passes signet check")
        return 0
    targets = list(TARGETS)
    if args.only:
        targets = [target.strip() for target in args.only.split(",") if target.strip()]
        unknown = sorted(set(targets) - set(TARGETS))
        if unknown:
            parser.error(f"unknown target(s) {', '.join(unknown)}")
    try:
        report = stage(args.out, targets, not args.no_validate, args.tag)
    except StageError as error:
        print(f"stage: FAILED: {error}", file=sys.stderr)
        return 1
    for note in report.notes:
        print(f"stage: {note}")
    print(f"stage: staged {', '.join(targets)} into {args.out} ({len(report.artifacts)} artifacts, SHA256SUMS written)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
