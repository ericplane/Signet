"""Build bench/vendor from local clones, Wally projects and release files.

    python bench/tools/vendor.py --libs clones --wally projects --releases files
    python bench/tools/vendor.py --only Satset,QuickNet --releases files

--only keeps other libraries and manifest entries intact. Supply the sources required
by the selected entries. LIBRARIES gives clone paths, repositories and pins. Use git
clone --depth 1 <repo> <Owner>_<Repo> for a matching tip.

For each WALLY entry, run wally install with Wally 0.3.2 in a separate project with
one dependency. Keep the link modules and _Index from Packages and prune to
default.project.json. RbxNet also needs vorlias/net@3.0.7.

Release inputs include GitHub models, the rbx-net npm package and Courier's source
and compiler from the same tag. rbxm_extract.luau reads models through Lune without
running their code.

NOTES relates each pin to a stable release or a prerelease for a pre-1.0 library
without a stable release. Keep licences alongside the libraries. LICENSE_FROM
supplies upstream licences absent from packages. The manifest in
bench/vendor/manifest.json supplies the vendor README.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import subprocess
import tarfile
import zipfile
from pathlib import Path, PurePosixPath

BENCH = Path(__file__).resolve().parents[1]
REPO = BENCH.parent
VENDOR = BENCH / "vendor"

# Each clone entry specifies source and destination pairs, licence, repository and
# version.
LIBRARIES = {
    "Lync": ("Axp3cter_Lync", [("src", "Lync")], "LICENSE", "https://github.com/Axp3cter/Lync", "4.0.3"),
    "ByteNet": ("ffrostfall_ByteNet_full", [("src", "ByteNet")], "LICENSE", "https://github.com/ffrostfall/ByteNet", "0.4.6"),
    "ByteNetMax": ("Elitriare_ByteNetMax", [("src", "ByteNetMax")], "LICENSE", "https://github.com/Elitriare/ByteNet-Max", "0.2.7"),
    "BitNet": ("minecoiii2_bitnet", [("BitNet", "BitNet")], "LICENSE", "https://github.com/minecoiii2/bitnet", "3.3.0"),
    "Jolt": ("ToriumSlurs_Jolt", [("src", "Jolt")], "LICENSE", "https://github.com/ToriumSlurs/Jolt", "4.4.1"),
    "NetRay": ("AstaWasTaken_NetRay", [("NetRay", "NetRay")], "LICENSE", "https://github.com/AstaWasTaken/NetRay", "1.1.6"),
    "Packet": (
        "suphi_Packet",
        [("Packet", "Packet")],
        None,
        "https://github.com/mrchigurh/Suphi-Packet (mirror of Suphi Kaner's Creator Store asset 104116977416770)",
        "1.7",
    ),
}

# A release model supplies a root module and children for the named folder. rbxm_extract
# writes the root as init.luau. Keep the separate licence because models omit it. Record
# the repository, version, tag and commit when known.
RELEASE_MODELS = {
    "Satset": ("satset/Satset-v0.6.0.rbxm", "Satset", "https://github.com/bookek/satset", "0.6.0", "v0.6.0", "95c7858"),
    "QuickNet": (
        "quicknet/QuickNet.rbxm",
        "QuickNet",
        "https://github.com/breadboardengineer1234/QuickNet",
        "0.4.0-beta",
        "v0.4.0-beta",
        None,
    ),
}

# Wally and repository tags stop at rbx-net 3.0.7. Combine npm's 3.0.10 modules with the
# Wally runtime and Luau entry point as luau/ci.sh does. Both use roblox-ts 1.3.3.
# Replace only the global TS lookup with a relative RuntimeLib require. With npm 3.0.7
# this reproduces the Wally package byte for byte.
RBXNET = {
    # The source archive comes from
    # https://registry.npmjs.org/@rbxts/net/-/net-3.0.10.tgz.
    "tarball": "rbxnet/net-3.0.10.tgz",
    "url": "https://github.com/roblox-aurora/rbx-net",
    "version": "3.0.10",
    # The untagged 3.0.10 release uses the main commit with that package version.
    "commit": "2bf4525",
    "wally": ("RbxNet", "vorlias_net@3.0.7"),
}

# TS/ in the RbxNet copy comes from two other projects. Neither package includes their
# licences, so NOTICE.md does.
RBXNET_NOTICE = """# rbx-net {version} as a Luau package

