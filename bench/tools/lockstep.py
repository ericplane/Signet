#!/usr/bin/env python3
"""Compare lockstep CPU measurements across Play sessions.

    python bench/tools/lockstep.py session1.txt session2.txt
    python bench/tools/lockstep.py all.txt --out bench/results/lockstep

Pass sink logs or pasted Output from Config.Lockstep or the Lockstep preset. One file
can contain several sessions. CPU speed moves cold send times together, so use at
least five sessions for publication. The command warns below five, prints Markdown
and writes lockstep.md and lockstep.json. It exits with status 1 without usable
Lockstep records.

For each case, Us combines the middle 80% of first and later send times with equal
weight per position. Report each session, the median and range, the first-position
median and the ratio to a control timed in the same frames. Take the median ratio
over frames, then over sessions.

Calib measures native computation and Chase measures memory latency. Neither ranks.
Flag a session if either call probe differs by more than 5% from its case median.
Show medians again without flagged sessions. Whole frames are too noisy to flag
sessions.

Frame measures one S1@20 sender per due frame. Subtract Idle over that frame and the
next two. Report the median net cost and its standard error, the gap to the row above
in standard errors, frame components, send time and other work. Gaps below two
standard errors are unresolved. The untrimmed mean includes collection spikes.

Setup includes ServerReadyMs in ServerSetupMs and lists ClientReadyMs.
RunInfo.ColdCompile indicates separate cold builds. Tick order reads "ok" only if the
tick precedes every library callback in every audited frame.
"""
import argparse
import json
import statistics
import sys
from collections import OrderedDict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import collect  # noqa: E402

MIN_SESSIONS = 5
PROBE_TOLERANCE = 0.05
# Require a gap of at least two standard errors to resolve adjacent Frame rows.
RESOLVED_SE = 2.0


def median(xs):
    xs = [x for x in xs if isinstance(x, (int, float))]
    return statistics.median(xs) if xs else None


def fmt(v, f="{:.2f}"):
    return "-" if v is None else f.format(v)


def median_se(ses):
    """Divide the root sum of squared errors by the session count. From three sessions
    on, multiply by 1.2533 for the median. Return None if any error is missing.
    """
    if not ses or any(not isinstance(x, (int, float)) for x in ses):
        return None
    k = len(ses)
    return (sum(x * x for x in ses) ** 0.5) / k * (1.2533 if k >= 3 else 1.0)


def sessions_of(records):
    """Group by RunId. Records without an ID follow the preceding Run in their input."""
    out = OrderedDict()
    current = None
    for rec in records:
        rid = rec.get("RunId") or current or "unknown"
        if rec.get("Type") == "Run":
            current = rid
        s = out.setdefault(rid, {"RunId": rid, "Run": None, "Setups": OrderedDict(), "Cases": OrderedDict()})
        t = rec.get("Type")
        if t == "Run":
            s["Run"] = rec
        elif t == "Setup" and rec.get("Lib"):
            s["Setups"][rec["Lib"]] = rec
        elif t == "Lockstep" and rec.get("Case") and not rec.get("Error"):
            s["Cases"][rec["Case"]] = rec
    return OrderedDict((k, v) for k, v in out.items() if v["Cases"])


