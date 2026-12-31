"""Check which departed players each library retains in the headless simulator.

    rojo build bench.project.json -o bench.rbxl
    python bench/tools/leaks.py bench.rbxl --libs All --jobs 4
    python bench/tools/report.py <capture> bench-results/leaks/leaks.txt

Run from the repository root. Use --out to change the output directory or --libs A,B
to select libraries. Each library runs alone with two clients in S1@20, S3, S5, S12
crowd, S12 keyed and S6, in order. Client two leaves midway through each of the first
five measurements and rejoins as a new Player. A second run repeats only the first
departure. The returning player takes part in S6.

After forced collections, weak references show which server Players remain reachable.
The five-departure run supplies Departed, Retained, Rejoins and RejoinsAdmitted. A
holder note applies only to the traced version. A failed setup, unfinished run or
retained client world invalidates the result.

Subtract the one-departure heap from the other settled heap and divide by the extra
departures. This cancels one-time costs such as filling a cache. KBNoise combines the
standard errors of the two heap medians in quadrature per extra departure. Growth
within KBFloor cannot be distinguished from run variation.

collect.py and report.py show one Leak record per library without ranking. Engine
cleanup here follows the simulator's model.

RemoteEvent should retain nobody and stay within KNOWN_KB_TOLERANCE of zero. LeakTest
should retain everyone and at least the KB per player in its Version. All includes
both controls. A selection checks only those it names. The final line says which
checks ran and a failed control sets exit status 1.

With --libs All or --harness-only, also check PolledTest in S5 and Blink in S12
keyed. Each loses one player in its final window so later pairs cannot clear the
tables. Delayed deliveries and rejoin work must release or skip the departed player.
These two checks write no Leak records.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
SIM = "bench/tools/sim/sim.luau"
ADAPTERS = REPO / "bench" / "src" / "Adapters"
SCENARIOS = "EntitiesMoving20,SmallEvents,MixedStrings,StateCrowd,StateKeyed,RpcRoundTrip"
# Leave once per window through keyed state so the returning player can take part in S6.
LEAK_CYCLES = 5
# Match the report's short scenario names in ScenarioLabels.
LABELS = {"EntitiesMoving20": "S1@20", "EntitiesMoving60": "S1@60", "SmallEvents": "S3", "MixedStrings": "S5",
          "RpcRoundTrip": "S6", "StateCrowd": "S12 crowd", "StateKeyed": "S12 keyed"}
# RemoteEvent retains no players. Allow for heap noise around zero in KB per departure.
KNOWN_KB_TOLERANCE = 8.0
# The standard error of a median is about 1.2533 times the spread divided by the square
# root of the sample count.
SAMPLES = 9
# Buffer growth and unswept garbage can differ with traffic. Controls retaining nobody
# range from -15 to +16 KB per departure with a robust deviation of 7.6 KB. The same
# library varies by about 13 KB between passes. Treat small changes as noise.
KB_FLOOR = 25.0
INSTRUMENT = "LeakTest"
FORMAT_VERSION = 2
# Name a holder only for the traced version. Clearing that structure alone on
# PlayerRemoving must release all departed players.
TRACED = {
    "Warp10": ("1.0.14", "held by Warp's Util/RateLimit: its map and activity tables key every player that ever sent "
                         "the server a message and are never cleared (traced: with that cleanup the check holds none)"),
}


# A control must fail when the cleanup it checks is absent. Recheck that property when
# changing versions. PolledTest isolates delayed deliveries because a library that
# retains players itself could hide a harness failure. For Blink, either purging
# Plan.Players or checking Parent can prevent the leak.
HARNESS = (
    ("PolledTest", "RemoteEvent + server delivery a frame late", "MixedStrings",
     "the window's per-player delivery counts must let go of a departed player after its drain (Orchestrator "
     "forgetDeparted): a polled library hands the game a departed player's last messages after PlayerRemoving"),
    ("Blink", "0.18.9", "StateKeyed",
     "S12's rejoin must hand the library no player who left mid-pair (Orchestrator: PlayerRemoving takes the player "
     "off Plan.Players, and the join and leave loops skip a player no longer in Players)"),
)


def scenario_labels(scenarios: str) -> str:
    """Join short scenario names in execution order."""
    names = [LABELS.get(x, x) for x in scenarios.split(",") if x]
    return names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]


def method(scenarios: str) -> str:
    return (f"simulator: {scenario_labels(scenarios)} with two clients; client 2 leaves halfway into each of the first "
            f"{LEAK_CYCLES} measured windows and rejoins as a new Player; still held after the run: forced collections "
            f"and weak references; KB per departed player: the settled heap's growth from 1 to {LEAK_CYCLES} "
            f"departures")


METHOD = method(SCENARIOS)


def all_libraries() -> list[str]:
    """Follow registry order, then add unlisted adapters and the leak control."""
    text = (ADAPTERS / "init.luau").read_text(encoding="utf-8")
    order = re.findall(r'^\s*"([A-Za-z0-9_]+)",', text.split("local ORDER = {", 1)[1].split("}", 1)[0], re.M)
    apart = re.findall(r'^\s*"([A-Za-z0-9_]+)",', text.split("local APART = {", 1)[1].split("}", 1)[0], re.M)
    extra = sorted(p.stem for p in ADAPTERS.glob("*.luau")
                   if p.stem not in order and p.stem not in apart and p.stem != "init")
    return order + extra + [INSTRUMENT]


def run_sim(place: str, lib: str, cycles: int, out: Path, scenarios: str) -> dict:
    """Return the simulator's LeakSim record or an Error describing the failure."""
    out.mkdir(parents=True, exist_ok=True)
    cmd = ["lune", "run", SIM, place, "--only", lib, "--leak-check", "--leak-cycles", str(cycles),
           "--scenarios", scenarios, "--quiet", "--out", str(out)]
    with open(out / "sim.log", "w", encoding="utf-8") as log:
        code = subprocess.call(cmd, cwd=REPO, stdout=log, stderr=subprocess.STDOUT)
    leak = out / "sim_leak.json"
    if not leak.exists():
        return {"Error": f"the simulator run did not finish (exit {code}; {out / 'sim.log'})"}
    return json.loads(leak.read_text(encoding="utf-8"))


