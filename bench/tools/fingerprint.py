"""Save a manifest with --out before building and pass it to collect.py --manifest. The
hash describes local inputs. Verify that the running place uses this build.

With --stamp, rebuild after writing bench/build-info.json. The project maps
SourceHash, InputsSha256 and CreatedUtc to ReplicatedStorage.Bench.BuildInfo so every
Run and Result identifies the source.
"""
import argparse
import hashlib
import json
import platform
from datetime import datetime, timezone
from pathlib import Path


def fingerprint(root: Path) -> dict:
    source = sorted([p.relative_to(root).as_posix() for p in (root / "src").rglob("*") if p.is_file()] + ["default.project.json"])
    source_rows = "".join(hashlib.sha1((root / p).read_bytes()).hexdigest() + "  " + p + "\n" for p in source)
    inputs = source + ["bench.project.json"]
    for folder in ("bench/src", "bench/idl", "bench/generated", "bench/vendor", "lune"):
        inputs.extend(p.relative_to(root).as_posix() for p in (root / folder).rglob("*") if p.is_file())
    hashes = {p: hashlib.sha256((root / p).read_bytes()).hexdigest() for p in sorted(set(inputs))}
    rows = "".join(value + "  " + name + "\n" for name, value in hashes.items())
    return {"FormatVersion": 1, "SourceHash": hashlib.sha1(source_rows.encode()).hexdigest()[:12],
            "InputsSha256": hashlib.sha256(rows.encode()).hexdigest(), "FileSha256": hashes,
            "CreatedUtc": datetime.now(timezone.utc).isoformat(), "Platform": platform.platform(),
            "Scope": "Local build inputs; verify the Roblox place before associating with a capture"}


def stamp(data: dict) -> dict:
    """Select the fields the place reads from bench/build-info.json."""
    return {"SourceHash": data["SourceHash"], "InputsSha256": data["InputsSha256"], "CreatedUtc": data["CreatedUtc"]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--out", type=Path, help="the full capture manifest (for collect.py --manifest)")
    parser.add_argument("--stamp", nargs="?", type=Path, const=Path("bench/build-info.json"),
                        help="also write the place's build info (default: bench/build-info.json under --root)")
    args = parser.parse_args()
    if args.out is None and args.stamp is None:
        parser.error("pass --out and/or --stamp")
    data = fingerprint(args.root)
    writes = []
    if args.out is not None:
        writes.append((args.out, data))
    if args.stamp is not None:
        writes.append((args.stamp if args.stamp.is_absolute() else args.root / args.stamp, stamp(data)))
    for target, content in writes:
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps(content, indent=2) + "\n", encoding="utf-8")
        print(data["SourceHash"], data["InputsSha256"], target)
