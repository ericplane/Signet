"""
Writes the numbers behind the docs site's benchmark page (docs-site/src/pages/benchmark.astro).

Usage:
    python bench/tools/site_data.py <full run> <security run> [--date YYYY-MM-DD] [--security-date YYYY-MM-DD]
        [--out docs-site/src/data/benchmark.json]

Both inputs are what report.py takes: a capture log or collect.py's results.json. A run's date is read from the name of
its folder (bench-results/runs/2026-12-30-live2) or of its file; the two options name a date that neither carries.

Every place comes from the report page's own compute block, run under node, so the site and the report cannot disagree.
This script chooses which figures the site shows and never ranks anything. The words are the page's: the file holds
names, versions, places and values, and nothing about the server, the player or the PC of the run.
One entry of each library is ranked; Signet's other two modes stand beside it with the places they would have in its stead.
"""
import argparse
import json
import re
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
import report  # noqa: E402  (same folder)

OUT = HERE.parents[1] / "docs-site" / "src" / "data" / "benchmark.json"
CATEGORIES = ("Bandwidth", "CPU", "Latency", "Security", "StateSync")

# The charts of the page: the category, the scenario, the metric that ranks it and the figure that is shown. Bandwidth
# ranks bytes per message, and the page shows the same traffic in KB/s.
CHARTS = [
    ("Bandwidth", "EntitiesMoving20", "SenderBytesPerMsg", "SenderKBps"),
    ("Bandwidth", "SmallEvents", "SenderBytesPerMsg", "SenderKBps"),
    ("CPU", "EntitiesMoving20", "SrvSpanCpuMsPerSec", "SrvSpanCpuMsPerSec"),
    ("CPU", "SmallEvents", "CliSpanCpuMsPerSec", "CliSpanCpuMsPerSec"),
    ("Latency", "EntitiesMoving20", "LatP50Ms", "LatP50Ms"),
    ("Latency", "SmallEventsStress", "LatP99Ms", "LatP99Ms"),
    ("StateSync", "StateCrowd", "StateCrowdKBps", "StateCrowdKBps"),
    ("StateSync", "StateCrowd", "StateSrvCpuMsPerSec", "SrvSpanCpuMsPerSec"),
]
# The run's settings that the page's sentences name.
SETTINGS = {"entities": "EntityCount", "entityRate": "EntityRateLow", "smallRate": "SmallRate", "stressRate": "StressRate",
            "crowdEntities": "CrowdEntities", "crowdRate": "CrowdRate"}
ATTACK_SETTINGS = {"replays": "Replays", "malformed": "GarbageCalls", "oversized": "OversizeCalls"}

# The names of Signet's other two modes, by the entry in the report's dataset that has the mode.
MODES = [
    ("Signet (Off)", lambda info: info["mode"] == "Off"),
    ("Signet (S2C signed)", lambda info: info["mode"] == "Integrity" and info.get("signed")),
]