The modules are those of the npm package `@rbxts/net` {version} (its `out/`), under the licence in `LICENSE`. Their line
`local TS = _G[script]` is replaced by a relative require of `TS.RuntimeLib`. `init.lua`, the Luau entry point, and
`TS/` are those of the Wally package `vorlias/net` 3.0.7, the last one published there. The library's own `luau/ci.sh`
builds its Wally package the same way.

`TS/` holds a module of each of these two projects, both under the MIT licence below:

- `TS/RuntimeLib.lua` is part of roblox-ts 1.3.3, https://github.com/roblox-ts/roblox-ts.
  Copyright (c) 2022 roblox-ts
- `TS/Promise.lua` is roblox-lua-promise, https://github.com/evaera/roblox-lua-promise.
  Copyright (c) 2019 Eryn L. K.

MIT License

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""

# Take Courier's runtime and Windows compiler from the same release. Keep src and
# LICENSE unchanged. gen_idl.sh compiles bench/idl/Courier into bench/generated/Courier
# using courier.exe in .cache/tools. Record both SHA-256 digests in the manifest.
COURIER = {
    "source_zip": "courier-0.3.2/Courier-0.3.2.zip",
    "root": "Courier-0.3.2",
    "compiler_zip": "courier-0.3.2/courier-v0.3.2-windows-x86_64.zip",
    "url": "https://github.com/XoifaiI/Courier",
    "version": "0.3.2",
    "tag": "v0.3.2",
    "commit": "9d266f0",
    "runtime": ["init.luau", "Event.luau", "Future.luau", "Runner.luau", "Timeouts.luau"],
}

# Each manifest note explains how the pinned source relates to the release.
NOTES = {
    "Lync": "3dbcbd3 is release v4.0.3 (tag commit 4cd65a8) plus docs-only commits.",
    "Jolt": "7b0b46f is release v4.4.1 (tag commit ab3933d) plus docs-only commits.",
    "NetRay": "a5e35f6 is the v1.1.6 release commit; the code's own version strings still read 1.1.2 "
    "(Shared/Constants VERSION) and 1.1.5 (NetRay.Version).",
    "Satset": "GitHub release asset Satset-v0.6.0.rbxm of v0.6.0 (2026-11-09, the latest stable). Its "
    "GitHub repository is bookek/satset; its Wally scope (and DevForum author) is protheeuz (protheeuz/satset).",
    "RbxNet": "npm package @rbxts/net 3.0.10 (2025-01-30, the latest stable; Wally has only 3.0.7), put together "
    "as a Luau package the way the repository's luau/ci.sh does it, with the roblox-ts 1.3.3 runtime and the Luau "
    "entry point of the Wally 3.0.7 package (NOTICE.md beside it).",
    "ByteNetMax": "0.2.7 (2026-05-16) is the latest: the 1.0.0 the Wally registry lists was the first upload "
    "(2024-11-23), numbered before the 0.1.x line began.",
    "QuickNet": "GitHub release asset QuickNet.rbxm of v0.4.0-beta. QuickNet has published only pre-releases, so "
    "the bench uses the latest (pre-1.0 exception of the version rule).",
    "Courier": "Release v0.3.2 (2026-12-21, the latest stable): the runtime is src/ of the tag's "
    "source zip, untouched, with its MIT LICENSE; the generated code (bench/generated/Courier) is compiled from "
    "bench/idl/Courier by the release's courier.exe (from the compiler zip; kept in .cache/tools, SHA-256 "
    "380ff9507d97c3b19fbdb7e11d5ae0e955ce2cd13c1e0c5f3556d697de62dd3a) with --runtime pointing at this copy, which is "
    "byte-identical to the runtime the compiler bundles (bench/tools/gen_idl.sh --check courier).",
}

# Warp10 uses stable 1.0.14. The field excludes Warp 1.1 prereleases and standalone
# serialisers over plain remotes.

