"""Check benchmark collection and the Markdown tables.

    python -m unittest discover -s bench/tests -p 'test_*.py'
"""
import contextlib
import copy
import io
import json
import re
import shutil
import sys
import tempfile
import unittest
from unittest import mock
from pathlib import Path

HERE = Path(__file__).resolve().parent
TOOLS = HERE.parent / "tools"
sys.path.insert(0, str(TOOLS))
import collect  # noqa: E402

REPO = HERE.parents[1]


def result(round=1, lib="Signet", **summary):
    return {"Type": "Result", "Lib": lib, "Round": round, "Scenario": "SmallEvents",
            "Summary": {"LossPct": 0, "CliOutKBps": 2, **summary}, "Supported": True}


class CollectorTests(unittest.TestCase):
    def test_a_paste_is_read_in_every_encoding_windows_saves(self):
        import report
        text = "@@BENCH " + json.dumps(result(Note="1 \u00b5s"), ensure_ascii=False) + "\r\n"
        want = collect.parse_lines([text])
        self.assertEqual(want[0]["Summary"]["Note"], "1 \u00b5s")
        with tempfile.TemporaryDirectory() as d:
            for encoding in ("utf-8", "utf-8-sig", "utf-16", "utf-16-be", "utf-16-le", "marked-be"):
                data = b"\xfe\xff" + text.encode("utf-16-be") if encoding == "marked-be" else text.encode(encoding)
                self.assertEqual(collect.parse_lines([collect.decode(data)]), want, encoding)
            saved = Path(d) / "results.json" # byte order mark before JSON
            saved.write_text(json.dumps(want), encoding="utf-8-sig")
            self.assertEqual(report.read_input(str(saved))["kind"], "results.json")

    def test_the_remote_order_probe_is_shown_per_client_and_only_for_a_run_that_has_one(self):
        probe = {"Type": "OrderProbe", "Pairs": 3000, "PerFrame": 50, "Clients": {
            "Ann": {"Pairs": 3000, "Arrived": 6000, "OutOfOrder": 0},
            "Bob": {"Pairs": 3000, "Arrived": 6000, "OutOfOrder": 4, "First": "B7 arrived where A7 was due"},
            "Cy": {"Pairs": 3000, "Arrived": 5990, "OutOfOrder": 0},
            "Di": False}}
        rendered = collect.render_md(*collect.build([{"Type": "Run"}, probe, result()]))
        section = rendered.split("## Remote order probe")[1]
        self.assertIn("- Run 1 client Ann: 3000 pairs arrived in fire order", section)
        self.assertIn("- Run 1 client Bob: 4 of 6000 arrivals out of fire order (first: B7 arrived where A7 was due)",
                      section)
        self.assertIn("- Run 1 client Cy: 5990 of 6000 arrived in time", section)
        self.assertIn("- Run 1 client Di: no reply", section)
        self.assertNotIn("Remote order probe", collect.render_md(*collect.build([{"Type": "Run"}, result()])))

    def test_a_librarys_own_frames_are_shown_per_pair_and_only_where_a_row_has_them(self):
        frames = dict(CliLibFrames={"ROut": 61.5, "RIn": 1.0}, SrvLibFrames={"RIn": 61.5, "ROut": 1})
        records = [result(1, **frames), result(2, CliLibFrames={"ROut": 60}), result(1, lib="Zap")]
        rendered = collect.render_md(*collect.build(records))
        section = rendered.split("## The library's own frames")[1].split("\n## ")[0]
        self.assertIn("| Scenario | Library | Round | client RIn | client ROut | server RIn | server ROut |", section)
        self.assertIn("| SmallEvents | Signet Integrity | 1 | 1.00 | 61.50 | 61.50 | 1.00 |", section)
        self.assertIn("| SmallEvents | Signet Integrity | 2 | - | 60.00 | - | - |", section)
        self.assertNotIn("Zap", section)
        self.assertNotIn("The library's own frames", collect.render_md(*collect.build([result(1, lib="Zap")])))

    def test_signets_phase_flush_has_its_own_table_with_the_clients_aim_and_lo(self):
        rec = result(1, CliLibFrames={"ROut": 61.5, "PhaseFlush": 59.5, "PhaseWait": 180.25, "PhaseMisses": 0.5},
                     SrvLibFrames={"RIn": 61.5})
        rec["Clients"] = [{"LibClock": {"PhaseAimUs": 4000, "PhaseLoUs": 3500}}, {"LibClock": {"PhaseAimUs": 4500}}, {}]
        rendered = collect.render_md(*collect.build([rec, result(1, lib="Zap", CliLibFrames={"ROut": 60})]))
        own = rendered.split("## The library's own frames")[1].split("\n## ")[0]
        self.assertIn("| Scenario | Library | Round | client ROut | server RIn |", own)
        self.assertNotIn("Phase", own)
        section = rendered.split("## Signet's phase flush")[1].split("\n## ")[0]
        self.assertIn("| Scenario | Library | Round | Idle | Wait | Flush | Late | Probe | Second | Sparse | Stale | Slow "
                      "| Asks | Answers | Misses | Aim (us) | Lo (us) |", section)
        self.assertIn("| SmallEvents | Signet Integrity | 1 | - | 180.25 | 59.50 | - | - | - | - | - | - | - | - | 0.50 "
                      "| 4250 | 3500 |", section)
        self.assertNotIn("Zap", section)
        self.assertNotIn("Signet's phase flush", collect.render_md(*collect.build([result(1, CliLibFrames={"ROut": 60})])))
        # Phase counters alone must never create a library frame row.
        alone = collect.render_md(*collect.build([result(1, CliLibFrames={"PhaseIdle": 240.0})]))
        self.assertNotIn("## The library's own frames", alone)
        self.assertIn("| SmallEvents | Signet Integrity | 1 | 240.00 |", alone)

    def test_rounds_and_runs_survive_and_raw_records_are_unchanged(self):
        records = [{"Type": "Run"}, result(1), result(2), {"Type": "Run"}, result(1)]
        original = copy.deepcopy(records)
        rows, *rest = collect.build(records)
        self.assertEqual(len(rows), 3)
        self.assertEqual([(r["CaptureRun"], r["Round"]) for r in rows.values()], [(1, 1), (1, 2), (2, 1)])
        self.assertEqual(records, original)
        rendered = collect.render_md(rows, *rest)
        self.assertEqual(rendered.count("| Signet Integrity |"), 3)

    def test_run_header_names_engine_source_mode_and_id(self):
        run = {"Type": "Run", "Players": 8, "EngineVersion": "0.700.1", "SourceHash": "4991dc53bffd",
               "SignetMode": "Integrity", "RunId": "abc", "Config": {"Repeat": 3}}
        rendered = collect.render_md(*collect.build([run, result()]))
        self.assertIn("Run 1: 8 client(s)", rendered)
        self.assertIn("Repeat = 3, SignetMode = Integrity, engine 0.700.1, Signet source 4991dc53bffd, run id abc.",
                      rendered)
        # Keep S1 to S8 in order, followed by workloads and S12 state sync.
        self.assertEqual(collect.SCENARIO_ORDER[collect.SCENARIO_ORDER.index("MixedBroadcast60") + 1:],
                         ["LargePayload", "InstanceRefs", "ManyEvents", "StateCrowd", "StateKeyed"])

    def test_workload_tables_add_columns_and_keep_core_tables(self):
        self.assertEqual(collect.columns_for("MixedStrings"), collect.COLUMNS)
        many = [c[1] for c in collect.columns_for("ManyEvents")]
        self.assertEqual(many[-1], "Note")
        for key in ("BytesPerMsgUp", "Remotes", "SrvSetupAllMs", "CliReadyMs", "SrvSetupAllHeapKB"):
            self.assertIn(key, many)
        rec = result(SrvOutKBps=1, CliOutKBps=2)
        rec["Scenario"] = "ManyEvents"
        rec["Server"] = {"ReceivedMany": 5}
        row = collect.report_row(rec)
        self.assertEqual(row["BothOutKBps"], 3)

    def test_state_sync_tables_rank_by_age_and_convergence(self):
        # S12 needs state columns in place of loss. Correct keyed results come first.
        # Missing adapter hooks must read "not adapted yet" so support remains clear.
        crowd = [dict(result(lib=lib, StateAgeP50Ms=p50, StateAgeP99Ms=p99, StateStarved=0, StateRegressions=0),
                      Scenario="StateCrowd") for lib, p50, p99 in (("Alpha", 30, 90), ("Beta", 20, 40))]
        keyed = [dict(result(lib=lib, StateConvergeMs=ms, StateKBps=1.5, StateMatch=ok, StateIncorrect=0 if ok else 1),
                      Scenario="StateKeyed") for lib, ms, ok in (("Alpha", 10, False), ("Beta", 50, True))]
        absent = {"Type": "Result", "Lib": "Gamma", "Round": 1, "Scenario": "StateKeyed", "Supported": False,
                  "NotAdapted": True, "Missing": ["Server.SendRecords"], "Summary": {}}
        for rec in crowd + keyed:
            rec["Summary"].pop("LossPct")
        rendered = collect.render_md(*collect.build(crowd + keyed + [absent]))
        crowd_table = rendered.split("## StateCrowd")[1].split("## StateKeyed")[0]
        keyed_table = rendered.split("## StateKeyed")[1]
        self.assertIn("State age p99 ms", crowd_table)
        self.assertLess(crowd_table.index("| Beta |"), crowd_table.index("| Alpha |"))
        self.assertIn("Late joiner converged ms", keyed_table)
        self.assertLess(keyed_table.index("| Beta |"), keyed_table.index("| Alpha |"))
        gamma = [line for line in keyed_table.splitlines() if line.startswith("| Gamma |")][0]
        self.assertIn("not adapted yet", gamma)
        self.assertNotIn("unsupported", gamma)
        self.assertIn("S12 state sync", rendered)

    def test_exact_duplicate_result_is_not_an_extra_round(self):
        self.assertEqual(len(collect.build([result(), result()])[0]), 1)

    def test_a_run_pasted_twice_reads_as_pasted_once(self):
        records = [{"Type": "Run", "RunId": "a"}, {"Type": "Setup", "Lib": "Signet", "Version": "0.1.0"},
                   {"Type": "SetupFailed", "Lib": "Zap", "Error": "x"},
                   {"Type": "Error", "Lib": "Blink", "Scenario": "SmallEvents", "Round": 1, "Error": "x"},
                   {"Type": "Attempt", "Lib": "Signet", "Scenario": "SmallEvents", "Round": 1, "Attempt": 1,
                    "Realm": "Server", "MsPerSec": 2.0, "NoiseMsPerSec": 1.5},
                   result(Attempts=2, Attempt=2), {"Type": "Done", "RunId": "a"}]
        self.assertEqual(collect.render_md(*collect.build(copy.deepcopy(records * 2))),
                         collect.render_md(*collect.build(copy.deepcopy(records))))

    def test_a_log_in_another_format_is_refused_with_one_sentence(self):
        def refusal(records, **kw):
            with self.assertRaises(SystemExit) as stop:
                collect.check_format(records, "all.txt", **kw)
            return stop.exception.code
        run = {"Type": "Run", "FormatVersion": collect.RUN_FORMAT}
        self.assertEqual(refusal([dict(run, FormatVersion=22)]),
                         "all.txt: this log has format 22 and this tool reads format 23; read it with the tools of the "
                         "version that wrote it")
        self.assertIn("this log has format unknown", refusal([{"Type": "Run"}]))
        self.assertIn("this tool reads format 22 and 23", refusal([dict(run, FormatVersion=24)], runs=(22, 23)))
        # One foreign run among several refuses the whole input.
        self.assertIn("this log has format 21", refusal([run, dict(run, FormatVersion=21)]))
        self.assertIn("this leak log has format 1 and this tool reads format 2", refusal([{"Type": "Leak", "FormatVersion": 1}]))
        # A partial paste without its Run record stays readable.
        self.assertIsNone(collect.check_format([run, result()], "all.txt"))
        self.assertIsNone(collect.check_format([result()], "all.txt"))
        import leaks
        self.assertEqual(leaks.FORMAT_VERSION, collect.LEAK_FORMAT)

    def test_the_tools_read_the_format_the_game_writes(self):
        source = (REPO / "bench" / "src" / "Server" / "Orchestrator.server.luau").read_text(encoding="utf-8")
        self.assertEqual(set(re.findall(r"\bFormatVersion = (\d+)", source)), {str(collect.RUN_FORMAT)})

    def test_the_command_refuses_a_foreign_log_before_it_writes(self):
        with tempfile.TemporaryDirectory() as d:
            log = Path(d, "old.txt")
            log.write_text(collect.PREFIX + json.dumps({"Type": "Run", "FormatVersion": 22}) + "\n", encoding="utf-8")
            with mock.patch("sys.argv", ["collect.py", str(log), "--out", str(Path(d, "out"))]):
                with self.assertRaises(SystemExit) as stop:
                    collect.main()
            self.assertIn("old.txt: this log has format 22", stop.exception.code)
            self.assertFalse(Path(d, "out").exists())

    def test_modes_survive_separate_runs(self):
        records = []
        for mode in collect.SIGNET_MODES:
            records += [{"Type": "Run", "Config": {"SignetMode": mode}}, result()]
        self.assertEqual([r["Lib"] for r in collect.build(records)[0].values()], ["Signet " + m for m in collect.SIGNET_MODES])

    def test_same_server_off_entry_reads_signet_off(self):
        # SignetOff must keep its Off label in results, setup and failures even in an
        # Integrity run.
        records = [{"Type": "Run", "Config": {"SignetMode": None}}, dict(result(), Version="0.1.0 Integrity"),
                   dict(result(lib="SignetOff"), Version="0.1.0 Off")]
        self.assertEqual([r["Lib"] for r in collect.build(records)[0].values()], ["Signet Integrity", "Signet Off"])
        setup = {"Type": "Setup", "Lib": "SignetOff", "Version": "0.1.0 Off"}
        failed = {"Type": "SetupFailed", "Lib": "SignetOff", "Version": "0.1.0 Off", "Side": "Server", "Error": "Mode Off twice"}
        _, setups, failures, *_ = collect.build([{"Type": "Run", "Config": {"SignetMode": "Integrity"}}, setup, failed])
        self.assertEqual([s["Lib"] for s in setups + failures], ["Signet Off"] * 2)
        # The adapter name leaves the library and mode unchanged.
        self.assertEqual(collect.signet_entry("Signet Off"), ("Off", "Signet"))
        self.assertIn("| Signet Off |", collect.render_md(*collect.build(records)))

    def test_same_server_off_entry_without_a_version_still_reads_signet_off(self):
        # Printed rows, client lines and setup failures can lack Version. Falling back
        # to the run mode would let SignetOff overwrite Signet Integrity.
        integrity_run = {"Type": "Run", "Config": {"SignetMode": None}}
        for rec in ({"Type": "TableRow", "Lib": "SignetOff", "Scenario": "SmallEventsStress", "Round": None,
                     "Summary": {"Lib": "SignetOff", "CliOutKBps": 2.45}},
                    {"Type": "ClientResult", "Client": "P1", "Lib": "SignetOff", "Scenario": "SmallEvents",
                     "Key": "1/SignetOff/SmallEvents", "Data": {}},
                    {"Type": "SetupFailed", "Lib": "SignetOff", "Side": "Server", "Error": "hook failed"}):
            for mode in ("Integrity", "Off"):
                self.assertEqual(collect.signet_label(rec, mode)["Lib"], "Signet Off", (rec["Type"], mode))
            # SignetOff always measures Off regardless of Version.
            self.assertEqual(collect.signet_label(dict(rec, Version="0.1.0 Integrity"), "Integrity")["Lib"], "Signet Off")
        # Put the smaller Off result first as in a table sorted by bytes.
        rows = [{"Type": "TableRow", "Lib": lib, "Scenario": "SmallEventsStress", "Round": None,
                 "Summary": {"Lib": lib, "CliOutKBps": kbps, "BytesPerMsg": b}}
                for lib, kbps, b in (("SignetOff", 2.45, 9), ("Signet", 2.72, 10), ("Blink", 2.62, 10))]
        clients = [{"Type": "ClientResult", "Client": "P1", "Lib": lib, "Scenario": "SmallEvents",
                    "Key": f"1/{lib}/SmallEvents", "Data": {}} for lib in ("SignetOff", "Signet")]
        results, _, failures, *_ = collect.build([integrity_run] + rows + clients + [
            {"Type": "SetupFailed", "Lib": "SignetOff", "Side": "Server", "Error": "hook failed"}])
        by_lib = {(r["Lib"], r["Scenario"]): r for r in results.values()}
        self.assertEqual(by_lib[("Signet Integrity", "SmallEventsStress")]["Summary"]["CliOutKBps"], 2.72)
        self.assertEqual(by_lib[("Signet Off", "SmallEventsStress")]["Summary"]["CliOutKBps"], 2.45)
        self.assertEqual(sorted(k for k in by_lib if k[1] == "SmallEvents"),
                         [("Signet Integrity", "SmallEvents"), ("Signet Off", "SmallEvents")])
        self.assertEqual([f["Lib"] for f in failures], ["Signet Off"])
        # An ordinary entry without Version inherits the run mode.
        for mode in collect.SIGNET_MODES:
            self.assertEqual(collect.signet_label({"Lib": "Signet"}, mode)["Lib"], f"Signet {mode}")

    def test_the_signed_entry_has_a_label_of_its_own_next_to_signet(self):
        # SignetSigned uses a separate package with signed server-to-client frames. Its
        # label must identify Integrity and the signing direction.
        records = [{"Type": "Run", "Config": {"SignetMode": None}}, dict(result(), Version="0.1.0 Integrity"),
                   dict(result(lib="SignetSigned"), Version="0.1.0 Integrity signed S2C"),
                   dict(result(lib="SignetOff"), Version="0.1.0 Off")]
        self.assertEqual([r["Lib"] for r in collect.build(records)[0].values()],
                         ["Signet Integrity", "Signet Integrity (signed S2C)", "Signet Off"])
        setup = {"Type": "Setup", "Lib": "SignetSigned", "Version": "0.1.0 Integrity signed S2C"}
        failed = {"Type": "SetupFailed", "Lib": "SignetSigned", "Side": "Server", "Error": "Off run"}
        _, setups, failures, *_ = collect.build([setup, failed])
        self.assertEqual([s["Lib"] for s in setups + failures], ["Signet Integrity (signed S2C)"] * 2)
        for mode in ("Integrity", "Off"):
            self.assertEqual(collect.signet_label({"Lib": "SignetSigned"}, mode)["Lib"],
                             "Signet Integrity (signed S2C)", mode)
        self.assertEqual(collect.signet_entry("Signet Integrity (signed S2C)"), ("Integrity", "SignetSigned"))
        self.assertIn("| Signet Integrity (signed S2C) |", collect.render_md(*collect.build(records)))

    def test_the_blake3_entry_has_a_label_of_its_own_next_to_signet(self):
        # SignetBlake3 must keep the Integrity and Blake3 MAC label even without
        # Version.
        records = [{"Type": "Run", "Config": {"SignetMode": None}}, dict(result(), Version="0.1.0 Integrity"),
                   dict(result(lib="SignetBlake3"), Version="0.1.0 Integrity Blake3 MAC")]
        self.assertEqual([r["Lib"] for r in collect.build(records)[0].values()],
                         ["Signet Integrity", "Signet Integrity (Blake3 MAC)"])
        for mode in ("Integrity", "Off"):
            self.assertEqual(collect.signet_label({"Lib": "SignetBlake3"}, mode)["Lib"],
                             "Signet Integrity (Blake3 MAC)", mode)
        self.assertEqual(collect.signet_entry("Signet Integrity (Blake3 MAC)"), ("Integrity", "SignetBlake3"))

    def test_client_only_round_filter_reads_the_key_and_keeps_clients(self):
        records = [{"Type": "ClientResult", "Lib": "Blink", "Scenario": "SmallEvents",
                    "Key": f"{round}/Blink/SmallEvents", "Client": client, "Data": {}}
                   for round in (1, 2) for client in ("A", "B")]
        rows = collect.build(records, 2)[0]
        self.assertEqual(len(rows), 2)
        self.assertEqual({r["Round"] for r in rows.values()}, {2})
        records.append(result(2, "Blink"))
        self.assertEqual(len(collect.build(records, 2)[0]), 1)

    def test_baseline_subtracted_zero_remains_zero(self):
        rec = result(BytesPerMsg=0, SrvInKBps=0)
        rec["Server"] = {"ReceivedSmall": 100, "Net": {
            "RecvKBps": 0, "RecvKB": 0, "PeakRecvKBps": 1, "BaseRecvKBps": 1}}
        self.assertEqual(collect.report_row(rec)["SrvInKBps"], 0)

    def test_an_unavailable_receive_meter_is_not_free_bandwidth(self):
        net = {"RecvKBps": 0, "RecvKB": 0, "PeakRecvKBps": 0, "BaseRecvKBps": 0, "RecvAvailable": False}
        rec = dict(result(BytesPerMsg=0, SrvInKBps=0, CliInKBps=0), Scenario="RpcRoundTrip",
                   Server={"EchoCalls": 10, "Net": net},
                   Clients=[{"Rpc": {"Completed": 10}, "Net": net}])
        row = collect.report_row(rec)
        self.assertIsNone(row["SrvInKBps"])
        self.assertIsNone(row["CliInKBps"])
        self.assertIsNone(row["BytesPerMsg"])

    def test_explicit_missing_counter_and_client_corruption(self):
        rec = result(CliInKBps=0)
        rec["Clients"] = [{"Corrupt": 2, "Net": {"RecvAvailable": False}}]
        row = collect.report_row(rec)
        self.assertTrue(row["Invalid"])
        self.assertIsNone(row["CliInKBps"])
        self.assertIn("2 corrupt", row["Note"])

    def test_failed_delivery_cannot_win_by_using_less_bandwidth(self):
        good = collect.report_row(result(lib="Good", CliOutKBps=10))
        drop = collect.report_row(result(lib="Drops", CliOutKBps=0, LossPct=99))
        corrupt = collect.report_row(dict(result(lib="Corrupt", CliOutKBps=1), Validation={"Ok": False}))
        self.assertEqual(sorted([drop, corrupt, good], key=lambda r: collect.rank(r, "CliOutKBps"))[0]["Lib"], "Good")

    def test_existing_invalid_status_and_unknown_loss_are_preserved(self):
        invalid = collect.report_row(result(Invalid=True))
        self.assertTrue(invalid["Invalid"])
        unknown = collect.report_row(result(LossPct=float("nan")))
        good = collect.report_row(result(CliOutKBps=10))
        self.assertLess(collect.rank(good, "CliOutKBps"), collect.rank(unknown, "CliOutKBps"))

    def test_both_directions_and_nan(self):
        rec = dict(result(SrvOutKBps=3, CliOutKBps=2), Scenario="MixedStrings")
        self.assertEqual(collect.report_row(rec)["BothOutKBps"], 5)
        self.assertEqual(collect.fmt(float("nan"), "{:.1f}"), "-")

    def test_studio_suffix_parse(self):
        self.assertEqual(collect.parse_lines(['12:00 @@BENCH {"Type":"Done"} - Server - Test:1']), [{"Type": "Done"}])

    def test_studio_bare_server_suffix_parse(self):
        lines = ['  06:10:32.142  @@BENCH {"Type":"Done"}  -  Server',
                 '  05:04:34.381  @@BENCH {"Type":"Run"}  -  Client - Report:60']
        self.assertEqual(collect.parse_lines(lines), [{"Type": "Done"}, {"Type": "Run"}])

    TABLE = "\n".join([
        "  06:10:32.142  ",
        "== S3 SmallEvents: (u8, f32) events, 60/s per client (sorted by TrafficKBps) ==",
        "Library            Round SrvOutKB/s SrvInKB/s CliInKB/s CliOutKB/s   B/msg  Loss%   SendUs   SrvHB SrvMs95 CliFPS  Low1%  RpcP50  RpcP99 Note                    ",
        "------------------ ----- ---------- --------- --------- ---------- ------- ------ -------- ------- ------- ------ ------ ------- ------- ------------------------",
        "Signet                 1       0.00         -      0.00       1.39       -    0.0      8.3   0.000   16.81     60     58       -       - receive counter unavaila",
        "Warp                   1       0.00      0.00      0.00       0.98       -  100.0      2.1   0.000   16.80     60     57       -       -                           -  Server",
        '  06:10:32.142  @@BENCH {"Type":"Done"}  -  Server',
    ])

    def test_tables_are_ignored_by_default_and_fill_missing_pairs_on_request(self):
        self.assertEqual(collect.parse_lines([self.TABLE]), [{"Type": "Done"}])
        records = collect.parse_lines([self.TABLE], tables=True)
        self.assertEqual([r["Type"] for r in records], ["TableRow", "TableRow", "Done"])
        signet = records[0]
        self.assertEqual((signet["Lib"], signet["Scenario"], signet["Round"]), ("Signet", "SmallEvents", 1))
        self.assertEqual(signet["Summary"]["CliOutKBps"], 1.39)
        self.assertNotIn("SrvInKBps", signet["Summary"])  # "-" stays missing
        rows = collect.build(records)[0]
        self.assertEqual({r["Lib"] for r in rows.values()}, {"Signet Integrity", "Warp"})
        warp = collect.report_row(next(r for r in rows.values() if r["Lib"] == "Warp"))
        self.assertEqual(warp["LossPct"], 100.0)
        self.assertIn("from Output table", warp["Note"])

    def test_table_row_never_replaces_a_json_result(self):
        records = [result(lib="Signet", CliOutKBps=1.234)] + collect.parse_lines([self.TABLE], tables=True)
        rows = collect.build(records)[0]
        signet = [r for r in rows.values() if r["Lib"] == "Signet Integrity"]
        self.assertEqual(len(signet), 1)
        self.assertEqual(signet[0]["Summary"]["CliOutKBps"], 1.234)
        self.assertFalse(signet[0].get("FromTable", False))

    @staticmethod
    def attack(lib="Blink", scenario="CraftedValues", label="X1", relax=False, **summary):
        rec = {"Type": "Result", "Lib": lib, "Round": 1, "Scenario": scenario, "Label": label, "Direction": "Attack",
               "Supported": True, "Kind": "IDL", "Summary": {"Sent": 35, "InvalidValues": 1, "NormalAfter": 10, **summary}}
        if relax is not None:
            rec["RelaxLimits"] = relax
        return rec

    def test_security_results_get_their_own_tables_labelled_by_limits(self):
        records = [{"Type": "Run", "Config": {"RelaxLimits": False}}, result(), self.attack(InvalidCases="f32 NaN"),
                   self.attack(lib="Zap", relax=True, DeliveredBefore=False)]
        rendered = collect.render_md(*collect.build(records))
        self.assertIn("## SmallEvents", rendered)
        # Security rows stay out of the regular rankings.
        self.assertNotIn("## CraftedValues", rendered)
        self.assertIn("### X1 crafted values through the library's own client API (shipped limits)", rendered)
        self.assertIn("### X1 crafted values through the library's own client API (raised limits)", rendered)
        self.assertIn("| Blink | 1 | 1 | IDL | 35 |", rendered)
        self.assertIn("f32 NaN", rendered)
        self.assertIn("| no |", rendered)  # DeliveredBefore false reads "no"

    def test_security_limits_fall_back_to_the_run_config_and_rows_are_alphabetical(self):
        run = {"Type": "Run", "Config": {"RelaxLimits": True}}
        unsupported = {"Type": "Result", "Lib": "Aaa", "Round": 1, "Scenario": "RemoteSpyRefire", "Label": "X2",
                       "Supported": False, "Missing": ["Client.SendSmall"]}
        records = [run, self.attack(lib="Zed", scenario="RemoteSpyRefire", label="X2", relax=None), unsupported]
        rendered = collect.render_md(*collect.build(records))
        self.assertIn("### X2 remote spy: one captured message re-fired (raw remote and through the library's API) "
                      "(raised limits)", rendered)
        self.assertLess(rendered.index("| Aaa |"), rendered.index("| Zed |"))
        self.assertIn("unsupported (Client.SendSmall)", rendered)

    def test_bomb_variants_get_a_row_each(self):
        rec = self.attack(scenario="NestedBombs", label="X5", Variants=2)
        rec["Security"] = {"Variants": [{"Route": "Remote", "Variant": "nested 50 deep", "Sent": 3, "Depth": 50},
                                        {"Route": "Api", "Variant": "50,000 keys", "Sent": 3, "WithExtraField": 3}]}
        rendered = collect.render_md(*collect.build([rec]))
        self.assertIn("#### X5 nested table and buffer bombs: each variant (shipped limits)", rendered)
        self.assertIn("| Remote | nested 50 deep | 3 |", rendered)
        self.assertIn("| Api | 50,000 keys | 3 |", rendered)

    def test_malformed_calls_report_the_other_remotes_apart(self):
        rec = self.attack(scenario="MalformedCalls", label="X3", Sent=2000, OtherRemotes=4, OtherSent=100,
                          OtherServerWarnings=0)
        rendered = collect.render_md(*collect.build([rec]))
        self.assertIn("| Calls on the message remote |", rendered)
        self.assertIn("| Calls on other remotes |", rendered)
        self.assertIn("| Blink | 1 | 1 | IDL | 2000 |", rendered)

    def test_captures_without_security_results_have_no_security_section(self):
        self.assertNotIn("Security (X1-X5)", collect.render_md(*collect.build([result()])))

    def test_cpu_summary_columns_appear_with_the_summary_only(self):
        bare = collect.render_md(*collect.build([result()]))
        for title in ("Server CPU ms/s", "Client CPU ms/s", "Client frame cost ms", "CPU ms/s = the CPU summary"):
            self.assertNotIn(title, bare) # no columns without a summary
        new = collect.render_md(*collect.build([result(SrvCpuMsPerSec=1.25, CliCpuMsPerSec=0.5, CliFrameCostMs=0.125,
                                                       CliFrameCostPct=0.75, CliFrameCapped=0)]))
        self.assertIn("| Server CPU ms/s | Client CPU ms/s | Client frame cost ms | Client frame cost % of 60 FPS | Notes |",
                      new)
        self.assertIn("| 1.250 | 0.500 | 0.125 | 0.8 |", new)
        self.assertIn("CPU ms/s = the CPU summary", new)

    def test_capped_clients_read_capped_and_never_a_number(self):
        row = collect.report_row(result(SrvCpuMsPerSec=1.0, CliCpuMsPerSec=0.5, CliFrameCapped=2))
        self.assertEqual((row["CliFrameCost"], row["CliFrameCostPctShown"]), ("capped", "capped"))
        self.assertNotIn("CliFrameCostMs", row)
        rendered = collect.render_md(*collect.build([result(SrvCpuMsPerSec=1.0, CliCpuMsPerSec=0.5, CliFrameCapped=2)]))
        self.assertIn("| capped | capped |", rendered)
        # Capped clients must leave the measured clients' mean intact.
        row = collect.report_row(result(CliFrameCostMs=0.2, CliFrameCostPct=1.2, CliFrameCapped=1))
        self.assertEqual(row["CliFrameCost"], 0.2)

    def test_client_only_lines_carry_their_cpu_summary(self):
        rec = {"Type": "ClientResult", "Lib": "Blink", "Scenario": "SmallEvents", "Key": "1/Blink/SmallEvents",
               "Client": "A", "Data": {"Cpu": {"MsPerSec": 0.75, "Capped": 60}}}
        row = next(iter(collect.build([rec])[0].values()))["Summary"]
        self.assertEqual((row["CliCpuMsPerSec"], row["CliFrameCapped"]), (0.75, 1))
        self.assertIsNone(row["CliFrameCostMs"])

    def test_stats_probe_attaches_to_its_run_and_renders(self):
        covers = {"BurnMs": 2, "IdleMs": 0.4, "Heartbeat": {"DeltaMs": 2.01, "Covered": True},
                  "PostSimulation": {"DeltaMs": 1.98, "Covered": True}, "Deferred": {"DeltaMs": 0.02, "Covered": False}}
        probe = {"Type": "StatsProbe", "RunId": "r1",
                 "Server": {"Side": "Server", "TickSignal": "Heartbeat", "HeartbeatCovers": covers,
                            "CpuSources": ["HeartbeatTime", "FrameTime", "PerformanceStats/CPU"], "ItemsSeen": 30,
                            "ItemsReadable": 4, "ItemErrors": {"lacking permission": 26},
                            "Unreadable": {"RenderGPUFrameTime": "not a valid member"}},
                 "Clients": {"Player1": {"Side": "Client", "TickSignal": "Heartbeat", "FramerateCap": 60}}}
        results, setups, failures, runs, errors = collect.build([{"Type": "Run", "RunId": "r1"}, probe, result()])
        self.assertEqual(runs[0]["StatsProbe"]["Server"]["ItemsReadable"], 4)
        rendered = collect.render_md(results, setups, failures, runs, errors)
        self.assertIn("## Engine stats probe", rendered)
        self.assertIn("- Run 1 server: Stats.HeartbeatTime covers 2 ms burned in a Heartbeat callback: yes (+2.01 ms), "
                      "a PostSimulation callback: yes (+1.98 ms), a thread deferred from Heartbeat: no (+0.02 ms)", rendered)
        self.assertIn("CPU counters recorded per pair: HeartbeatTime, FrameTime, PerformanceStats/CPU", rendered)
        self.assertIn("StatsItems readable: 4 of 30 (most common error, 26x: lacking permission)", rendered)
        self.assertIn("properties not readable: RenderGPUFrameTime", rendered)
        self.assertIn("- Run 1 client Player1: Stats.HeartbeatTime not readable", rendered)
        self.assertIn("frame-rate cap 60", rendered)
        self.assertNotIn("## Engine stats probe", collect.render_md(*collect.build([{"Type": "Run"}, result()])))

    def test_printed_tables_read_the_cpu_columns(self):
        lines = ["== S3 SmallEvents: (u8, f32) events (sorted by TrafficKBps) ==",
                 "Library     SrvCPU  CliCPU Note",
                 "----------- ------- ------- ------------------------",
                 "Blink          1.25    0.50 "]
        rows = collect.parse_lines(["\n".join(lines)], tables=True)
        self.assertEqual(rows[0]["Summary"]["SrvCpuMsPerSec"], 1.25)
        self.assertEqual(rows[0]["Summary"]["CliCpuMsPerSec"], 0.5)

    def test_printed_tables_read_the_frame_cost_and_capped(self):
        # The frame cost standing needs a value for every library. Recover it from a
        # printed row so that one lost record cannot remove a whole scenario.
        lines = ["== S3 SmallEvents: (u8, f32) events (sorted by TrafficKBps) ==",
                 "Library     SrvCPU  CliCPU  CliFrm Note",
                 "----------- ------- ------- ------- ------------------------",
                 "Blink          1.25    0.50   0.125 ",
                 "Zap            1.00    0.40  capped "]
        rows = collect.parse_lines(["\n".join(lines)], tables=True)
        self.assertEqual(rows[0]["Summary"]["CliFrameCostMs"], 0.125)
        self.assertEqual(rows[1]["Summary"]["CliFrameCapped"], 1)
        self.assertNotIn("CliFrameCostMs", rows[1]["Summary"])
        row = collect.report_row({"Lib": "Zap", "Summary": rows[1]["Summary"]})
        self.assertEqual(row["CliFrameCost"], "capped")

    def test_partial_cpu_summaries_are_named_in_the_cpu_note(self):
        why = "Stats.HeartbeatTime misses deferred threads"
        rendered = collect.render_md(*collect.build([result(SrvCpuMsPerSec=1.0, CliCpuMsPerSec=0.5, SrvCpuPartial=why)]))
        self.assertIn("Partial server CPU ms/s (not ranked by the report): " + why + ".", rendered)
        self.assertNotIn("Partial clients CPU", rendered)

    def test_throttled_clients_read_throttled_and_never_a_number(self):
        rec = result(SrvCpuMsPerSec=1.0, CliCpuMsPerSec=0.5, CliFrameThrottled=1, CliFrameCapped=0, CliFps=None,
                     CliLow1=None)
        row = collect.report_row(rec)
        self.assertEqual((row["CliFpsShown"], row["CliLow1Shown"]), ("throttled", "throttled"))
        self.assertEqual((row["CliFrameCost"], row["CliFrameCostPctShown"]), ("throttled", "throttled"))
        rendered = collect.render_md(*collect.build([rec]))
        self.assertIn("| throttled | throttled |", rendered)
        self.assertIn("Client FPS, 1% low and frame cost read \"throttled\"", rendered)
        # Keep the readings of clients whose rendering runs normally.
        row = collect.report_row(result(CliFrameThrottled=1, CliFps=59.5, CliLow1=40, CliFrameCostMs=0.2,
                                        CliFrameCostPct=1.2))
        self.assertEqual((row["CliFpsShown"], row["CliLow1Shown"], row["CliFrameCost"]), (59.5, 40, 0.2))
        # One capped and one throttled client leave no usable frame cost.
        row = collect.report_row(result(CliFrameThrottled=1, CliFrameCapped=1, CliFps=60))
        self.assertEqual(row["CliFrameCost"], "capped, throttled")
        self.assertEqual(row["CliFpsShown"], 60)

    def test_printed_tables_read_throttled_cells(self):
        lines = ["== S3 SmallEvents: (u8, f32) events (sorted by TrafficKBps) ==",
                 "Library     CliFPS  Low1%  CliFrm Note",
                 "----------- ------ ------ ------- ------------------------",
                 "Blink       thrott thrott  thrott ",
                 "Zap             60     58  capped "]
        rows = collect.parse_lines(["\n".join(lines)], tables=True)
        self.assertEqual(rows[0]["Summary"]["CliFrameThrottled"], 1)
        self.assertNotIn("CliFps", rows[0]["Summary"])
        self.assertNotIn("CliFrameThrottled", rows[1]["Summary"])
        self.assertEqual(collect.report_row({"Lib": "Blink", "Summary": rows[0]["Summary"]})["CliFpsShown"], "throttled")

    def test_client_only_lines_mark_throttled_frames(self):
        def client(frames, cpu=None):
            return {"Type": "ClientResult", "Lib": "Blink", "Scenario": "SmallEvents", "Key": "1/Blink/SmallEvents",
                    "Client": "A", "Data": {"Frames": frames, "Cpu": cpu or {}}}
        new = client({"Fps": {"P50": 15, "Low1": 14}, "Heartbeats": 600, "Throttled": True}, {"Throttled": True})
        row = next(iter(collect.build([new])[0].values()))["Summary"]
        self.assertEqual((row["CliFps"], row["CliLow1"], row["CliFrameThrottled"]), (None, None, 1))
        fine = client({"Fps": {"P50": 60, "Low1": 58}, "Heartbeats": 600})
        row = next(iter(collect.build([fine])[0].values()))["Summary"]
        self.assertEqual((row["CliFps"], row["CliFrameThrottled"]), (60, 0))

    def test_security_rows_show_the_errors_the_attack_caused(self):
        x4 = self.attack(scenario="OversizedCalls", label="X4", ServerErrors=148, ServerErrorsCaused=0,
                         IdleErrors=118, IdleErrorsPerSec=59.0)
        x3 = self.attack(scenario="MalformedCalls", label="X3", ServerErrors=63, ServerErrorsCaused=63, IdleErrors=0,
                         IdleErrorsPerSec=0, LuaKBPeak=789559, LuaKBGrowth=-664, OtherSent=25, OtherServerErrors=5,
                         OtherServerErrorsCaused=0, OtherLuaKBPeak=800000, OtherLuaKBGrowth=-789732)
        rendered = collect.render_md(*collect.build([x3, x4]))
        self.assertIn("| Server errors | Server errors the attack caused | Server errors per second before the attack |",
                      rendered)
        self.assertIn("| 148 | 0 | 59.00 |", rendered)
        self.assertIn("Other remotes: server errors the attack caused", rendered)
        self.assertIn("| Other remotes: Lua heap peak KB |", rendered)
        self.assertIn("\"Server errors the attack caused\" = the errors the server logged", rendered)

    def test_x5_summarises_the_health_check_per_variant(self):
        rec = self.attack(scenario="NestedBombs", label="X5", Variants=17, NormalAfter=0, ResetVariants=3,
                          NormalAfterReset=10, FinalNormalAfter=10, ResetBy="ResetClient, then 1 s (after 3 of 17 variants)")
        rec["Security"] = {"Variants": [{"Route": "Remote", "Variant": "50,000 keys", "Sent": 3, "NormalAfter": 0,
                                         "NormalAfterReset": 10, "ResetBy": "ResetClient, then 1 s",
                                         "ServerErrors": 0, "ServerErrorsCaused": 0}]}
        rendered = collect.render_md(*collect.build([rec]))
        self.assertIn("| Fewest normal messages after (of 10) | Variants that needed a reset / wait | "
                      "Fewest after reset / wait (of 10) | Reset by | Fewest once each variant's check was done (of 10) |",
                      rendered)
        self.assertIn("| 0 | 3 | 10 | ResetClient, then 1 s (after 3 of 17 variants) | 10 |", rendered)
        self.assertIn("X5 runs one health check per variant", rendered)

    def test_sender_bytes_per_message_sent(self):
        c2s = result()
        c2s["Clients"] = [{"Sent": 180, "Net": {"SendKB": 1.8}}, {"Sent": 120, "Net": {"SendKB": 1.2}}]
        self.assertEqual(collect.report_row(c2s)["SenderBytesPerMsg"], 10.0)
        s2c = dict(result(), Scenario="Booleans", Players=2, Server={"Sent": 50, "Net": {"SendKB": 25.0}})
        # Count one message per recipient.
        self.assertEqual(collect.report_row(s2c)["SenderBytesPerMsg"], 250.0)
        both = dict(result(), Scenario="ManyEvents", Players=1, Server={"Sent": 100, "Net": {"SendKB": 2.0}},
                    Clients=[{"Sent": 100, "Net": {"SendKB": 1.0}}])
        # Add 20 bytes down and 10 up.
        self.assertEqual(collect.report_row(both)["SenderBytesPerMsg"], 30.0)
        # A missing counter leaves the value unknown.
        self.assertNotIn("SenderBytesPerMsg", collect.report_row(result()))
        self.assertIsNone(collect.sender_bytes_per_msg(both, "RPC"))

    def test_two_idle_windows_mark_the_rows_and_the_legend(self):
        # The game subtracts the mean idle rate of both windows. Keep its recorded
        # SendKB and identify the windows used.
        def rec(two):
            r = result()
            net = {"SendKB": 1.8, "SendKBps": 0.15, "BaseSendKBps": 1.0, "BaseSendSd": 0.1}
            if two:
                net.update(QuietSendKBps=0.6, QuietSendSd=0.1, IdleSendKBps=0.8, IdleSendSd=0.2)
            r["Clients"] = [{"Sent": 180, "Net": net}]
            return r
        both, one = collect.report_row(rec(True)), collect.report_row(rec(False))
        self.assertEqual(both["NetIdleWindows"], 2)
        self.assertNotIn("NetIdleWindows", one)
        # Both calculations use the recorded SendKB.
        self.assertEqual(both["SenderBytesPerMsg"], one["SenderBytesPerMsg"])
        self.assertEqual(collect.net_idle_windows({"Server": {"Net": {"IdleSendKBps": 0.0}}}), 2)
        self.assertIsNone(collect.net_idle_windows({"Server": {"Net": {"BaseSendKBps": 0.5}}, "Clients": [{}]}))
        md = collect.render_md(*collect.build([dict(rec(True), Summary={**rec(True)["Summary"], "LatP50Ms": 5})]))
        self.assertIn("(the mean of the idle window right before each pair and the Quiet window", md)
        self.assertIn("the larger of the two windows' pooled one", md)
        self.assertNotIn("NetIdleFallback", md)

    def test_one_side_does_not_label_the_others(self):
        # In S7 the server can record both windows while the client spends all of Quiet
        # waiting. Only the client's upload determines bytes sent.
        both = {"SendKB": 0.4, "IdleSendKBps": 0.5, "IdleSendSd": 0.1, "QuietSendKBps": 0.5, "QuietSeconds": 1.0}
        r = dict(result(lib="Alpha"), Scenario="Burst", Players=1, Server={"Sent": 0, "Net": dict(both)},
                 Clients=[{"Name": "Player1", "Sent": 10000, "Net": {"SendKB": 40.0, "BaseSendKBps": 1.958}}])
        self.assertIsNone(collect.net_idle_windows(r))
        self.assertEqual(collect.net_idle_fallback(r), "client Player1")
        row = collect.report_row(r)
        self.assertNotIn("NetIdleWindows", row)
        self.assertEqual(row["NetIdleFallback"], "client Player1")
        # Check both complete coverage and a fallback on the server alone.
        r["Clients"][0]["Net"].update(both)
        self.assertEqual(collect.net_idle_windows(r), 2)
        self.assertIsNone(collect.net_idle_fallback(r))
        r["Server"]["Net"] = {"SendKB": 0.0, "BaseSendKBps": 0.5}
        self.assertEqual(collect.net_idle_fallback(r), "server")
        # Quiet readings without a baseline also leave the mean unavailable.
        quiet_only = dict(r, Server={"Net": {"QuietSendKBps": 0.5, "QuietSeconds": 1.0}}, Clients=[{"Net": {}}])
        self.assertEqual(collect.net_idle_fallback(quiet_only), "server, client 1")
        self.assertIsNone(collect.net_idle_windows(quiet_only))
        # Keep the general rule in the legend and name exceptions.
        r["Server"]["Net"] = dict(both)
        r["Clients"][0]["Net"] = {"SendKB": 40.0, "BaseSendKBps": 1.958}
        md = collect.render_md(*collect.build([dict(r, Summary={**r["Summary"], "LatP50Ms": 5})]))
        self.assertIn("(the mean of the idle window right before each pair", md)
        self.assertIn("(NetIdleFallback): Alpha Burst (run ", md)
        self.assertIn("): client Player1.", md)

    def test_workload_tables_sort_by_bytes_per_message_sent(self):
        def s9(lib, kbps, srv_kb, srv_sent):
            return dict(result(lib=lib, SrvOutKBps=kbps, CliOutKBps=0.1), Scenario="LargePayload", Players=1,
                        Server={"Sent": srv_sent, "Net": {"SendKB": srv_kb}}, Clients=[{"Sent": 2, "Net": {"SendKB": 0.1}}])
        md = collect.render_md(*collect.build([s9("Stalled", 7.7, 60.0, 1), s9("Steady", 20.0, 160.0, 4)]))
        table = md[md.index("## LargePayload"):]
        self.assertIn("then SenderBytesPerMsg", table)
        # Steady sends 40,050 bytes per message against 60,050 for Stalled.
        self.assertLess(table.index("| Steady |"), table.index("| Stalled |"))
        # S1 to S8 retain their columns and sort keys.
        self.assertEqual(collect.SORT_KEY["SmallEvents"], "CliOutKBps")
        self.assertEqual(collect.columns_for("SmallEvents"), collect.COLUMNS)

    def test_idle_frame_p99_shows_only_where_recorded(self):
        without = self.attack(scenario="MalformedCalls", label="X3", SrvFrameP99Ms=17.0)
        self.assertNotIn("Idle server frame p99", collect.render_md(*collect.build([without])))
        recorded = self.attack(lib="Zap", scenario="MalformedCalls", label="X3", SrvFrameP99Ms=17.0, IdleFrameP99Ms=16.9)
        rendered = collect.render_md(*collect.build([recorded, without]))
        self.assertIn("| Idle server frame p99 ms (before the test) |", rendered)
        self.assertIn("| 16.9 |", rendered)
        for scen, label in (("CraftedValues", "X1"), ("RemoteSpyRefire", "X2"), ("OversizedCalls", "X4"), ("NestedBombs", "X5")):
            rec = self.attack(scenario=scen, label=label, IdleFrameP99Ms=16.9)
            self.assertIn("Idle server frame p99", collect.render_md(*collect.build([rec])), scen)

    def test_server_heartbeat_text_says_what_it_covers(self):
        rendered = collect.render_md(*collect.build([result(LatP50Ms=10.0, SrvHeartbeatMs=1.2)]))
        self.assertIn("not net of", rendered)
        self.assertNotIn("every library's Heartbeat-phase work, end-of-frame", rendered)
        # Coverage differs between runs, so the note must point to the run's own probe.
        self.assertIn("can change from run to run: the run's stats probe says", rendered)

    @staticmethod
    def span(**summary):
        base = {"SrvSpanCpuMsPerSec": 3.5, "SrvSpanCpuSpanMsPerSec": 2.0, "SrvSpanCpuNoiseMsPerSec": 1.0,
                "CliSpanCpuMsPerSec": 0.75, "CliSpanCpuSpanMsPerSec": 0.5, "CliSpanCpuNoiseMsPerSec": 0.25,
                "CliSpanFrameCostMs": 0.125, "CliSpanFrameCostPct": 0.75, "CliSpanFrameCapped": 0}
        base.update(summary)
        return base

    def test_span_cpu_columns_appear_with_the_span_summary_only(self):
        bare = collect.render_md(*collect.build([result(SrvCpuMsPerSec=1.25, CliCpuMsPerSec=0.5)]))
        for title in ("Server span CPU ms/s", "Client span CPU ms/s", "Client span frame cost ms", "Span CPU ms/s ="):
            self.assertNotIn(title, bare) # no columns without a span summary
        new = collect.render_md(*collect.build([result(**self.span())]))
        self.assertIn("| Server span CPU ms/s | Client span CPU ms/s | Client span frame cost ms | Notes |", new)
        self.assertIn("| 3.500 | 0.750 | 0.125 |", new)
        self.assertIn("Span CPU ms/s = the span CPU summary", new)
        row = collect.report_row(result(**self.span(CliSpanFrameCostMs=None, CliSpanFrameCostPct=None, CliSpanFrameCapped=1)))
        self.assertEqual((row["CliSpanFrameCost"], row["CliSpanFrameCostPctShown"]), ("capped", "capped"))
        throttled = collect.report_row(result(**self.span(CliSpanFrameCostMs=None, CliSpanFrameCostPct=None), CliFrameThrottled=1))
        self.assertEqual(throttled["CliSpanFrameCost"], "throttled")
        # Throttling alone cannot create a span cell.
        self.assertNotIn("CliSpanFrameCost", collect.report_row(result(CliFrameThrottled=1, CliCpuMsPerSec=0.5)))
        why = "the frame span misses threads deferred twice"
        partial = collect.render_md(*collect.build([result(**self.span(SrvSpanCpuPartial=why))]))
        self.assertIn("Partial server span CPU ms/s (not ranked by the report): " + why + ".", partial)

    def test_printed_tables_read_the_span_columns(self):
        lines = ["== S3 SmallEvents: (u8, f32) events (sorted by TrafficKBps) ==",
                 "Library     SrvCPU  SpanSrv SpanCli Note",
                 "----------- ------- ------- ------- ------------------------",
                 "Blink          1.25    3.50    0.75 "]
        summary = collect.parse_lines(["\n".join(lines)], tables=True)[0]["Summary"]
        self.assertEqual((summary["SrvSpanCpuMsPerSec"], summary["CliSpanCpuMsPerSec"]), (3.5, 0.75))

    def test_client_only_lines_carry_their_span_summary(self):
        span = {"MsPerSec": 0.75, "SendMsPerSec": 0.25, "SpanMsPerSec": 0.5, "HandlerMsPerSec": 0, "FlushMsPerSec": 0,
                "SpanNoiseMsPerSec": 0.2, "Noisy": "Span,FrameCost", "FrameCostMs": -0.5, "FrameCostPct": -3}
        rec = {"Type": "ClientResult", "Lib": "Blink", "Scenario": "SmallEvents", "Key": "1/Blink/SmallEvents",
               "Client": "A", "Data": {"SpanCpu": span}}
        row = next(iter(collect.build([rec])[0].values()))["Summary"]
        self.assertEqual((row["CliSpanCpuMsPerSec"], row["CliSpanCpuNoisy"], row["CliSpanFrameCostNoisy"]),
                         (0.75, "Span", "FrameCost"))
        self.assertEqual((row["CliSpanFrameCostMs"], row["CliSpanFrameCapped"]), (-0.5, 0))
        rec["Data"]["SpanCpu"] = dict(span, Capped=240, Noisy=None)
        row = next(iter(collect.build([rec])[0].values()))["Summary"]
        self.assertEqual((row["CliSpanFrameCostMs"], row["CliSpanFrameCapped"], row["CliSpanCpuNoisy"]), (None, 1, None))
        # A line without a span summary has no span fields.
        rec["Data"] = {"Cpu": {"MsPerSec": 0.75}}
        row = next(iter(collect.build([rec])[0].values()))["Summary"]
        self.assertFalse(any(k.startswith("CliSpan") for k in row))

    def test_span_probe_attaches_to_its_run_and_renders(self):
        def realm(side, wait):
            positions = {p: {"Covered": True, "ReadingsMs": [2.001, 2.01, 1.998], "PairsPerRepeat": [16, 16, 16]}
                         for p in ("PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice")}
            positions["Wait"] = {"Covered": wait, "ReadingsMs": [0.0, -0.004, 0.001]}
            positions["Remote"] = {"Why": "no other realm pings this one"}
            return {"Side": side, "BurnMs": 2, "Positions": positions, "Complete": True, "IdleSpanMs": 0.015}
        probe = {"Type": "SpanProbe", "Server": realm("Server", False),
                 "Clients": {"Player1": dict(realm("Client", True), Complete=False, Missing="DeferredTwice")}}
        results, setups, failures, runs, errors = collect.build([{"Type": "Run"}, probe, result(**self.span())])
        self.assertEqual(runs[0]["SpanProbe"]["Server"]["BurnMs"], 2)
        rendered = collect.render_md(results, setups, failures, runs, errors)
        self.assertIn("## Frame span calibration", rendered)
        self.assertIn("- Run 1 server: 2 ms burns inside the frame span: PreSimulation yes (2.00 / 2.01 / 2.00 ms), "
                      "PostSimulation yes", rendered)
        self.assertIn("task.wait no (0.00 / -0.00 / 0.00 ms), remote handler not measured (no other realm pings this "
                      "one); complete (its span CPU summaries can rank); idle span 0.015 ms.", rendered)
        self.assertIn("- Run 1 client Player1: ", rendered)
        self.assertIn("partial: DeferredTwice", rendered)
        self.assertNotIn("## Frame span calibration", collect.render_md(*collect.build([{"Type": "Run"}, result()])))

    def test_the_calibration_entry_sorts_last_with_its_known_answer(self):
        def pair(lib, span, noise, total, kind):
            rec = result(lib=lib, **self.span(SrvSpanCpuSpanMsPerSec=span, SrvSpanCpuNoiseMsPerSec=noise,
                                              SrvSpanCpuMsPerSec=total, CliSpanCpuSpanMsPerSec=span,
                                              CliSpanCpuNoiseMsPerSec=noise, CliSpanCpuMsPerSec=total))
            rec.update(Kind=kind, Version="RemoteEvent + 60 ms/s" if kind == "Calibration" else "builtin")
            if kind == "Calibration":
                rec["Calibration"] = True
                rec["Summary"]["Calibration"] = True
            return rec
        records = [{"Type": "Run"}, pair("CpuCalibration", 61.0, 1.5, 70.0, "Calibration"),
                   pair("RemoteEvent", 0.5, 2.0, 9.0, "Baseline"), pair("Zap", 0.25, 0.5, 1.0, "IDL")]
        rendered = collect.render_md(*collect.build(records))
        table = [ln for ln in rendered.splitlines() if ln.startswith("| ") and " | 1 | 1 | " in ln]
        self.assertEqual([ln.split(" | ")[0][2:] for ln in table], ["RemoteEvent", "Zap", "CpuCalibration"])
        self.assertIn("CPU calibration entry, not a library: never ranked", table[-1])
        self.assertIn("- CpuCalibration SmallEvents (run 1, round 1) server: +60.5 of 60, noise floor 2.5: within it; "
                      "total +61.0.", rendered)
        records[1]["Summary"]["CliSpanCpuSpanMsPerSec"] = 66.0
        self.assertIn("clients: +65.5 of 60, noise floor 2.5: 3.0 beyond it", collect.render_md(*collect.build(records)))
        self.assertEqual(collect.calibration_ms_per_sec({"Version": "RemoteEvent + 30 ms/s"}), 30.0)
        self.assertEqual(collect.calibration_ms_per_sec({}), collect.CALIBRATION_MS_PER_SEC)

    def test_a_clients_bracket_total_reads_as_the_orchestrators_row(self):
        # A bracket total uses its own floor. A term below idle can widen it.
        span = {"MsPerSec": 0.75, "SendMsPerSec": 0.25, "SpanMsPerSec": 2.5, "HandlerMsPerSec": 0, "FlushMsPerSec": 0,
                "SpanNoiseMsPerSec": 3.0, "Method": "bracket", "BracketMsPerSec": 0.5, "NoiseMsPerSec": 0.125,
                "Widened": "Bracket", "SpanRestMsPerSec": 2.0}
        rec = {"Type": "ClientResult", "Lib": "Blink", "Scenario": "SmallEvents", "Key": "1/Blink/SmallEvents",
               "Client": "A", "Data": {"SpanCpu": span}}
        row = next(iter(collect.build([rec])[0].values()))["Summary"]
        self.assertEqual((row["CliSpanCpuMethod"], row["CliSpanCpuBracketMsPerSec"], row["CliSpanCpuNoiseMsPerSec"]),
                         ("bracket", 0.5, 0.125))
        self.assertEqual((row["CliSpanCpuWidened"], row["CliSpanCpuSpanNoiseMsPerSec"], row["CliSpanCpuNoisy"]),
                         ("Bracket", 3.0, None))
        self.assertEqual(collect.span_method(row, "CliSpanCpu"), "bracket")
        # Without a complete bracket the total uses span time and its floor.
        rec["Data"]["SpanCpu"] = {"MsPerSec": 2.75, "SendMsPerSec": 0.25, "SpanMsPerSec": 2.5, "SpanNoiseMsPerSec": 3.0,
                                  "Method": "span", "NoiseMsPerSec": 3.0, "BracketUnusedMsPerSec": 0.5,
                                  "BracketWhy": "the bracket missed the burn at Deferred"}
        row = next(iter(collect.build([rec])[0].values()))["Summary"]
        self.assertEqual((row["CliSpanCpuMethod"], row["CliSpanCpuBracketMsPerSec"], row["CliSpanCpuNoiseMsPerSec"]),
                         ("span", None, 3.0))
        self.assertEqual(collect.span_method(row, "CliSpanCpu"), "span")

    def test_the_known_answer_reads_the_term_the_totals_hold(self):
        def pair(lib, bracket, span, method, kind):
            fields = {}
            for prefix in ("Srv", "Cli"):
                fields.update({prefix + "SpanCpuSpanMsPerSec": span, prefix + "SpanCpuNoiseMsPerSec": 1.5,
                               prefix + "SpanCpuMsPerSec": 9.0, prefix + "SpanCpuMethod": method})
                if method == "bracket":
                    fields[prefix + "SpanCpuBracketMsPerSec"] = bracket
            rec = result(lib=lib, **self.span(**fields))
            rec.update(Kind=kind, Version="RemoteEvent + 60 ms/s" if kind == "Calibration" else "builtin")
            if kind == "Calibration":
                rec["Calibration"] = True
                rec["Summary"]["Calibration"] = True
            return rec
        # Both entries use brackets. Their gap is 60.25 ms/s even though whole spans
        # differ by 67.
        both = [{"Type": "Run"}, pair("CpuCalibration", 60.5, 70.0, "bracket", "Calibration"),
                pair("RemoteEvent", 0.25, 3.0, "bracket", "Baseline")]
        rendered = collect.render_md(*collect.build(both))
        self.assertIn("server: +60.2 of 60, noise floor 2.1: within it", rendered)
        self.assertIn("The frame-work term of a realm's span CPU ms/s is the library bracket", rendered)
        # If either entry uses a whole span, compare spans on both sides.
        mixed = [{"Type": "Run"}, pair("CpuCalibration", 60.5, 70.0, "bracket", "Calibration"),
                 pair("RemoteEvent", 0.25, 3.0, "span", "Baseline")]
        self.assertIn("server: +67.0 of 60, noise floor 2.1: 4.9 beyond it", collect.render_md(*collect.build(mixed)))
        # Without a bracket total omit the bracket explanation.
        spans = collect.render_md(*collect.build([{"Type": "Run"}, result(**self.span())]))
        self.assertNotIn("library bracket", spans)

    def test_signet_labels_read_back(self):
        for label, entry in (("Signet Integrity", ("Integrity", "Signet")), ("Signet Off", ("Off", "Signet")),
                             ("Signet Integrity (Blake3 MAC)", ("Integrity", "SignetBlake3"))):
            self.assertEqual(collect.signet_entry(label), entry)
            mode, adapter = entry
            self.assertEqual(collect.signet_label({"Lib": adapter, "Version": f"0.1.0 {mode}"}, "Integrity")["Lib"], label)
        self.assertIsNone(collect.signet_entry("Blink"))

    def test_stall_guard_rows_are_failures_with_their_reason(self):
        # Orchestrator Guard.EndBatch records Zeta's S10 stall and skips S9 and the next
        # library, Omega.
        info = {"Lib": "Zeta", "Scenario": "InstanceRefs", "Phase": "Measure", "FrameS": 10.008, "LongFrames": 6,
                "LongSeconds": 60.05, "Rule": {"Frame": 2, "Hold": 60, "Frames": 3}, "NotRunLibs": ["Omega"],
                "ResumeWith": "Config.StartAfter = 'Zeta'", "ResumeNote": "the same Preset"}

        def pair(lib, scen, **extra):
            rec = dict(result(lib=lib, SrvOutKBps=1.0, LatP50Ms=20.0, LatP99Ms=30.0), Scenario=scen, Direction="Both")
            rec.update(extra)
            return rec
        stalled = pair("Zeta", "InstanceRefs", Stalled=info)
        stalled["Summary"] = {"Lib": "Zeta", "Round": 1, "Invalid": True, "Stalled": "stalled",
                              "Note": "stalled the server (frame 10.0 s) in InstanceRefs"}
        unrun = pair("Zeta", "LargePayload", NotRun="stalled the server", StalledIn="InstanceRefs")
        unrun["Summary"] = {"Lib": "Zeta", "Round": 1, "Invalid": True, "Stalled": "not run",
                            "Note": "not run: stalled the server in InstanceRefs"}
        records = [{"Type": "Run"}, pair("Alpha", "InstanceRefs"), stalled,
                   pair("Alpha", "LargePayload"), unrun, {"Type": "EndedEarly", "Reason": "Zeta stalled the server"},
                   {"Type": "Done", "EndedEarly": "Zeta stalled the server", "Stalled": info}]
        results, *rest = collect.build(records)
        self.assertEqual(collect.stall_state(stalled), "stalled")
        self.assertEqual(collect.stall_state(unrun), "not run")
        self.assertIsNone(collect.stall_state(pair("Alpha", "InstanceRefs")))
        row = collect.report_row(stalled)
        self.assertTrue(row["Invalid"])
        self.assertEqual(row["Stalled"], "stalled")
        # Record fields take precedence over Summary.
        self.assertTrue(collect.report_row(dict(stalled, Summary={"Lib": "Zeta", "Note": "x"}))["Invalid"])
        self.assertEqual(collect.stall_state(dict(unrun, Summary={})), "not run")
        self.assertTrue(collect.report_row(dict(unrun, Summary={"Lib": "Zeta"}))["Invalid"])
        md = collect.render_md(results, *rest)
        for scen, word, note in (("InstanceRefs", "stalled", "stalled the server (frame 10.0 s) in InstanceRefs"),
                                 ("LargePayload", "not run", "not run: stalled the server in InstanceRefs")):
            table = md[md.index(f"## {scen}"):].split("\n\n## ")[0]
            rows = [ln for ln in table.splitlines() if ln.startswith("| ") and " | 1 | 1 | " in ln]
            # Even low traffic cannot put a stall ahead of a completed pair. Loss and
            # latency must explain the failure.
            self.assertEqual([ln.split(" | ")[0][2:] for ln in rows], ["Alpha", "Zeta"])
            header = [c.strip() for c in table.splitlines()[4].strip("|").split("|")]
            cells = dict(zip(header, [c.strip() for c in rows[1].strip("|").split("|")]))
            self.assertEqual((cells["Loss %"], cells["Latency p50 ms"], cells["Latency p99 ms"]), (word, word, word))
            self.assertIn(note, cells["Notes"])
        self.assertIn("## Stall guard", md)
        self.assertIn("- Run 1: Zeta stalled the server in InstanceRefs, phase Measure: 6 frames on end longer than 2 s, "
                      "60.0 s in all, the longest 10.01 s (Config.Stall: Frame 2 s, Hold 60 s, Frames 3). Not run: its "
                      "LargePayload. The libraries after it did not run: Omega. Resume with Config.StartAfter = \"Zeta\" "
                      "(the same Preset).", md)
        # A printed row may have only a shortened note.
        self.assertEqual(collect.stall_state({"FromTable": True, "Summary": {"Note": "stalled the server (fram..."}}),
                         "stalled")
        plain = collect.render_md(*collect.build([{"Type": "Run"}, pair("Alpha", "InstanceRefs")]))
        self.assertNotIn("Stall guard", plain)
        self.assertNotIn("stalled", plain)

    def test_the_stall_guard_section_says_what_each_pass_left_unrun(self):
        # Orchestrator Guard.Plan must choose resume instructions for the interrupted
        # pass.
        base = {"Lib": "Zeta", "Phase": "Measure", "FrameS": 10.008, "LongFrames": 6, "LongSeconds": 60.05,
                "Rule": {"Frame": 2, "Hold": 60, "Frames": 3}}

        def section(info):
            rec = dict(result(lib="Zeta", SrvOutKBps=1.0), Scenario=info["Scenario"], Direction="Both", Stalled=info)
            rec["Summary"] = {"Lib": "Zeta", "Round": 1, "Invalid": True, "Stalled": "stalled", "Note": "stalled"}
            md = collect.render_md(*collect.build([{"Type": "Run"}, rec]))
            return md[md.index("## Stall guard"):].split("\n\n## ")[0]
        # During security, later libraries have already run their regular scenarios.
        text = section(dict(base, Scenario="MalformedCalls", Pass="security suite", NotRunLibs=["Omega"],
                            ResumeWith="Config.StartAfter = 'Zeta', Config.Scenarios = 'Security'",
                            ResumeNote="the same Preset"))
        self.assertIn(" The libraries after it in the security pass did not run: Omega. Resume with Config.StartAfter = "
                      "\"Zeta\", Config.Scenarios = \"Security\" (the same Preset).", text)
        # During regular runs, StartAfter skips earlier libraries that still need their
        # security tests.
        text = section(dict(base, Scenario="Burst", NotRunLibs=[], NotRunSecurity=["Alpha", "Zeta"],
                            NotRunRounds=[2, 3],
                            ResumeSecurity="Config.Libraries = { 'Alpha', 'Zeta' }, Config.Scenarios = 'Security'",
                            ResumeSecurityNote="with Preset = nil and the preset's other keys written out"))
        self.assertIn(" No library came after it. Rounds 2-3 did not run. The security suite did not run for: Alpha, "
                      "Zeta. Run that security suite with Config.Libraries = { \"Alpha\", \"Zeta\" }, Config.Scenarios = "
                      "\"Security\" (with Preset = nil and the preset's other keys written out): Config.StartAfter skips "
                      "those libraries.", text)
        self.assertNotIn("Resume with", text)
        # A run by scenario needs resume instructions for each remaining part.
        text = section(dict(base, Scenario="Burst", NotRunLibs=[], NotRunParts=[{"Round": 2, "Scenarios": ["Burst", "Booleans"]}],
                            ResumeParts=["Config.Rounds = 1, Config.Scenarios = { 'Burst', 'Booleans' }"]))
        self.assertIn(" Round 2 of Burst, Booleans did not run for any library. Then run Config.Rounds = 1, Config.Scenarios "
                      "= { \"Burst\", \"Booleans\" } (with Preset = nil", text)

    def test_the_stall_test_entry_sorts_last_and_says_so(self):
        entry = dict(result(lib="StallTest", CliOutKBps=0.5), Kind="StallTest", StallTest=True)
        records = [{"Type": "Run"}, entry, result(lib="Alpha", CliOutKBps=9)]
        md = collect.render_md(*collect.build(records))
        rows = [ln for ln in md.splitlines() if ln.startswith("| ") and " | 1 | 1 | " in ln]
        self.assertEqual([ln.split(" | ")[0][2:] for ln in rows], ["Alpha", "StallTest"])
        self.assertIn("stall-test entry, not a library: never ranked", rows[-1])
        self.assertTrue(collect.is_stall_test({"Kind": "StallTest"}))
        self.assertFalse(collect.is_stall_test(result()))

    def test_a_run_that_went_on_after_a_stall_says_so(self):
        # Orchestrator Guard.Recovered lets Omega run after Zeta's S10 stall. Later
        # records carry RunInfo.Stalls.
        went = {"Stalls": [{"Lib": "Zeta", "Where": "InstanceRefs", "RecoverS": 10.24, "Hook": "DropQueued"}]}
        info = {"Lib": "Zeta", "Scenario": "InstanceRefs", "Phase": "Measure", "FrameS": 10.008, "LongFrames": 6,
                "LongSeconds": 60.05, "Rule": {"Frame": 2, "Hold": 60, "Frames": 3}, "Guard": "PreSimulation",
                "Hook": "DropQueued", "Recovered": True, "RecoverS": 10.24}

        def pair(lib, scen, **extra):
            rec = dict(result(lib=lib, SrvOutKBps=1.0, LatP50Ms=20.0, LatP99Ms=30.0), Scenario=scen, Direction="Both")
            rec.update(extra)
            return rec

        def decided(scen, word, note, **extra):
            rec = pair("Zeta", scen, RunInfo=went, **extra)
            rec["Summary"] = {"Lib": "Zeta", "Round": 1, "Invalid": True, "Stalled": word, "Note": note}
            return rec
        stalled = decided("InstanceRefs", "stalled", "stalled the server (frame 10.0 s) in InstanceRefs", Stalled=info)
        unrun = decided("LargePayload", "not run", "not run: stalled the server in InstanceRefs",
                        NotRun="stalled the server", StalledIn="InstanceRefs")
        before, after = pair("Alpha", "InstanceRefs"), pair("Omega", "InstanceRefs", RunInfo=went)
        records = [{"Type": "Run"}, before, stalled, unrun, after,
                   {"Type": "Done", "Stalls": went["Stalls"]}]
        self.assertEqual(collect.after_stall(after), "Zeta in InstanceRefs")
        for rec in (before, stalled, unrun):
            self.assertIsNone(collect.after_stall(rec))
        results, setups, failures, runs, errors = collect.build(records)
        self.assertEqual(runs[0]["Stalls"], went["Stalls"])
        self.assertNotIn("EndedEarly", runs[0])
        md = collect.render_md(results, setups, failures, runs, errors)
        self.assertIn("Run 1 went on after Zeta stalled the server in InstanceRefs (it recovered in 10.2 s): every result "
                      "measured after that says so in its notes.", md)
        section = md[md.index("## Stall guard"):].split("\n\n## ")[0]
        self.assertIn("With Config.Stall.Continue the batch need not end", section)
        self.assertIn("Frames 3). Not run: its LargePayload. The server recovered 10.2 s later (it was asked to drop what "
                      "it had queued) and the run went on without it.", section)
        self.assertNotIn("No library came after it", section)
        self.assertNotIn("Resume with", section)
        table = md[md.index("## InstanceRefs"):].split("\n\n## ")[0]
        notes = {ln.split(" | ")[0][2:]: ln for ln in table.splitlines() if " | 1 | 1 | " in ln}
        self.assertIn("measured after a stall (Zeta in InstanceRefs)", notes["Omega"])
        self.assertNotIn("after a stall", notes["Alpha"])
        self.assertNotIn("measured after a stall", notes["Zeta"])
        self.assertEqual(collect.report_row(after)["AfterStall"], "Zeta in InstanceRefs")
        self.assertFalse(collect.report_row(after)["Invalid"])
        # A capture cut before Done must preserve stalls from earlier records.
        self.assertEqual(collect.build(records[:-1])[3][0]["Stalls"], went["Stalls"])
        # Failed recovery must report how long the batch waited.
        ended = dict(info, Recovered=False, RecoverS=60.1, NotRunLibs=["Omega"], ResumeWith="Config.StartAfter = 'Zeta'",
                     ResumeNote="the same Preset")
        md = collect.render_md(*collect.build([{"Type": "Run"}, dict(stalled, Stalled=ended, RunInfo={})]))
        self.assertIn(" The server did not recover within 60.1 s (it was asked to drop what it had queued). The libraries "
                      "after it did not run: Omega. Resume with Config.StartAfter = \"Zeta\" (the same Preset).", md)
        self.assertNotIn("went on after", md)
        # Distinguish a missing cleanup hook from a failing one.
        for hook, words in ((None, "it has no DropQueued"), ("DropQueued failed: boom", "its DropQueued failed: boom")):
            md = collect.render_md(*collect.build([{"Type": "Run"}, dict(stalled, Stalled=dict(info, Hook=hook))]))
            self.assertIn(f" The server recovered 10.2 s later ({words}) and the run went on without it.", md)
        # Include security results measured after recovery.
        attack = dict(self.attack(lib="Omega"), RunInfo=went)
        self.assertIn("measured after a stall (Zeta in InstanceRefs)", collect.security_row(attack)["Note"])

    def test_excluded_pairs_read_excluded(self):
        # Exclusions follow completed pairs without counting as failures.
        left = {"Type": "Result", "Lib": "Zeta", "Round": 1, "Scenario": "SmallEvents", "Supported": False,
                "Excluded": True}
        missing = dict(left, Lib="Omega", Excluded=None, Missing=["Client.SendSmall"])
        records = [{"Type": "Run"}, left, missing, result(lib="Alpha", CliOutKBps=9)]
        row = collect.report_row(left)
        self.assertTrue(row["Excluded"] and row["Unsupported"])
        self.assertFalse(row["Invalid"])
        self.assertEqual(row["Note"], "excluded (Config.Exclude)")
        self.assertNotIn("Excluded", collect.report_row(missing))
        self.assertIsNone(collect.stall_state(left))
        md = collect.render_md(*collect.build(records))
        table = md[md.index("## SmallEvents"):].split("\n\n## ")[0]
        rows = [ln for ln in table.splitlines() if ln.startswith("| ") and " | 1 | 1 | " in ln]
        self.assertEqual([ln.split(" | ")[0][2:] for ln in rows][0], "Alpha")
        header = [c.strip() for c in table.splitlines()[4].strip("|").split("|")]
        cells = {ln.split(" | ")[0][2:]: dict(zip(header, [c.strip() for c in ln.strip("|").split("|")])) for ln in rows}
        self.assertEqual((cells["Zeta"]["Loss %"], cells["Zeta"]["Notes"]), ("excluded", "excluded (Config.Exclude)"))
        self.assertEqual((cells["Omega"]["Loss %"], cells["Omega"]["Notes"]), ("-", "unsupported (Client.SendSmall)"))
        # Check security results and printed rows too.
        attack = dict(left, Scenario="CraftedValues", Label="X1", Direction="Attack")
        self.assertEqual(collect.security_row(attack)["Note"], "excluded (Config.Exclude)")
        printed = self.TABLE.replace("  100.0      2.1   0.000   16.80     60     57       -       -          ",
                                     "      -        -       -       -      -      -       -       - excluded ")
        warp = next(r for r in collect.build(collect.parse_lines([printed], tables=True))[0].values()
                    if r["Lib"] == "Warp")
        self.assertTrue(warp["Excluded"])
        self.assertFalse(warp["Supported"])
        self.assertTrue(collect.report_row(warp)["Excluded"])
        plain = collect.render_md(*collect.build([{"Type": "Run"}, result(lib="Alpha")]))
        self.assertNotIn("xcluded", plain)

    def test_network_of_reads_the_pair_then_the_run(self):
        self.assertEqual(collect.network_of(result(Network="4G")), "4G")
        # An explicit false means clean even if the run starts impaired.
        self.assertIsNone(collect.network_of(dict(result(Network=False), RunInfo={"Network": "4G"})))
        # Security, unsupported and stalled results can inherit the run's network.
        self.assertEqual(collect.network_of(dict(result(), RunInfo={"Network": "Bad3G"})), "Bad3G")
        self.assertIsNone(collect.network_of(result()))
        self.assertIsNone(collect.network_of(dict(result(), RunInfo={})))

    def test_a_printed_row_takes_its_runs_network(self):
        run = {"Type": "Run", "RunId": "net", "RunInfo": {"Network": "4G"}}
        row = {"Type": "TableRow", "Lib": "Alpha", "Scenario": "SmallEvents", "Round": 1,
               "Summary": {"LossPct": 0, "CliOutKBps": 1, "Note": ""}}
        built = collect.build([run, row])[0]
        self.assertEqual([collect.network_of(r) for r in built.values()], ["4G"])
        self.assertTrue(all(r.get("FromTable") for r in built.values()))
        # Clean table rows need no RunInfo.
        built = collect.build([{"Type": "Run"}, row])[0]
        self.assertEqual([("RunInfo" in r, collect.network_of(r)) for r in built.values()], [(False, None)])

    def test_network_columns_and_lines_only_where_recorded(self):
        impairment = {"Status": "applied", "Text": "4G/LTE: inbound delay 45 ms", "By": "bench/tools/netsim.luau"}
        run = {"Type": "Run", "RunId": "net", "RunInfo": {"Network": "4G", "Impairment": impairment, "PingMs": 125.0}}
        md = collect.render_md(*collect.build([run, result(Network="4G", PingMs=125.0),
                                               result(lib="Alpha", Network=False, PingMs=0.4)]))
        self.assertIn('Run 1 network: 4G/LTE: inbound delay 45 ms (recorded by bench/tools/netsim.luau); ping 125.0 ms '
                      "at the start (the clients' median); labelled \"4G\".", md)
        self.assertIn("Network = the network the pair was measured on", md)
        header = next(ln for ln in md.splitlines() if ln.startswith("| Library"))
        self.assertIn("| Network | Ping ms |", header)
        rows = {ln.split(" | ")[0][2:]: ln for ln in md.splitlines() if " | 1 | 1 | " in ln}
        self.assertIn("| 4G | 125.0 |", rows["Signet Integrity"])
        self.assertIn("| clean | 0.4 |", rows["Alpha"])
        # Keep network notes on separate lines.
        note = dict(impairment, Note="Config.Impairment is \"Bad3G\", but the applier recorded 4G")
        md = collect.render_md(*collect.build([dict(run, RunInfo=dict(run["RunInfo"], Impairment=note)), result()]))
        self.assertIn("Run 1 network note: Config.Impairment is \"Bad3G\", but the applier recorded 4G.", md)
        # Clean pairs alone need ping but no network column or legend.
        clean = {"Type": "Run", "RunInfo": {"Impairment": {"Status": "none recorded", "Text": "none recorded"},
                                            "PingMs": 0.2}}
        md = collect.render_md(*collect.build([clean, result(Network=False, PingMs=0.2)]))
        self.assertIn("Run 1 network: none recorded; ping 0.2 ms at the start (the clients' median).", md)
        self.assertNotIn("Network = the network", md)
        header = next(ln for ln in md.splitlines() if ln.startswith("| Library"))
        self.assertNotIn("| Network |", header)
        self.assertIn("| Ping ms |", header)
        # A run without network details has no network line.
        md = collect.render_md(*collect.build([{"Type": "Run"}, result()]))
        self.assertNotIn("network", md.lower().replace("network figures", "").replace("network rates", ""))