def known_kb(version) -> float | None:
    """Read retained KB per player from the control's Version."""
    m = re.search(r"\+\s*(\d+(?:\.\d+)?)\s*KB kept per player", str(version or ""))
    return float(m.group(1)) if m else None


def combine(lib: str, many: dict, one: dict) -> dict:
    """Compare the LEAK_CYCLES run with the single departure run for one library."""
    rec = {"Type": "Leak", "FormatVersion": FORMAT_VERSION, "Method": METHOD, "Lib": lib,
           "Version": many.get("Version") or one.get("Version"), "Kind": many.get("Kind") or one.get("Kind"),
           "Scenarios": SCENARIOS, "ScenarioLabels": scenario_labels(SCENARIOS), "Cycles": LEAK_CYCLES}
    problems = [r["Error"] for r in (many, one) if r.get("Error")]
    if problems:
        rec.update(Invalid=True, Note="; ".join(problems))
        return rec
    if many.get("SetupFailed") or one.get("SetupFailed"):
        rec.update(Invalid=True, Note=f"setup failed: {many.get('SetupFailed') or one.get('SetupFailed')}")
        return rec
    rec.update(Departed=many["Departed"], Retained=many["Retained"], RetainedCycles=many.get("RetainedCycles") or [],
               Rejoins=many.get("Rejoins", 0), RejoinsAdmitted=many.get("RejoinsAdmitted", 0))
    if many.get("RejoinErrors"):
        rec["RejoinErrors"] = many["RejoinErrors"]
    notes = []
    kept = many.get("WorldsKept", 0) + one.get("WorldsKept", 0)
    if kept:
        rec["Invalid"] = True
        notes.append(f"the simulator kept {kept} departed client world(s): its own failure, not the library's")
    span = many["Departed"] - one["Departed"]
    if span > 0:
        rec["KBPerDeparted"] = round((many["HeapKB"] - one["HeapKB"]) / span, 1)
        se = [1.2533 * r.get("HeapSpreadKB", 0.0) / math.sqrt(SAMPLES) for r in (many, one)]
        rec["KBNoise"] = round(math.sqrt(se[0] ** 2 + se[1] ** 2) / span, 1)
        rec["KBFloor"] = KB_FLOOR
    else:
        notes.append(f"{many['Departed']} and {one['Departed']} departures: no KB per departed player")
    traced = TRACED.get(lib)
    if traced and many["Retained"] > 0 and str(rec.get("Version")) == traced[0]:
        notes.append(traced[1])
    if many["Departed"] < LEAK_CYCLES:
        notes.append(f"{many['Departed']} of {LEAK_CYCLES} leaves happened (the rejoined player took part in fewer "
                     f"measured windows)")
    if rec["RejoinsAdmitted"] < rec["Rejoins"]:
        notes.append(f"{rec['Rejoins'] - rec['RejoinsAdmitted']} of {rec['Rejoins']} rejoined players were not set up "
                     f"again")
    if notes:
        rec["Note"] = "; ".join(notes)
    return rec