# One expression over the report's computed standings (C and RC, see report.COMPUTED). A place is [place, how many
# share it]. A reading that did not settle has no place of its own in its scenario: it carries the one it counts with.
# One entry of a library is ranked. Signet's other modes are not: each has the places it would have in the default
# entry's stead, from the report's variantStand.
EXPR = r"""((charts) => {
  const placed = (rows, lib, of) => { const own = rows.find((r) => r.lib === lib); return own ? [of(own), rows.filter((r) => of(r) === of(own)).length] : null; };
  const inScenario = (metric, scen, lib) => {
    const row = metric.rows.find((r) => r.lib === lib);
    if (!row) return {};
    if (row.ranks[scen] === undefined) return { counts: row.counted[scen], unsettled: true };
    return { place: placed(metric.rows, lib, (r) => r.ranks[scen]) };
  };
  const ranked = [...C.ranked].sort((a, b) => a.localeCompare(b));
  const used = (cats) => Object.entries(cats).filter(([, c]) => c.measured && c.rows.length);
  const measured = used(C.cats);
  const main = { cats: C.cats, overall: C.overall };
  const variants = Object.values(C.variantStand).map((s) => ({ lib: s.lib, info: s.info, cats: s.vcats, overall: RC.overallStanding(s.vcats, C.include, s.swap) }));
  const own = (rows, lib) => rows.find((r) => r.lib === lib) || {};
  const standing = (lib, { cats, overall }) => ({
    lib,
    place: placed(overall.rows, lib, (r) => r.position),
    score: own(overall.rows, lib).score,
    places: Object.fromEntries(used(cats).map(([id, c]) => [id, placed(c.rows, lib, (r) => r.position)])),
    means: Object.fromEntries(used(cats).map(([id, c]) => [id, own(c.rows, lib).score])),
  });
  const cells = Object.fromEntries(measured.map(([id, c]) => [id, id === 'Security'
    ? c.tests.filter((t) => t.scored.some((r) => r.lib === C.primary)).map((t) => ({ scenario: t.id, place: placed(t.scored, C.primary, (r) => r.rank) }))
    : c.metrics.filter((m) => m.measured).flatMap((m) => m.scenarios.map((s) => Object.assign({ scenario: s, metric: m.metric.key }, inScenario(m, s, C.primary))))]));
  const drawn = charts.map(([category, scenario, by, shown]) => {
    const metricIn = (cats) => (cats[category].all || cats[category].metrics).find((m) => m.metric.key === by);
    const metric = metricIn(C.cats);
    if (!metric || !metric.measured || !metric.scenarios.includes(scenario)) return { category, scenario, metric: by, rows: [], modes: [] };
    const bar = (lib, cats) => {
      const row = own(C.cur.byScen.get(scenario), lib);
      return Object.assign({ lib, value: row[shown], lost: row.LossPct > 0 ? row.LossPct : undefined }, inScenario(metricIn(cats), scenario, lib));
    };
    return { category, scenario, metric: by, rows: ranked.map((lib) => bar(lib, C.cats)), modes: variants.map((v) => bar(v.lib, v.cats)) };
  });
  const facts = RC.SECURITY_FACTS;
  const value = (row, key) => RC.metricValue(row, facts.find((f) => f.key === key));
  const attacked = (t, { lib, row, ranks }) => {
    const again = t.id === 'RemoteSpyRefire';
    return {
      lib,
      invalid: value(row, 'InvalidValues'), errors: value(row, 'ServerErrors'), stallMs: value(row, 'FrameStallMs'), heapMB: value(row, 'HeapOverMB'),
      copies: again ? value(row, 'ReachedHandler') : null,
      raw: again ? value(row, 'RawReachedHandler') : null, own: again ? value(row, 'ApiReachedHandler') : null,
      place: 'ReachedHandler' in ranks ? placed(t.scored, lib, (r) => r.ranks.ReachedHandler) : null,
    };
  };
  const attacks = C.cats.Security.tests.map((t) => ({ id: t.id, cutOff: t.unranked.filter((u) => u.reason === 'blocked before').map((u) => u.lib),
    rows: t.scored.map((r) => attacked(t, r)),
    modes: variants.flatMap((v) => v.cats.Security.tests.filter((x) => x.id === t.id).flatMap((x) => x.scored.filter((r) => r.lib === v.lib).map((r) => attacked(x, r)))) }));
  return { primary: C.primary, used: C.overall.used, skipped: C.overall.skipped, measured: measured.map(([id]) => id), limits: C.limits,
    workloads: (C.metrics.SenderBytesPerMsg.scenarios || []).length, setups: ranked.map((lib) => standing(lib, main)),
    modes: variants.map((v) => Object.assign({ info: v.info }, standing(v.lib, v))),
    cells, charts: drawn, attacks, ranges: RC.placeRanges(C, RC.drawPlaces(C)) };
})"""


def date_of(path: str, given: str | None) -> str | None:
    """The date a run's folder or file name starts with, unless one is given."""
    if given:
        return given
    p = Path(path).resolve()
    for name in (p.name, p.parent.name):
        found = re.match(r"\d{4}-\d{2}-\d{2}(?!\d)", name)
        if found:
            return found.group()
    return None