# Each Wally entry names a project, package and repository.
WALLY = {
    "Red": ("Red", "red-blox/red@2.3.2", "https://github.com/red-blox/Red"),
    "BridgeNet2": ("BridgeNet2", "ffrostflame/bridgenet2@1.0.0", "https://github.com/ffrostfall/BridgeNet2"),
    "Comm": ("Comm", "sleitnick/comm@1.0.1", "https://github.com/Sleitnick/RbxUtil"),
    "Remo": ("Remo", "littensy/remo@1.5.3", "https://github.com/littensy/remo"),
    "Warp10": ("Warp10", "imezx/warp@1.0.14", "https://github.com/imezx/Warp"),
}

# Supply missing licences from a clone relative to --libs or an upstream URL.
LICENSE_FROM = {
    "sleitnick_comm@1.0.1": "Sleitnick_RbxUtil/LICENSE.md",
    "sleitnick_signal@2.0.3": "Sleitnick_RbxUtil/LICENSE.md",
    "sleitnick_option@1.0.5": "Sleitnick_RbxUtil/LICENSE.md",
    "littensy_remo@1.5.3": "littensy_remo/LICENSE.md",
}

# Libraries sharing a place can collide on global names. Rename only those globals so
# behaviour and wire format stay intact. The vendor README lists the changes.
PATCHES = [
    (
        "ByteNetMax/ByteNetMax/replicated/values.luau",
        '"BytenetStorage"',
        '"BytenetMaxStorage" --[[bench patch: ByteNet 0.4.6 uses the same folder name]]',
        "ByteNet 0.4.6 and ByteNet Max both create ReplicatedStorage.BytenetStorage; renamed in ByteNet Max",
    ),
]

PRUNE_DIRS = {"docs", "doc", "tests", "test", "spec", ".github", ".vscode", "bench", "benchmark", "benchmarks", "assets", "examples", "node_modules"}


def git_head(path: Path) -> str:
    try:
        return subprocess.check_output(["git", "-C", str(path), "log", "-1", "--format=%h %cs"], text=True).strip()
    except Exception:
        return "?"


def copy_any(src: Path, dst: Path):
    if src.is_dir():
        shutil.copytree(src, dst, dirs_exist_ok=True)
    else:
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)


def fetch_license(spec: str, libs: Path, dst: Path) -> bool:
    if spec.startswith("http"):
        r = subprocess.run(["curl", "-sfL", spec, "-o", str(dst)])
        return r.returncode == 0 and dst.exists() and dst.stat().st_size > 0
    p = libs / spec
    if p.exists():
        shutil.copy2(p, dst)
        return True
    return False


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def extract_model(model: Path, out_dir: Path, *options: str):
    """Extract model modules as source through rbxm_extract.luau using the repository's
    Lune.
    """
    subprocess.run(
        ["lune", "run", "bench/tools/rbxm_extract.luau", str(model), str(out_dir), *options], cwd=REPO, check=True
    )


def vendor_release_model(name: str, releases: Path) -> dict:
    """Keep the separate licence alongside the extracted release model."""
    file, folder, url, version, tag, commit = RELEASE_MODELS[name]
    model = releases / file
    out = VENDOR / name
    if not (out / "LICENSE").exists():
        raise SystemExit(f"{name}: its LICENSE must stay in {out} (a release model carries none)")
    if (out / folder).exists():
        shutil.rmtree(out / folder)
    extract_model(model, out, "--name", folder)
    entry = {"source": url, "version": version, "tag": tag}
    if commit:
        entry["commit"] = commit
    entry.update({"file": Path(file).name, "sha256": sha256(model), "from": "release"})
    return entry


