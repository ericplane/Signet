#!/usr/bin/env python3
"""Check the lockstep CPU, Frame and kernel tables and the ServerReady share of setup
with synthetic records.

    python bench/tests/test_lockstep.py
"""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1] / "tools"
sys.path.insert(0, str(TOOLS))
import collect  # noqa: E402
import lockstep  # noqa: E402


def line(rec):
    return "12:00:00.000  @@BENCH " + json.dumps(rec) + "  -  Server - BenchOrchestrator:1"


def session(rid, scale=1.0, calib=40.0, cold=1071, cases=("EntitiesMoving20", "ManyEvents")):
    recs = [{"Type": "Run", "RunId": rid, "FormatVersion": collect.RUN_FORMAT, "EngineVersion": "0.700.1", "SourceHash": "abc",
             "RunInfo": {"RunId": rid, "ColdCompile": cold}},
            {"Type": "Setup", "RunId": rid, "Lib": "Signet", "ServerSetupMs": 300.0 * scale, "ServerReadyMs": 250.0,
             "ClientReadyMs": 400.0},
            {"Type": "Setup", "RunId": rid, "Lib": "Blink", "ServerSetupMs": 150.0, "ClientReadyMs": 20.0}]
    for c in cases:
        recs.append({"Type": "Lockstep", "RunId": rid, "Case": c, "Order": "AllPerFrame", "Control": "RemoteEvent",
                     "Sides": [
                         {"Name": "RemoteEvent", "Us": 200.0 * scale, "FirstUs": 220.0 * scale, "N": 100},
                         {"Name": "Blink", "Us": 40.0 * scale, "FirstUs": 45.0, "PairedRatio": 0.2, "N": 100},
                         {"Name": "Signet", "Us": 38.0 * scale, "FirstUs": 44.0, "PairedRatio": 0.19, "N": 100,
                          "Family": None},
                         {"Name": "Calib", "Probe": True, "Us": calib, "N": 100},
                         {"Name": "Chase", "Probe": True, "Us": 290.0, "N": 100},
                     ]})
    return "\n".join(line(r) for r in recs)


class LockstepTable(unittest.TestCase):
    def run_tool(self, texts):
        with tempfile.TemporaryDirectory() as d:
            paths = []
            for i, t in enumerate(texts):
                p = Path(d, f"s{i}.txt")
                p.write_text(t, encoding="utf-8")
                paths.append(str(p))
            out = Path(d, "out")
            code = lockstep.main(paths + ["--out", str(out)])
            md = (out / "lockstep.md").read_text(encoding="utf-8") if code == 0 else ""
            data = json.loads((out / "lockstep.json").read_text(encoding="utf-8")) if code == 0 else None
            return code, md, data

    def test_medians_ratios_and_flags_over_sessions(self):
        texts = [session(f"run-{i}", scale=s) for i, s in enumerate([1.0, 1.1, 0.9, 1.05, 0.95])]
        # A compute probe 15% slower must flag this session.
        texts.append(session("run-5", scale=1.2, calib=46.0))
        code, md, data = self.run_tool(texts)
        self.assertEqual(code, 0)
        rows = {r["Name"]: r for r in data["Cases"]["EntitiesMoving20"]["Rows"]}
        # The median of the six scales is 1.025.
        self.assertAlmostEqual(rows["Signet"]["UsMedian"], 38.0 * 1.025, places=6)
        self.assertAlmostEqual(rows["Signet"]["UsMin"], 38.0 * 0.9)
        self.assertAlmostEqual(rows["Signet"]["UsMax"], 38.0 * 1.2)
        # Removing the flagged session brings the median back to one.
        self.assertAlmostEqual(rows["Signet"]["UsMedianUnflagged"], 38.0)
        self.assertAlmostEqual(rows["Blink"]["RatioMedian"], 0.2)
        self.assertEqual(rows["Signet"]["Sessions"], 6)
        flagged = [s for s in data["Sessions"] if s["Flags"]]
        self.assertEqual([s["RunId"] for s in flagged], ["run-5"])
        self.assertIn("Calib +15.0%", "; ".join(flagged[0]["Flags"]))
        # Sort libraries by median and list probes last.
        names = [r["Name"] for r in data["Cases"]["EntitiesMoving20"]["Rows"]]
        self.assertEqual(names, ["Signet", "Blink", "RemoteEvent", "Calib", "Chase"])
        self.assertIn("## EntitiesMoving20", md)
        self.assertIn("## ManyEvents", md)
        self.assertIn("Calib (probe)", md)
        self.assertIn("yes (1071 scripts)", md)
        self.assertNotIn("Fewer than", md)
        # ServerReady contributes to server setup.
        self.assertIn("| Signet | 307.5 | 250.0 | 400.0 | - |", md)
        self.assertIn("| Blink | 150.0 | - | 20.0 | - |", md)

    def test_fewer_than_five_sessions_say_so(self):
        code, md, _ = self.run_tool([session("a"), session("b", cold=None)])
        self.assertEqual(code, 0)
        self.assertIn("Fewer than 5 sessions", md)
        self.assertIn("no (built without coldcopies.luau)", md)

    def test_a_capture_without_lockstep_records_is_refused(self):
        text = line({"Type": "Run", "RunId": "x", "FormatVersion": collect.RUN_FORMAT}) + "\n" + line(
            {"Type": "Result", "RunId": "x", "Lib": "Blink", "Scenario": "EntitiesMoving20", "Summary": {}})
        code, _, _ = self.run_tool([text])
        self.assertEqual(code, 1)

    def test_a_capture_in_another_format_is_refused(self):
        with self.assertRaises(SystemExit) as stop:
            self.run_tool([session("a").replace(f'"FormatVersion": {collect.RUN_FORMAT}', '"FormatVersion": 22')])
        self.assertIn("this log has format 22 and this tool reads format 23", stop.exception.code)

    def test_one_file_with_several_sessions(self):
        code, _, data = self.run_tool(["\n".join(session(f"r{i}") for i in range(5))])
        self.assertEqual(code, 0)
        self.assertEqual(len(data["Sessions"]), 5)