def check_known(records: list[dict]) -> list[str]:
    """List failed expectations for the selected controls."""
    failures = []
    by_lib = {r["Lib"]: r for r in records}
    for lib in ("RemoteEvent", INSTRUMENT):
        rec = by_lib.get(lib)
        if rec is not None and not rec.get("Invalid") and rec.get("Departed") != LEAK_CYCLES:
            failures.append(f"{lib} must see all {LEAK_CYCLES} leaves: {rec.get('Departed')} happened")
    base = by_lib.get("RemoteEvent")
    if base is not None:
        if base.get("Invalid") or base.get("Retained") != 0:
            failures.append(f"RemoteEvent must hold no departed player: {base.get('Retained')} held "
                            f"({base.get('Note') or 'no note'})")
        elif abs(base.get("KBPerDeparted", 0.0)) > KNOWN_KB_TOLERANCE + 2 * base.get("KBNoise", 0.0):
            failures.append(f"RemoteEvent must leave about 0 KB per departed player: {base.get('KBPerDeparted')}")
    inst = by_lib.get(INSTRUMENT)
    if inst is not None:
        want = known_kb(inst.get("Version"))
        if inst.get("Invalid") or inst.get("Retained") != inst.get("Departed") or not inst.get("Departed"):
            failures.append(f"{INSTRUMENT} must hold every departed player: {inst.get('Retained')} of "
                            f"{inst.get('Departed')} ({inst.get('Note') or 'no note'})")
        elif want is not None and inst.get("KBPerDeparted", 0.0) < want - 2 * inst.get("KBNoise", 0.0):
            failures.append(f"{INSTRUMENT} must leave at least {want:g} KB per departed player: "
                            f"{inst.get('KBPerDeparted')}")
    return failures


def check_harness(runs: list[tuple[tuple, dict]]) -> list[str]:
    """Require each harness control to observe one departure and retain nobody."""
    failures = []
    for (lib, version, scenario, what), rec in runs:
        where = f"harness: {lib} through {LABELS.get(scenario, scenario)}"
        if rec.get("Error"):
            failures.append(f"{where}: {rec['Error']}")
        elif rec.get("SetupFailed"):
            failures.append(f"{where}: setup failed: {rec['SetupFailed']}")
        elif rec.get("WorldsKept"):
            failures.append(f"{where}: the simulator kept {rec['WorldsKept']} departed client world(s)")
        elif rec.get("Departed") != 1:
            failures.append(f"{where}: the leave did not happen ({rec.get('Departed')} departed)")
        elif rec.get("Retained") != 0:
            failures.append(f"{where} must hold no departed player: {rec.get('Retained')} held ({lib} "
                            f"{rec.get('Version')}); {what}")
        elif str(rec.get("Version")) != version:
            failures.append(f"{where}: established with {lib} {version}, this place has {rec.get('Version')}: check "
                            f"that it holds the departed player with the fix taken out, then update HARNESS ({what})")
    return failures