def build(sessions):
    case_ids = []
    for s in sessions.values():
        for c in s["Cases"]:
            if c not in case_ids:
                case_ids.append(c)
    # Compare each session's probes with the median for the same case.
    flags = {}
    probe_med = {}
    for c in case_ids:
        for probe in ("Calib", "Chase"):
            vals = []
            for s in sessions.values():
                row = next((r for r in (s["Cases"].get(c) or {}).get("Sides", []) if r.get("Name") == probe), None)
                if row and isinstance(row.get("Us"), (int, float)):
                    vals.append(row["Us"])
            probe_med[(c, probe)] = median(vals)
    for rid, s in sessions.items():
        worst = []
        for c, rec in s["Cases"].items():
            if rec.get("Class") == "Frame":
                continue
            for row in rec.get("Sides", []):
                m = probe_med.get((c, row.get("Name")))
                if row.get("Probe") and m and isinstance(row.get("Us"), (int, float)):
                    dev = row["Us"] / m - 1
                    if abs(dev) > PROBE_TOLERANCE:
                        worst.append(f"{c} {row['Name']} {dev:+.1%}")
        flags[rid] = worst
    cases = OrderedDict()
    for c in case_ids:
        sides = OrderedDict()
        control = None
        frame_class = False
        for rid, s in sessions.items():
            rec = s["Cases"].get(c)
            if not rec:
                continue
            control = control or rec.get("Control")
            frame_class = frame_class or rec.get("Class") == "Frame"
            for row in rec.get("Sides", []):
                d = sides.setdefault(row["Name"], {"Name": row["Name"], "Probe": bool(row.get("Probe")),
                                                   "Family": row.get("Family"), "Sessions": OrderedDict()})
                d["Sessions"][rid] = row
        table = []
        for name, d in sides.items():
            per = d["Sessions"]
            us = [r.get("Us") for r in per.values()]
            clean = [r.get("Us") for rid, r in per.items() if not flags.get(rid)]
            ratios = [r.get("PairedRatio") if r.get("PairedRatio") is not None else r.get("Ratio")
                      for r in per.values()]
            numeric = [x for x in us if isinstance(x, (int, float))]
            table.append({
                "Name": name,
                "Probe": d["Probe"],
                "Family": d["Family"],
                "Sessions": len(per),
                "UsMedian": median(us),
                "UsMin": min(numeric) if numeric else None,
                "UsMax": max(numeric) if numeric else None,
                "UsMedianUnflagged": median(clean) if len(clean) < len(us) else None,
                "FirstMedian": median([r.get("FirstUs") for r in per.values()]),
                "RatioMedian": median(ratios),
                "RatioMin": min([x for x in ratios if isinstance(x, (int, float))], default=None),
                "RatioMax": max([x for x in ratios if isinstance(x, (int, float))], default=None),
                "PerSession": [per[rid].get("Us") if rid in per else None for rid in sessions],
                "Errors": sum(int(r.get("Errors") or 0) for r in per.values()),
            })
            if frame_class:
                for key in ("NetSnapUs", "NetAfterUs", "SendUs", "OutsideUs", "SnapUs", "NetMeanUs"):
                    table[-1][key + "Median"] = median([r.get(key) for r in per.values()])
                table[-1]["Kernel"] = next((r.get("Kernel") for r in per.values() if r.get("Kernel")), None)
                table[-1]["NetSE"] = None if d["Probe"] else median_se([r.get("NetSE") for r in per.values()])
        table.sort(key=lambda r: (r["Probe"], r["UsMedian"] if r["UsMedian"] is not None else float("inf")))
        if frame_class:
            # Express the distance to the row above in standard errors.
            above = None
            for r in table:
                if r["Probe"] or r["UsMedian"] is None:
                    continue
                if above is not None:
                    gap = r["UsMedian"] - above["UsMedian"]
                    r["GapAbove"] = gap
                    if r["NetSE"] is not None and above["NetSE"] is not None:
                        se = (r["NetSE"] ** 2 + above["NetSE"] ** 2) ** 0.5
                        r["GapAboveSE"] = gap / se if se > 0 else None
                above = r
        cases[c] = {"Case": c, "Control": control, "Rows": table}
        if frame_class:
            cases[c]["Class"] = "Frame"
    return case_ids, cases, flags


def render(sessions, cases, flags):
    out = ["# Lockstep CPU table", ""]
    n = len(sessions)
    out.append(f"{n} session(s). Method: each case times one send per library per due frame in one Play session, a "
               "fresh random order per frame (no two entries of one code family in a row), fresh identical payloads; "
               "Us = the 10-90 % trimmed means of first-in-frame and later samples evened over positions; ratio = "
               "the median per-frame ratio to the control timed in the same frames.")
    out.append("")
    if n < MIN_SESSIONS:
        out.append(f"**Fewer than {MIN_SESSIONS} sessions: the session draw (about 7 % log sd on S1) is not averaged "
                   "out; do not publish these medians.**")
        out.append("")
    out.append("## Sessions")
    out.append("")
    out.append("| # | Run | Engine | Signet source | Compiled cold | Order | Probe flag | Tick order |")
    out.append("|---:|---|---|---|---|---|---|---|")
    for i, (rid, s) in enumerate(sessions.items(), 1):
        run = s["Run"] or {}
        info = run.get("RunInfo") or {}
        first = next(iter(s["Cases"].values()))
        cold = info.get("ColdCompile")
        late = [f"{c} late in {rec['TickLate']} frames" for c, rec in s["Cases"].items() if rec.get("TickLate")]
        out.append(f"| {i} | {rid[:8]} | {run.get('EngineVersion') or info.get('EngineVersion') or '-'} | "
                   f"{run.get('SourceHash') or info.get('SourceHash') or '-'} | "
                   f"{'yes (' + str(cold) + ' scripts)' if cold else 'no (built without coldcopies.luau)'} | "
                   f"{first.get('Order', '-')} | {'; '.join(flags.get(rid) or []) or '-'} | {'; '.join(late) or 'ok'} |")
    out.append("")
    for c, case in cases.items():
        control = case["Control"]
        out.append(f"## {c}")
        out.append("")
        if case.get("Class") == "Frame":
            render_frame(out, case, n)
            continue
        heads = " | ".join(f"s{i}" for i in range(1, n + 1))
        out.append(f"| Side | Us median [min-max] | without flagged | first-in-frame | ratio to {control or '-'} "
                   f"[min-max] | {heads} |")
        out.append("|---|---:|---:|---:|---:|" + "---:|" * n)
        for r in case["Rows"]:
            name = r["Name"] + (" (probe)" if r["Probe"] else "")
            per = " | ".join(fmt(x) for x in r["PerSession"])
            rng = f"{fmt(r['UsMedian'])} [{fmt(r['UsMin'])}-{fmt(r['UsMax'])}]"
            ratio = (f"{fmt(r['RatioMedian'], '{:.3f}')} [{fmt(r['RatioMin'], '{:.3f}')}-"
                     f"{fmt(r['RatioMax'], '{:.3f}')}]" if r["RatioMedian"] is not None else "-")
            errs = f" (errors {r['Errors']})" if r["Errors"] else ""
            out.append(f"| {name}{errs} | {rng} | {fmt(r['UsMedianUnflagged'])} | {fmt(r['FirstMedian'])} | "
                       f"{ratio} | {per} |")
        out.append("")
    libs = []
    for s in sessions.values():
        for lib in s["Setups"]:
            if lib not in libs:
                libs.append(lib)
    if libs:
        out.append("## Library setup (medians over sessions)")
        out.append("")
        out.append("| Library | Server setup ms | of it ServerReady ms | Client ready ms | Kernel |")
        out.append("|---|---:|---:|---:|---|")
        for lib in libs:
            recs = [s["Setups"][lib] for s in sessions.values() if lib in s["Setups"]]
            kernels = sorted({str(r.get("Kernel")) for r in recs if r.get("Kernel") is not None})
            out.append(f"| {lib} | {fmt(median([r.get('ServerSetupMs') for r in recs]), '{:.1f}')} | "
                       f"{fmt(median([r.get('ServerReadyMs') for r in recs]), '{:.1f}')} | "
                       f"{fmt(median([r.get('ClientReadyMs') for r in recs]), '{:.1f}')} | {', '.join(kernels) or '-'} |")
        out.append("")
    return "\n".join(out)