# Native compilation -----------------------------------------------------------

MEMORY = "Memory allocation limit reached for native code generation."
BLINK_PATH = "ReplicatedStorage.Bench.Generated.Blink.Server"


def native_failure(lib="Blink", path=BLINK_PATH, reason=MEMORY, realm="Server", clients=None, **extra):
    f = {"Lib": lib, "Source": ".".join(path.split(".")[1:3]), "Path": path, "Reason": reason,
         "MemoryFull": "Memory allocation limit" in reason, "Realm": realm, "During": lib}
    if clients:
        f["Clients"] = clients
    f.update(extra)
    return f


def native_records(failures=None, done=None, order=("RemoteEvent", "Signet", "Blink", "Zap"), scenarios=None,
                   run_id="run-16", setup_native=None):
    """Model a run with a setup load order and optional failures in Setup, RunInfo and
    Done. Give Blink the lowest server Heartbeat time and client traffic to separate
    CPU ranking from bandwidth ranking.
    """
    failures = list(failures or [])
    info = {"RunId": run_id, "Native": {"Watch": "LogService", "Failures": failures}}
    recs = [{"Type": "Run", "RunId": run_id, "RunInfo": dict(info, Native={"Watch": "LogService", "Failures": []}),
             "Config": {}}]
    for i, lib in enumerate(order, 1):
        setup = {"Type": "Setup", "Lib": lib, "Version": "0.1.0 Integrity" if lib.startswith("Signet") else "1.0", "RunId": run_id,
                 "LoadOrder": i, "ServerSetupMs": 2.0, "RemotesAtSetup": 1, "ClientsOk": 1}
        if setup_native and lib in setup_native:
            setup["Native"] = setup_native[lib]
        recs.append(setup)
    hb = {"Blink": 0.10, "Zap": 0.20, "Signet": 0.30, "RemoteEvent": 0.40, "SignetOff": 0.35, "SignetSigned": 0.25}
    out = {"Blink": 1.0, "Zap": 2.0, "Signet": 3.0, "RemoteEvent": 4.0, "SignetOff": 3.5, "SignetSigned": 2.5}
    for lib in order:
        for scen in scenarios or ("MixedBroadcast60", "SmallEvents"):
            rec = result(lib=lib, LossPct=0, CliOutKBps=out[lib], SrvHeartbeat=hb[lib], SrvHeartbeatMs=hb[lib])
            rec.update(Scenario=scen, RunId=run_id, RunInfo=info, Version="0.1.0 Integrity" if lib.startswith("Signet") else "1.0")
            recs.append(rec)
    recs.append({"Type": "Done", "RunId": run_id,
                 "Native": {"LoadOrder": list(order), "Failures": list(failures if done is None else done)}})
    return recs


