"""Replaces generated regions in hand-written modules and compares text after LF
normalisation. Security/Poly1305.luau contains the fx, fxn and r22 tag functions.
Security/X25519.luau contains the shared field code and the fx and fxn carries.

A Function covers a top-level local function through its end and optional leading
@native. A Line covers one line starting with its prefix. A Block starts at its
prefix and ends at the next closing brace in column zero.

Format the whole file after replacing the generated regions so their position cannot
affect the comparison. Use the pinned StyLua and stylua.toml. The header, API, ladder
and self-test stay hand-written and must pass the format check in lune/test-all.

The check function returns a status and message with a short diff on mismatch. The
write function updates the file in place and reports whether it changed.
"""
import difflib
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


class Function:
    def __init__(self, name, text, native=False):
        self.name, self.text = name, text if text.endswith("\n") else text + "\n"
        if native:
            self.text = "@native\n" + self.text
        self.label = f"function {name}"

    def pattern(self):
        return re.compile(rf"^(?:@native\n)?local function {re.escape(self.name)}\(.*?^end\n", re.M | re.S)


class Line:
    def __init__(self, prefix, text):
        self.prefix, self.text = prefix, text if text.endswith("\n") else text + "\n"
        self.label = f"line `{prefix.strip()}`"

    def pattern(self):
        return re.compile(rf"^{re.escape(self.prefix)}[^\n]*\n", re.M)


class Block:
    """Matches a top-level table from the line starting with `prefix` through the next
    closing brace in column zero.
    """

    def __init__(self, prefix, text):
        self.prefix, self.text = prefix, text if text.endswith("\n") else text + "\n"
        self.label = f"block `{prefix.strip()}`"

    def pattern(self):
        return re.compile(rf"^{re.escape(self.prefix)}.*?^}}\n", re.M | re.S)


def _pinned_stylua_version():
    try:
        with open(os.path.join(ROOT, "rokit.toml"), encoding="utf-8") as f:
            m = re.search(r'^stylua\s*=\s*"[^"@]+@([^"]+)"', f.read(), re.M)
            return m.group(1) if m else None
    except OSError:
        return None


def find_stylua():
    """Follow lune/lib/Tools.luau by trying STYLUA, the pinned version in Rokit's tool
    storage and then PATH.
    """
    override = os.environ.get("STYLUA")
    if override:
        return override
    version = _pinned_stylua_version()
    home = os.environ.get("USERPROFILE") or os.environ.get("HOME") or ""
    if version and home:
        exe = "stylua.exe" if os.name == "nt" else "stylua"
        candidate = os.path.join(home, ".rokit", "tool-storage", "johnnymorganz", "stylua", version, exe)
        if os.path.isfile(candidate):
            return candidate
    return shutil.which("stylua")


def stylua_format(text, virtual_path):
    exe = find_stylua()
    if not exe:
        raise SystemExit("StyLua not found (rokit install, or set STYLUA); it is needed to compare with src/")
    try:
        result = subprocess.run(
            [exe, "--config-path", os.path.join(ROOT, "stylua.toml"), "--stdin-filepath", virtual_path, "-"],
            input=text.encode("utf-8"),
            capture_output=True,
            cwd=ROOT,
        )
    except OSError as err:
        raise SystemExit(f"could not start StyLua ({exe}): {err}")
    if result.returncode != 0:
        raise SystemExit(f"StyLua failed on the spliced {virtual_path}:\n{result.stderr.decode('utf-8', 'replace')}")
    return result.stdout.decode("utf-8")


def read_bytes(path):
    with open(os.path.join(ROOT, path), "rb") as f:
        return f.read()


def normalise(data):
    return data.decode("utf-8").replace("\r\n", "\n")


def _read(path):
    return normalise(read_bytes(path))


def splice(original, regions, path):
    """Replace every region by its raw text. Each region must occur exactly once."""
    out = original
    for region in regions:
        matches = list(region.pattern().finditer(out))
        if len(matches) != 1:
            raise SystemExit(f"{path}: expected exactly one {region.label}, found {len(matches)}")
        m = matches[0]
        out = out[: m.start()] + region.text + out[m.end() :]
    return out


def regenerate(path, regions):
    original = _read(path)
    return original, stylua_format(splice(original, regions, path), path)


def _diff(a, b, path, limit=40):
    lines = list(
        difflib.unified_diff(a.splitlines(), b.splitlines(), f"{path} (shipped)", f"{path} (regenerated)", lineterm="", n=2)
    )
    more = f"\n... {len(lines) - limit} more diff lines" if len(lines) > limit else ""
    shown = [line if len(line) <= 200 else line[:200] + " ..." for line in lines[:limit]]
    return "\n".join(shown) + more


def check(path, regions):
    original, regenerated = regenerate(path, regions)
    return compare(path, len(regions), original, regenerated)


def compare(path, count, original, regenerated):
    if original == regenerated:
        return True, f"{path}: identical after LF normalisation ({count} generated regions, {len(original.encode('utf-8'))} bytes)"
    return False, f"{path}: differs from the generator output\n{_diff(original, regenerated, path)}"


def write(path, regions):
    original, regenerated = regenerate(path, regions)
    return write_candidate(path, original, regenerated)


def write_candidate(path, original, regenerated):
    if original == regenerated:
        return False
    with open(os.path.join(ROOT, path), "w", encoding="utf-8", newline="\n") as f:
        f.write(regenerated)
    return True


def check_raw(path, text):
    """StyLua ignores **/generated/. Compare the emitted text directly after normalising
    line endings on disk.
    """
    full = os.path.join(ROOT, path)
    original = _read(path) if os.path.isfile(full) else ""
    if original == text:
        return True, f"{path}: byte-identical ({len(text.encode('utf-8'))} bytes)"
    return False, f"{path}: differs from the generator output\n{_diff(original, text, path)}"


def write_raw(path, text):
    full = os.path.join(ROOT, path)
    if os.path.isfile(full) and _read(path) == text:
        return False
    with open(full, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    return True


def function_body(path, name, source=None):
    """Returns the named top-level local function's text for the paired function check.
    """
    matches = list(Function(name, "").pattern().finditer(_read(path) if source is None else source))
    if len(matches) != 1:
        raise SystemExit(f"{path}: expected exactly one local function {name}, found {len(matches)}")
    return matches[0].group(0).removeprefix("@native\n")


def mode_from_argv(argv=None):
    """Defaults to --check. Use --write to update files or --print for raw output
    without a comparison.
    """
    argv = sys.argv[1:] if argv is None else argv
    if "--write" in argv:
        return "write"
    if "--print" in argv:
        return "print"
    return "check"
