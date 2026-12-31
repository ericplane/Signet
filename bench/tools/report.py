"""Build one offline HTML report with standings, a rank heatmap, scenario details and an
optional comparison with an earlier run.

    python bench/tools/report.py main.txt security.txt --out report.html
    python bench/tools/report.py results.json --highlight Signet --title "Live run"
    python bench/tools/report.py main.txt --previous old.txt --date YYYY-MM-DD

Each input group can mix sink logs, unpacked Log panel files, pasted Output and
collect.py results.json. Use - for standard input. Pass several files together after
--previous to compare whole batches. Use --previous-date to label the earlier batch.
Captures contain no calendar date. A missing date falls back to the newest file's
modification date, which can reflect a checkout. The default output is
bench-results/report-<date>.html.

The report uses collect.py to read the records. The page computes standings from the
embedded data and its metric definitions without a network connection. It numbers
clients by name and shows library versions from setup or results. --highlight Signet
selects Signet Integrity without changing rank eligibility.

Which results count

Copies with the same RunId count once. Prefer merged results to client lines and full
records to rounded printed tables. The page identifies table readings. Use
--no-tables to disable recovery from printed tables. A missing Done marks a partial
capture. Notes identify early endings, dropped lines, open reply buckets and late
replies when recorded. A resumed run keeps its own rounds.

One ordinary entry ranks per library. Prefer Signet Integrity, otherwise the ordinary
mode with most results. SignetSigned, SignetBlake3 and SignetOff beside Integrity
remain unranked even if the ordinary entry is absent. Host labels show when a
comparison spans different servers.

For each scenario and security limit, give ranked entries the same number of runs as
the least represented one. Prefer runs with more of the ranked field. The page lists
omitted rounds. Take each field's median across retained rounds, but preserve the
worst loss and state failures. A failed convergence cannot become a successful
median.

Stalls and tests left unrun by stalls count as failures in both suites. Recoveries and
the pairs measured afterwards are named. Explicit exclusions have no rank and count as
no failure. Test instruments and CPU calibration never rank. Include leaks.txt from
leaks.py for unranked simulator results on retained players, rejoining and KB per
departure with its noise and floor.

Traffic, latency and state

Rank sending bytes per message per recipient. Where send counts are missing, the page
can fall back to sending KB/s. By default, loss puts a pair behind complete delivery.
For ties use the larger of the plain remotes' spread and round-to-round scatter.
With at least three plain remotes, use twice the standard deviation divided by the
mean. Estimate scatter from at least five ranked entries with two loss-free rounds.

Traffic is net of the mean Baseline and Quiet rates. Name sides using Baseline alone.
When senders in a scenario mix rules, use Baseline alone throughout.

Keep recorded networks separate. Prefer clean traffic for the main standing, then the
first network present. Rank other networks separately with their own median ping.
Compare the same network in --previous when available and flag a different setup
otherwise.

Tie latencies within 4 ms at p50 and half a 60 Hz frame at p99. A p99 needs at
least 100 samples per receiver. Events in a burst share one latency. Where burst
counts are known, require 30 bursts for p50. If any ranked pair misses a minimum,
drop that scenario for everyone on that metric.

S12 ranks crowd state age, keyed convergence, per-client traffic and server CPU.
For the traffic floor, divide the greater of 0.5 KB/s and three times the server's
idle send spread by the player count. Crowd traffic also uses the plain remotes'
spread. State sync counts towards the overall score only when selected.

CPU and noise

CPU ranks by the calibrated frame span or the library's own bracket within it. The
Heartbeat summary is shown for reference. Rank milliseconds per second only where the
realm receives no game messages. Decoding can happen outside the measured work. Require
complete coverage and exclude noisy totals. Partial summaries remain visible. If no CPU
metric qualifies, omit CPU from the overall score without substituting send time. CPU
components never rank separately. Compare the calibration entry's excess over
RemoteEvent with its known extra work.

Exclude capped frame costs and throttled rendering. Show calibrated receive batches and
the known receive burn separately. Engine argument decoding remains outside them, so
they never enter the total or rank.

A native memory failure can mean a module ceiling or a shared budget limit. Show load
order and affected scripts. Exclude interpreted entries from CPU and overall standings
and from CPU and send ranks. Other failures rank as measured.

Every library loads before the first pair, or each at its own turn with Config.LoadAll
off. Different loading rules prevent comparisons of CPU and overall standings. Flush
clocks, probes and profiler labels supply context only. A drift ratio above 1.25 in
idle ticks without manual flushes triggers a warning.

A pair can have several attempts. Show which one counts and any loss, send errors or
corruption in discarded attempts. Use one CPU method per realm and prefer settled
rounds. The merged floor is at least the median absolute deviation, half the gap for
two rounds. Apply the strictest enabled retry thresholds to the unrounded median and
floor.

An unsettled reading takes no position from other entries. For its own score use
the worse of its rank without its own noise allowance and its mean rank in the
other scenarios. Drop a scenario if no eligible reading settles. An entry with no
settled scenario has no position. Without retries, flag bracket floors wider than
both 1 ms/s and 25% of the reading. Drift probes and heap samples never rank.

Rank each eligible value one plus the number significantly better, including chains
of comparisons. Within a tier, span costs and state traffic with floors a and b tie
within sqrt(a² + b²). Without both floors, use the ordinary comparison. Only entries
covering the metric's scenarios can affect its standing.

Average scenario ranks per metric, then average the metric scores per category.
The overall score averages positions across selected categories with standings.
A shared place counts as the mean of the places it spans. An entry needs a position
in every category that counts.

The game scales idle bracket readings to the measured CPU speed. Idle cells use the
round's median speed where available. They estimate the cost of leaving a library
loaded above the harness's own idle work.

Security

Keep shipped and raised limits separate. Count errors absent from the preceding idle
window. Compare server frame p99 with the median plain remote reference for the same
test and limits, matching each X5 variant and route. Flag references from other runs.
Without one, use the recorded p99. Score only the excess over 100 ms for stalls and
over 64 MB for peak Lua heap.

When some rounds start with delivery already blocked, use the rounds that measure the
test. A library blocked throughout a test scores one place behind its last ranked
entry. X2 scores the route allowing more copies. X5 reports health per variant.
--health-rule bystander scores normal traffic from another player. With no bystander,
show the attacker's count without scoring it. Use reset for the attacker's count
after any wait or reset, first for its initial count or unscored to omit the health
score.
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import math
import re
import shutil
import statistics
import string
import subprocess
from decimal import Decimal
import sys
from collections import OrderedDict, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
import collect  # noqa: E402  (same folder)

TEMPLATE = HERE / "report_template.html"
REPO = HERE.parents[1]
NODE = shutil.which("node")
TITLE_MARK = "__REPORT_TITLE__"
DATA_MARK = "__REPORT_DATA__"
SCHEMA = 1
# Format 22 differs from the collector's own only in its bracket readings: the game did
# not yet record the factors that hold them at one CPU speed.
READS = (22, collect.RUN_FORMAT)

# Each scenario gives its ID, short label, group, direction and titles in report order.
# Choose the first title whose numbers the run records or use the title without numbers.
SCENARIOS = [
    ("EntitiesMoving20", "S1@20", "Core", "S2C", "{EntityCount} moving entities to every client at {EntityRateLow} Hz",
     "Moving entities to every client at the low rate"),
    ("EntitiesMoving60", "S1@60", "Core", "S2C", "{EntityCount} moving entities to every client every frame",
     "Moving entities to every client every frame"),
    ("EntitiesStatic", "S2", "Core", "S2C",
     "The same {EntityCount}-entity snapshot fired {StaticFiresPerFrame} times per frame (a compression artifact)",
     "The same entity snapshot fired several times per frame (a compression artifact)"),
    ("SmallEvents", "S3", "Core", "C2S", "(u8, f32) events from each client, {SmallRate} per second",
     "(u8, f32) events from each client"),
    ("SmallEventsStress", "S3s", "Core", "C2S", "{StressRate} (u8, f32) events per second from each client",
     "(u8, f32) stress events from each client"),
    ("Booleans", "S4", "Core", "S2C", "{BoolCount} random booleans to every client at {BoolRate} Hz",
     "Random booleans to every client"),
    ("MixedStrings", "S5", "Core", "Both", "Struct with short strings and nested optionals, both ways at {MixedRate} Hz",
     "Struct with short strings and nested optionals, both ways"),
    ("RpcRoundTrip", "S6", "Core", "RPC", "Request/response echo, {RpcConcurrency} concurrent calls per client",
     "Request/response echo"),
    ("Burst", "S7", "Core", "C2S", "{BurstSize} (u8, f32) events in one frame every {BurstInterval} s",
     "Bursts of (u8, f32) events in one frame"),
    ("MixedBroadcast60", "S8", "Core", "S2C", "S5 struct to every client every frame (multi-client fan-out)",
     "S5 struct to every client every frame (multi-client fan-out)"),
    ("LargePayload", "S9", "Workloads", "Both",
     "Inventory sync: {InventoryItems} item records to all at {InventoryRate} Hz, {UploadItems} from each client at "
     "{UploadRate} Hz", "Inventory sync: large records both ways"),
    ("InstanceRefs", "S10", "Workloads", "Both",
     "Instance references: {TargetCount} targets to all at {TargetRate} Hz, hits from each client at {HitRate} Hz",
     "Instance references both ways"),
    ("ManyEvents", "S11", "Workloads", "Both", "{ManyEvents} distinct events, each fired {ManyRate} per second each way",
     "Many distinct event types both ways"),
    # Idle ranks each library's background work above the harness on the server and
    # clients.
    ("Idle", "Idle", "Core", "Idle", "Loaded, nothing sent: the library's idle frame work over the harness's",
     "Loaded, nothing sent: the library's idle frame work over the harness's"),
    # S12 has its own State sync standing.
    ("StateCrowd", "S12 crowd", "StateSync", "S2C",
     "Crowd over budget: {CrowdEntities} entities' newest state to every client at {CrowdRate} Hz",
     "Crowd over budget: every entity's newest state to every client"),
    ("StateKeyed", "S12 keyed", "StateSync", "S2C",
     "Keyed churn: {KeyedRecords} records changing at {KeyedRate} Hz, every client rejoining {KeyedJoinAt} s into the "
     "window", "Keyed churn with a late joiner"),
    ("CraftedValues", "X1", "Security", "Attack", "Crafted values through the library's own client API",
     "Crafted values through the library's own client API"),
    ("RemoteSpyRefire", "X2", "Security", "Attack",
     "Remote spy: one captured message re-fired {Attack[Replays]} times in {Attack[ReplaySeconds]} s",
     "Remote spy: one captured message re-fired"),
    ("MalformedCalls", "X3", "Security", "Attack", "{Attack[GarbageCalls]} malformed FireServer calls on the library's remotes",
     "Malformed FireServer calls on the library's remotes"),
    ("OversizedCalls", "X4", "Security", "Attack", "{Attack[OversizeCalls]} oversized FireServer calls on the library's remote",
     "Oversized FireServer calls on the library's remote"),
    ("NestedBombs", "X5", "Security", "Attack", "Nested table and buffer bombs, raw and through the library's API",
     "Nested table and buffer bombs, raw and through the library's API"),
]
SCENARIO_BY_ID = {s[0]: s for s in SCENARIOS}

# Keep these summary fields alongside the numbers. Identity, status and notes have their
# own row fields.
ROW_SKIP = {"Lib", "Run", "Round", "Kind", "Note", "Invalid", "Unsupported"}
# These wrappers preserve RemoteEvent wire bytes. Match the page's PLAIN_REMOTE list.
PLAIN_REMOTE = ("RemoteEvent", "Comm", "RbxNet", "Remo")


def finite(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def sha256(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8", errors="replace")).hexdigest()


# Inputs -----------------------------------------------------------------------

def check_brackets(records: list[dict], name: str) -> None:
    """End the command if a bracket reading of an earlier format lacks the factors for
    one CPU speed. Such a reading would rank beside adjusted ones.
    """
    if all(rec.get("FormatVersion") == collect.RUN_FORMAT for rec in records if rec.get("Type") == "Run"):
        return
    for rec in records:
        if rec.get("Type") != "Result":
            continue
        for side in [rec.get("Server")] + (rec.get("Clients") or []):
            span = (side.get("SpanCpu") if isinstance(side, dict) else None) or {}
            if span.get("Method") == "bracket" and "BracketIdleFactors" not in span:
                sys.exit(f"{name}: the CPU readings of this log are not held at one CPU speed, so they do not compare "
                         "with this tool's; read it with the tools of the version that wrote it")


def read_input(path: str, tables: bool = True) -> dict:
    """Read collect.py results or parse capture text with collect.py."""
    if path == "-":
        text, name, mtime = sys.stdin.read(), "stdin", None
    else:
        p = Path(path)
        text = collect.decode(p.read_bytes())
        name, mtime = p.name, p.stat().st_mtime
    records, kind = None, "capture"
    if text.lstrip()[:1] in ("[", "{"):
        try:
            obj = json.loads(text)
        except json.JSONDecodeError:
            obj = None
        if isinstance(obj, dict) and isinstance(obj.get("records"), list):
            obj = obj["records"]
        if isinstance(obj, list):
            records, kind = [r for r in obj if isinstance(r, dict)], "results.json"
    if records is None:
        records = collect.parse_lines([text], tables=tables)
    collect.check_format(records, name, READS)
    check_brackets(records, name)
    packed = collect.PREFIX not in text and "SIGNETLOG1" in text
    return {"name": name, "path": path, "sha256": sha256(text), "kind": kind, "records": records, "mtime": mtime,
            "tableRows": sum(1 for r in records if r.get("Type") == "TableRow"), "packed": packed}


def run_id(rec: dict):
    return rec.get("RunId") or (rec.get("RunInfo") or {}).get("RunId")


def anonymizer(names: dict[str, str]):
    """Replace whole client names with their assigned numbers."""
    if not names:
        return lambda text: text
    pattern = re.compile(r"(?<![A-Za-z0-9_])(" + "|".join(re.escape(n) for n in sorted(names, key=len, reverse=True))
                         + r")(?![A-Za-z0-9_])")
    return lambda text: pattern.sub(lambda m: names[m.group(1)], text) if isinstance(text, str) else text


def group_runs(inputs: list[dict]) -> list[dict]:
    """Group by RunId or the preceding Run in the same input. Identify inputs by name
    and content hash so files with equal names can differ. Keep one Run record per
    group.
    """
    groups: dict[str, dict] = OrderedDict()
    for number, inp in enumerate(inputs):
        current, n = None, 0
        source = f"{inp['name']}@{inp['sha256'][:12]}"
        for rec in inp["records"]:
            if rec.get("Type") == collect.LEAK_TYPE:
                continue # leak checks belong to no run
            rid = run_id(rec)
            if rec.get("Type") == "Run":
                n += 1
                key = rid or f"{source}#run{n}"
                current = key
            else:
                key = rid or current or f"{source}#run0"
            g = groups.setdefault(key, {"key": key, "runId": rid, "run": None, "records": [], "sources": [], "streams": []})
            if g["runId"] is None and rid:
                g["runId"] = rid
            if inp["name"] not in g["sources"]:
                g["sources"].append(inp["name"])
            if rec.get("Type") == "Run":
                if g["run"] is None:
                    g["run"] = rec
                g.setdefault("copies", []).append([])
                continue
            if key == current and rec.get("Type") == "Result":
                g["copies"][-1].append(rec)
            g["records"].append(rec)
            g["streams"].append(number)
    return [g for g in groups.values() if g["run"] is not None or g["records"]]


# Rows -------------------------------------------------------------------------

def in_run_order(group: dict, results: dict):
    """The idle fit needs run order. Prefer an input covering all results from its Run
    line and keep the collector's choice among conflicting turns.
    """
    mode = ((group["run"] or {}).get("Config") or {}).get("SignetMode") or collect.SIGNET_DEFAULT_MODE
    ordered = list(results.values())
    for copy in group.get("copies", []):
        if len(copy) < len(results):
            continue
        order = dict.fromkeys((1, collect.round_of(r), collect.signet_label(r, mode).get("Lib"), r.get("Scenario"))
                              for r in copy)
        if order.keys() == results.keys():
            ordered = [results[k] for k in order]
            break

    # A paste can repeat a section early. Use serials from kept attempts or preflight
    # replies only when every reading has a distinct serial. Keep excluded and stalled
    # slots with their preceding pair.
    serials, seen, last = [], set(), 0
    for rec in ordered:
        clients = (rec.get("Validation") or {}).get("Clients") or []
        key = rec.get("Key") or next((c["Client"]["Key"] for c in clients if isinstance(c, dict)
                                      and isinstance(c.get("Client"), dict) and c["Client"].get("Key")), "")
        match = re.fullmatch(r"\d+/[^/]+/[^/]+/(\d+)(?:#\d+)?", str(key))
        if match:
            last = int(match[1])
            if last in seen:
                return ordered
            seen.add(last)
        elif idle_point(rec):
            return ordered
        serials.append(last)
    return [rec for _, rec in sorted(zip(serials, ordered), key=lambda p: p[0])]


def scenario_info(sid: str, rec: dict | None = None) -> dict:
    known = SCENARIO_BY_ID.get(sid)
    if known:
        return {"id": sid, "label": known[1], "group": known[2], "direction": known[3]}
    label = str((rec or {}).get("Label") or sid)
    group = "Security" if label.startswith("X") else "Core"
    if label.startswith("S") and label[1:].isdigit() and int(label[1:]) >= 9:
        group = "Workloads"
    return {"id": sid, "label": label, "group": group, "direction": (rec or {}).get("Direction") or "Both"}


def scenario_title(sid: str, config: dict | None) -> str:
    known = SCENARIO_BY_ID.get(sid)
    if not known:
        return sid
    template, plain = known[4], known[5]
    if config and any(field for _, field, _, _ in string.Formatter().parse(template)):
        try:
            return template.format_map(config)
        except (KeyError, IndexError, TypeError, ValueError):
            pass
    return plain


def sender_kbps(row: dict, direction: str):
    """Use the sending side's rate above idle or both sides for calls and two-way
    messages. Count negative noise as zero.
    """
    so, co = row.get("SrvOutKBps"), row.get("CliOutKBps")
    so = max(so, 0) if finite(so) else None
    co = max(co, 0) if finite(co) else None
    if direction == "S2C":
        return so
    if direction == "C2S":
        return co
    return so + co if so is not None and co is not None else None


def latency_reasons(rec: dict) -> list[str]:
    """Return each receiver's recorded reason for missing latency."""
    out = []
    server_lat = (rec.get("Server") or {}).get("Latency") or {}
    for res in (server_lat.get("BySender") or {}).values():
        if isinstance(res, dict) and res.get("Unpaired") and res.get("Reason"):
            out.append(str(res["Reason"]))
    for client in rec.get("Clients") or []:
        lat = client.get("Latency") if isinstance(client, dict) else None
        if isinstance(lat, dict) and lat.get("Unpaired") and lat.get("Reason"):
            out.append(str(lat["Reason"]))
    return list(dict.fromkeys(out))