def table_libs(md: str, scen: str) -> list:
    """Read the library names in printed order for one scenario."""
    rows, inside = [], False
    for ln in md.splitlines():
        if ln.startswith("## "):
            inside = ln == f"## {scen}"
            continue
        if inside and ln.startswith("| ") and not ln.startswith("| Library"):
            rows.append(ln.split("|")[1].strip())
    return rows


class NativeCodeTests(unittest.TestCase):
    def test_interpreted_rows_are_labelled_and_never_ranked_by_cpu(self):
        md = collect.render_md(*collect.build(native_records([native_failure()])))
        # Interpreted Blink comes last on CPU even with the shortest Heartbeat.
        self.assertEqual(table_libs(md, "MixedBroadcast60"), ["Zap", "Signet Integrity", "RemoteEvent", "Blink"])
        self.assertIn("Rows whose library ran interpreted (native code generation failed) follow the others", md)
        # Compilation cannot change the measured bytes, so keep bandwidth order.
        self.assertEqual(table_libs(md, "SmallEvents"), ["Blink", "Zap", "Signet Integrity", "RemoteEvent"])
        blink = [ln for ln in md.splitlines() if ln.startswith("| Blink |")]
        self.assertEqual(len(blink), 3)  # two scenario rows and the setup row
        self.assertTrue(all("interpreted: native code generation failed" in ln for ln in blink))
        others = [ln for ln in md.splitlines() if ln.startswith(("| Zap |", "| RemoteEvent |", "| Signet Integrity |"))]
        self.assertTrue(others and not any("interpreted" in ln for ln in others))
        # Lead with the warning, affected scripts and preceding load order.
        self.assertTrue(md.splitlines()[2].startswith("> **Warning: native code generation failed.**"))
        self.assertIn("run 1: Blink (the server: ReplicatedStorage.Bench.Generated.Blink.Server; loaded 3rd of 4, after "
                      "RemoteEvent and Signet Integrity)", md)
        self.assertIn("Run 1 native code: load order RemoteEvent, Signet Integrity, Blink, Zap; native code generation failed", md)
        self.assertIn("Native code: Roblox compiles a --!native script", md)
        # Show load position and execution mode per library.
        self.assertIn("| Load order | Native code |", md)
        self.assertIn("| 3 | interpreted: native code generation failed (the server: ReplicatedStorage.Bench.Generated.Blink.Server) |", md)
        self.assertIn("| Zap | 1.0 | 2.0 | - | 1 | 1 | - | 4 | native |", md)

    def test_the_run_records_say_it_however_the_failure_arrived(self):
        failure = native_failure(realm="Client", clients=2)
        # A failure in Done, Setup or RunInfo alone must mark the library interpreted
        # throughout the run.
        for name, recs in (("done", native_records([], done=[failure])),
                           ("setup", native_records([], done=[], setup_native={"Blink": [failure]})),
                           ("runinfo", native_records([failure], done=[]))):
            results, *_ = collect.build(recs)
            interpreted = sorted({r["Lib"] for r in results.values() if r.get("Interpreted")})
            self.assertEqual(interpreted, ["Blink"], name)
        md = collect.render_md(*collect.build(native_records([failure, native_failure()])))
        self.assertIn("Blink (the server and 2 clients: ReplicatedStorage.Bench.Generated.Blink.Server; loaded 3rd", md)
        # The simulator encodes an empty list as an empty object.
        recs = native_records([])
        recs[-1]["Native"]["Failures"] = {}
        md = collect.render_md(*collect.build(recs))
        self.assertIn('Run 1 native code: load order RemoteEvent, Signet Integrity, Blink, Zap; no "Memory allocation limit reached"', md)
        self.assertNotIn("Warning", md)
        self.assertFalse([ln for ln in md.splitlines() if ln.startswith("| ") and "interpreted" in ln])

    def test_signet_package_copies_are_charged_to_their_own_entries(self):
        order = ("RemoteEvent", "Signet", "SignetSigned", "SignetOff", "Blink")
        off = native_failure("SignetOff", "ReplicatedStorage.Packages.SignetOff.Codec.Delta")
        signed = native_failure("SignetSigned", "ReplicatedStorage.Packages.SignetSigned.Codec.Delta", realm="Client",
                                clients=1)
        results, *rest = collect.build(native_records([off, signed], order=order))
        interpreted = sorted({r["Lib"] for r in results.values() if r.get("Interpreted")})
        self.assertEqual(interpreted, ["Signet Integrity (signed S2C)", "Signet Off"])
        md = collect.render_md(results, *rest)
        self.assertIn("Signet Off (the server: ReplicatedStorage.Packages.SignetOff.Codec.Delta; loaded 4th of 5, after "
                      "RemoteEvent, Signet Integrity and Signet Integrity (signed S2C))", md)
        self.assertEqual(table_libs(md, "MixedBroadcast60")[-2:], ["Signet Integrity (signed S2C)", "Signet Off"])
        self.assertEqual(table_libs(md, "MixedBroadcast60")[0], "Blink")

    def test_a_scripts_own_limit_is_noted_and_ranked_as_measured(self):
        own = native_failure(reason="Function is too large.")
        md = collect.render_md(*collect.build(native_records([own])))
        self.assertEqual(table_libs(md, "MixedBroadcast60")[0], "Blink")
        self.assertIn("native code generation failed for another reason: Function is too large. (ranked as measured)", md)
        self.assertNotIn("Warning", md)
        self.assertIn("another reason (ranked as measured): Blink (Function is too large.;", md)
        self.assertIn("| failed: Function is too large. (another reason: ranked as measured) |", md)

    def test_native_state_is_per_run(self):
        first = native_records([], run_id="one")
        second = native_records([native_failure()], run_id="two")
        results, *rest = collect.build(first + second)
        marked = sorted((r["CaptureRun"], r["Lib"]) for r in results.values() if r.get("Interpreted"))
        self.assertEqual(marked, [(2, "Blink"), (2, "Blink")])
        md = collect.render_md(results, *rest)
        self.assertIn("run 2: Blink (", md)
        self.assertNotIn("run 1: Blink", md)
        # Name a failing harness script without marking a library row.
        harness = native_failure("Harness", "ReplicatedStorage.Bench.Shared.Measure")
        results, *rest = collect.build(native_records([harness]))
        self.assertFalse(any(r.get("Interpreted") for r in results.values()))
        md = collect.render_md(results, *rest)
        self.assertIn("not a measured entry: Harness", md)
        self.assertIn("Outside every measured entry (no row labelled): run 1: Harness (the server: "
                      "ReplicatedStorage.Bench.Shared.Measure).", md)
        self.assertNotIn("Their rows read", md)