def vendor_rbxnet(releases: Path, wally: Path) -> dict:
    """Assemble the Luau package from npm as the upstream luau/ci.sh does."""
    cfg = RBXNET
    tarball = releases / cfg["tarball"]
    project, package = cfg["wally"]
    base = wally / project / "Packages" / "_Index" / package / "net" / "dist"
    out = VENDOR / "RbxNet"
    if out.exists():
        shutil.rmtree(out)
    net = out / "Net"
    net.mkdir(parents=True)
    shutil.copytree(base / "TS", net / "TS")
    shutil.copy2(base / "init.lua", net / "init.lua")
    with tarfile.open(tarball) as tar:
        for member in tar.getmembers():
            rel = PurePosixPath(member.name)
            if not member.isfile() or rel.parts[:2] != ("package", "out") or rel.suffix != ".lua" or ".." in rel.parts:
                continue
            rel = PurePosixPath(*rel.parts[2:])
            if rel.as_posix() == "init.lua": # keep the existing Luau entry point
                continue
            # An init.lua represents its folder, so the runtime is one level closer than
            # for an ordinary module.
            depth = len(rel.parts) - (1 if rel.name == "init.lua" else 0)
            model = b"local TS = require(script." + b"Parent." * depth + b"TS.RuntimeLib)"
            target = net.joinpath(*rel.parts)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(tar.extractfile(member).read().replace(b"local TS = _G[script]", model))
        (out / "LICENSE").write_bytes(tar.extractfile("package/LICENSE").read())
    notice = RBXNET_NOTICE.format(version=cfg["version"])
    (out / "NOTICE.md").write_bytes(notice.encode("utf-8"))
    return {
        "source": cfg["url"],
        "version": cfg["version"],
        "commit": cfg["commit"],
        "file": tarball.name,
        "sha256": sha256(tarball),
        "from": "release",
    }


def vendor_courier(releases: Path) -> dict:
    """Copy the unchanged Courier runtime and licence from the release archive."""
    cfg = COURIER
    archive = releases / cfg["source_zip"]
    compiler = releases / cfg["compiler_zip"]
    out = VENDOR / "Courier"
    if out.exists():
        shutil.rmtree(out)
    (out / "Courier").mkdir(parents=True)
    with zipfile.ZipFile(archive) as z:
        for name in cfg["runtime"]:
            (out / "Courier" / name).write_bytes(z.read(f"{cfg['root']}/src/{name}"))
        (out / "LICENSE").write_bytes(z.read(f"{cfg['root']}/LICENSE"))
    return {
        "source": cfg["url"],
        "version": cfg["version"],
        "tag": cfg["tag"],
        "commit": cfg["commit"],
        "file": archive.name,
        "sha256": sha256(archive),
        "compiler": {"file": compiler.name, "sha256": sha256(compiler)},
        "from": "release",
    }