# A frame cost below idle stays negative while the CPU total stops at zero. Flag each
# separately so noise in one cannot disqualify the other.
FRAME_COST_TERMS = {"FrameCost"}


def cpu_noisy(rec: dict) -> tuple:
    """Return noisy terms for server CPU, client CPU and client frame cost separately. A
    negative beyond the idle noise can make work appear free. Show affected readings
    without ranking them.
    """
    def terms(cpu):
        noisy = cpu.get("Noisy") if isinstance(cpu, dict) else None
        return [t for t in noisy.split(",") if t] if isinstance(noisy, str) else []

    def joined(names):
        names = list(dict.fromkeys(names))
        return ",".join(names) if names else None
    srv = terms((rec.get("Server") or {}).get("Cpu"))
    cli = [t for c in rec.get("Clients") or [] if isinstance(c, dict) for t in terms(c.get("Cpu"))]
    return (joined(t for t in srv if t not in FRAME_COST_TERMS), joined(t for t in cli if t not in FRAME_COST_TERMS),
            joined(t for t in cli if t in FRAME_COST_TERMS))


def span_noisy(rec: dict) -> tuple:
    """Split span noise flags as for cpu_noisy. A noisy term contributes zero to the
    total, leaving a lower bound that cannot rank.
    """
    def terms(cpu):
        noisy = cpu.get("Noisy") if isinstance(cpu, dict) else None
        return [t for t in noisy.split(",") if t] if isinstance(noisy, str) else []

    def joined(names):
        names = list(dict.fromkeys(names))
        return ",".join(names) if names else None
    srv = terms((rec.get("Server") or {}).get("SpanCpu"))
    cli = [t for c in rec.get("Clients") or [] if isinstance(c, dict) for t in terms(c.get("SpanCpu"))]
    return (joined(t for t in srv if t not in FRAME_COST_TERMS), joined(t for t in cli if t not in FRAME_COST_TERMS),
            joined(t for t in cli if t in FRAME_COST_TERMS))


def span_frame_floor(rec: dict):
    """Use the largest FrameCostNoiseMs among clients contributing to the mean. Read
    individual SpanCpu records because Summary lacks this floor. Return None without
    usable client readings.
    """
    floors = []
    for c in rec.get("Clients") or []:
        span = c.get("SpanCpu") if isinstance(c, dict) else None
        if (isinstance(span, dict) and finite(span.get("FrameCostMs")) and finite(span.get("FrameCostNoiseMs"))
                and not span.get("Capped") and not span.get("Throttled")):
            floors.append(span["FrameCostNoiseMs"])
    return max(floors) if floors else None


# Match Orchestrator noiseFloor so the server and report detect the same rates above
# idle.
NET_NOISE_SDS = 3
NET_NOISE_MIN_KBPS = 0.5


def state_kbps_floor(rec: dict):
    """Divide the larger of three idle standard deviations and 0.5 KB/s by the player
    count. Both S12 scenarios use this floor for ties. Use BaseSendSd when
    IdleSendSd is absent. Return None without spread or player count.
    """
    net = (rec.get("Server") or {}).get("Net") or {}
    sd = net.get("IdleSendSd") if finite(net.get("IdleSendSd")) else net.get("BaseSendSd")
    players = rec.get("Players")
    if not finite(sd) or not finite(players) or players <= 0:
        return None
    return round(max(NET_NOISE_SDS * sd, NET_NOISE_MIN_KBPS) / players, 3)


def p99_samples(rec: dict, direction: str):
    """The worst client p99 needs enough samples on every client. Use the smallest
    paired count for downloads, pool uploads and take the smaller count for two-way
    traffic. Without client counts, divide by players where possible. Return None
    without counts.
    """
    summary = rec.get("Summary") or {}
    clients = [c for c in rec.get("Clients") or [] if isinstance(c, dict)]

    def server_to_clients(total):
        ns = [c["Latency"]["N"] for c in clients if isinstance(c.get("Latency"), dict) and not c["Latency"].get("Unpaired")
              and finite(c["Latency"].get("P99")) and finite(c["Latency"].get("N"))]
        if ns:
            return min(ns)
        if not finite(total):
            return None
        players = rec.get("Players")
        if not finite(players) or players <= 0:
            players = len(clients) or 1
        return total / players
    if direction == "S2C":
        return server_to_clients(summary.get("LatN"))
    if direction == "C2S":
        return summary.get("LatN") if finite(summary.get("LatN")) else None
    if direction == "Both":
        down, up = server_to_clients(summary.get("LatS2CN")), summary.get("LatC2SN")
        return min(down, up) if down is not None and finite(up) else None
    return None


# Use Config's default when the capture omits BurstSize.
DEFAULT_BURST_SIZE = 1000


def latency_draws(rec: dict, config: dict | None):
    """Events in one burst share a frame and latency. Divide LatN by BurstSize without
    rounding so 29,999 events in groups of 1,000 fall short of 30 draws. Return None
    without a count or outside Burst.
    """
    if rec.get("Scenario") != "Burst":
        return None
    n = (rec.get("Summary") or {}).get("LatN")
    if not finite(n) or n <= 0:
        return None
    size = (config or {}).get("BurstSize")
    if not finite(size) or size <= 0:
        size = DEFAULT_BURST_SIZE
    return n / size