def frame_session(rid, scale=1.0, chase=300.0):
    """Include kernel names in setup and a Frame record after subtracting Idle."""
    recs = [{"Type": "Run", "RunId": rid, "FormatVersion": collect.RUN_FORMAT, "RunInfo": {"RunId": rid, "ColdCompile": 1071}},
            {"Type": "Setup", "RunId": rid, "Lib": "Signet", "ServerSetupMs": 300.0, "Kernel": "Blake3"},
            {"Type": "Setup", "RunId": rid, "Lib": "Blink", "ServerSetupMs": 150.0, "Kernel": "n/a"},
            {"Type": "Lockstep", "RunId": rid, "Case": "EntitiesMoving20", "Order": "AllPerFrame",
             "Control": "RemoteEvent", "Sides": [
                 {"Name": "Blink", "Us": 40.0, "Kernel": "n/a", "N": 10},
                 {"Name": "Signet", "Us": 38.0, "Kernel": "Blake3", "N": 10},
                 {"Name": "Calib", "Probe": True, "Us": 40.0, "N": 10},
                 {"Name": "Chase", "Probe": True, "Us": 290.0, "N": 10}]},
            {"Type": "Lockstep", "Class": "Frame", "RunId": rid, "Case": "Frame", "Order": "OnePerFrame",
             "Sides": [
                 {"Name": "Signet", "Kernel": "Blake3", "Us": 70.0 * scale, "NetUs": 70.0 * scale,
                  "NetSnapUs": 60.0, "NetAfterUs": 10.0, "SendUs": 20.0, "OutsideUs": 50.0, "N": 40,
                  "NetSE": 4.0, "NetMeanUs": 90.0},
                 {"Name": "Blink", "Kernel": "n/a", "Us": 35.0 * scale, "NetUs": 35.0 * scale, "NetSnapUs": 34.0,
                  "NetAfterUs": 1.0, "SendUs": 30.0, "OutsideUs": 5.0, "N": 40, "NetSE": 3.0, "NetMeanUs": 36.0},
                 {"Name": "Zap", "Kernel": "n/a", "Us": 37.0 * scale, "NetUs": 37.0 * scale, "NetSnapUs": 35.0,
                  "NetAfterUs": 2.0, "SendUs": 30.0, "OutsideUs": 7.0, "N": 40, "NetSE": 3.0, "NetMeanUs": 38.0},
                 {"Name": "Idle", "Probe": True, "Us": 0.0, "NetUs": 0.0, "N": 40},
                 {"Name": "Calib", "Probe": True, "Us": 77.0, "NetSnapUs": 77.0, "SendUs": 77.0, "N": 40},
                 # Whole frames are too noisy to flag sessions.
                 {"Name": "Chase", "Probe": True, "Us": chase, "NetSnapUs": chase, "SendUs": 290.0, "N": 40}]}]
    return "\n".join(line(r) for r in recs)