def call_probe_record(clients=None):
    def variant(bytes_, rate, p50, n=40, make=1.1, failed=None):
        out = {"Bytes": bytes_, "Rate": rate, "Call": {"N": n, "MeanUs": p50 + 0.5, "P50Us": p50, "P90Us": p50 + 2},
               "Make": {"N": n, "MeanUs": make, "P50Us": make, "P90Us": make + 0.3}}
        if failed:
            out["Failed"] = failed
        return out
    return {"Type": "CallProbe", "Method": "per variant ...", "Players": 1,
            "Server": {"FireClient150": variant(150, 20, 6.2), "FireClient2048": variant(2048, 20, 7.4),
                       "FireAllClients150": variant(150, 20, 6.9), "FireAllClients2048": variant(2048, 20, 9.1)},
            "Clients": clients if clients is not None else {"Ann": {"FireServer150": variant(150, 60, 3.3, n=120)}}}


class LoadingTests(unittest.TestCase):
    """Check loading, call costs, bracket zones and library clocks."""

    def test_the_call_probe_attaches_to_its_run_and_renders_one_row_per_variant(self):
        rendered = collect.render_md(*collect.build([{"Type": "Run"}, call_probe_record(), result()]))
        section = rendered.split("## Remote call probe")[1].split("\n## ")[0]
        self.assertIn("| server | FireClient150 | 150 | 20 | 40 | 6.70 | 6.20 | 8.20 | 1.10 |", section)
        self.assertIn("| server | FireAllClients2048 | 2048 | 20 | 40 | 9.60 | 9.10 | 11.10 | 1.10 |", section)
        self.assertIn("| client Ann | FireServer150 | 150 | 60 | 120 | 3.80 | 3.30 | 5.30 | 1.10 |", section)
        rows = collect.call_rows(call_probe_record())
        self.assertEqual([(r["realm"], r["variant"]) for r in rows],
                         [("server", "FireClient150"), ("server", "FireClient2048"), ("server", "FireAllClients150"),
                          ("server", "FireAllClients2048"), ("client Ann", "FireServer150")])
        self.assertEqual(rows[0]["makeP50Us"], 1.1, "the buffer's time apart from the call's")
        self.assertEqual(collect.call_rows(call_probe_record(clients={"Ann": False}))[-1]["realm"], "server",
                         "a client that did not reply has no row")
        self.assertNotIn("Remote call probe", collect.render_md(*collect.build([{"Type": "Run"}, result()])))

    def test_the_engine_variants_render_on_every_realm_and_absent_ones_say_why(self):
        # Check Hash, Sign, Defer and its xpcall on every peer. Without EncodingService
        # report a reason instead of a time.
        def timed(bytes_, p50, xpcall=None):
            out = {"Bytes": bytes_, "Rate": 20, "Call": {"N": 40, "MeanUs": p50 + 1, "P50Us": p50, "P90Us": p50 + 3}}
            if xpcall is None:
                out["Make"] = {"N": 40, "MeanUs": 0.4, "P50Us": 0.4, "P90Us": 0.5}
            else:
                del out["Bytes"]
                out["Xpcall"] = {"N": 40, "MeanUs": xpcall, "P50Us": xpcall, "P90Us": xpcall}
            return out
        probe = call_probe_record(clients={"Ann": {"FireServer150": call_probe_record()["Clients"]["Ann"]["FireServer150"],
                                                   "Hash73": {"Bytes": 73, "Rate": 20,
                                                              "Absent": "EncodingService is missing on this engine"},
                                                   "Defer": timed(None, 3.1, xpcall=0.7)}})
        probe["Server"].update(Hash73=timed(73, 4.2), Hash2048=timed(2048, 11.5), Sign147=timed(147, 9.8),
                               Sign2048=timed(2048, 17.0), Defer=timed(None, 6.4, xpcall=0.9))
        rows = collect.call_rows(probe)
        self.assertEqual([(r["realm"], r["variant"]) for r in rows][4:],
                         [("server", "Hash73"), ("server", "Hash2048"), ("server", "Sign147"), ("server", "Sign2048"),
                          ("server", "Defer"), ("client Ann", "FireServer150"), ("client Ann", "Hash73"),
                          ("client Ann", "Defer")])
        absent = rows[-2]
        self.assertEqual(absent["absent"], "EncodingService is missing on this engine")
        self.assertNotIn("p50Us", absent, "an absent variant has no figure")
        self.assertEqual((rows[8]["p50Us"], rows[8]["xpcallP50Us"]), (6.4, 0.9))
        section = collect.render_md(*collect.build([{"Type": "Run"}, probe, result()])).split("## Remote call probe")[1]
        self.assertIn("| server | Sign2048 | 2048 | 20 | 40 | 18.00 | 17.00 | 20.00 | 0.40 | - |", section)
        self.assertIn("| server | Defer | - | 20 | 40 | 7.40 | 6.40 | 9.40 | - | 0.90 |", section)
        self.assertIn("| client Ann | Hash73 | 73 | 20 | absent: EncodingService is missing on this engine |", section)
        self.assertIn("Hash and Sign rows", section)

    def test_the_idle_and_send_study_rows_render_on_their_realms(self):
        # Check S3 FireServer sizes on clients. Compare single and grouped engine calls
        # on every realm against 100 empty Luau calls. Explain an absent IsResimulating.
        def plain(calls, p50):
            return {"Rate": 20, "Calls": calls, "Call": {"N": 40, "MeanUs": p50 + 0.1, "P50Us": p50, "P90Us": p50 + 0.2}}
        fire = call_probe_record()["Clients"]["Ann"]["FireServer150"]
        probe = call_probe_record(clients={"Ann": {
            "FireServer150": fire, "FireServer6": dict(fire, Bytes=6), "FireServer16": dict(fire, Bytes=16),
            "IsResimulating": {"Rate": 20, "Calls": 1, "Absent": "RunService:IsResimulating is missing on this engine"},
            "ServerTimeNow100": plain(100, 21.5), "Empty100": plain(100, 1.2)}})
        probe["Server"].update(IsResimulating=plain(1, 0.3), IsResimulating100=plain(100, 9.4),
                               ServerTimeNow=plain(1, 0.4), ServerTimeNow100=plain(100, 19.0), Empty100=plain(100, 1.1))
        rows = collect.call_rows(probe)
        self.assertEqual([(r["realm"], r["variant"]) for r in rows][4:],
                         [("server", "IsResimulating"), ("server", "IsResimulating100"), ("server", "ServerTimeNow"),
                          ("server", "ServerTimeNow100"), ("server", "Empty100"), ("client Ann", "FireServer150"),
                          ("client Ann", "FireServer6"), ("client Ann", "FireServer16"),
                          ("client Ann", "IsResimulating"), ("client Ann", "ServerTimeNow100"),
                          ("client Ann", "Empty100")])
        self.assertEqual((rows[5]["calls"], rows[5]["p50Us"], rows[5]["bytes"]), (100, 9.4, None))
        self.assertEqual(rows[-3]["absent"], "RunService:IsResimulating is missing on this engine")
        section = collect.render_md(*collect.build([{"Type": "Run"}, probe, result()])).split("## Remote call probe")[1]
        self.assertIn("| server | IsResimulating100 | - | 20 | 40 | 9.50 | 9.40 | 9.60 | - | - |", section)
        self.assertIn("| server | Empty100 | - | 20 | 40 | 1.20 | 1.10 | 1.30 | - | - |", section)
        self.assertIn("| client Ann | FireServer6 | 6 | 60 | 120 | 3.80 | 3.30 | 5.30 | 1.10 |", section)
        self.assertIn("| client Ann | IsResimulating | - | 20 | absent: RunService:IsResimulating is missing", section)
        self.assertIn("Empty100 100 empty Lua calls", section)

    def test_the_label_probe_attaches_to_its_run_and_renders_one_row_per_realm(self):
        def realm(fixed, after, new, blocks):
            series = lambda p50: {"N": 200, "MeanUs": p50 + 0.1, "P50Us": p50, "P90Us": p50 + 0.4}
            return {"Made": 1000, "Block": 100, "Clock": series(0.3), "Fixed": series(fixed), "FixedAfter": series(after),
                    "New": dict(series(new), N=1000), "NewBlocks": blocks}
        probe = {"Type": "LabelProbe", "Method": "at the end of the run ...", "ProfilerLabels": False,
                 "Server": realm(0.9, 2.1, 1.6, [1.1, 1.4, 2.0]), "Clients": {"Ann": realm(0.5, 0.6, 0.55, [0.5, 0.6]),
                                                                              "Bo": False}}
        rows = collect.label_rows(probe)
        self.assertEqual([(r["realm"], r["fixedUs"], r["afterUs"], r["firstBlockUs"], r["lastBlockUs"]) for r in rows],
                         [("server", 0.9, 2.1, 1.1, 2.0), ("client Ann", 0.5, 0.6, 0.5, 0.6)],
                         "a client that did not reply has no row")
        # A probe printed after the final pair must still belong to its own run.
        rendered = collect.render_md(*collect.build([{"Type": "Run"}, result(), probe, {"Type": "Done"}]))
        section = rendered.split("## Profiler label probe")[1].split("\n## ")[0]
        self.assertIn("Run 1 (profiler labels off):", section)
        self.assertIn("| server | 1000 | 0.30 | 0.90 | 2.10 | 1.60 | 1.10 | 2.00 |", section)
        self.assertIn("| client Ann | 1000 | 0.30 | 0.50 | 0.60 | 0.55 | 0.50 | 0.60 |", section)
        self.assertNotIn("Profiler label probe", collect.render_md(*collect.build([{"Type": "Run"}, result()])))
        # A probe naming A must stay with A even after B's header.
        a, b = {"Type": "Run", "RunId": "A"}, {"Type": "Run", "RunId": "B"}
        runs = collect.build([a, result(), b, result(), dict(probe, RunId="A")])[3]
        self.assertEqual([r.get("LabelProbe", {}).get("RunId") for r in runs], ["A", None])
        runs = collect.build([a, result(), b, result(), dict(probe, RunId="C")])[3]
        self.assertEqual([r.get("LabelProbe") for r in runs], [None, None], "a probe of a run the capture lacks")

    def test_the_runs_loading_is_said(self):
        first = {"Type": "Run", "Loading": {"Mode": "first", "Order": ["A", "B", "C"], "Ballast": ["C"]}}
        turn = {"Type": "Run", "RunInfo": {"Loading": "turn"}}
        self.assertIn("Run 1 loading: every library set up before the first pair (3 in load order, 1 of them ballast, "
                      "never measured)", collect.render_md(*collect.build([first, result()])))
        sink = dict(first, Loading=dict(first["Loading"], Order=["A", "B", "C", "ColdStart"]))
        self.assertIn("Run 1 loading: every library set up before the first pair (3 in load order, 1 of them ballast, "
                      "never measured, then the do-nothing entry ColdStart, which takes the frame's cold start)",
                      collect.render_md(*collect.build([sink, result()])))
        self.assertIn("Run 1 loading: each library set up at its first turn (Config.LoadAll = false)",
                      collect.render_md(*collect.build([turn, result()])))
        self.assertNotIn("loading:", collect.render_md(*collect.build([{"Type": "Run"}, result()])))

    def test_the_span_probe_names_the_zones_it_proved(self):
        positions = {name: {"Covered": True, "ReadingsMs": [2, 2, 2], "BracketCovered": True}
                     for name, _ in collect.SPAN_POSITIONS[:5]}
        realm = {"BurnMs": 2, "Complete": True, "Positions": positions, "BracketComplete": True}
        self.assertNotIn("library bracket", collect.span_probe_text(dict(realm)))
        newest = collect.span_probe_text(dict(realm, BracketZones="newest"))
        self.assertIn("; library bracket over the newest zone, complete.", newest)
        middle = {name: dict(e, MiddleReadingsMs=[2.01, 2.0, 1.99], MiddleCovered=True) for name, e in positions.items()}
        both = collect.span_probe_text(dict(realm, Positions=middle, BracketZones="newest, middle"))
        self.assertIn("library bracket over the newest, middle zones, complete (the middle zone read PreSimulation "
                      "2.01/2.00/1.99", both)
        missed = collect.span_probe_text(dict(realm, Positions=middle, BracketZones="newest, middle",
                                              BracketComplete=False, BracketMissing="Deferred (middle zone)"))
        self.assertIn("partial: Deferred (middle zone)", missed)

    def test_a_librarys_own_clock_shows_where_fresh_and_reads_mixed_elsewhere(self):
        records = [result(1, SrvLibClockWindow=1, SrvLibFlushP50Us=84.3, CliLibClockWindow=1, CliLibFlushP50Us=24.4),
                   result(2, SrvLibClockWindow=7, CliLibClockWindow=7), result(1, lib="Zap")]
        section = collect.render_md(*collect.build(records)).split("## The library's own flush clock")[1].split("\n## ")[0]
        self.assertIn("| SmallEvents | Signet Integrity | 1 | 84.3 | 24.4 |", section)
        self.assertIn("| SmallEvents | Signet Integrity | 2 | mixed | mixed |", section)
        self.assertNotIn("Zap", section, "a library without a clock has no row")
        self.assertNotIn("own flush clock", collect.render_md(*collect.build([result(1, lib="Zap")])))