def number(v, digits=3):
    """A figure as the file holds it: rounded, and without a fraction where it has none."""
    if not report.finite(v):
        return None
    v = round(v, digits)
    return int(v) if v == int(v) else v


def without_empty(d: dict) -> dict:
    return {k: v for k, v in d.items() if v is not None}


def read_runs(paths: list[str], date: str | None, security_date: str | None) -> dict:
    """What the two runs say about themselves: their dates and settings."""
    out = {}
    for path in paths:
        for rec in report.read_input(path)["records"]:
            if rec.get("Type") != "Run":
                continue
            config = rec.get("Config") or {}
            kind = "security" if config.get("Scenarios") == "Security" else "main"
            if kind in out:
                raise SystemExit(f"two {kind} runs in the inputs; pass one full run and one security run")
            out[kind] = {"date": date_of(path, security_date if kind == "security" else date), "config": config,
                         "players": rec.get("Players"), "path": path}
    if "main" in out and not out["main"]["config"].get("RelaxLimits"):
        raise SystemExit(f"{out['main']['path']}: a run without raised limits; the page says that they were raised")
    for kind, option in (("main", "--date"), ("security", "--security-date")):
        if kind not in out:
            raise SystemExit(f"no {'full' if kind == 'main' else kind} run in the inputs; the page needs both")
        if not out[kind]["date"]:
            raise SystemExit(f"{out[kind]['path']}: no date in the folder or file name; give it with {option}")
        # The page says that one player was on the server, and a server's traffic is that player's.
        if out[kind]["players"] != 1:
            raise SystemExit(f"{out[kind]['path']}: {out[kind]['players']} players; the page describes runs with one")
    return out


def standings(paths: list[str], date: str) -> tuple[dict, dict]:
    """The report's dataset for the inputs, and EXPR over its standings."""
    built = report.build_report(paths, date=date)
    with tempfile.TemporaryDirectory(prefix="site-data-") as folder:
        page = Path(folder) / "report.html"
        page.write_text(report.render_html(built), encoding="utf-8")
        return built["current"], report.computed(page, f"{EXPR}({json.dumps(CHARTS)})")