def render_frame(out, case, n):
    """Compare the whole S1@20 snapshot period with Idle."""
    out.append("S1@20's whole server frame, one side per due frame: the frame-work span of the side's due frame and "
               "the two frames after it, net of the Idle side's (us per snapshot period). "
               "Never ranked against the per-call cases. +- is the median's standard error; a gap to the row above "
               f"under {RESOLVED_SE:g} standard errors is not resolved. Work a library causes 3 or more frames after "
               "its send is not charged to it (it reads low by about that much).")
    out.append("")
    heads = " | ".join(f"s{i}" for i in range(1, n + 1))
    out.append(f"| Side | Kernel | Net us median [min-max] | vs the row above | due frame net | 2 frames after net | "
               f"send call | outside the call | untrimmed net | {heads} |")
    out.append("|---|---|---:|---:|---:|---:|---:|---:|---:|" + "---:|" * n)
    for r in case["Rows"]:
        name = r["Name"] + (" (probe)" if r["Probe"] else "")
        per = " | ".join(fmt(x) for x in r["PerSession"])
        se = f" +- {fmt(r['NetSE'])}" if r.get("NetSE") is not None else ""
        rng = f"{fmt(r['UsMedian'])}{se} [{fmt(r['UsMin'])}-{fmt(r['UsMax'])}]"
        gap = "-"
        if r.get("GapAbove") is not None:
            ratio = r.get("GapAboveSE")
            gap = f"+{fmt(r['GapAbove'])}" + ("" if ratio is None else
                                             f" ({ratio:.1f} SE{'' if ratio >= RESOLVED_SE else ', not resolved'})")
        errs = f" (errors {r['Errors']})" if r["Errors"] else ""
        out.append(f"| {name}{errs} | {r.get('Kernel') or '-'} | {rng} | {gap} | {fmt(r.get('NetSnapUsMedian'))} | "
                   f"{fmt(r.get('NetAfterUsMedian'))} | {fmt(r.get('SendUsMedian'))} | "
                   f"{fmt(r.get('OutsideUsMedian'))} | {fmt(r.get('NetMeanUsMedian'))} | {per} |")
    out.append("")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="session logs (all.txt or pasted Output)")
    ap.add_argument("--out", default=str(HERE.parent / "results" / "lockstep"))
    args = ap.parse_args(argv)
    texts = [Path(p).read_text(encoding="utf-8", errors="replace") for p in args.inputs]
    records = collect.parse_lines(texts)
    collect.check_format(records, ", ".join(args.inputs))
    sessions = sessions_of(records)
    if not sessions:
        print("no Lockstep records found (run with Config.Lockstep or Preset = \"Lockstep\")", file=sys.stderr)
        return 1
    case_ids, cases, flags = build(sessions)
    md = render(sessions, cases, flags)
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "lockstep.md").write_text(md + "\n", encoding="utf-8")
    (out / "lockstep.json").write_text(json.dumps({
        "Sessions": [{"RunId": rid, "Flags": flags.get(rid) or [], "Cases": s["Cases"],
                      "Setups": s["Setups"], "RunInfo": (s["Run"] or {}).get("RunInfo")}
                     for rid, s in sessions.items()],
        "Cases": cases,
    }, indent=1), encoding="utf-8")
    print(md)
    return 0


if __name__ == "__main__":
    sys.exit(main())
