"""The docs site's benchmark data: run with python bench/tests/test_site_data.py. The standings need node."""
import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))

import report  # noqa: E402
import site_data  # noqa: E402
import test_report as tr  # noqa: E402

MODES = [("SignetOff", "Signet", "0.1.0 Off"), ("SignetSigned", "Signet", "0.1.0 Integrity signed S2C")]
LIBS = tr.LIBS + [("RemoteEvent", "Baseline", "engine")] + MODES
# The library whose synthetic figures an entry takes. With Alpha's, SignetOff would come before Signet, were it ranked.
LIKE = {"RemoteEvent": "Delta", "SignetOff": "Alpha", "SignetSigned": "Signet"}
CPU = {"Alpha": 1.0, "Signet": 2.0, "Beta": 3.0, "Gamma": 4.0, "Delta": 5.0, "RemoteEvent": 6.0}
CPU_OF_MODES = {"SignetOff": 0.5, "SignetSigned": 2.5}
CONFIG = dict(tr.CONFIG, StressRate=1200, CrowdEntities=150, CrowdRate=30)
PRIVATE = {"RunId": "main-run", "JobId": "job-1234", "PlaceId": 987654321, "PCName": "DESKTOP-TEST"}


def run_record(run_id, config, players=1):
    rec = tr.run_record(run_id, config, fmt=22)
    rec.update(PRIVATE, RunId=run_id, Players=players)
    rec["RunInfo"].update(Players=players, PingMs=84.8)
    return rec


def full_run(unsettled=(), without=(), players=1, libs=LIBS) -> list[dict]:
    """Every scenario that the page needs, for each library of LIBS. unsettled: (library, scenario) whose server CPU did
    not settle; without: scenarios that were not run."""
    out = [run_record("main-run", CONFIG, players)]
    out.append({"Type": "SpanProbe", "RunId": "main-run", "Method": "os.clock() span", "Server": tr.span_realm("Server"),
                "Clients": {"Player1": tr.span_realm("Client")}})
    cpu = {**CPU, **CPU_OF_MODES}
    for lib, kind, version in libs:
        like = LIKE.get(lib, lib)
        for scen in tr.REAL + ["StateCrowd", "StateKeyed"]:
            if scen in without:
                continue
            summary = {"SrvSpanCpuMsPerSec": cpu[lib], "SrvSpanCpuNoiseMsPerSec": 0.1, "CliSpanCpuMsPerSec": cpu[lib] / 10,
                       "CliSpanCpuNoiseMsPerSec": 0.01, "CliSpanFrameCapped": 1, "CliFrameCapped": 1}
            if (lib, scen) in unsettled:
                summary["SrvSpanCpuDisturbed"] = "server floor 9 > 1.000 ms/s in every attempt"
            if scen == "StateCrowd":
                summary.update(StateAgeMeanMs=60 + cpu[lib], StateAgeP99Ms=80, StateSamples=1000, StateStarved=0, StateAppliedPct=100)
            if scen == "StateKeyed":
                summary.update(StateConvergeMs=70, StateKBps=tr.TRAFFIC[like], StateMatch=True)
            rec = tr.result(like, kind, version, scen, "main-run", summary=summary)
            rec["Lib"] = rec["Summary"]["Lib"] = lib
            out.append(rec)
    return out


def security_run() -> list[dict]:
    out = [run_record("security-run", dict(CONFIG, RelaxLimits=False, Scenarios="Security"))]
    for lib, kind, version in LIBS:
        for scen, label in tr.SEC_SCEN:
            rec = tr.attack({"RemoteEvent": "Alpha", "SignetOff": "Beta"}.get(lib, LIKE.get(lib, lib)), kind, version, scen, label, "security-run")
            rec["Lib"] = rec["Summary"]["Lib"] = lib
            out.append(rec)
    return out