def client_line(key, total=1.0, client="p1"):
    return {"Type": "ClientResult", "Client": client, "Lib": "Alpha", "Scenario": "SmallEvents", "Key": key,
            "Data": {"SpanCpu": {"Method": "bracket", "MsPerSec": total, "NoiseMsPerSec": 0.01}}}


def attempt(round=1, attempt=1, **extra):
    return {"Type": "Attempt", "Round": round, "Lib": "Alpha", "Scenario": "SmallEvents", "Attempt": attempt,
            "Again": True, "Realm": "Client", **extra}


class ProvenanceTests(unittest.TestCase):
    """Check which attempt and turn a partial capture establishes."""

    def test_a_lone_attempt_is_its_own_only_when_nothing_says_it_was_measured_again(self):
        res = list(collect.build([{"Type": "Run"}, client_line("1/Alpha/SmallEvents")])[0].values())
        self.assertNotIn("Unranked", res[0]["Summary"])
        # Cut the log after the first attempt but retain evidence of a retry.
        res = list(collect.build([{"Type": "Run"}, client_line("1/Alpha/SmallEvents"), attempt()])[0].values())
        self.assertEqual(res[0]["Summary"]["Unranked"], "the capture does not say whether its attempt 1, the only one it holds, was kept")
        for n in (2, 3):
            res = list(collect.build([client_line(f"1/Alpha/SmallEvents#{n}")])[0].values())
            self.assertEqual(res[0]["Summary"]["Unranked"], f"the capture does not say whether its attempt {n}, the only one it holds, was kept")

    def test_an_attempt_without_a_result_is_kept_on_its_own_run(self):
        _, _, _, runs, _ = collect.build([attempt(LossPct=2.0)])
        self.assertEqual((runs[0].get("Headless"), len(runs[0]["OrphanAttempts"])), (True, 1))
        self.assertIn("Run 1: the capture does not hold its Run record.", collect.render_md(*collect.build([attempt()])))
        _, _, _, runs, _ = collect.build([{"Type": "Run"}, result(), {"Type": "Run"}, attempt()])
        self.assertEqual((runs[0].get("OrphanAttempts"), len(runs[1]["OrphanAttempts"])), (None, 1))

    def test_a_second_turn_of_a_pair_is_left_out_and_counted(self):
        first, second = result(CliSpanCpuMsPerSec=1.0), result(CliSpanCpuMsPerSec=5.0)
        res = list(collect.build([{"Type": "Run"}, first, second, dict(first)])[0].values())
        self.assertEqual((len(res), res[0]["Summary"]["CliSpanCpuMsPerSec"], res[0]["LaterTurns"]), (1, 1.0, 1))
        res = list(collect.build([{"Type": "Run"}, first, dict(first)])[0].values())
        self.assertNotIn("LaterTurns", res[0], "an exact copy is the same turn")
        # Without a server record keep the first line for each client.
        res = list(collect.build([client_line("1/Alpha/SmallEvents", 1.0), client_line("1/Alpha/SmallEvents", 5.0)])[0].values())
        self.assertEqual([r["Clients"][0]["SpanCpu"]["MsPerSec"] for r in res], [1.0])