def core_row(rec: dict, run_index: int, config: dict | None = None) -> dict:
    """Add sending traffic, CPU noise flags, client frame floors and latency sample and
    burst counts to one regular round's collector row.
    """
    row = collect.report_row(rec)
    info = scenario_info(rec.get("Scenario"), rec)
    direction = rec.get("Direction") or info["direction"]
    out = {k: v for k, v in row.items()
           if k not in ROW_SKIP and (finite(v) or isinstance(v, str))}
    out["SenderKBps"] = sender_kbps(row, direction)
    # Keep the scenario's common idle rule visible on the pair.
    if any(n.get("IdleRule") == "Baseline" for _, n in collect._net_sides(rec)):
        out["IdleRule"] = "Baseline"
        out.pop("NetIdleWindows", None)
    # Pass bare names so the page can number clients using Baseline alone.
    if out.get("NetIdleFallback"):
        out["NetIdleFallback"] = collect.net_idle_fallback(rec, prefix="")
    for key, noisy in zip(("SrvCpuNoisy", "CliCpuNoisy", "CliFrameCostNoisy"), cpu_noisy(rec)):
        if noisy:
            out[key] = noisy
    for key, noisy in zip(("SrvSpanCpuNoisy", "CliSpanCpuNoisy", "CliSpanFrameCostNoisy"), span_noisy(rec)):
        if noisy and not out.get(key):
            out[key] = noisy
    if finite(out.get("CliSpanFrameCostMs")):
        floor = span_frame_floor(rec)
        if floor is not None:
            out["CliSpanFrameCostNoiseMs"] = floor
    if finite(out.get("StateKBps")):
        floor = state_kbps_floor(rec)
        if floor is not None:
            out["StateKBpsNoise"] = floor
    # Divide crowd traffic by players and use the same noise rule as keyed state.
    players = rec.get("Players")
    if rec.get("Scenario") == "StateCrowd" and finite(out.get("SrvOutKBps")) and finite(players) and players > 0:
        out["StateCrowdKBps"] = round(out["SrvOutKBps"] / players, 3)
        floor = state_kbps_floor(rec)
        if floor is not None:
            out["StateCrowdKBpsNoise"] = floor
    for key, value in list(idle_tick_us(rec).items()) + list(idle_drift(rec).items()):
        out[key] = value
    for key in ("SrvSpanCpuDisturbed", "CliSpanCpuDisturbed"):
        if isinstance(out.get(key), str) and re.match(r"(server|client) floor ", out[key]):
            out[key] += " in every attempt"
    attempts, kept = out.pop("Attempts", None), out.pop("Attempt", None)
    if attempts is not None:
        out["_attempts"] = {"round": rec.get("Round"), "of": attempts, "kept": kept,
                            "still": out.get("SrvSpanCpuDisturbed") or out.get("CliSpanCpuDisturbed"),
                            "tries": [dict({"attempt": a.get("Attempt"), "realm": a.get("Realm"), "msPerSec": a.get("MsPerSec"),
                                            "noise": a.get("NoiseMsPerSec"), "why": a.get("Disturbed")}, **attempt_faults(a))
                                      for a in sorted(rec.get("Attempts") or [], key=lambda a: a.get("Attempt") or 0)]}
    # A mean clock reading belongs to this pair only when every client provides a fresh
    # reading.
    clients = rec.get("Clients")
    if finite(out.get("CliLibFlushP50Us")) and isinstance(clients, list) and any(
            isinstance(c, dict) and not isinstance(c.get("LibClock"), dict) for c in clients):
        out.pop("CliLibFlushP50Us")
    if finite(out.get("LatP99Ms")):
        n = p99_samples(rec, direction)
        if n is not None:
            out["LatP99N"] = n
    if finite(out.get("LatP50Ms")):
        draws = latency_draws(rec, config)
        if draws is not None:
            out["LatDraws"] = draws
    out["_note"] = row.get("Note") or ""
    # An unknown choice of attempt rules out ranking.
    out["_unranked"] = out.pop("Unranked", None)
    out["_invalid"] = bool(row.get("Invalid"))
    out["_unsupported"] = bool(row.get("Unsupported"))
    # Show a missing S12 adapter without a rank.
    out["_notAdapted"] = bool(row.get("NotAdapted"))
    out.pop("NotAdapted", None)
    out["_excluded"] = bool(row.get("Excluded"))
    out.pop("Excluded", None)
    out["_afterStall"] = out.pop("AfterStall", None)
    out["_stall"] = stall_of(rec, row)
    out.pop("Stalled", None)
    # A native memory failure makes the whole run's reading interpreted for this entry.
    out["_interpreted"] = row.get("Interpreted") is True
    out.pop("Interpreted", None)
    out["_missing"] = list(rec.get("Missing") or [])
    # Count discarded turns of this entry in the same round.
    out["_laterTurns"] = rec.get("LaterTurns") or 0
    out["_fromTable"] = bool(rec.get("FromTable"))
    out["_clientOnly"] = bool(rec.get("ClientOnly"))
    out["_run"] = run_index
    out["_direction"] = direction
    why = latency_reasons(rec)
    if why:
        out["LatWhy"] = "; ".join(why)
    return out


def attempt_faults(a: dict) -> dict:
    """Report positive loss, send errors and corrupt payloads for a discarded attempt.
    Sum counters across server and clients when available.
    """
    sides = [a.get("Server") or {}] + list(a.get("Clients") or [])
    out = {"lost": a.get("LossPct"), "sendErrors": sum(s.get("SendErrors") or 0 for s in sides),
           "corrupt": sum(s.get("Corrupt") or 0 for s in sides)}
    return {k: v for k, v in out.items() if finite(v) and v > 0}


def idle_tick_us(rec: dict) -> dict:
    """Use Baseline.Tick.AvgUs to track drift per realm and average clients. Exclude
    ticks with manual flushes because the library's idle work can dominate harness
    time.
    """
    def tick(side):
        base = side.get("Baseline") if isinstance(side, dict) else None
        if not isinstance(base, dict) or (base.get("Flush") or {}).get("Calls"):
            return None
        value = (base.get("Tick") or {}).get("AvgUs")
        return value if finite(value) else None
    out = {}
    server = tick(rec.get("Server"))
    if server is not None:
        out["SrvIdleTickUs"] = server
    clients = rec.get("Clients")
    clients = clients.values() if isinstance(clients, dict) else clients if isinstance(clients, list) else []
    ticks = [t for t in (tick(c) for c in clients) if t is not None]
    if ticks:
        out["CliIdleTickUs"] = round(sum(ticks) / len(ticks), 3)
    return out


def idle_drift(rec: dict) -> dict:
    """Show Still and Alloc microseconds per call, initial heap in KB and its growth.
    Average client readings. These drift measurements never rank.
    """
    def fields(side):
        drift = (side.get("Baseline") or {}).get("Drift") if isinstance(side, dict) else None
        if not isinstance(drift, dict):
            return None
        start, end = drift.get("HeapStartKB"), drift.get("HeapEndKB")
        values = {"IdleStillUs": (drift.get("Still") or {}).get("AvgUs"), "IdleAllocUs": (drift.get("Alloc") or {}).get("AvgUs"),
                  "IdleHeapKB": start, "IdleHeapGrowKB": end - start if finite(start) and finite(end) else None}
        return {k: v for k, v in values.items() if finite(v)}
    out = {f"Srv{k}": v for k, v in (fields(rec.get("Server")) or {}).items()}
    clients = rec.get("Clients")
    clients = clients.values() if isinstance(clients, dict) else clients if isinstance(clients, list) else []
    per = [f for f in (fields(c) for c in clients) if f]
    for k in dict.fromkeys(k for f in per for k in f):
        xs = [f[k] for f in per if k in f]
        out[f"Cli{k}"] = round(sum(xs) / len(xs), 3)
    return out


def loading_of(run) -> str:
    """Return "first" if all entries load before the first pair, otherwise "turn"."""
    run = run if isinstance(run, dict) else {}
    loading = run.get("Loading") if isinstance(run.get("Loading"), dict) else {}
    mode = loading.get("Mode") or (run.get("RunInfo") or {}).get("Loading")
    return "first" if mode == "first" else "turn"


def copies_of(order: list) -> dict | None:
    """Count variants loaded before and after the ranked Signet copy. Later loads run
    callbacks first. Return None without variants.
    """
    if "Signet" not in order:
        return None
    at = order.index("Signet")
    ahead, behind = (sum(n.startswith("Signet") for n in part) for part in (order[at + 1:], order[:at]))
    return {"ahead": ahead, "behind": behind} if ahead or behind else None


def limits_of(rec: dict, run_relax):
    relax = rec.get("RelaxLimits")
    if relax is None:
        relax = run_relax
    return "shipped" if relax is False else "raised" if relax is True else "not recorded"


def final_normal_after(rec: dict, row: dict):
    """Count normal deliveries from the attacker after any reset or wait. For X5 take
    the lowest count across variants. Return the count or None and the number needing
    recovery.
    """
    variants = (rec.get("Security") or {}).get("Variants") or []
    finals, resets = [], 0
    for v in variants:
        if not isinstance(v, dict):
            continue
        final = v.get("NormalAfterReset") if finite(v.get("NormalAfterReset")) else v.get("NormalAfter")
        if finite(v.get("NormalAfterReset")):
            resets += 1
        if finite(final):
            finals.append(final)
    if finals:
        return min(finals), resets
    final = row.get("NormalAfterReset") if finite(row.get("NormalAfterReset")) else row.get("NormalAfter")
    return (final if finite(final) else None), 0


def frame_times(rec: dict, row: dict) -> dict:
    """Index X5 server frame p99 by variant and route. Under None use the round reading
    or the largest variant p99 if absent.
    """
    out = {}
    for v in (rec.get("Security") or {}).get("Variants") or []:
        if isinstance(v, dict) and finite(v.get("SrvFrameP99Ms")):
            out[(v.get("Variant"), v.get("Route"))] = v["SrvFrameP99Ms"]
    if finite(row.get("SrvFrameP99Ms")):
        out[None] = row["SrvFrameP99Ms"]
    elif out:
        out[None] = max(out.values())
    return out


def plain_frames(sec_rounds: dict) -> dict:
    """Find the median p99 across plain remote libraries after taking each library's
    median across measured rounds. Group by test, limits, run and attack. Keep the
    contributing names and the median across runs as a fallback for missing
    references.
    """
    per_lib: dict = defaultdict(lambda: defaultdict(list))
    for (lib, sid, limits), rounds in sec_rounds.items():
        if lib not in PLAIN_REMOTE:
            continue
        for r in rounds:
            if r.get("DeliveredBefore") != "no":
                for key, ms in r["_frames"].items():
                    per_lib[(sid, limits, r["_run"], lib)][key].append(ms)
    by_run: dict = defaultdict(lambda: defaultdict(list))
    source: dict = defaultdict(set)
    for (sid, limits, run, lib), frames in per_lib.items():
        source[(sid, limits)].add(lib)
        for key, values in frames.items():
            by_run[(sid, limits, run)][key].append(statistics.median(values))
    run_refs = {where: {key: statistics.median(v) for key, v in frames.items()} for where, frames in by_run.items()}
    pooled: dict = defaultdict(lambda: defaultdict(list))
    for (sid, limits, _), frames in run_refs.items():
        for key, ms in frames.items():
            pooled[(sid, limits)][key].append(ms)
    any_refs = {where: {key: statistics.median(v) for key, v in frames.items()} for where, frames in pooled.items()}
    return {"run": run_refs, "any": any_refs, "from": source}


def frame_over_plain(sid: str, limits: str, rounds: list[dict], plain: dict):
    """Subtract matching plain remote p99 from each round. Prefer the same run and flag
    other hosts. For X5 take the largest median gap across variant and route pairs so
    an expensive engine call cannot hide another stall.
    Use the worst plain frame for an unmatched variant. Rounds without variants use
    worst frames directly. Without any reference return None so the page compares
    against zero.
    """
    gaps: dict = defaultdict(list)
    bare, away = False, False
    for r in rounds:
        frames = r["_frames"]
        own = plain["run"].get((sid, limits, r["_run"]), {})
        ref = {**plain["any"].get((sid, limits), {}), **own}
        if not frames or not ref:
            continue
        for key, ms in frames.items():
            at = key if key in ref else None
            gaps[key].append(ms - ref[at])
            away = away or at not in own
        bare = bare or len(frames) == 1
    if not bare:
        gaps.pop(None, None)
    return (round(max(statistics.median(v) for v in gaps.values()), 3) if gaps else None), away


def security_fields(rec: dict, run_index: int, run_relax) -> dict:
    row = collect.security_row(rec)
    out = {k: v for k, v in row.items() if k not in ROW_SKIP and (finite(v) or isinstance(v, str))}
    final, resets = final_normal_after(rec, row)
    if final is not None:
        out["FinalNormalAfter"] = final
    if resets:
        out["ResetVariants"] = resets
    frames = frame_times(rec, row)
    if None in frames:
        out["SrvFrameP99Ms"] = frames[None] # largest variant p99 if absent
    out["_frames"] = frames
    out["_note"] = row.get("Note") or ""
    out["_unranked"] = out.pop("Unranked", None)
    out["_unsupported"] = rec.get("Supported") is False
    out["_excluded"] = rec.get("Excluded") is True
    out["_afterStall"] = collect.after_stall(rec)
    out["_stall"] = stall_of(rec, row)
    out.pop("Stalled", None)
    out["_missing"] = list(rec.get("Missing") or [])
    out["_laterTurns"] = rec.get("LaterTurns") or 0
    out["_run"] = run_index
    out["_limits"] = limits_of(rec, run_relax)
    return out


def _to_baseline(net: dict) -> float:
    """Subtract Baseline alone and preserve Idle fields for notes. Return the send rate
    shift or zero if already adjusted.
    """
    if net.get("IdleRule") == "Baseline":
        return 0.0
    secs = net.get("MeasureSeconds") if net.get("MeasureOnly") else net.get("Seconds")
    shift = 0.0
    for way in ("Send", "Recv"):
        idle, base = net.get(f"Idle{way}KBps"), net.get(f"Base{way}KBps")
        if not (finite(idle) and finite(base)):
            continue
        if finite(net.get(f"{way}KBps")):
            net[f"{way}KBps"] = round(net[f"{way}KBps"] + idle - base, 3)
        if finite(net.get(f"{way}KB")) and finite(secs):
            net[f"{way}KB"] = round(net[f"{way}KB"] + (idle - base) * secs, 3)
        if way == "Send":
            shift = idle - base
    net["IdleRule"] = "Baseline"
    return shift