def controls_said(records: list[dict], harness: list[tuple[tuple, dict]], failures: list[str]) -> str:
    """Name the controls checked and their outcome, or say when none ran."""
    ran = [lib for lib in ("RemoteEvent", INSTRUMENT) if any(r["Lib"] == lib for r in records)]
    ran += [f"the harness's {check[0]}" for check, _ in harness]
    if not ran:
        return (f"no known answer ran (name RemoteEvent and {INSTRUMENT} in --libs, or run --libs All or "
                "--harness-only, for the method's controls)")
    named = ", ".join(ran)
    return f"known answers ({named}) " + (f"{len(failures)} failed" if failures else "read as expected")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("place", help="the bench place built by Rojo (rojo build bench.project.json -o bench.rbxl)")
    ap.add_argument("--libs", default="All", help="All (every library, then the LeakTest known answer) or A,B,...")
    ap.add_argument("--jobs", type=int, default=max(1, min(8, (os.cpu_count() or 2) // 2)))
    ap.add_argument("--out", type=Path, default=REPO / "bench-results" / "leaks")
    ap.add_argument("--harness-only", action="store_true",
                    help="only the harness's own known answers (HARNESS; also run with --libs All): no Leak records")
    ap.add_argument("--scenarios", default=SCENARIOS, help=argparse.SUPPRESS)
    args = ap.parse_args(argv)
    if args.harness_only:
        libs = []
    else:
        libs = all_libraries() if args.libs == "All" else [x for x in args.libs.split(",") if x]
    checks = list(HARNESS) if args.harness_only or args.libs == "All" else []
    place = str(Path(args.place).resolve())
    out = args.out.resolve()

    def run(job):
        if job[0] == "harness":
            lib, _, scenario, _ = job[1]
            return run_sim(place, lib, 1, out / "harness" / f"{lib}-{scenario}", scenario)
        return run_sim(place, job[0], job[1], out / job[0] / f"cycles{job[1]}", args.scenarios)

    jobs = [("harness", check) for check in checks] + [(lib, cycles) for lib in libs for cycles in (LEAK_CYCLES, 1)]
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        done = list(pool.map(run, jobs))
    harness = [(job[1], rec) for job, rec in zip(jobs, done) if job[0] == "harness"]
    for (lib, _, scenario, _), rec in harness:
        print(f"harness: {lib} through {LABELS.get(scenario, scenario)}, its leave in the last window: still held "
              f"{rec.get('Retained')} of {rec.get('Departed')}" + (f" ({rec['Error']})" if rec.get("Error") else ""))
    failures = check_harness(harness)
    if args.harness_only:
        for f in failures:
            print(f"known answer failed: {f}", file=sys.stderr)
        print("harness: " + (f"{len(failures)} known answer(s) failed" if failures else
                             "hands a library no departed player and keeps none, as expected"))
        return 1 if failures else 0
    runs = {job: rec for job, rec in zip(jobs, done) if job[0] != "harness"}
    records = [combine(lib, runs[(lib, LEAK_CYCLES)], runs[(lib, 1)]) for lib in libs]
    for rec in records:
        rec["Scenarios"] = args.scenarios
        rec["ScenarioLabels"] = scenario_labels(args.scenarios)
        rec["Method"] = method(args.scenarios)
    lines = ["@@BENCH " + json.dumps(r, separators=(",", ":")) for r in records]
    (out / "leaks.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    (out / "leaks.json").write_text(json.dumps(records, indent=1) + "\n", encoding="utf-8")
    width = max(len(r["Lib"]) for r in records)
    for r in records:
        if r.get("Invalid"):
            print(f"{r['Lib']:<{width}}  invalid: {r.get('Note')}")
            continue
        kb = f"{r['KBPerDeparted']:+.1f} KB (+/- {r['KBNoise']:.1f})" if "KBPerDeparted" in r else "no KB"
        print(f"{r['Lib']:<{width}}  still held {r['Retained']} of {r['Departed']}, {kb} per departed player, "
              f"rejoined set up {r['RejoinsAdmitted']} of {r['Rejoins']}" + (f"; {r['Note']}" if r.get("Note") else ""))
    failures = check_known(records) + failures
    for f in failures:
        print(f"known answer failed: {f}", file=sys.stderr)
    print(f"{len(records)} libraries -> {out / 'leaks.txt'}, {out / 'leaks.json'}; "
          + controls_said(records, harness, failures))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