class MergeTests(unittest.TestCase):
    """Check turn markers, stalls outside pairs, final counts and references to
    orchestrator functions.
    """

    @staticmethod
    def bracket(lib="Alpha"):
        return result(lib=lib, SrvSpanCpuMsPerSec=2.0, SrvSpanCpuNoiseMsPerSec=0.1, SrvSpanCpuMethod="bracket")

    def test_the_bracket_note_describes_the_markers(self):
        text = collect.render_md(*collect.build([{"Type": "Run"}, self.bracket()]))
        self.assertIn("one connected at the start of each of the library's turns,", text)
        self.assertIn("A later round's bracket holds the library's zones of its earlier turns (each up to the next", text)

    def test_two_runs_with_library_frames_make_one_table(self):
        # The same pair in two runs gives equal scenario, library and round.
        rec = result(CliLibFrames={"RIn": 1.5})
        text = collect.render_md(*collect.build([{"Type": "Run", "RunId": "a"}, rec, {"Type": "Run", "RunId": "b"},
                                                 dict(rec, Summary=dict(rec["Summary"], CliLibFrames={"RIn": 2.5}))]))
        table = text[text.index("## The library's own frames"):]
        self.assertIn("| 1 | 1.50 |", table)
        self.assertIn("| 1 | 2.50 |", table)

    def test_the_tables_say_how_far_the_cpu_speed_moved(self):
        def rec(lib, before, factor, moved):
            idle = {"ResN": 120, "LibMs": 7.68 * before, "ResMs": 127.68 * before}
            side = {"Baseline": {"Sums": idle}, "Quiet": {"Sums": dict(idle)},
                    "SpanCpu": {"Method": "bracket", "BracketMsPerSec": 3.0, "BracketAsReadMsPerSec": 3.0 - moved,
                                "BracketIdleFactors": [factor, factor]}}
            return dict(result(lib=lib, SrvSpanCpuMsPerSec=3.5, SrvSpanCpuMethod="bracket"), Server=side)
        built = collect.build([{"Type": "Run"}, rec("Zap", 1.0, 1.0, 0.0), rec("Red", 1.1, 1.0, 0.46),
                               rec("Blink", 0.7, collect.SPEED_CAP, 1.2)])
        facts = collect.speed_facts(built[0])[1]["Srv"]
        self.assertEqual((facts["n"], facts["median"], facts["most"], facts["capped"]), (3, 0.46, 1.2, {"Blink": 1}))
        text = collect.render_md(*built)
        self.assertIn("at the measured window's speed", text)
        self.assertIn("- Run 1 server: idle frames at 0.70-1.10x their round's median (5-95 %); 3 readings moved by "
                      "0.46 ms/s (median), 1.20 at most; held at the cap: Blink 1.", text)
        self.assertNotIn("measured window's speed", collect.render_md(*collect.build([{"Type": "Run"}, result()])))

    def test_a_stall_outside_a_pair_names_the_entry_that_stalled_once(self):
        stalled = {"Lib": "StallTest", "Outside": "its load before the first pair", "FrameS": 0.4, "LongFrames": 3,
                   "LongSeconds": 1.2, "Rule": {"Frame": 0.25, "Hold": 1, "Frames": 3},
                   "NotRunLibs": ["RemoteEvent", "StallTest", "Blink"]}
        failed = {"Type": "SetupFailed", "Lib": "StallTest", "Side": "Server", "Stalled": stalled,
                  "Error": "stalled the server (frame 0.4 s) in its load before the first pair"}
        md = collect.render_md(*collect.build([{"Type": "Run"}, failed]))
        section = md[md.index("## Stall guard"):].split("\n\n## ")[0]
        self.assertIn("- Run 1: StallTest stalled the server in its load before the first pair: 3 frames on end", section)
        self.assertIn(" The other libraries did not run: RemoteEvent, Blink.", section)
        self.assertNotIn("after it", section)
        alone = dict(failed, Stalled=dict(stalled, NotRunLibs=["StallTest"]))
        md = collect.render_md(*collect.build([{"Type": "Run"}, alone]))
        self.assertNotIn("did not run", md[md.index("## Stall guard"):].split("\n\n## ")[0])

    def test_a_run_carries_its_done_records_counts(self):
        done = {"Type": "Done", "RunId": "a", "CaptureDropped": 5, "OpenReplies": 0, "LateReplies": 2}
        _, _, _, runs, _ = collect.build([{"Type": "Run", "RunId": "a"}, result(), done, dict(done, OpenReplies=1)])
        self.assertEqual(runs[0]["DoneCounts"], {"CaptureDropped": 5, "OpenReplies": 1, "LateReplies": 2})
        _, _, _, runs, _ = collect.build([{"Type": "Run"}, result(), {"Type": "Done"}])
        self.assertNotIn("DoneCounts", runs[0])
        # Anonymous records follow the preceding Run.
        _, _, _, runs, _ = collect.build([{"Type": "Run"}, result(), {"Type": "Run"}, {"Type": "Done", "LateReplies": 4}])
        self.assertEqual(("DoneCounts" in runs[0], runs[1].get("DoneCounts")), (False, {"LateReplies": 4}))

    def test_the_orchestrator_names_in_the_tools_comments_exist(self):
        orchestrator = (REPO / "bench" / "src" / "Server" / "Orchestrator.server.luau").read_text(encoding="utf-8")
        named = re.compile(r"Orchestrator[ (]([A-Za-z]+\.[A-Z][A-Za-z]*|[a-z]+[A-Z][A-Za-z]*)")
        found = 0
        for path in (TOOLS / "collect.py", TOOLS / "report.py", HERE / "test_collect.py", HERE / "test_report.py",
                     REPO / "lune" / "bench-unpack.luau"):
            for name in named.findall(path.read_text(encoding="utf-8")):
                found += 1
                self.assertRegex(orchestrator, r"\bfunction " + re.escape(name) + r"\(", f"{path.name} names {name}")
        self.assertGreaterEqual(found, 7)