def one_idle_rule(records: list[dict]) -> dict:
    """Mixed idle rules could give one sender an advantage. If any scenario mixes single
    and double idle windows, put all its entries on Baseline alone. Adjust integrated
    traffic, rates and summary fields. Return counts by scenario.
    """
    by = defaultdict(list)
    for rec in records:
        if rec.get("Type") != "Result" or rec.get("Supported") is False or not isinstance(rec.get("Server"), dict):
            continue
        direction = rec.get("Direction") or collect.DIRECTIONS.get(rec.get("Scenario"))
        if direction not in ("S2C", "C2S", "Both"):
            continue
        clients = [c.get("Net") for c in rec.get("Clients") or [] if isinstance(c, dict) and isinstance(c.get("Net"), dict)]
        server = rec["Server"].get("Net") if isinstance(rec["Server"].get("Net"), dict) else None
        sending = ([server] if direction != "C2S" else []) + (clients if direction != "S2C" else [])
        if sending and all(n is not None for n in sending):
            by[rec.get("Scenario")].append((rec, server, clients, all(finite(n.get("IdleSendKBps")) for n in sending)))
    moved = {}
    for scen, entries in by.items():
        if all(e[3] for e in entries) or not any(e[3] for e in entries):
            continue
        for rec, server, clients, _ in entries:
            summary = rec.get("Summary") if isinstance(rec.get("Summary"), dict) else {}
            if server is not None and finite(server.get("IdleSendKBps")):
                shift = _to_baseline(server)
                if finite(summary.get("SrvOutKBps")):
                    summary["SrvOutKBps"] = round(summary["SrvOutKBps"] + shift, 3)
                # Divide keyed traffic by players to compare one client's share.
                if finite(summary.get("StateKBps")) and clients:
                    summary["StateKBps"] = round(summary["StateKBps"] + shift / len(clients), 3)
            shifts = [_to_baseline(n) for n in clients if finite(n.get("IdleSendKBps"))]
            if shifts and finite(summary.get("CliOutKBps")):
                summary["CliOutKBps"] = round(summary["CliOutKBps"] + sum(shifts) / len(clients), 3)
            moved[scen] = moved.get(scen, 0) + 1
    return moved


# Bandwidth ties must allow at least the observed scatter between rounds.
SCATTER_METRICS = ("SenderBytesPerMsg",)
SCATTER_MIN = 5


def round_scatter(pair_rounds: dict, ranked) -> dict:
    """Require SCATTER_MIN ranked libraries with two loss-free rounds each. Take twice
    the standard deviation of relative gaps divided by sqrt(2). The page uses the
    larger of this spread and the plain remote spread.
    """
    out = {}
    for key in SCATTER_METRICS:
        gaps = defaultdict(list)
        for (lib, sid), rounds in pair_rounds.items():
            vals = [r[key] for r in rounds if r.get("status", "ok") == "ok" and finite(r.get(key)) and r[key] > 0
                    and not (finite(r.get("LossPct")) and r["LossPct"] > 0)]
            if ranked(lib) and len(rounds) == 2 and len(vals) == 2:
                gaps[sid].append((vals[1] - vals[0]) / ((vals[0] + vals[1]) / 2))
        scatter = {sid: round(2 * statistics.stdev(d) / math.sqrt(2), 3) for sid, d in gaps.items() if len(d) >= SCATTER_MIN}
        if scatter:
            out[key] = scatter
    return out


# Use within-run scatter in these metrics to estimate ranges of possible places.
RESIDUAL_METRICS = ("SenderBytesPerMsg", "SrvSpanCpuMsPerSec", "CliSpanCpuMsPerSec", "LatP50Ms", "LatP99Ms")


def round_residuals(pair_rounds: dict, idle_points: list[dict], ranked) -> dict:
    """Estimate each round's deviation from its library mean after removing the field's
    median movement. Require SCATTER_MIN libraries and omit loss or unsettled
    readings.
    Scale bytes and CPU by the greater of the reading and the field median. Keep
    latency and idle costs in their own units because idle costs can be negative.
    """
    cells: dict = defaultdict(dict)
    for (lib, sid), rounds in pair_rounds.items():
        for key in RESIDUAL_METRICS:
            cells[key, sid][lib] = {(r["_run"], r["_round"]): r[key] for r in rounds if finite(r.get(key)) and not
                                    (r["_invalid"] or r.get("LossPct") or r.get(key.replace("MsPerSec", "Disturbed") if "Cpu" in key else ""))}
    for turn in dict.fromkeys((p["run"], p["round"]) for p in idle_points):
        for row in idle_rows([p for p in idle_points if (p["run"], p["round"]) == turn]):
            for key in RESIDUAL_METRICS:
                if finite(row.get(key)):
                    cells[key, "Idle"].setdefault(row["lib"], {})[turn] = row[key]
    out: dict = {}
    for (key, sid), libs in cells.items():
        libs = {lib: v for lib, v in libs.items() if ranked(lib) and len(v) > 1 and len({run for run, _ in v}) == 1}
        if len(libs) < SCATTER_MIN:
            continue
        means = {lib: statistics.mean(v.values()) for lib, v in libs.items()}
        level = None if key.startswith("Lat") or sid == "Idle" else statistics.median(means.values())
        # Express common movement relative to each library's own reading regardless of
        # residual units.
        moved = {lib: {turn: (x - means[lib]) / (1 if level is None else means[lib] or 1) for turn, x in v.items()}
                 for lib, v in libs.items()}
        shift = {turn: statistics.median(v[turn] for v in moved.values() if turn in v) for turn in {t for v in moved.values() for t in v}}
        u = [(x - means[lib] - shift[turn] * (1 if level is None else means[lib]))
             / (1 if level is None else max(means[lib], level) or 1) * math.sqrt(len(v) / (len(v) - 1))
             for lib, v in libs.items() for turn, x in v.items()]
        out.setdefault(key, {})[sid] = {"u": [round(x, 4) for x in sorted(u)], "level": level if level is None else round(level, 3)}
    return out


# A median must never hide message loss or a failed state sync in any round.
WORST_ROUND = ("LossPct", "StateIncorrect", "StateUnconverged", "StateStarved", "StateRegressions")


def median_merge(rounds: list[dict]) -> dict:
    """Merge by field median except for worst-round failures. Omit convergence time if
    any round never converges.
    """
    out: dict = {}
    keys = list(dict.fromkeys(k for r in rounds for k in r if not k.startswith("_")))
    for k in keys:
        nums = [r[k] for r in rounds if finite(r.get(k))]
        if nums and k in WORST_ROUND:
            out[k] = max(nums)
        elif nums:
            out[k] = nums[0] if len(nums) == 1 else statistics.median(nums)
        else:
            texts = [str(r[k]) for r in rounds if isinstance(r.get(k), str) and r.get(k) != ""]
            if texts:
                out[k] = "; ".join(dict.fromkeys(texts))
    if out.get("StateUnconverged"):
        out.pop("StateConvergeMs", None)
    return out


def undisturbed(rounds: list[dict]) -> list[dict]:
    """Where a realm has a settled round, exclude that realm's disturbed readings from
    the median. A missing value cannot establish a settled round. If none settles,
    retain the readings and their mark.
    """
    out = rounds
    for prefix in ("SrvSpanCpu", "CliSpanCpu"):
        flag = prefix + "Disturbed"
        if any(r.get(flag) for r in out) and any(finite(r.get(prefix + "MsPerSec")) and not r.get(flag) for r in out):
            out = [{k: v for k, v in r.items() if not k.startswith(prefix)} if r.get(flag) else r for r in out]
    return out


def strictest(rounds: list[dict]):
    """Combine enabled retry rules using the smallest Abs and Rel and the union of each
    realm's cells. Return None without an enabled rule.
    """
    sets = [r["_remeasure"] for r in rounds if isinstance(r.get("_remeasure"), dict)
            and finite(r["_remeasure"].get("Max")) and r["_remeasure"]["Max"] >= 1]
    if not sets:
        return None
    cells: dict = {}
    for x in sets:
        for realm, ids in (x.get("Cells") or {}).items():
            cells.setdefault(realm, set()).update(ids)
    return {"Abs": min(x.get("Abs") or 0 for x in sets), "Rel": min(x.get("Rel") or 0 for x in sets), "Cells": cells}


def exact(v) -> Decimal:
    """Recover the shortest decimal that reads back as the captured float."""
    return Decimal(repr(float(v)))


def above(a: Decimal, b: Decimal) -> tuple[str, str]:
    """Start with three decimal places and increase to at most 30 until the larger value
    displays as larger.
    """
    places = 3
    while places < 30 and format(a, f".{places}f") == format(b, f".{places}f"):
        places += 1
    return format(a, f".{places}f"), format(b, f".{places}f")


def settle_rounds(out: dict, rounds: list[dict]) -> None:
    """Test merged bracket readings against the strictest enabled retry rule. The floor
    must cover at least the median absolute deviation. Compare exact captured decimals
    so a reading on the threshold passes.
    """
    if len(rounds) < 2:
        return
    for prefix, realm in (("SrvSpanCpu", "Server"), ("CliSpanCpu", "Client")):
        read = [r for r in rounds if finite(r.get(prefix + "MsPerSec"))]
        if len(read) < 2 or out.get(prefix + "Disturbed"):
            continue
        if not finite(out.get(prefix + "NoiseMsPerSec")):
            continue
        # Compute the median floor in decimal too so 1.1 and 1.3 give exactly 1.2.
        floor = statistics.median(exact(r[prefix + "NoiseMsPerSec"]) for r in rounds if finite(r.get(prefix + "NoiseMsPerSec")))
        # With two readings the median absolute deviation is half their gap.
        vals = [exact(r[prefix + "MsPerSec"]) for r in read]
        mid = statistics.median(vals)
        floor = max(floor, statistics.median(abs(v - mid) for v in vals))
        out[prefix + "NoiseMsPerSec"] = float(floor)
        settings = strictest(read)
        if not (settings and out.get(prefix + "Method") == "bracket"
                and out.get("scen") in settings["Cells"].get(realm, ())):
            continue
        total = out[prefix + "MsPerSec"]
        median = statistics.median(exact(r[prefix + "MsPerSec"]) for r in read)
        limit = max(exact(settings["Abs"]), exact(settings["Rel"]) * max(median, Decimal(0)))
        if floor > limit:
            side = "server" if realm == "Server" else "client"
            shown, bound = above(floor, limit)
            out[prefix + "Disturbed"] = f"the rounds' median: {side} floor {shown} > {bound} ms/s (total {total:.3f})"


def one_method(rounds: list[dict]) -> tuple[list[dict], dict]:
    """Keep one CPU method per realm. If bracket and span rounds mix, omit span readings
    for that realm. Return the rounds and counts omitted by realm.
    """
    out, left = rounds, {}
    for prefix, realm in (("SrvSpanCpu", "Server"), ("CliSpanCpu", "Client")):
        read = [r for r in out if finite(r.get(prefix + "MsPerSec"))]
        if any(r.get(prefix + "Method") == "bracket" for r in read):
            other = [r for r in read if r.get(prefix + "Method") != "bracket"]
            if other:
                left[realm] = len(other)
                out = [{k: v for k, v in r.items() if not k.startswith(prefix)} if any(r is o for o in other) else r
                       for r in out]
    return out, left


def client_methods(rec: dict) -> list[str]:
    """List methods for clients reporting a span CPU total."""
    clients = rec.get("Clients")
    clients = clients.values() if isinstance(clients, dict) else clients if isinstance(clients, list) else []
    return sorted({str(c["SpanCpu"].get("Method")) for c in clients if isinstance(c, dict) and isinstance(c.get("SpanCpu"), dict)
                   and finite(c["SpanCpu"].get("MsPerSec"))})


def merge_pair(lib: str, sid: str, rounds: list[dict]) -> dict:
    # Prefer merged server results to client lines and full records to rounded table
    # rows across inputs.
    use = [r for r in rounds if not r["_clientOnly"]] or rounds
    use = [r for r in use if not r["_fromTable"]] or use
    supported = [r for r in use if not r["_unsupported"]]
    chosen, left_out = one_method(supported or use)
    merged = undisturbed(chosen)
    out = median_merge(merged)
    # A flush clock is fresh only if every round supplies a fresh reading.
    for side in ("Srv", "Cli"):
        if not all(finite(r.get(side + "LibFlushP50Us")) for r in merged):
            out.pop(side + "LibFlushP50Us", None)
    # Count bursts across all rounds contributing to the median.
    draws = [r["LatDraws"] for r in (supported or use) if finite(r.get("LatDraws")) and finite(r.get("LatP50Ms"))]
    if draws:
        out["LatDraws"] = sum(draws)
    if not supported:
        status = "unsupported"
    elif any(r["_invalid"] for r in supported):
        status = "failed"
    else:
        status = "ok"
    # Multiple client lines need a merged server result. An unknown choice of attempt
    # also rules out ranking the pair.
    unranked = [r["_unranked"] for r in use if r.get("_unranked")]
    rounds_of = {(r["_run"], r.get("_round")) for r in use}
    if all(r["_clientOnly"] for r in use) and len(rounds_of) < len(use):
        unranked.append("the capture holds several clients' lines of a round and not the server's Result, which merges them")
    if unranked and status == "ok":
        status = "failed"
        out["unranked"] = "; ".join(dict.fromkeys(unranked))
    out.update(lib=lib, scen=sid, status=status, rounds=len(rounds_of) if out.get("unranked") else len(use),
               runs=sorted({r["_run"] for r in use}),
               note="; ".join(dict.fromkeys(n for r in use for n in r["_note"].split("; ") if n)),
               fromTable=any(r["_fromTable"] for r in use), clientOnly=any(r["_clientOnly"] for r in use))
    settle_rounds(out, merged)
    if left_out:
        out["otherMethod"] = left_out
    # Compare rounds only within one run. Keep total, floor and retry status for the
    # ranked realm. Leave a gap for unsettled rounds or a different method.
    settings = use[0].get("_remeasure") if len(use) > 1 else None
    realm = next((rl for rl, ids in (settings.get("Cells") or {}).items() if sid in ids), None) if isinstance(settings, dict) else None
    if realm and len({r["_run"] for r in use}) == 1 and status == "ok":
        p = "SrvSpanCpu" if realm == "Server" else "CliSpanCpu"
        ordered = sorted(chosen, key=lambda r: (r["_run"], r.get("_round") or 0))
        # Preserve original round numbers for the comparison.
        out["roundCpu"] = {"realm": realm, "numbers": [r.get("_round") or 0 for r in ordered], "rounds": [
            None if r.get(p + "Disturbed") or not finite(r.get(p + "MsPerSec")) else
            [r[p + "MsPerSec"], r.get(p + "NoiseMsPerSec"), bool(r.get("_attempts") and (r["_attempts"].get("kept") or 1) > 1)]
            for r in ordered]}
    missing = list(dict.fromkeys(m for r in use for m in r["_missing"]))
    if missing:
        out["missing"] = missing
    later_turns = sum(r.get("_laterTurns") or 0 for r in rounds)
    if later_turns:
        out["laterTurns"] = later_turns
    if status == "unsupported" and any(r.get("_excluded") for r in use):
        out["excluded"] = True
    elif status == "unsupported" and any(r.get("_notAdapted") for r in use):
        out["notAdapted"] = True
    if status == "failed":
        out["failedRounds"] = sum(1 for r in supported if r["_invalid"])
    # Distinguish retries from runs that enable them but need none.
    tried = sorted((r["_attempts"] for r in use if r.get("_attempts")), key=lambda t: t["round"] or 0)
    if tried:
        out["remeasured"] = True
        # Count only rounds that report whether a reading settled.
        out["roundsTried"] = len(tried)
        again = [t for t in tried if t["of"] > 1]
        if again:
            out["attempts"] = again
        # Credit a different run for a settled reading only when no run contains both
        # outcomes.
        still = {r["_run"] for r in use if r.get("_attempts") and r["_attempts"]["still"]}
        if still and status == "ok" and not (out.get("SrvSpanCpuDisturbed") or out.get("CliSpanCpuDisturbed")):
            settled = {r["_run"] for r in use if not (r.get("SrvSpanCpuDisturbed") or r.get("CliSpanCpuDisturbed"))}
            if not settled & still:
                out["settledByRun"] = True
    stall_fields(out, supported)
    after_stall_field(out, supported)
    # One interpreted round puts interpreted code in the median. Omit CPU and send
    # ranks.
    interpreted = sorted({r["_run"] for r in use if r.get("_interpreted")})
    if interpreted:
        out.update(interpreted=collect.INTERPRETED_NOTE, interpretedRuns=interpreted)
    return out