class FrameClass(unittest.TestCase):
    def test_frame_table_kernels_and_no_flags_from_whole_frames(self):
        texts = [frame_session(f"f{i}", scale=s, chase=c)
                 for i, (s, c) in enumerate([(1.0, 300.0), (1.1, 450.0), (0.9, 200.0), (1.0, 310.0), (1.0, 305.0)])]
        code, md, data = LockstepTable.run_tool(self, texts)
        self.assertEqual(code, 0)
        # Frame probes do not flag sessions.
        self.assertEqual([s["RunId"] for s in data["Sessions"] if s["Flags"]], [])
        frame = data["Cases"]["Frame"]
        self.assertEqual(frame["Class"], "Frame")
        rows = {r["Name"]: r for r in frame["Rows"]}
        self.assertAlmostEqual(rows["Signet"]["UsMedian"], 70.0)
        self.assertAlmostEqual(rows["Signet"]["OutsideUsMedian"], 50.0)
        self.assertEqual(rows["Signet"]["Kernel"], "Blake3")
        # Order the rows by net cost.
        self.assertEqual([r["Name"] for r in frame["Rows"]][:3], ["Blink", "Zap", "Signet"])
        self.assertIn("## Frame", md)
        # Five errors of 4 us give a median error near 2.24 us. The 33 us gap above Zap
        # resolves but the 2 us gap above Blink does not.
        self.assertAlmostEqual(rows["Signet"]["NetSE"], 1.2533 * (5 * 16) ** 0.5 / 5, places=6)
        self.assertIn("| Signet | Blake3 | 70.00 +- 2.24 [63.00-77.00] | +33.00 (11.8 SE) | 60.00 | 10.00 | 20.00 | "
                      "50.00 | 90.00 |", md)
        self.assertIn("| Zap | n/a | 37.00 +- 1.68 [33.30-40.70] | +2.00 (0.8 SE, not resolved) |", md)
        self.assertIn("| Blink | n/a | 35.00 +- 1.68 [31.50-38.50] | - |", md)
        self.assertIn("| Idle (probe) | - | 0.00 [0.00-0.00] |", md)
        # Servers without a signing kernel report "n/a".
        self.assertIn("| Library | Server setup ms | of it ServerReady ms | Client ready ms | Kernel |", md)
        self.assertIn("| Signet | 300.0 | - | - | Blake3 |", md)
        self.assertIn("| Blink | 150.0 | - | - | n/a |", md)
        # Keep per-call measurements separate.
        self.assertIn("| Side | Us median [min-max] |", md)

    def test_the_tick_order_column_names_late_cases(self):
        audited = frame_session("t1").replace('"Case": "Frame",', '"Case": "Frame", "TickLate": 3,')
        audited = audited.replace('"Case": "EntitiesMoving20",', '"Case": "EntitiesMoving20", "TickLate": 0,')
        code, md, _ = LockstepTable.run_tool(self, [audited, frame_session("t2").replace(
            '"Case": "Frame",', '"Case": "Frame", "TickLate": 0,')])
        self.assertEqual(code, 0)
        self.assertIn("| Probe flag | Tick order |", md)
        self.assertIn("| Frame late in 3 frames |", md)
        self.assertIn("| - | ok |", md)

    def test_collect_names_the_kernel_and_the_ready_time(self):
        text = "\n".join(line(r) for r in [
            {"Type": "Run", "RunId": "r", "FormatVersion": collect.RUN_FORMAT},
            {"Type": "Setup", "RunId": "r", "Lib": "Signet", "Version": "0.1.0 Integrity", "ServerSetupMs": 414.4,
             "ServerReadyMs": 302.2, "Kernel": "Blake3", "RemotesAtSetup": 0, "ClientsOk": 1},
            {"Type": "Setup", "RunId": "r", "Lib": "Blink", "Version": "0.18.9", "ServerSetupMs": 20.0,
             "Kernel": "n/a", "RemotesAtSetup": 3, "ClientsOk": 1},
        ])
        with tempfile.TemporaryDirectory() as d:
            p = Path(d, "run.txt")
            p.write_text(text, encoding="utf-8")
            subprocess.run([sys.executable, str(TOOLS / "collect.py"), str(p), "--out", str(Path(d, "out"))],
                           check=True, capture_output=True)
            md = Path(d, "out", "results.md").read_text(encoding="utf-8")
        self.assertIn("| Library | Version | Server setup ms | of it ServerReady ms | Kernel | Remotes created at "
                      "setup |", md)
        self.assertIn("| Signet Integrity | 0.1.0 Integrity | 414.4 | 302.2 | Blake3 | 0 | 1 | - | - | - |", md)
        self.assertIn("| Blink | 0.18.9 | 20.0 | - | n/a | 3 | 1 | - | - | - |", md)


if __name__ == "__main__":
    unittest.main()