def site_data(paths: list[str], date: str | None = None, security_date: str | None = None) -> dict:
    runs = read_runs(paths, date, security_date)
    dataset, st = standings(paths, runs["main"]["date"])
    missing = [c for c in CATEGORIES if c not in st["measured"]]
    if missing or st["skipped"]:
        raise SystemExit(f"not ranked in these runs: {', '.join(missing or st['skipped'])}; the page needs every category")
    if st["limits"] != "shipped":
        raise SystemExit("the security run did not keep the libraries' shipped limits")

    primary = st["primary"]
    versions = {x["lib"]: x["version"] for x in dataset["libraries"]}
    # The report names Signet's entries by their modes ("Signet Integrity"); the page calls the ranked one "Signet".
    names = {primary: "Signet"}
    for mode, has in MODES:
        entry = next((m for m in st["modes"] if has(m["info"])), None)
        if not entry or not entry["place"] or any(not entry["places"].get(c) for c in CATEGORIES):
            raise SystemExit(f"{mode} has no place in every category of these runs; the page shows it beside Signet")
        names[entry["lib"]] = mode

    def name(lib):
        return names.get(lib, lib)

    def beside(rows):
        """The rows of Signet's other modes, in the order of MODES; an entry the page does not show is left out."""
        return [r for mode, _ in MODES for r in rows if name(r["lib"]) == mode]

    def standing(s):
        return without_empty({"name": name(s["lib"]), "version": versions[s["lib"]].split()[0] if s["lib"] in names else versions[s["lib"]],
                              "place": s["place"], "score": number(s.get("score")), "places": without_empty(s["places"]),
                              "means": without_empty({k: number(v) for k, v in s["means"].items()})})

    def bar(r):
        return without_empty({"name": name(r["lib"]), "value": number(r.get("value")), "place": r.get("place"),
                              "unsettled": r.get("unsettled"), "lost": number(r.get("lost"), 1)})

    def attacked(r):
        return without_empty({"name": name(r["lib"]), "invalid": number(r.get("invalid")), "errors": number(r.get("errors")),
                              "stallMs": number(r.get("stallMs"), 0), "heapMB": number(r.get("heapMB"), 0), "copies": number(r.get("copies")),
                              "raw": number(r.get("raw")), "own": number(r.get("own")), "place": r.get("place")})

    setups = sorted(st["setups"], key=lambda s: (s["place"] is None, s["place"] or [], name(s["lib"]).lower()))
    charts = []
    for c in st["charts"]:
        if not any(r.get("place") for r in c["rows"]):
            raise SystemExit(f"{c['metric']} is not ranked in {c['scenario']}, which the page draws")
        rows = [bar(r) for r in c["rows"]]
        last = len(rows) + 1
        rows.sort(key=lambda r: ((r.get("place") or [last])[0], r.get("value", float("inf")), r["name"].lower()))
        charts.append({"category": c["category"], "scenario": c["scenario"], "metric": c["metric"], "rows": rows,
                       "modes": [bar(r) for r in beside(c["modes"])]})

    attacks = [{"id": a["id"], "cutOff": sorted(map(name, a["cutOff"])), "rows": sorted(map(attacked, a["rows"]), key=lambda r: r["name"].lower()),
                "modes": [attacked(r) for r in beside(a["modes"])]} for a in st["attacks"]]

    def settings(run, keys):
        found = {k: run["config"].get(v) for k, v in keys.items()}
        lost = [keys[k] for k, v in found.items() if v is None]
        if lost:
            raise SystemExit(f"{run['path']}: its settings lack {', '.join(lost)}")
        return found

    attack = dict(runs["security"], config=runs["security"]["config"].get("Attack") or {})
    return {
        "date": runs["main"]["date"],
        "securityDate": runs["security"]["date"],
        "workloads": st["workloads"],
        "settings": {**settings(runs["main"], SETTINGS), **settings(attack, ATTACK_SETTINGS)},
        "setups": [standing(s) for s in setups],
        "modes": [standing(m) for m in beside(st["modes"])],
        "signet": {k: [without_empty({**c, "counts": number(c.get("counts"), 1)}) for c in cells] for k, cells in st["cells"].items()},
        "ranges": without_empty({k: v["libs"].get(primary) for k, v in st["ranges"].items()}),
        "charts": charts,
        "attacks": attacks,
    }


def as_text(data: dict) -> str:
    """JSON with one table row to a line, so a new run shows as changed rows in review."""
    def write(v, depth):
        pad = "  " * depth
        flat = json.dumps(v, ensure_ascii=False)
        if not isinstance(v, (dict, list)) or len(flat) <= 100 or (isinstance(v, dict) and "name" in v):
            return flat
        inner = [f"{pad}  {json.dumps(k, ensure_ascii=False)}: {write(x, depth + 1)}" for k, x in v.items()] if isinstance(v, dict) \
            else [f"{pad}  {write(x, depth + 1)}" for x in v]
        opening, closing = ("{", "}") if isinstance(v, dict) else ("[", "]")
        return f"{opening}\n" + ",\n".join(inner) + f"\n{pad}{closing}"
    return write(data, 0) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs=2, metavar="run", help="the full run and the security run, in any order")
    ap.add_argument("--date", help="the full run's date")
    ap.add_argument("--security-date", help="the security run's date")
    ap.add_argument("--out", type=Path, default=OUT)
    args = ap.parse_args(argv)
    if not report.NODE:
        raise SystemExit("node is not on PATH; the report's standings are computed with it")
    data = site_data(args.inputs, args.date, args.security_date)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(as_text(data), encoding="utf-8", newline="\n")
    first = [s["name"] for s in data["setups"] if s.get("place") and s["place"][0] == 1]
    signet = next((s.get("place") for s in data["setups"] if s["name"] == "Signet"), None)
    print(f"{args.out}: {data['date']}, security {data['securityDate']}, {len(data['setups'])} setups; "
          f"first: {', '.join(first)}; Signet: {signet[0] if signet else 'not ranked'}")


if __name__ == "__main__":
    main()