# RbxNet connects Stepped on the server even without middleware, so only its clients
# qualify as idle references.
IDLE_FLOOR_REFS = ("RemoteEvent", "Comm", "Remo", "RbxNet")
IDLE_FLOOR_TEXT = ("estimated from RemoteEvent, Comm and Remo, plus RbxNet on clients only,"
                   " by their place in the run's round, held level before their first pair and after their last")


def idle_level(side: dict, speed=None) -> tuple:
    """Average LibMs divided by ResN over idle windows to avoid the microsecond rounding
    of BracketIdleMs. Adjust to the round's median speed within SPEED_CAP when
    possible. Return ms per frame and manual flush ms/s separately because the tick
    flushes outside the bracket.
    """
    span = side.get("SpanCpu") or {}
    sums = [w.get("Sums") or {} for w in (side.get("Baseline"), side.get("Quiet")) if isinstance(w, dict)]
    means = [s["LibMs"] / s["ResN"] for s in sums if finite(s.get("LibMs")) and finite(s.get("ResN")) and s["ResN"] > 0]
    parts = collect.idle_parts(side)
    if finite(speed) and means and len(parts) == len(means):
        means = [lib * collect.speed_factor(speed, lib + rest) for lib, rest in parts]
    level = statistics.mean(means) if means else span["BracketIdleMs"]
    rates = [w["Flush"]["TotalMs"] / w["Seconds"] for w in (side.get("Baseline"), side.get("Quiet"))
             if isinstance(w, dict) and isinstance(w.get("Flush"), dict) and finite(w["Flush"].get("TotalMs"))
             and finite(w.get("Seconds")) and w["Seconds"] > 0]
    return level, statistics.mean(rates) if rates else 0.0


def idle_point(rec: dict, speeds: dict | None = None) -> dict:
    """For realms using bracket totals, collect idle ms per frame, FPS and manual flush
    ms/s. Use each client's round speed before averaging clients.
    """
    out = {}
    speeds = speeds or {}
    server = rec.get("Server") if isinstance(rec.get("Server"), dict) else {}
    span = server.get("SpanCpu") or {}
    if span.get("Method") == "bracket" and finite(span.get("BracketIdleMs")) and finite(span.get("SpanFramesPerSec")):
        level, flush = idle_level(server, speeds.get(("Srv", server.get("Name"))))
        out["Srv"] = (level, span["SpanFramesPerSec"], flush)
    clients = rec.get("Clients")
    clients = clients.values() if isinstance(clients, dict) else clients if isinstance(clients, list) else []
    cli = [c for c in clients if isinstance(c, dict) and isinstance(c.get("SpanCpu"), dict)
           and c["SpanCpu"].get("Method") == "bracket" and finite(c["SpanCpu"].get("BracketIdleMs"))
           and finite(c["SpanCpu"].get("SpanFramesPerSec"))]
    if cli:
        levels = [idle_level(c, speeds.get(("Cli", c.get("Name")))) for c in cli]
        out["Cli"] = (statistics.mean(lv for lv, _ in levels),
                      statistics.mean(c["SpanCpu"]["SpanFramesPerSec"] for c in cli), statistics.mean(fl for _, fl in levels))
    return out


def idle_rows(points: list[dict]) -> list[dict]:
    """A bracket subtracts the library's own idle work. Recover that cost above the
    harness by fitting a least-squares line to callback-free entries by position in
    each run, round and realm. Require two distinct positions and hold the line flat
    beyond them.
    Multiply the excess ms per frame by FPS and add idle manual flush ms/s. Use the
    library's median across pairs. The floor uses three residual deviations times FPS
    times sqrt(1 / library pairs + 1 / reference pairs).
    """
    refs: dict = defaultdict(list)
    for p in points:
        if p["lib"] in IDLE_FLOOR_REFS:
            for side in ("Srv", "Cli"):
                if p.get(side) and not (side == "Srv" and p["lib"] == "RbxNet"):
                    refs[(p["run"], p["round"], side)].append((p["pos"], p[side][0]))
    lines = {}
    for key, pts in refs.items():
        xs = [x for x, _ in pts]
        if len(pts) < 2 or len(set(xs)) < 2:
            continue
        mx, my = statistics.mean(xs), statistics.mean(y for _, y in pts)
        slope = sum((x - mx) * (y - my) for x, y in pts) / sum((x - mx) ** 2 for x in xs)
        res = [y - (my + slope * (x - mx)) for x, y in pts]
        sd = math.sqrt(sum(r * r for r in res) / (len(pts) - 2)) if len(pts) > 2 else 0.0
        lines[key] = (mx, my, slope, sd, len(pts), min(xs), max(xs))
    per: dict = defaultdict(lambda: {"Srv": [], "Cli": [], "runs": set(), "rounds": set()})
    for p in points:
        for side in ("Srv", "Cli"):
            line = lines.get((p["run"], p["round"], side))
            if p.get(side) and line:
                mx, my, slope, sd, n, first, last = line
                level, fps, flush = p[side]
                entry = per[p["lib"]]
                at = min(max(p["pos"], first), last)
                entry[side].append(((level - (my + slope * (at - mx))) * fps + flush, sd * fps, n))
                entry["runs"].add(p["run"])
                entry["rounds"].add((p["run"], p["round"]))
    rows = []
    for lib, entry in sorted(per.items()):
        row = {"lib": lib, "scen": "Idle", "status": "ok", "rounds": len(entry["rounds"]), "runs": sorted(entry["runs"]),
               "IdleFloor": IDLE_FLOOR_TEXT}
        for side in ("Srv", "Cli"):
            vals = entry[side]
            if not vals:
                continue
            se = statistics.median(sd * math.sqrt(1 / len(vals) + 1 / n) for _, sd, n in vals)
            row.update({side + "SpanCpuMsPerSec": round(statistics.median(v for v, _, _ in vals), 3),
                        side + "SpanCpuNoiseMsPerSec": round(3 * se, 3), side + "SpanCpuMethod": "bracket",
                        side + "IdlePairs": len(vals)})
        rows.append(row)
    return rows


def merge_security(lib: str, sid: str, limits: str, rounds: list[dict], plain: dict) -> dict:
    supported = [r for r in rounds if not r["_unsupported"]]
    # A client blocked before the test cannot measure the attack. Prefer rounds with
    # working delivery.
    measured = [r for r in supported if r.get("DeliveredBefore") != "no"] or supported
    out = median_merge(measured or rounds)
    over, away = frame_over_plain(sid, limits, measured, plain)
    if over is not None:
        out["FrameOverPlainMs"] = over
    if away:
        out["plainAway"] = True
    notes = [n for r in rounds for n in r["_note"].split("; ") if n]
    if len(measured) < len(supported):
        notes.append(f"{len(supported) - len(measured)} of {len(supported)} rounds not measured (the client was "
                     "already not delivered before the test)")
    out.update(lib=lib, scen=sid, limits=limits, rounds=len(rounds), runs=sorted({r["_run"] for r in rounds}),
               status="ok" if supported else "unsupported", note="; ".join(dict.fromkeys(notes)))
    missing = list(dict.fromkeys(m for r in rounds for m in r["_missing"]))
    if missing:
        out["missing"] = missing
    later_turns = sum(r["_laterTurns"] for r in rounds)
    if later_turns:
        out["laterTurns"] = later_turns
    if not supported and any(r.get("_excluded") for r in rounds):
        out["excluded"] = True
    # Stalls also disqualify security results.
    if stall_fields(out, supported):
        out["status"] = "failed"
    # Conflicting results without a known first turn cannot rank.
    unranked = [r["_unranked"] for r in rounds if r.get("_unranked")]
    if unranked and out["status"] == "ok":
        out.update(status="failed", unranked="; ".join(dict.fromkeys(unranked)))
    after_stall_field(out, supported)
    return out


def after_stall_field(out: dict, rounds: list[dict]) -> None:
    """List stalls preceding any merged round."""
    after = list(dict.fromkeys(r["_afterStall"] for r in rounds if r.get("_afterStall")))
    if after:
        out["afterStall"] = "; ".join(after)


def stall_of(rec: dict, row: dict):
    """Return the stall status, note and recovery flag or None. Distinguish the stalled
    pair from tests it prevents.
    """
    kind = collect.stall_state(rec)
    if not kind:
        return None
    word = "stalled the server" if kind == "stalled" else "not run: stalled"
    note = next((n for n in str(row.get("Note") or "").split("; ") if n.startswith(word)), None)
    went_on = bool((rec.get("RunInfo") or {}).get("Stalls")) or (rec.get("Stalled") or {}).get("Recovered") is True
    return (kind, note or ("stalled the server" if kind == "stalled" else "not run: stalled the server"), went_on)


def stall_fields(out: dict, rounds: list[dict]) -> bool:
    """A stalled round takes precedence over a skipped one. Keep the guard's own note as
    the failure reason.
    """
    stalls = [r["_stall"] for r in rounds if r.get("_stall")]
    if not stalls:
        return False
    kind, note, went_on = next((s for s in stalls if s[0] == "stalled"), stalls[0])
    out.update(stall=kind, stallNote=note)
    if went_on:
        out["stallWentOn"] = True
    return True


# Runs -------------------------------------------------------------------------

def setup_label(studio) -> str | None:
    if studio is True:
        return "Studio"
    if studio is False:
        return "Roblox server (Team Test or live)"
    return None


def common(values):
    vals = [v for v in values if v is not None]
    if not vals:
        return None
    return vals[0] if all(v == vals[0] for v in vals) else "mixed"


def probe_meta(probe, names: dict[str, str] | None = None) -> dict | None:
    """Summarise StatsProbe by realm. Include HeartbeatTime coverage of both signals and
    deferred work, counters, calibration burn and response, readable items, common read
    errors and the cap. Number clients by name.
    """
    if not isinstance(probe, dict):
        return None

    def realm(p):
        if not isinstance(p, dict):
            return None
        covers = p.get("HeartbeatCovers")
        signal = p.get("TickSignal") or "Heartbeat"

        def entry(name):
            e = covers.get(name) if isinstance(covers, dict) else None
            return e if isinstance(e, dict) else {}

        def covered(name):
            return entry(name).get("Covered")
        other = "PostSimulation" if signal == "Heartbeat" else "Heartbeat"
        errors = p.get("ItemErrors") if isinstance(p.get("ItemErrors"), dict) else {}
        top = max(errors.items(), key=lambda kv: kv[1]) if errors else None
        out = {"readable": isinstance(covers, dict), "signal": signal, "tick": covered(signal), "other": covered(other),
               "deferred": covered("Deferred"), "items": p.get("ItemsReadable"),
               "sources": [str(x) for x in (p.get("CpuSources") or [])]}
        # Only the probe table needs detailed calibration and item readings.
        if isinstance(covers, dict):
            out["burnMs"] = covers.get("BurnMs") if finite(covers.get("BurnMs")) else None
            out["deltas"] = {name: entry(name).get("DeltaMs") for name in ("Heartbeat", "PostSimulation", "Deferred")
                             if finite(entry(name).get("DeltaMs"))}
        if finite(p.get("ItemsSeen")):
            out["itemsSeen"] = p["ItemsSeen"]
        if top:
            out["itemError"] = str(top[0])[:160]
        if finite(p.get("FramerateCap")):
            out["framerateCap"] = p["FramerateCap"]
        if p.get("Error"):
            out["error"] = str(p["Error"])[:160]
        return out
    clients = probe.get("Clients") if isinstance(probe.get("Clients"), dict) else {}
    names = names or {}
    numbered = {}
    for i, (name, c) in enumerate(sorted(clients.items()), 1):
        number = names.get(str(name), f"client {i}").removeprefix("client ")
        numbered[number] = realm(c)
    return {"server": realm(probe.get("Server")),
            "clients": dict(sorted(numbered.items(), key=lambda kv: (len(kv[0]), kv[0])))}