class CheckTests(unittest.TestCase):
    """Check that input order cannot change partial or conflicting evidence."""

    def test_a_table_row_with_attempts_and_no_client_line_keeps_its_own_figures(self):
        table = {"Type": "TableRow", "Lib": "Alpha", "Scenario": "SmallEvents", "Round": 1, "Summary": {"CliSpanCpuMsPerSec": 4}}
        res = list(collect.build([{"Type": "Run"}, table, attempt()])[0].values())
        self.assertEqual((res[0]["Summary"]["CliSpanCpuMsPerSec"], "Unranked" in res[0]["Summary"], res[0]["Clients"]), (4, False, []))

    def test_clients_that_name_different_attempts_leave_the_pair_unranked(self):
        def kept(*attempts):
            keys = [{"Type": "ClientKept", "Round": 1, "Lib": "Alpha", "Scenario": "SmallEvents", "Attempt": n, "Attempts": 2,
                     "Client": f"p{n}"} for n in attempts]
            lines = [client_line("1/Alpha/SmallEvents", 1.0), client_line("1/Alpha/SmallEvents#2", 5.0)]
            return list(collect.build([{"Type": "Run"}, *lines, *keys])[0].values())[0]
        one, two = kept(1, 2), kept(2, 1)
        self.assertEqual(one, two)
        self.assertEqual(one["Summary"]["Unranked"], "its clients' ClientKept records name different attempts (1, 2)")
        # Use the attempt all clients agree on.
        self.assertEqual((kept(2, 2)["Clients"][0]["SpanCpu"]["MsPerSec"], "Unranked" in kept(2, 2)["Summary"]), (5.0, False))

    def test_differing_results_of_two_inputs_rank_nowhere_whatever_their_order(self):
        a, b = result(CliSpanCpuMsPerSec=1.0), result(CliSpanCpuMsPerSec=5.0)
        def kept(*inputs):
            records = [r for recs in inputs for r in recs]
            return list(collect.build(records, streams=[i for i, recs in enumerate(inputs) for _ in recs])[0].values())
        one, two = kept([{"Type": "Run"}, a], [b]), kept([b], [{"Type": "Run"}, a])
        self.assertEqual(one[0]["Summary"], two[0]["Summary"])
        self.assertIn("which turn came first is not known", one[0]["Summary"]["Unranked"])
        # One complete input establishes order.
        res = kept([{"Type": "Run"}, a, b], [a])
        self.assertEqual((res[0]["Summary"]["CliSpanCpuMsPerSec"], res[0]["LaterTurns"], "Unranked" in res[0]["Summary"]), (1.0, 1, False))
        # Contradictory complete inputs leave order unknown.
        self.assertIn("which turn came first is not known", kept([{"Type": "Run"}, a, b], [b, a])[0]["Summary"]["Unranked"])

    def test_each_differing_later_turn_counts_once(self):
        a, b = result(CliSpanCpuMsPerSec=1.0), result(CliSpanCpuMsPerSec=5.0)
        res = list(collect.build([{"Type": "Run"}, a, b, dict(b)])[0].values())
        self.assertEqual(res[0]["LaterTurns"], 1)

    def test_an_attempt_before_the_first_run_record_is_of_no_run_it_holds(self):
        _, _, _, runs, _ = collect.build([attempt(), {"Type": "Run", "RunId": "next"}])
        self.assertNotIn("OrphanAttempts", runs[0])
        self.assertEqual((runs[1].get("Headless"), len(runs[1]["OrphanAttempts"])), (True, 1))

    def test_a_done_record_keeps_its_counts(self):
        _, _, _, runs, _ = collect.build([result(), {"Type": "Done", "RunId": "r", "LateReplies": 5}])
        self.assertEqual((runs[0].get("Headless"), runs[0]["DoneCounts"], runs[0]["Truncated"]), (True, {"LateReplies": 5}, False))
        _, _, _, runs, _ = collect.build([{"Type": "Run", "RunId": "r"}, result(), {"Type": "Done", "LateReplies": 7}])
        self.assertEqual((runs[0]["Truncated"], runs[0]["DoneCounts"]), (False, {"LateReplies": 7}))

    def test_standalone_collect_reads_two_partial_files_alike_in_either_order(self):
        tmp = Path(tempfile.mkdtemp(prefix="collect-"))
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        files = {"a.txt": [{"Type": "Run", "RunId": "r", "FormatVersion": collect.RUN_FORMAT}, result(CliSpanCpuMsPerSec=1.0)],
                 "b.txt": [result(CliSpanCpuMsPerSec=5.0)]}
        for name, recs in files.items():
            (tmp / name).write_text("".join(collect.PREFIX + json.dumps(r) + "\n" for r in recs), encoding="utf-8")
        mds = []
        for order in (("a.txt", "b.txt"), ("b.txt", "a.txt")):
            out = tmp / "-".join(order)
            with mock.patch("sys.argv", ["collect.py", *(str(tmp / n) for n in order), "--out", str(out)]), \
                    contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                collect.main()
            mds.append((out / "results.md").read_text(encoding="utf-8"))
        self.assertEqual(mds[0], mds[1])