def prune_package(pkg_dir: Path):
    """Keep the default.project.json files, package metadata and licences."""
    proj = pkg_dir / "default.project.json"
    keep: set[str] = {"default.project.json", "wally.toml"}
    if proj.exists():
        try:
            tree = json.loads(proj.read_text(encoding="utf-8")).get("tree", {})

            def walk(node):
                if isinstance(node, dict):
                    p = node.get("$path")
                    if isinstance(p, str):
                        keep.add(p.split("/")[0])
                    for k, v in node.items():
                        if not k.startswith("$"):
                            walk(v)

            walk(tree)
        except Exception:
            return
    else:
        return
    for child in list(pkg_dir.iterdir()):
        name = child.name
        if name in keep or name.lower().startswith("licen") or name.lower().startswith("readme") or name.lower().startswith("notice"):
            continue
        if child.is_dir():
            shutil.rmtree(child)
        else:
            child.unlink()
    for d in list(pkg_dir.rglob("*")):
        if d.is_dir() and d.name.lower() in PRUNE_DIRS:
            shutil.rmtree(d, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--libs", type=Path)
    ap.add_argument("--wally", type=Path)
    ap.add_argument("--releases", type=Path)
    ap.add_argument("--only", default="", help="comma-separated library folders: vendor these and keep the rest")
    args = ap.parse_args()
    libs: Path = args.libs
    wally: Path = args.wally
    releases: Path = args.releases
    only = {name for name in args.only.split(",") if name}
    known = set(LIBRARIES) | set(RELEASE_MODELS) | set(WALLY) | {"RbxNet", "Courier"}
    if only - known:
        raise SystemExit(f"--only: unknown {sorted(only - known)} (known: {sorted(known)})")

    def wanted(name: str) -> bool:
        return not only or name in only

    def source(path: Path, flag: str) -> Path:
        if path is None:
            raise SystemExit(f"{flag} is needed for the libraries asked for")
        return path

    # With --only, preserve manifest entries for other libraries.
    manifest_file = VENDOR / "manifest.json"
    manifest = json.loads(manifest_file.read_text(encoding="utf-8")) if only else {}

    for name, (clone, items, lic, url, version) in LIBRARIES.items():
        if not wanted(name):
            continue
        libs = source(libs, "--libs")
        src_root = libs / clone
        out = VENDOR / name
        if out.exists():
            shutil.rmtree(out)
        out.mkdir(parents=True)
        for src, dst in items:
            copy_any(src_root / src, out / dst)
        if lic:
            shutil.copy2(src_root / lic, out / lic)
        manifest[name] = {"source": url, "version": version, "commit": git_head(src_root), "from": "git"}

    for name in RELEASE_MODELS:
        if wanted(name):
            manifest[name] = vendor_release_model(name, source(releases, "--releases"))

    for name, (proj, spec, url) in WALLY.items():
        if not wanted(name):
            continue
        pk = source(wally, "--wally") / proj / "Packages"
        out = VENDOR / name
        if out.exists():
            shutil.rmtree(out)
        shutil.copytree(pk, out)
        for pkg in (out / "_Index").iterdir():
            for inner in pkg.iterdir():
                if inner.is_dir():
                    prune_package(inner)
                    has_license = any(c.name.lower().startswith("licen") for c in inner.iterdir())
                    if not has_license and pkg.name in LICENSE_FROM:
                        ok = fetch_license(LICENSE_FROM[pkg.name], libs, inner / "LICENSE")
                        if not ok:
                            print(f"warning: no license fetched for {pkg.name}")
                    elif not has_license:
                        print(f"warning: {pkg.name} ships no license file")
        manifest[name] = {"source": url, "version": spec, "from": "wally"}

    if wanted("RbxNet"):
        manifest["RbxNet"] = vendor_rbxnet(source(releases, "--releases"), source(wally, "--wally"))
    if wanted("Courier"):
        manifest["Courier"] = vendor_courier(source(releases, "--releases"))

    # BridgeNet2 depends on wally-instance-manager 0.1.0, which ships without a licence.
    # Substitute the benchmark shim with the same API.
    wim = VENDOR / "BridgeNet2" / "_Index" / "ffrostflame_wally-instance-manager@0.1.0" / "wally-instance-manager"
    if wanted("BridgeNet2") and wim.exists():
        for child in (wim / "src").iterdir():
            child.unlink()
        shutil.copy2(BENCH / "tools" / "shims" / "wally-instance-manager.luau", wim / "src" / "init.luau")
        readme = wim / "README.md"
        if readme.exists():
            readme.unlink()
        (wim / "NOTICE.md").write_text(
            "Replaced by a bench-written shim (src/init.luau), licensed with this repository (Apache-2.0)." + chr(10)
            + "The original package (ffrostflame/wally-instance-manager@0.1.0) ships no license." + chr(10),
            encoding="utf-8",
        )

    # Packet lacks an upstream licence file. Keep the notice quoting the author's store
    # grant.
    notice = BENCH / "tools" / "shims" / "packet-LICENSE-NOTICE.md"
    if wanted("Packet") and notice.exists():
        shutil.copy2(notice, VENDOR / "Packet" / "LICENSE-NOTICE.md")

    for rel, old, new, why in PATCHES:
        if not wanted(rel.split("/")[0]):
            continue
        f = VENDOR / rel
        text = f.read_text(encoding="utf-8")
        if old not in text:
            raise SystemExit(f"patch target not found in {rel}: {old}")
        f.write_text(text.replace(old, new), encoding="utf-8")
        print(f"patched {rel}: {why}")

    for name, note in NOTES.items():
        manifest[name]["notes"] = note
    for name in LIBRARIES:
        # Keep the existing entry when correcting a label or source without recopying
        # it.
        if only and name in manifest:
            manifest[name]["version"] = LIBRARIES[name][4]
    manifest_file.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"vendored {len(only) if only else len(manifest)} of {len(manifest)} libraries into {VENDOR}")


if __name__ == "__main__":
    main()