def span_probe_meta(probe, names: dict[str, str] | None = None) -> dict | None:
    """Show each realm's idle span, calibration duration and ms per 2 ms burn. Coverage
    requires every repeat within 0.75 to 1.25 times the burn at each required frame
    position. Number clients as in probe_meta.
    """
    if not isinstance(probe, dict):
        return None

    def realm(p):
        if not isinstance(p, dict):
            return None
        out = {"complete": p.get("Complete") is True}
        if p.get("Error"):
            out["error"] = str(p["Error"])[:160]
        for src, dst in (("BurnMs", "burnMs"), ("Repeats", "repeats"), ("Pairs", "pairs"), ("IdleSpanMs", "idleSpanMs"),
                         ("Seconds", "seconds"), ("CloseDepth", "closeDepth")):
            if finite(p.get(src)):
                out[dst] = p[src]
        band = p.get("Band")
        if isinstance(band, list) and len(band) == 2 and all(finite(x) for x in band):
            out["band"] = band
        if isinstance(p.get("Missing"), str):
            out["missing"] = p["Missing"]
        if isinstance(p.get("TickSignal"), str):
            out["signal"] = p["TickSignal"]
        if isinstance(p.get("BracketComplete"), bool):
            out["bracket"] = {"complete": p["BracketComplete"]}
            for src, dst in (("BracketMissing", "missing"), ("BracketWhy", "why"), ("BracketZones", "zones")):
                if isinstance(p.get(src), str):
                    out["bracket"][dst] = p[src][:200]
        positions = p.get("Positions") if isinstance(p.get("Positions"), dict) else {}
        out["positions"] = {}
        for name, _ in collect.SPAN_POSITIONS:
            e = positions.get(name)
            if not isinstance(e, dict):
                continue
            entry = {"covered": e.get("Covered") if isinstance(e.get("Covered"), bool) else None,
                     "readings": [x if finite(x) else None for x in (e.get("ReadingsMs") or [])]}
            if e.get("Why"):
                entry["why"] = str(e["Why"])[:160]
            if isinstance(e.get("BracketReadingsMs"), list):
                entry["bracketReadings"] = [x if finite(x) else None for x in e["BracketReadingsMs"]]
                entry["bracketCovered"] = e.get("BracketCovered") if isinstance(e.get("BracketCovered"), bool) else None
            # The middle zone is tested when all libraries load first.
            if isinstance(e.get("MiddleReadingsMs"), list):
                entry["middleReadings"] = [x if finite(x) else None for x in e["MiddleReadingsMs"]]
                entry["middleCovered"] = e.get("MiddleCovered") if isinstance(e.get("MiddleCovered"), bool) else None
            out["positions"][name] = entry
        recv = p.get("Recv")
        if isinstance(recv, dict):
            r = {"complete": recv.get("Complete") is True,
                 "newestFirst": recv.get("NewestFirst") if isinstance(recv.get("NewestFirst"), bool) else None,
                 "readings": [x if finite(x) else None for x in (recv.get("ReadingsMs") or [])]}
            for src, dst in (("PerBatchUs", "perBatchUs"), ("PerCallUs", "perCallUs")):
                if finite(recv.get(src)):
                    r[dst] = recv[src]
            if isinstance(recv.get("Why"), str):
                r["why"] = recv["Why"][:200]
            out["recv"] = r
        return out
    clients = probe.get("Clients") if isinstance(probe.get("Clients"), dict) else {}
    names = names or {}
    numbered = {}
    for i, (name, c) in enumerate(sorted(clients.items()), 1):
        number = names.get(str(name), f"client {i}").removeprefix("client ")
        numbered[number] = realm(c)
    return {"server": realm(probe.get("Server")), "method": str(probe.get("Method") or "")[:600] or None,
            "clients": dict(sorted(numbered.items(), key=lambda kv: (len(kv[0]), kv[0])))}


# Use this filter when every network belongs in the dataset.
ANY_NETWORK = "*"


def network_keys(inputs: list[dict]) -> list:
    """List recorded networks in input order with clean traffic first when present."""
    seen = []
    for inp in inputs:
        run_network = None
        for rec in inp["records"]:
            kind = rec.get("Type")
            if kind == "Run":
                run_network = collect.network_of({"RunInfo": rec.get("RunInfo") or {}})
            elif kind in ("Result", "TableRow"):
                # Match the collector by assigning printed rows to the run's network.
                key = collect.network_of(rec) if kind == "Result" else run_network
                if key not in seen:
                    seen.append(key)
    return ([None] if None in seen else []) + [k for k in seen if k is not None]


def main_network(keys: list):
    """Prefer a clean network for the main standing or use the first label seen."""
    return keys[0] if keys else None


def dither_of(method) -> str | None:
    """Read the scenarios whose client sends spread over one server frame from
    ScheduleMethod.
    """
    named = re.search(r"a dithered phase \(([^()]*?) client -> server\)", str(method or ""))
    return " ".join(named.group(1).split()) if named else None


def run_meta(index: int, group: dict, results: dict, setups: list, probe=None, names=None, span_probe=None) -> dict:
    run = group["run"] or {}
    cfg = run.get("Config") or {}
    recs = [r for r in results.values() if not r.get("FromTable")]
    info = run.get("RunInfo") or next((r["RunInfo"] for r in recs if isinstance(r.get("RunInfo"), dict)), {}) or {}
    regular = [r for r in results.values() if not collect.is_security(r)]
    security = [r for r in results.values() if collect.is_security(r)]
    studio = run.get("Studio", info.get("Studio"))
    if studio is None:
        studio = common(r.get("Studio") for r in recs)
    players = run.get("Players") or info.get("Players")
    if players is None:
        counts = [r.get("Players") for r in recs if finite(r.get("Players"))]
        players = max(counts) if counts else None
    rounds = run.get("Rounds") or info.get("Rounds") or cfg.get("Repeat")
    if rounds is None:
        seen = [r.get("Round") for r in regular if finite(r.get("Round"))]
        rounds = max(seen) if seen else None
    window = cfg.get("Duration")
    if window is None:
        window = common(r.get("Duration") for r in recs)
    relax = cfg.get("RelaxLimits") if "RelaxLimits" in cfg else common(r.get("RelaxLimits") for r in regular)
    tick = run.get("TickOrder")
    tick_text = tick.get("Server") if isinstance(tick, dict) else tick
    libs = sorted({r.get("Lib") for r in results.values() if r.get("Lib")})
    scen = list(dict.fromkeys(r.get("Scenario") for r in results.values() if r.get("Scenario")))
    sec_relax = common(r.get("RelaxLimits") for r in security)
    meta = {
        "index": index,
        "runId": group.get("runId"),
        "sources": group["sources"],
        "hasRunRecord": group["run"] is not None,
        "formatVersion": run.get("FormatVersion"),
        "studio": studio if isinstance(studio, bool) else None,
        "setup": setup_label(studio) if isinstance(studio, bool) else None,
        "clients": players,
        "rounds": rounds,
        "window": window,
        "engine": run.get("EngineVersion") or info.get("EngineVersion"),
        "signetMode": run.get("SignetMode") or info.get("SignetMode") or cfg.get("SignetMode"),
        "relaxLimits": relax,
        "securityLimits": ("shipped" if sec_relax is False else "raised" if sec_relax is True else
                           ("mixed" if sec_relax == "mixed" else ("not recorded" if security else None))),
        "sourceHash": run.get("SourceHash") or info.get("SourceHash"),
        "tickOrder": tick_text or info.get("TickOrder"),
        "dither": dither_of(run.get("ScheduleMethod")),
        "placeVersion": run.get("PlaceVersion"),
        "libraries": len(libs),
        "scenarios": scen,
        "results": len(results),
        "regular": len(regular),
        "security": len(security),
        "fromTables": sum(1 for r in results.values() if r.get("FromTable")),
        "clientOnly": sum(1 for r in results.values() if r.get("ClientOnly")),
        "setups": len(setups),
        "probe": probe_meta(probe, names),
        "spanProbe": span_probe_meta(span_probe, names),
    }
    if players == 1 and any((finite(r.get("Players")) and r["Players"] != 1)
                            or (isinstance(r.get("Clients"), (dict, list)) and len(r["Clients"]) > 1) for r in recs):
        meta["playersChanged"] = True
    # A run without an impairment has the network None.
    impairment = info.get("Impairment")
    if isinstance(impairment, dict) or finite(info.get("PingMs")):
        meta["network"] = info.get("Network") if isinstance(info.get("Network"), str) else None
        meta["networkText"] = impairment.get("Text") if isinstance(impairment, dict) else None
        meta["pingMs"] = info.get("PingMs") if finite(info.get("PingMs")) else None
    # StartAt and StartAfter identify a partial run. Resumes names the original run and
    # round when available.
    for key in ("StartAfter", "StartAt"):
        if isinstance(cfg.get(key), str):
            meta["resumed"] = {"key": key, "lib": cfg[key]}
            break
    resumes = cfg.get("Resumes") if isinstance(cfg.get("Resumes"), dict) else info.get("Resumes")
    if isinstance(resumes, dict) and isinstance(resumes.get("RunId"), str):
        meta.setdefault("resumed", {}).update(
            {"runId": resumes["RunId"], "round": resumes.get("Round"),
             "pass": resumes.get("Pass") if isinstance(resumes.get("Pass"), str) else None})
    return meta


# Dataset ----------------------------------------------------------------------

def entry_variants(counts: dict[str, int], off_beside: bool = False) -> dict:
    """Choose the ordinary default Signet entry or the ordinary mode with most results
    independently of highlighting. Only one entry can rank. Signed, Blake3 and
    same-server Off copies remain variants even if the ordinary entry is absent.
    Map each variant to its ranked label, mode and profile flags. off_beside
    distinguishes SignetOff in an Integrity run from Signet in an Off run.
    """
    signet = {label: n for label, n in counts.items() if collect.signet_entry(label)}
    primary = collect.signet_primary(signet, off_beside)
    if len(signet) < 2 and primary:
        return {}
    ranked = primary or collect.signet_label({"Lib": "Signet"}, collect.SIGNET_DEFAULT_MODE)["Lib"]
    out = {}
    for label in sorted(signet):
        if label == ranked:
            continue
        mode, adapter = collect.signet_entry(label)
        out[label] = {"of": ranked, "mode": mode}
        if not primary:
            out[label]["absent"] = True
        if adapter == "SignetSigned":
            out[label]["signed"] = True
        if adapter == "SignetBlake3":
            out[label]["blake3"] = True
    return out


HOST_SAME, HOST_OTHER, HOST_PARTLY = "same", "other", "partly other"


def host_relation(mine, theirs) -> str:
    """Classify the two sets of runs as identical, disjoint or partly different."""
    mine, theirs = set(mine), set(theirs)
    if mine == theirs:
        return HOST_SAME
    return HOST_OTHER if not mine & theirs else HOST_PARTLY


def even_runs(pairs: dict, field_of, ranked, variants: dict, run_key=None) -> list[dict]:
    """Equalise run counts per scenario and security limit so extra servers cannot skew
    one library's median. Keep as many runs as the least represented ranked entry.
    Prefer the widest ranked field and break ties by stable run key or run order
    without a key.
    Where the ordinary entry loses runs, restrict its variants to shared retained
    runs if possible. Update pairs in place and return the omissions for the page.
    """
    fields: dict = defaultdict(dict)
    for key, rounds in pairs.items():
        if ranked(key[0]):
            fields[field_of(key)][key] = {r["_run"] for r in rounds}
    kept: dict = {}
    for runs_of in fields.values():
        fewest = min(len(runs) for runs in runs_of.values())
        if all(len(runs) == fewest for runs in runs_of.values()):
            continue
        # Count the ranked libraries each run measures in this field.
        size: dict = defaultdict(int)
        for runs in runs_of.values():
            for run in runs:
                size[run] += 1
        for key, runs in runs_of.items():
            if len(runs) > fewest:
                kept[key] = set(sorted(runs, key=lambda run: (-size[run], run_key(run) if run_key else run))[:fewest])
    for key in list(pairs):
        info = variants.get(key[0])
        entry = kept.get((info["of"],) + tuple(key[1:])) if info else None
        if entry:
            runs = {r["_run"] for r in pairs[key]}
            if runs & entry and runs - entry:
                kept[key] = runs & entry
    out = []
    for key, keep in kept.items():
        left = [r for r in pairs[key] if r["_run"] not in keep]
        pairs[key] = [r for r in pairs[key] if r["_run"] in keep]
        out.append({"lib": key[0], "scen": key[1], "limits": key[2] if len(key) > 2 else None, "kept": sorted(keep),
                    "left": sorted({r["_run"] for r in left}), "leftRounds": len(left), "variant": key[0] in variants})
    return out