def standalone_md(tmp: Path, files: dict, order) -> str:
    """Run the collector on the named inputs in order and return results.md."""
    for name, recs in files.items():
        (tmp / name).write_text("".join(collect.PREFIX + json.dumps(r) + "\n" for r in recs), encoding="utf-8")
    out = tmp / "-".join(order)
    with mock.patch("sys.argv", ["collect.py", *(str(tmp / n) for n in order), "--out", str(out)]), \
            contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        collect.main()
    return (out / "results.md").read_text(encoding="utf-8")


class RecheckTests(unittest.TestCase):
    """Check repeated RunIds, client input order and exact rounding of bytes per
    message.
    """

    def test_the_tables_number_the_clients(self):
        tmp = Path(tempfile.mkdtemp(prefix="collect-"))
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        run = {"Type": "Run", "RunId": "r", "FormatVersion": collect.RUN_FORMAT}
        side = {"Side": "Client", "TickSignal": "Heartbeat", "FramerateCap": 60}
        probe = {"Type": "StatsProbe", "RunId": "r", "Server": {"Side": "Server"}, "Clients": {"Zoe_1": side, "Ann": side}}
        md = standalone_md(tmp, {"a.txt": [run, probe], "b.txt": [result()]}, ("a.txt", "b.txt"))
        self.assertIn("- Run 1 client 1: ", md)
        self.assertIn("- Run 1 client 2: ", md)
        self.assertNotRegex(md, r"Zoe_1|\bAnn\b")
        self.assertIn("Zoe_1", (tmp / "a.txt-b.txt" / "results.json").read_text(encoding="utf-8"))

    def test_a_repeated_run_record_is_one_run(self):
        tmp = Path(tempfile.mkdtemp(prefix="collect-"))
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        run = {"Type": "Run", "RunId": "r", "FormatVersion": collect.RUN_FORMAT}
        stall = [{"Lib": "Alpha", "Where": "SmallEvents"}]
        files = {"a.txt": [run, result(CliSpanCpuMsPerSec=1.0)], "b.txt": [run, result(round=2, CliSpanCpuMsPerSec=5.0),
                                                                          {"Type": "Done", "LateReplies": 2, "Stalls": stall}]}
        mds = [standalone_md(tmp, files, order) for order in (("a.txt", "b.txt"), ("b.txt", "a.txt"))]
        self.assertEqual(mds[0], mds[1])
        _, _, _, runs, _ = collect.build([*files["a.txt"], *files["b.txt"]], streams=[0, 0, 1, 1, 1])
        self.assertEqual((len(runs), runs[0]["Truncated"], runs[0]["DoneCounts"], runs[0]["Stalls"]), (1, False, {"LateReplies": 2}, stall))
        # A probe after a repeated Run belongs to that run. Other runs remain distinct.
        probe = {"Type": "StatsProbe", "Clients": {}}
        _, _, _, runs, _ = collect.build([run, result(), {"Type": "Run", "RunId": "s"}, result(), run, probe])
        self.assertEqual((len(runs), "StatsProbe" in runs[0], "StatsProbe" in runs[1]), (2, True, False))

    def test_one_clients_differing_lines_in_two_inputs_rank_nowhere_whatever_their_order(self):
        first, second = client_line("1/Alpha/SmallEvents/3", 1.0), client_line("1/Alpha/SmallEvents/7", 8.0)
        def kept(*inputs):
            records = [r for recs in inputs for r in recs]
            res = list(collect.build(records, streams=[i for i, recs in enumerate(inputs) for _ in recs])[0].values())
            self.assertEqual(len(res), 1)
            return res[0]
        one, two = kept([{"Type": "Run"}, first], [second]), kept([second], [{"Type": "Run"}, first])
        self.assertEqual(one, two)
        self.assertIn("2 differing lines of one of its clients in this round and none orders them all", one["Summary"]["Unranked"])
        # Trust the input containing both records.
        res = kept([{"Type": "Run"}, first, second], [second])
        self.assertEqual((res["Clients"][0]["SpanCpu"]["MsPerSec"], "Unranked" in res["Summary"]), (1.0, False))

    def test_bytes_per_message_are_rounded_half_up_on_the_exact_value(self):
        def per_msg(sent, total_bytes):
            rec = {"Type": "Result", "Lib": "Alpha", "Scenario": "EntitiesMoving60", "Direction": "S2C", "Players": 1,
                   "Server": {"Sent": sent, "Net": {"SendKB": total_bytes / 1000}}, "Clients": [{"Name": "p"}],
                   "Summary": {"LossPct": 0}}
            return collect.report_row(rec)["SenderBytesPerMsg"]
        # Exact half-up rounding gives 2,000.063 for both 2,000.0625 and 2,000.06333.
        self.assertEqual((per_msg(512, 1024032), per_msg(600, 1200038)), (2000.063, 2000.063))
        self.assertEqual(per_msg(3, 1000), 333.333)

    def test_signets_second_entries_follow_the_others_unranked_even_without_the_ordinary_one(self):
        # Blake3 must remain unranked even without the ordinary Signet entry.
        run = {"Type": "Run", "Config": {"SignetMode": "Integrity"}}
        recs = [run, result(lib="Zap", CliOutKBps=2), result(lib="SignetBlake3", CliOutKBps=0.5),
                result(lib="SignetSigned", CliOutKBps=0.4), result(lib="SignetOff", CliOutKBps=0.3)]
        table = collect.render_md(*collect.build(recs)).split("## SmallEvents")[1]
        self.assertIn("Rows of a second Signet entry (Signet Integrity (Blake3 MAC), Signet Integrity (signed S2C), "
                      "Signet Off) follow every other row: shown, never ranked.", table)
        order = ("Zap", "Signet Off", "Signet Integrity (signed", "Signet Integrity (Blake3")
        at = [table.index("| " + lib) for lib in order]
        self.assertEqual(at, sorted(at))
        # In a standalone Off run the ordinary entry ranks with other libraries.
        off = [{"Type": "Run", "Config": {"SignetMode": "Off"}}, result(lib="Zap", CliOutKBps=2),
               result(lib="Signet", CliOutKBps=0.5)]
        table = collect.render_md(*collect.build(off)).split("## SmallEvents")[1]
        self.assertNotIn("second Signet entry", table)
        self.assertLess(table.index("| Signet Off"), table.index("| Zap"))
        self.assertEqual(collect.signet_primary({"Signet Off": 3, "Signet Integrity (signed S2C)": 3}), "Signet Off")
        self.assertIsNone(collect.signet_primary({"Signet Off": 3}, off_beside=True))

    def test_a_client_whose_idle_windows_disagree_is_warned_about(self):
        def rec(base, quiet, sd=0.05, lib="Zap"):
            net = {"BaseSendKBps": base, "BaseSendSd": sd, "QuietSendKBps": quiet, "QuietSendSd": sd}
            return {"Type": "Result", "Lib": lib, "Scenario": "S1", "Round": 1,
                    "Clients": [{"Name": "Player1", "Net": net}]}
        apart = collect.idle_disagreements([rec(0.1, 0.8), rec(0.1, 0.3), rec(0.1, 0.8, sd=0.5, lib="Red"),
                                            {"Type": "Result", "Lib": "Old", "Clients": [{"Net": {"BaseSendKBps": 1}}]}])
        self.assertEqual(apart, ["Zap S1 round 1 Player1: before 0.100, after 0.800 KB/s"])
        self.assertEqual(collect.idle_disagreements([rec(0.1, 0.35), rec(0.1, 0.5, sd=0.15)]), [])
        self.assertEqual(len(collect.idle_disagreements([rec(0.1, 0.6, sd=0.15)])), 1)


if __name__ == "__main__":
    unittest.main()