@unittest.skipUnless(tr.NODE, "needs node")
class SiteDataTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix="site-data-test-")
        cls.folder = Path(cls.tmp.name)
        cls.inputs = cls.write(full_run(unsettled={("Beta", "EntitiesMoving20")}), security_run())
        cls.data = site_data.site_data(cls.inputs)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    @classmethod
    def write(cls, full, security, folders=("2026-12-30-live", "2026-12-28-security")):
        out = []
        for folder, records in zip(folders, (full, security)):
            path = Path(tempfile.mkdtemp(dir=cls.folder)) / folder / "results.json"
            path.parent.mkdir()
            path.write_text(json.dumps(records), encoding="utf-8")
            out.append(str(path))
        return out

    def chart(self, scenario, metric):
        return next(c["rows"] for c in self.data["charts"] if (c["scenario"], c["metric"]) == (scenario, metric))

    def test_places_are_the_reports(self):
        page = self.folder / "report.html"
        page.write_text(report.render_html(report.build_report(self.inputs, date="2026-12-30")), encoding="utf-8")
        st = tr.standings(page)
        label = lambda lib: "Signet" if lib == st["primary"] else lib  # noqa: E731
        self.assertEqual({s["name"]: s["place"][0] for s in self.data["setups"]}, {label(r["lib"]): r["position"] for r in st["overall"]["rows"]})
        self.assertEqual([s["place"][0] for s in self.data["setups"]], sorted(s["place"][0] for s in self.data["setups"]))
        for cat in site_data.CATEGORIES:
            own = {s["name"]: s["places"][cat] for s in self.data["setups"]}
            rows = [r["position"] for r in st["cats"][cat]["rows"]]
            self.assertEqual(own, {label(r["lib"]): [r["position"], rows.count(r["position"])] for r in st["cats"][cat]["rows"]}, cat)
        for c in self.data["charts"]:
            ranks = {label(r["lib"]): r["ranks"].get(c["scenario"]) for r in st["metrics"][c["metric"]]["rows"]}
            self.assertEqual({r["name"]: (r.get("place") or [None])[0] for r in c["rows"]}, ranks, c["metric"])

    def test_values_are_the_captures(self):
        self.assertEqual({r["name"]: r["value"] for r in self.chart("EntitiesMoving20", "SrvSpanCpuMsPerSec")}, CPU)
        self.assertEqual({r["name"]: r["value"] for r in self.chart("SmallEvents", "SenderBytesPerMsg")},
                         dict(tr.TRAFFIC, RemoteEvent=tr.TRAFFIC["Delta"]))
        self.assertEqual((self.data["date"], self.data["securityDate"], self.data["workloads"]), ("2026-12-30", "2026-12-28", 7))
        again = next(a for a in self.data["attacks"] if a["id"] == "RemoteSpyRefire")
        self.assertEqual(next(r["copies"] for r in again["rows"] if r["name"] == "Signet"), 1)

    def test_the_mean_rank_explains_every_place(self):
        for cat in site_data.CATEGORIES:
            for s in self.data["setups"]:
                self.assertEqual(s["places"][cat][0], 1 + sum(o["means"][cat] < s["means"][cat] for o in self.data["setups"]), (cat, s["name"]))

    def test_the_other_modes_stand_beside_signet(self):
        names = ["Signet (Off)", "Signet (S2C signed)"]
        self.assertEqual([m["name"] for m in self.data["modes"]], names)
        self.assertEqual([m["version"] for m in self.data["modes"]], ["0.1.0", "0.1.0"])
        for part in self.data["charts"] + self.data["attacks"]:
            self.assertEqual([m["name"] for m in part["modes"]], names)
        ranked = {s["name"] for s in self.data["setups"]}
        self.assertFalse(ranked & set(names))
        page = self.folder / "modes.html"
        page.write_text(report.render_html(report.build_report(self.inputs, date="2026-12-30")), encoding="utf-8")
        stand = tr.computed(page, "Object.fromEntries(Object.entries(C.variantStand).map(([v, s]) => [v, [s.overall.position, s.overall.score, "
                                  "Object.fromEntries(Object.entries(s.cats).map(([id, c]) => [id, c.position]))]]))")
        for m, lib in zip(self.data["modes"], ("Signet Off", "Signet Integrity (signed S2C)")):
            position, score, cats = stand[lib]
            self.assertEqual((m["place"][0], {k: v[0] for k, v in m["places"].items()}), (position, cats), lib)
            self.assertAlmostEqual(m["score"], score, 3)
        chart = next(c for c in self.data["charts"] if (c["scenario"], c["metric"]) == ("EntitiesMoving20", "SrvSpanCpuMsPerSec"))
        self.assertEqual([(m["value"], m["place"]) for m in chart["modes"]], [(0.5, [1, 1]), (2.5, [2, 1])])
        self.assertEqual(next(r["place"] for r in chart["rows"] if r["name"] == "Alpha"), [1, 1])

    def test_a_mode_takes_no_place_from_anybody(self):
        page = self.folder / "alone.html"
        alone = self.write(full_run(unsettled={("Beta", "EntitiesMoving20")}, libs=LIBS[:-2]), [r for r in security_run() if r.get("Lib") not in ("SignetOff", "SignetSigned")])
        page.write_text(report.render_html(report.build_report(alone, date="2026-12-30")), encoding="utf-8")
        st = tr.standings(page)
        self.assertEqual({s["name"]: s["place"][0] for s in self.data["setups"]},
                         {"Signet" if r["lib"] == st["primary"] else r["lib"]: r["position"] for r in st["overall"]["rows"]})
        with self.assertRaises(SystemExit) as stop:
            site_data.site_data(alone)
        self.assertIn("Signet (Off) has no place", str(stop.exception))

    def test_a_reading_that_did_not_settle_has_no_place_and_comes_last(self):
        last = self.chart("EntitiesMoving20", "SrvSpanCpuMsPerSec")[-1]
        self.assertEqual(last, {"name": "Beta", "value": 3, "unsettled": True})

    def test_holds_nothing_private(self):
        text = site_data.as_text(self.data)
        self.assertEqual(json.loads(text), self.data)
        for word in [*map(str, PRIVATE.values()), "Player1", "security-run", "2026-12-30-live", "results.json", str(self.folder), "Integrity", "84.8", "pingMs"]:
            self.assertNotIn(word, text)
        self.assertNotRegex(text, r"[A-Za-z]:[\\/]|\bD\d{2,3}\b")

    def test_the_order_of_the_inputs_does_not_matter(self):
        self.assertEqual(site_data.site_data(self.inputs[::-1]), self.data)

    def test_stops_rather_than_write_half_a_page(self):
        full, security = full_run(), security_run()
        cases = {
            "the page needs both": [self.inputs[0], self.inputs[0].replace("results.json", "none.json")],
            "with one": self.write(full_run(players=2), security),
            "not ranked in these runs: StateSync": self.write(full_run(without={"StateCrowd", "StateKeyed"}), security),
            "with --date": self.write(full, security, ("live", "2026-12-28-security")),
        }
        Path(cases["the page needs both"][1]).write_text("[]", encoding="utf-8")
        for words, inputs in cases.items():
            with self.subTest(words), self.assertRaises(SystemExit) as stop:
                site_data.site_data(inputs)
            self.assertIn(words, str(stop.exception))
        dated = site_data.read_runs(cases["with --date"], "2027-01-02", None)
        self.assertEqual(dated["main"]["date"], "2027-01-02")

    def test_the_command_writes_the_file(self):
        out = self.folder / "data" / "benchmark.json"
        with contextlib.redirect_stdout(io.StringIO()) as said:
            site_data.main([*self.inputs, "--out", str(out)])
        self.assertEqual(json.loads(out.read_text(encoding="utf-8")), self.data)
        self.assertIn("Signet: ", said.getvalue())


if __name__ == "__main__":
    unittest.main()