def variant_hosts(variants: dict, rows: list[dict]) -> None:
    """Servers can differ in speed. Compare retained runs by scenario and limits after
    even_runs. Mark each variant's rows as same, other or partly other and omit the
    mark without a comparison. Summarise mixed rows as partly other. Host labels
    never affect ranks.
    """
    if not variants:
        return
    index = {(r["lib"], r["scen"], r.get("limits")): r for r in rows}
    for label, info in variants.items():
        seen = set()
        for r in rows:
            if r["lib"] != label:
                continue
            entry = index.get((info["of"], r["scen"], r.get("limits")))
            if not entry or not r.get("runs") or not entry.get("runs"):
                r["host"] = None
                continue
            r["host"] = host_relation(r["runs"], entry["runs"])
            seen.add(r["host"])
        if seen:
            info["host"] = seen.pop() if len(seen) == 1 else HOST_PARTLY


def network_meta(network, groups: list[dict], rows: list[dict]) -> dict:
    """Give the network label, initial settings and source where recorded and median
    ping over its pairs.
    """
    info = next(((g["run"] or {}).get("RunInfo") or {} for g in groups
                 if ((g["run"] or {}).get("RunInfo") or {}).get("Network") == network), {})
    impairment = info.get("Impairment") if isinstance(info.get("Impairment"), dict) else {}
    pings = sorted(r["PingMs"] for r in rows if finite(r.get("PingMs")))
    median = (pings[len(pings) // 2] if len(pings) % 2 else (pings[len(pings) // 2 - 1] + pings[len(pings) // 2]) / 2) \
        if pings else None
    return {"name": network, "text": impairment.get("Text"), "status": impairment.get("Status"),
            "by": impairment.get("By"), "configured": impairment.get("Configured"), "pingMs": median}


def native_meta(state: dict, anon) -> dict:
    """List load order, affected scripts, peers and reasons. A memory failure precludes
    CPU ranking. Other failures rank as measured. Mark scripts without a measured owner
    separately.
    """
    def item(lib, fs):
        return {"lib": lib, "where": anon(collect.native_where(fs)), "position": collect.native_position(state, lib),
                "reason": fs[0].get("Reason") or "", "entry": lib in state["Libs"]}
    return {"loadOrder": list(state["LoadOrder"]),
            "interpreted": [item(lib, fs) for lib, fs in state["Interpreted"].items()],
            "own": [item(lib, fs) for lib, fs in state["Own"].items()]}


def build_dataset(paths: list[str], tables: bool = True, date: str | None = None, network=ANY_NETWORK,
                  inputs: list[dict] | None = None) -> dict:
    """Build one network's dataset or include every pair for ANY_NETWORK. Number
    matching runs from one.
    """
    inputs = inputs if inputs is not None else [read_input(p, tables) for p in paths]
    groups = group_runs(inputs)
    idle_rule = one_idle_rule([r for inp in inputs for r in inp["records"]])
    names = collect.client_names([r for inp in inputs for r in inp["records"]])
    anon = anonymizer(names)
    pair_rounds: dict[tuple, list] = defaultdict(list)
    sec_rounds: dict[tuple, list] = defaultdict(list)
    kinds: dict[str, str] = {}
    configs: list[dict] = []
    runs, failures, errors, setups_out, methods = [], [], [], [], {}
    scen_seen: dict[str, dict] = {}
    off_beside = False
    idle_points: list[dict] = []
    # Use setup versions for comparison or fall back to the results.
    libraries: dict[str, dict] = {}
    # Keep calibration targets separate from ranked libraries.
    calibration: dict[str, dict] = {}
    # Stall, leak and retry controls must never enter the library rankings.
    instruments: dict[str, dict] = {}

    def note_instrument(lib, rec):
        if lib and collect.is_stall_test(rec):
            instruments.setdefault(lib, {"what": "the stall-test entry", "source": "bench/src/Adapters/StallTest.luau"})
        elif lib and collect.is_leak_test(rec):
            instruments.setdefault(lib, {"what": "the departed-player leak check's known answer",
                                         "source": "bench/src/Adapters/LeakTest.luau"})
        elif lib and collect.is_polled_test(rec):
            instruments.setdefault(lib, {"what": "the leak check's harness known answer (a message handed over a frame late)",
                                         "source": "bench/src/Adapters/PolledTest.luau"})
        elif lib and collect.is_disturb_test(rec):
            instruments.setdefault(lib, {"what": "the proof of measuring a pair again (a planted burn)",
                                         "source": "bench/src/Adapters/DisturbTest.luau"})

    def note_calibration(lib, rec):
        if lib and collect.is_calibration(rec):
            info = calibration.setdefault(lib, {"msPerSec": collect.calibration_ms_per_sec(rec),
                                                "baseline": collect.CALIBRATION_BASELINE})
            # Include receive burn only if Version names one.
            if collect.calibration_recv_us(rec) and "recvUs" not in info:
                info["recvUs"] = collect.calibration_recv_us(rec)

    def note_library(lib, kind, version, notes=None):
        if not lib:
            return
        entry = libraries.setdefault(lib, {"lib": lib, "kind": None, "versions": [], "notes": None})
        entry["kind"] = entry["kind"] or kind
        entry["notes"] = entry["notes"] or notes
        if version not in (None, "") and str(version) not in entry["versions"]:
            entry["versions"].append(str(version))
    kept_groups = []
    index = 0
    for group in groups:
        records = ([group["run"]] if group["run"] else []) + group["records"]
        # Only order within an input can establish the first distinct Result.
        streams = ([None] if group["run"] else []) + group["streams"]
        results, setups, fails, run_records, errs = collect.build(records, streams=streams)
        if network != ANY_NETWORK:
            results = OrderedDict((k, r) for k, r in results.items() if collect.network_of(r) == network)
            if not results:
                continue
        kept_groups.append(group)
        index += 1
        meta = run_meta(index, group, results, setups, run_records[0].get("StatsProbe") if run_records else None, names,
                        run_records[0].get("SpanProbe") if run_records else None)
        # An early end has a reason. A missing Done can also mean a partial paste.
        if run_records and run_records[0].get("EndedEarly"):
            meta["endedEarly"] = anon(str(run_records[0]["EndedEarly"]))
        if run_records and run_records[0].get("Truncated") and not run_records[0].get("Headless"):
            meta["truncated"] = True
        # Mention nonzero dropped lines, open reply buckets and late replies.
        done = {k: v for k, v in ((run_records[0].get("DoneCounts") or {}) if run_records else {}).items() if v > 0}
        if done:
            meta["done"] = done
        # List the stalls the server recovered from.
        if run_records and run_records[0].get("Stalls"):
            meta["stalls"] = [{"lib": anon(str(s.get("Lib"))), "where": str(s.get("Where")), "recoverS": s.get("RecoverS")}
                              for s in run_records[0]["Stalls"]]
        if run_records and run_records[0].get("NativeState"):
            meta["native"] = native_meta(run_records[0]["NativeState"], anon)
        meta["loading"] = loading_of(run_records[0] if run_records else None)
        ballast = ((run_records[0].get("Loading") or {}).get("Ballast") if run_records else None) or []
        if ballast:
            meta["ballast"] = len(ballast)
        # ColdStart connects last to take the first callback each frame.
        order = ((run_records[0].get("Loading") or {}).get("Order") if run_records else None) or []
        if "ColdStart" in order:
            meta["coldStart"] = True
        copies = copies_of(order)
        if copies:
            meta["copies"] = copies
        # Profiler labels add work to idle ticks and timed calls. Report the setting
        # alongside the probe taken after the last pair.
        labels = ((run_records[0].get("Config") or {}).get("ProfilerLabels") if run_records else None)
        if isinstance(labels, bool):
            meta["profilerLabels"] = labels
        # The game records LaterRounds only for a run that repeats those scenarios alone.
        later = run_records[0].get("LaterRounds") if run_records else None
        if isinstance(later, list):
            meta["laterRounds"] = [str(x) for x in later]
        if run_records and (run_records[0].get("Config") or {}).get("ByScenario"):
            meta["byScenario"] = True
            order_cfg = run_records[0]["Config"]
            meta["reverseEven"] = (order_cfg.get("Alternate", True) and not order_cfg.get("Shuffle")
                                   and (meta["rounds"] or 1) > 1)
        # A capture can contain discarded attempts without their final result.
        orphans = run_records[0].get("OrphanAttempts") if run_records else None
        if orphans:
            meta["orphanAttempts"] = [dict({"lib": a.get("Lib"), "scen": a.get("Scenario"), "round": a.get("Round"),
                                            "attempt": a.get("Attempt")}, **attempt_faults(a)) for a in orphans]
        label_rows = collect.label_rows(run_records[0].get("LabelProbe")) if run_records else []
        if label_rows:
            meta["labelProbe"] = [dict(c, realm=names.get(c["realm"].removeprefix("client "), "client") if
                                       c["realm"] != "server" else "server") for c in label_rows]
        calls = collect.call_rows(run_records[0].get("CallProbe")) if run_records else []
        if calls:
            meta["callProbe"] = [dict(c, realm=names.get(c["realm"].removeprefix("client "), "client") if
                                      c["realm"] != "server" else "server") for c in calls]
        runs.append(meta)
        cfg = (group["run"] or {}).get("Config")
        if isinstance(cfg, dict):
            configs.append(cfg)
        for s in setups:
            label = collect.signet_label(s, meta["signetMode"] or collect.SIGNET_DEFAULT_MODE)["Lib"] if s.get("Lib") else None
            if label and s.get("Kind"):
                kinds.setdefault(label, s["Kind"])
            note_library(label, s.get("Kind"), s.get("Version"), s.get("Notes"))
            note_calibration(label, s)
            note_instrument(label, s)
            setups_out.append({"lib": s.get("Lib"), "version": s.get("Version"), "kind": s.get("Kind"),
                               "notes": s.get("Notes"), "run": index})
            # Explain exceptions to loading every library before the first pair.
            if s.get("LoadedAtTurn"):
                setups_out[-1]["loadedAtTurn"] = anon(str(s["LoadedAtTurn"])[:200])
        for f in fails:
            failures.append({"lib": f.get("Lib"), "side": anon(f.get("Side")),
                             "error": anon(str(f.get("Error", "")).splitlines()[0][:200]) if f.get("Error") else "",
                             "run": index})
        for e in errs:
            errors.append({"lib": e.get("Lib"), "scen": e.get("Scenario"),
                           "error": anon(str(e.get("Error", "")).splitlines()[0][:200]) if e.get("Error") else "",
                           "run": index})
        run_relax = (cfg or {}).get("RelaxLimits") if isinstance(cfg, dict) else None
        place = 0
        speeds: dict = defaultdict(dict)
        for (_, round_no, side, client), idle_ms in collect.idle_speeds(results).items():
            speeds[round_no][side, client] = statistics.median(idle_ms)
        facts = list(collect.speed_facts(results).values())
        # Report CPU speed variation and the effect of normalising readings.
        if facts:
            meta["speed"] = facts[0]
        for rec in in_run_order(group, results):
            lib, sid = rec.get("Lib"), rec.get("Scenario")
            if not lib or not sid:
                continue
            # Preserve run position for the idle bracket fit.
            if not collect.is_security(rec):
                turn = rec.get("Round") or 1
                idle_points.append(dict(idle_point(rec, speeds.get(turn)), run=index, round=turn, pos=place, lib=lib))
                place += 1
            if collect.signet_entry(lib) == ("Off", "Signet") and (meta["signetMode"] or "Integrity") != "Off":
                # SignetOff runs alongside the ordinary entry.
                off_beside = True
            if rec.get("Kind"):
                kinds.setdefault(lib, rec["Kind"])
            note_library(lib, rec.get("Kind"), rec.get("Version"))
            note_calibration(lib, rec)
            note_instrument(lib, rec)
            scen_seen.setdefault(sid, scenario_info(sid, rec))
            if collect.is_security(rec):
                fields = security_fields(rec, index, run_relax)
                sec_rounds[(lib, sid, fields["_limits"])].append(fields)
                if rec.get("Method"):
                    methods.setdefault(sid, rec["Method"])
            else:
                row = core_row(rec, index, cfg if isinstance(cfg, dict) else None)
                # Keep the retry settings for the merged reading's noise test.
                row["_round"] = rec.get("Round") or 0
                row["_remeasure"] = cfg.get("Remeasure") if isinstance(cfg, dict) else None
                # A round with mixed client methods cannot give a settled client
                # reading.
                read_by = client_methods(rec)
                if len(read_by) > 1 and finite(row.get("CliSpanCpuMsPerSec")) and not row.get("CliSpanCpuDisturbed"):
                    row["CliSpanCpuDisturbed"] = f"its clients were read by different methods ({', '.join(read_by)})"
                pair_rounds[(lib, sid)].append(row)
    order = [s[0] for s in SCENARIOS]
    scen_ids = [s for s in order if s in scen_seen] + [s for s in scen_seen if s not in order]
    scenarios = []
    for sid in scen_ids:
        cfg = next((c for c in configs if scenario_title(sid, c) != scenario_title(sid, None)), configs[0] if configs else None)
        info = dict(scen_seen[sid])
        info["title"] = scenario_title(sid, cfg)
        scenarios.append(info)
    # Compute plain references before trimming because discarded rounds can still supply
    # a reference for their run.
    plain = plain_frames(sec_rounds)
    # Identify the ranked entries before balancing runs and merging rounds.
    counts: dict[str, int] = defaultdict(int)
    for key in list(pair_rounds) + list(sec_rounds):
        counts[key[0]] += 1
    variants = entry_variants(counts, off_beside)

    def ranked(lib):
        return lib not in variants and lib not in calibration and lib not in instruments
    def run_key(run):
        return kept_groups[run - 1]["key"]
    uneven = (even_runs(pair_rounds, lambda key: key[1], ranked, variants, run_key)
              + even_runs(sec_rounds, lambda key: (key[1], key[2]), ranked, variants, run_key))
    scatter = round_scatter(pair_rounds, ranked)
    residuals = round_residuals(pair_rounds, idle_points, ranked)
    rows = [merge_pair(lib, sid, rs) for (lib, sid), rs in pair_rounds.items()]
    idle = idle_rows(idle_points)
    if idle:
        rows += idle
        scen_ids.append("Idle")
        scenarios.append(dict(scenario_info("Idle"), title=scenario_title("Idle", None)))
    security = [merge_security(lib, sid, limits, rs, plain) for (lib, sid, limits), rs in sec_rounds.items()]
    # Replace client names in all displayed text.
    for row in rows + security:
        for k, v in row.items():
            if isinstance(v, str) and k not in ("lib", "scen", "limits", "status"):
                row[k] = anon(v)
    trimmed = {(u["lib"], u["scen"], u["limits"]): u for u in uneven}
    for row in rows + security:
        u = trimmed.get((row["lib"], row["scen"], row.get("limits")))
        if u:
            row.update(leftRuns=u["left"], leftRounds=u["leftRounds"])
    variant_hosts(variants, rows + security)
    rank = {sid: i for i, sid in enumerate(scen_ids)}
    rows.sort(key=lambda r: (rank.get(r["scen"], 999), r["lib"]))
    security.sort(key=lambda r: (rank.get(r["scen"], 999), r["lib"], r["limits"]))
    mtimes = [i["mtime"] for i in inputs if i["mtime"]]
    if date:
        date_text, date_source = date, "given"
    elif mtimes:
        date_text = datetime.date.fromtimestamp(max(mtimes)).isoformat()
        date_source = "file"
    else:
        date_text, date_source = datetime.date.today().isoformat(), "today"
    out = {
        "date": date_text,
        "dateSource": date_source,
        "inputs": [{"name": i["name"], "sha256": i["sha256"][:12], "kind": i["kind"], "records": len(i["records"]),
                    "tableRows": i["tableRows"], "packed": i["packed"]} for i in inputs],
        "tables": tables,
        "runs": runs,
        "scenarios": scenarios,
        "kinds": kinds,
        "rows": rows,
        "security": security,
        "securityMethods": methods,
        "roundScatter": scatter,
        "roundResiduals": residuals,
        # Count entries adjusted to Baseline alone by scenario.
        "idleRuleBaseline": idle_rule,
        # Identify the plain remote references for each security test and limit.
        "securityPlain": [{"scen": sid, "limits": limits, "libs": sorted(libs)}
                          for (sid, limits), libs in sorted(plain["from"].items())],
        "failures": failures,
        "errors": errors,
        "setups": setups_out,
        "variants": variants,
        # List rounds removed to balance the number of runs across libraries and
        # variants.
        "unevenRuns": sorted(uneven, key=lambda u: (rank.get(u["scen"], 999), u["lib"], u["limits"] or "")),
        "calibration": calibration,
        "instruments": instruments,
        "libraries": [{"lib": e["lib"], "kind": e["kind"] or kinds.get(e["lib"]),
                       "version": " / ".join(e["versions"]) if e["versions"] else None, "notes": e["notes"]}
                      for e in sorted(libraries.values(), key=lambda e: e["lib"].lower())],
    }
    if network not in (ANY_NETWORK, None):
        out["network"] = network_meta(network, kept_groups, rows)
    leaks = leak_meta([r for inp in inputs for r in inp["records"]])
    if leaks:
        out["leaks"] = leaks
    return out


def leak_meta(records: list[dict]) -> list[dict]:
    """List simulator leak results by library with the control last. These results never
    rank.
    """
    out = []
    for rec in collect.leak_rows(records):
        out.append({
            "lib": rec["Lib"], "version": rec.get("Version"), "instrument": collect.is_leak_test(rec),
            "invalid": rec.get("Invalid") is True, "departed": rec.get("Departed"), "held": rec.get("Retained"),
            "clean": None if rec.get("Invalid") or rec.get("Retained") is None else rec.get("Retained") == 0,
            "kb": rec.get("KBPerDeparted"), "kbNoise": rec.get("KBNoise"), "kbFloor": rec.get("KBFloor"),
            "rejoins": rec.get("Rejoins"), "rejoinsAdmitted": rec.get("RejoinsAdmitted"),
            "note": rec.get("Note") or "", "method": rec.get("Method"),
            "cycles": rec.get("Cycles"), "scenarioLabels": rec.get("ScenarioLabels"),
        })
    return out


def primary_label(highlight: str | None) -> str | None:
    """Highlight the ordinary default mode for Signet so extra variants cannot change
    the highlighted entry.
    """
    if highlight and collect.SIGNET_ENTRIES.get(highlight) == "":
        return collect.signet_label({"Lib": highlight}, collect.SIGNET_DEFAULT_MODE)["Lib"]
    return None


# Match the page's choice of whose normal deliveries count after an attack.
HEALTH_RULES = ("bystander", "reset", "first", "unscored")


def build_report(current: list[str], previous: list[str] | None = None, highlight: str = "Signet",
                 title: str | None = None, date: str | None = None, previous_date: str | None = None,
                 tables: bool = True) -> dict:
    # Rank each network separately.
    cur_inputs = [read_input(p, tables) for p in current]
    keys = network_keys(cur_inputs)
    main = main_network(keys)
    cur = build_dataset(current, tables, date, network=main if len(keys) > 1 or main is not None else ANY_NETWORK,
                        inputs=cur_inputs)
    impaired = [{"network": k, "dataset": build_dataset(current, tables, date, network=k, inputs=cur_inputs)}
                for k in keys if k != main]
    prev = None
    if previous:
        prev_inputs = [read_input(p, tables) for p in previous]
        prev_keys = network_keys(prev_inputs)
        pick = main if main in prev_keys else main_network(prev_keys)
        prev = build_dataset(previous, tables, previous_date,
                             network=pick if len(prev_keys) > 1 or pick is not None else ANY_NETWORK,
                             inputs=prev_inputs)
    out = {
        "schema": SCHEMA,
        "title": title or (f"{highlight} benchmark report" if highlight else "Benchmark report"),
        "highlight": highlight or "",
        "primary": primary_label(highlight),
        "generated": datetime.datetime.now().astimezone().isoformat(timespec="minutes"),
        "collector": hashlib.sha256((HERE / "collect.py").read_bytes()).hexdigest()[:12],
        "current": cur,
        "previous": prev,
    }
    if impaired:
        out["impaired"] = impaired
    return out


def html_escape(text: str) -> str:
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;")


def render_html(report: dict, template: str | None = None) -> str:
    page = template if template is not None else TEMPLATE.read_text(encoding="utf-8")
    if page.count(TITLE_MARK) != 1 or page.count(DATA_MARK) != 1:
        raise ValueError("report_template.html must hold one title mark and one data mark")
    # Escape every opening angle bracket so embedded text cannot close the script or
    # start an HTML comment.
    blob = json.dumps(report, separators=(",", ":"), ensure_ascii=False, allow_nan=False).replace("<", "\\u003c")
    return page.replace(TITLE_MARK, html_escape(report["title"])).replace(DATA_MARK, blob)


# Runs a page's own compute block. The expression sees the standings as C, the functions
# as RC and a metric by its key as M(key).
COMPUTED = r"""
const fs = require('fs'); const vm = require('vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const data = JSON.parse(html.match(/<script type="application\/json" id="report-data">([\s\S]*?)<\/script>/)[1]);
const code = html.match(/<script id="report-compute">([\s\S]*?)<\/script>/)[1];
const ctx = {}; vm.createContext(ctx); vm.runInContext(code, ctx);
ctx.RC = ctx.ReportCompute;
ctx.C = ctx.RC.compute(data, JSON.parse(process.argv[3]));
ctx.M = (key) => ctx.RC.METRICS.find((m) => m.key === key);
const value = vm.runInContext('(' + process.argv[2] + ')', ctx);
// JSON knows no Map and no Set. They come from the context, where instanceof fails.
console.log(JSON.stringify(value, (_, x) => {
  const tag = Object.prototype.toString.call(x);
  return tag === '[object Map]' ? Object.fromEntries(x) : tag === '[object Set]' ? [...x] : x;
}));
"""


def computed(page: Path, expr: str, opts: dict | None = None):
    """What a JavaScript expression over a written page's standings gives, run under node."""
    out = subprocess.run([NODE, "-e", COMPUTED, str(page), expr, json.dumps(opts or {})], capture_output=True, text=True,
                         encoding="utf-8", check=True)
    return json.loads(out.stdout)


def default_out(report: dict) -> Path:
    return REPO / "bench-results" / f"report-{report['current']['date']}.html"


def summary_line(report: dict, out: Path) -> str:
    cur = report["current"]
    parts = [f"{len(cur['runs'])} run(s)", f"{len(cur['rows'])} pairs", f"{len(cur['security'])} security rows"]
    tables = sum(r["fromTables"] for r in cur["runs"])
    if tables:
        parts.append(f"{tables} from printed tables")
    left = sum(u["leftRounds"] for u in cur["unevenRuns"])
    if left:
        runs = sorted({run for u in cur["unevenRuns"] for run in u["left"]})
        parts.append(f"{left} rounds of run(s) {', '.join(map(str, runs))} left out of {len(cur['unevenRuns'])} pairs "
                     f"(uneven runs: the page names them)")
    if report["previous"]:
        parts.append(f"previous: {len(report['previous']['rows'])} pairs")
    for group in report.get("impaired") or []:
        parts.append(f"network {group['network']}: {len(group['dataset']['rows'])} pairs, ranked apart")
    return f"{out}: " + ", ".join(parts)


def date_warnings(report: dict) -> list[str]:
    """Warn when file timestamps supply missing dates or put the previous run after this
    one.
    """
    out = []
    cur, prev = report["current"], report["previous"]
    for ds, flag in ((cur, "--date"), (prev, "--previous-date")):
        if ds and ds["dateSource"] == "file":
            names = ", ".join(i["name"] for i in ds["inputs"])
            out.append(f"warning: {flag} not given; dating {'the previous run' if ds is prev else 'this run'} "
                       f"{ds['date']} from the modification time of {names} (the page marks it 'file date')")
    if prev and prev["date"] > cur["date"] and "file" in (cur["dateSource"], prev["dateSource"]):
        out.append(f"warning: the previous run's date ({prev['date']}) is after this run's ({cur['date']}); "
                   f"name both with --date and --previous-date")
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="capture logs or collect.py results.json ('-' for stdin)")
    ap.add_argument("--previous", nargs="+", metavar="INPUT", help="an earlier run's inputs, to compare with")
    ap.add_argument("--highlight", default="Signet",
                    help="library to highlight (a view option; 'Signet' also matches 'Signet Integrity' / 'Signet Off')")
    ap.add_argument("--out", type=Path, help="output .html (default: bench-results/report-<date>.html)")
    ap.add_argument("--title", help="page title")
    ap.add_argument("--date", help="the run's date (captures carry none; default: the newest input file's date)")
    ap.add_argument("--previous-date", help="the previous run's date")
    ap.add_argument("--no-tables", action="store_true",
                    help="do not fill pairs whose @@BENCH line is missing from the printed summary tables")
    ap.add_argument("--health-rule", choices=HEALTH_RULES,
                    help="whose normal messages after an attack count: bystander (default), reset, first or unscored")
    args = ap.parse_args(argv)
    report = build_report(args.inputs, args.previous, args.highlight, args.title, args.date, args.previous_date,
                          not args.no_tables)
    if args.health_rule:
        report["healthRule"] = args.health_rule
    for ds in [report["current"]] + ([report["previous"]] if report["previous"] else []):
        for inp in ds["inputs"]:
            if inp["packed"]:
                print(f"warning: {inp['name']} is a packed Log panel copy; unpack it first "
                      f"(lune run lune/bench-unpack -- <file>)", file=sys.stderr)
    for line in date_warnings(report):
        print(line, file=sys.stderr)
    # A capture containing only discarded attempts still has notes to show.
    if not report["current"]["rows"] and not report["current"]["security"] and not any(
            r.get("orphanAttempts") for r in report["current"]["runs"]):
        print("no results found in the inputs (no @@BENCH Result lines or printed tables)", file=sys.stderr)
        sys.exit(1)
    out = args.out or default_out(report)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(render_html(report), encoding="utf-8")
    print(summary_line(report, out))


if __name__ == "__main__":
    main()
