"""Check the report against synthetic captures.

    python bench/tests/test_report.py
    python -m unittest discover -s bench/tests -p 'test_*.py'

The page checks need Node to compute standings, draw sections and check the script
syntax. To inspect the report, write the captures and compare them locally.

    python bench/tests/test_report.py --write demo
    python bench/tools/report.py demo/synthetic.txt --previous demo/synthetic-prev.txt
"""
import contextlib
import io
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from collections import defaultdict
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1] / "tools"
sys.path.insert(0, str(TOOLS))

import collect  # noqa: E402
import leaks  # noqa: E402
import report  # noqa: E402
from report import NODE, computed  # noqa: E402

REPO = TOOLS.parents[1]

# Synthetic captures -----------------------------------------------------------

LIBS = [("Alpha", "Schema", "1.0"), ("Beta", "IDL", "2.0"), ("Gamma", "Wrapper", "3.0"), ("Signet", "Signet", "0.1.0 Integrity"),
        ("Delta", "Dynamic", "0.1")]
REAL = ["EntitiesMoving20", "EntitiesMoving60", "SmallEvents", "SmallEventsStress", "Booleans", "MixedStrings", "Burst"]
DIRECTION = {s[0]: s[3] for s in report.SCENARIOS}
LABEL = {"EntitiesMoving20": "S1", "EntitiesMoving60": "S1", "EntitiesStatic": "S2", "SmallEvents": "S3",
         "SmallEventsStress": "S3", "Booleans": "S4", "MixedStrings": "S5", "RpcRoundTrip": "S6", "Burst": "S7",
         "LargePayload": "S9", "InstanceRefs": "S10", "ManyEvents": "S11", "StateCrowd": "S12", "StateKeyed": "S12"}
CONFIG = {"Duration": 10, "Repeat": 1, "RelaxLimits": True, "EntityCount": 100, "EntityRateLow": 20, "StaticFiresPerFrame": 10,
          "SmallRate": 60, "StressRate": 1200, "BoolCount": 1000, "BoolRate": 20, "MixedRate": 20, "RpcConcurrency": 4,
          "BurstSize": 1000, "BurstInterval": 1, "InventoryItems": 4000, "InventoryRate": 1, "UploadItems": 1000,
          "UploadRate": 0.5, "TargetCount": 20, "TargetRate": 10, "HitRate": 20, "ManyEvents": 100, "ManyRate": 1,
          "Attack": {"Replays": 1000, "ReplaySeconds": 1, "GarbageCalls": 2000, "OversizeCalls": 20}}
# Give each metric a different order so a mix-up changes the standings. Traffic ties in
# both KB/s and bytes per message. Latencies differ by more than the tie limits of 4 ms
# at p50 and half a frame at p99.
TRAFFIC = {"Alpha": 1.0, "Signet": 2.0, "Beta": 3.0, "Gamma": 3.0, "Delta": 9.0}
SEND_US = {"Gamma": 1.0, "Beta": 2.0, "Signet": 3.0, "Alpha": 4.0, "Delta": 9.0}
HB_MS = {"Beta": 0.1, "Signet": 0.2, "Alpha": 0.3, "Gamma": 0.4, "Delta": 0.9}
LAT = {"Signet": 16.0, "Alpha": 26.0, "Beta": 36.0, "Gamma": 46.0, "Delta": 60.0}


def line(rec: dict, side="Server") -> str:
    return f"  12:00:00.000  {collect.PREFIX}{json.dumps(rec)}  -  {side}"


def run_record(run_id, config, mode="Integrity", fmt=collect.RUN_FORMAT, scenarios=None):
    info = {"RunId": run_id, "EngineVersion": "0.744.0.1", "Players": 2, "Rounds": config.get("Repeat", 1),
            "SignetMode": mode, "Studio": False, "TickOrder": "Heartbeat, connected first"}
    return {"Type": "Run", "FormatVersion": fmt, "EngineVersion": "0.744.0.1", "SignetMode": mode, "Rounds": info["Rounds"],
            "RunInfo": info, "Players": 2, "Config": config, "Studio": False, "RunId": run_id, "Scenarios": scenarios or [],
            "TickOrder": {"Server": "tick on Heartbeat", "Clients": {}}}


def result(lib, kind, version, scen, run_id, scale=1.0, round_=1, new=True, **override):
    d = DIRECTION[scen]
    t = TRAFFIC[lib] * scale
    so = t if d in ("S2C", "Both", "RPC") else 0.0
    co = t if d in ("C2S", "Both", "RPC") else 0.0
    if d in ("Both", "RPC"):
        so, co = t / 2, t / 2
    summary = {"Lib": lib, "SrvOutKBps": so, "SrvInKBps": co, "CliInKBps": so / 2, "CliOutKBps": co, "BytesPerMsg": 40 * TRAFFIC[lib],
               "LossPct": 0, "SendUs": SEND_US[lib], "SrvHeartbeat": 0, "SrvFrameP95": 16.8, "CliFps": 60, "CliLow1": 57,
               "TrafficKBps": so + co, "Invalid": False, "Round": round_, "Note": ""}
    if new:
        summary.update(SrvHeartbeatMs=HB_MS[lib], SrvHeartbeatP99Ms=HB_MS[lib] * 2, LatP50Ms=LAT[lib], LatP99Ms=LAT[lib] + 5,
                       LatN=30 * CONFIG["BurstSize"] if scen == "Burst" else 200, CliFrameP99Ms=17.4)
        if d == "Both":
            summary.update(LatS2CP50Ms=LAT[lib], LatC2SP50Ms=LAT[lib], BytesPerMsgUp=30.0, CliSendUs=SEND_US[lib])
    if scen == "RpcRoundTrip":
        summary.update(RpcP50Ms=20 + SEND_US[lib], RpcP99Ms=40 + SEND_US[lib], RpcCallsPerSec=200)
    if scen == "ManyEvents":
        summary.update(Remotes=3 if lib != "RemoteEvent" else 110, SrvSetupAllMs=12.5, CliReadyMs=30.0, SrvSetupAllHeapKB=600)
    summary.update(override.pop("summary", {}))
    net = {"SendKBps": so, "RecvKBps": co, "SendKB": so * 12, "RecvKB": co * 12, "PeakSendKBps": so + 1, "PeakRecvKBps": co + 1,
           "BaseSendKBps": 0.5, "BaseRecvKBps": 0.4, "BaseSendSd": 0.05, "BaseRecvSd": 0.05, "RecvAvailable": True}
    # Each of two clients sends half the clients' traffic and receives the server's.
    cnet = {"SendKBps": co / 2, "RecvKBps": so, "SendKB": co * 6, "RecvKB": so * 12, "PeakSendKBps": co / 2 + 1,
            "PeakRecvKBps": so + 1, "BaseSendKBps": 0.5, "BaseRecvKBps": 0.4, "BaseSendSd": 0.05, "BaseRecvSd": 0.05,
            "RecvAvailable": True}
    rec = {"Type": "Result", "Round": round_, "Lib": lib, "Version": version, "Kind": kind, "Scenario": scen,
           "Label": LABEL[scen], "Direction": d, "Supported": True, "Players": 2, "Duration": 10, "RelaxLimits": True,
           "Studio": False, "RunId": run_id, "RunInfo": {"RunId": run_id, "SignetMode": "Integrity"}, "Summary": summary,
           "Validation": {"Ok": True, "SendErrors": 0, "Clients": []},
           "Server": {"Sent": 200, "SendErrors": 0, "Corrupt": 0, "ReceivedSmall": 0, "ReceivedMixed": 0, "Net": net},
           "Clients": [{"Name": "Player1", "Received": 200, "Sent": 100, "Net": dict(cnet)},
                       {"Name": "Player2", "Received": 200, "Sent": 100, "Net": dict(cnet)}]}
    rec.update(override)
    return rec


SECURITY = {
    # Each tuple gives invalid values, X2 copies at the handler, frame p99, server
    # errors and normal deliveries after the attack and after reset.
    "Alpha": (0, 1000, 17.0, 0, 10, None),
    "Beta": (2, 1000, 18.0, 4, 10, None),
    "Gamma": (0, 600, 25.0, 0, 10, None),
    "Signet": (0, 1, 16.9, 0, 0, 10),
    "Delta": (5, 1000, 40.0, 9, 0, 0),
}
SEC_SCEN = [("CraftedValues", "X1"), ("RemoteSpyRefire", "X2"), ("MalformedCalls", "X3"), ("OversizedCalls", "X4"),
            ("NestedBombs", "X5")]


def attack(lib, kind, version, scen, label, run_id, relax=False):
    inv, copies, p99, errs, after, reset = SECURITY[lib]
    summary = {"Lib": lib, "Round": 1, "Sent": 35, "InvalidValues": inv, "ServerErrors": errs, "ServerWarnings": 0,
               "NormalAfter": after, "DeliveredBefore": True, "Note": ""}
    if scen != "CraftedValues":
        summary.update(SrvFrameP99Ms=p99, SrvFrameMaxMs=p99 + 3, LuaKBPeak=8000, RecoverMs=0)
    if scen == "RemoteSpyRefire":
        summary.update(ReachedHandler=copies, ReachedRemote=1000, Sent=1000)
    if scen == "CraftedValues":
        summary.update(Rejected=3 if lib == "Signet" else 0, AsSent=10, Sanitized=0)
    if scen == "OversizedCalls":
        summary.update(MsPerMessage=0.5, Bytes=524288)
    if reset is not None:
        summary.update(NormalAfterReset=reset, ResetBy="ResetClient, then 1 s", ClientBlocked=True)
        if lib == "Signet":
            summary["BlockedAfter"] = 1
    detail = {}
    if scen == "NestedBombs":
        summary["Variants"] = 2
        summary.pop("NormalAfterReset", None)
        detail["Variants"] = [{"Variant": "nested 50 deep", "NormalAfter": after, "NormalAfterReset": reset},
                              {"Variant": "50,000 keys", "NormalAfter": 10}]
    return {"Type": "Result", "Round": 1, "Lib": lib, "Version": version, "Kind": kind, "Scenario": scen, "Label": label,
            "Direction": "Attack", "Supported": True, "Players": 2, "Attacker": "Player1", "RelaxLimits": relax,
            "Studio": False, "RunId": run_id, "RunInfo": {"RunId": run_id}, "Method": f"{label} method text",
            "Summary": summary, "Security": detail}


def synthetic_capture(previous=False) -> str:
    """Build a main run and a separate security run with shipped limits. The previous
    run has fewer scenarios and lacks latency, Heartbeat times in ms and security.
    Signet sends twice as much there and ranks fourth.
    """
    lines = []
    if previous:
        run_id = "prev-run"
        lines.append(line(run_record(run_id, dict(CONFIG))))
        for lib, kind, version in LIBS:
            for scen in ["EntitiesMoving20", "EntitiesMoving60", "EntitiesStatic", "SmallEvents", "SmallEventsStress",
                         "Booleans", "MixedStrings", "RpcRoundTrip", "Burst"]:
                scale = 2.0 if lib == "Signet" else 1.0
                rec = result(lib, kind, version, scen, run_id, scale=scale, new=False)
                if lib == "Signet":
                    rec["Summary"]["SendUs"] = 5.0
                lines.append(line(rec))
        return "\n".join(lines) + "\n"
    run_id = "main-run"
    lines.append(line(run_record(run_id, dict(CONFIG))))
    for lib, kind, version in LIBS:
        lines.append(line({"Type": "Setup", "Lib": lib, "Version": version, "Kind": kind, "RunId": run_id,
                           "ServerSetupMs": 3.5, "RemotesAtSetup": 2, "ClientsOk": 2, "Notes": f"{lib} notes"}))
    for lib, kind, version in LIBS:
        for scen in ["EntitiesMoving20", "EntitiesMoving60", "EntitiesStatic", "SmallEvents", "SmallEventsStress", "Booleans",
                     "MixedStrings", "RpcRoundTrip", "Burst", "LargePayload", "InstanceRefs", "ManyEvents"]:
            if lib == "Gamma" and scen == "InstanceRefs":
                lines.append(line({"Type": "Result", "Round": 1, "Lib": lib, "Version": version, "Kind": kind, "Scenario": scen,
                                   "Label": "S10", "Supported": False, "Missing": ["Server.SendTargets", "Client.OnTargets"],
                                   "RunId": run_id}))
                continue
            rec = result(lib, kind, version, scen, run_id)
            if lib == "Delta" and scen == "SmallEvents":
                rec["Validation"] = {"Ok": False, "SendErrors": 0, "Clients": []}
                rec["Summary"]["Note"] = "payload preflight failed"
                rec["Summary"]["Invalid"] = True
            if lib == "Alpha" and scen == "Booleans":
                rec["Summary"]["BaselineNoise"] = "CliOutKBps"
                rec["Summary"]["Note"] = "BaselineNoise: CliOutKBps = 0"
            lines.append(line(rec))
    lines.append(line({"Type": "Done", "RunId": run_id}))
    sec_id = "security-run"
    sec_cfg = dict(CONFIG, RelaxLimits=False, Scenarios="Security")
    lines.append(line(run_record(sec_id, sec_cfg, scenarios=[s for s, _ in SEC_SCEN])))
    for lib, kind, version in LIBS:
        for scen, label in SEC_SCEN:
            lines.append(line(attack(lib, kind, version, scen, label, sec_id)))
    lines.append(line({"Type": "Done", "RunId": sec_id}))
    return "\n".join(lines) + "\n"


# Add the CPU summary. Reverse the send cost order to catch a ranking that uses send
# cost instead. Client CPU runs opposite to server CPU and frame cost
# follows the server. Signet hits the S7 frame cap, so S7 drops out for everyone. Pass
# server and client reasons by library for partial summaries, or cap all clients.
CPU_LIBS = LIBS[:4]
SRV_CPU = {"Alpha": 1.0, "Beta": 2.0, "Gamma": 3.0, "Signet": 4.0}
CLI_CPU = {"Alpha": 0.4, "Beta": 0.3, "Gamma": 0.2, "Signet": 0.1}
FRAME_COST = {"Alpha": 0.05, "Beta": 0.1, "Gamma": 0.15, "Signet": 0.2}


def cpu_capture(partial=None, all_capped=False) -> str:
    partial = partial or {}
    run_id = "cpu-run"
    lines = [line(run_record(run_id, dict(CONFIG)))]
    covers = {"BurnMs": 2, "IdleMs": 0.3, "Heartbeat": {"DeltaMs": 2.0, "Covered": True},
              "PostSimulation": {"DeltaMs": 2.0, "Covered": True}, "Deferred": {"DeltaMs": 0.0, "Covered": False}}
    lines.append(line({"Type": "StatsProbe", "RunId": run_id,
                       "Server": {"Side": "Server", "TickSignal": "Heartbeat", "HeartbeatCovers": covers,
                                  "CpuSources": ["HeartbeatTime", "FrameTime"], "ItemsSeen": 0, "ItemsReadable": 0},
                       "Clients": {"Player1": {"Side": "Client", "TickSignal": "Heartbeat", "HeartbeatCovers": covers},
                                   "Player2": {"Side": "Client", "TickSignal": "Heartbeat"}}}))
    for lib, kind, version in CPU_LIBS:
        for scen in REAL:
            capped = all_capped or (lib == "Signet" and scen == "Burst")
            cpu = {"SrvCpuMsPerSec": SRV_CPU[lib], "SrvCpuSendMsPerSec": SRV_CPU[lib] / 2,
                   "SrvCpuHeartbeatMsPerSec": SRV_CPU[lib] / 2, "SrvCpuFlushMsPerSec": 0, "SrvCpuHandlerMsPerSec": 0,
                   "CliCpuMsPerSec": CLI_CPU[lib], "CliFrameCapped": 2 if capped else 0,
                   "SendUs": 10 - SEND_US[lib]}
            if not capped:
                cpu.update(CliFrameCostMs=FRAME_COST[lib], CliFrameCostPct=FRAME_COST[lib] / (1000 / 60) * 100)
            srv_why, cli_why = partial.get(lib, (None, None))
            if srv_why:
                cpu["SrvCpuPartial"] = srv_why
            if cli_why:
                cpu["CliCpuPartial"] = cli_why
            lines.append(line(result(lib, kind, version, scen, run_id, summary=cpu)))
    lines.append(line({"Type": "Done", "RunId": run_id}))
    return "\n".join(lines) + "\n"


# Throttled clients supply no frame metrics. Pass the count by library and scenario. A
# pair with every client throttled has no FPS, 1% low or frame cost.
def throttled_capture(throttled: dict) -> str:
    text = cpu_capture()
    lines = []
    for ln in text.splitlines():
        rec = json.loads(ln[ln.index(collect.PREFIX) + len(collect.PREFIX):ln.rindex("  -  ")]) if collect.PREFIX in ln else None
        if rec and rec.get("Type") == "Result":
            s = rec["Summary"]
            n = throttled.get((rec["Lib"], rec["Scenario"]), 0)
            s["CliFrameThrottled"] = n
            if n >= 2:
                for k in ("CliFps", "CliLow1", "CliFrameP99Ms", "CliFrameCostMs", "CliFrameCostPct"):
                    s.pop(k, None)
                s["CliFrameCapped"] = 0
        lines.append(line(rec) if rec else ln)
    return "\n".join(lines) + "\n"


# An error seen at idle counts only in the log total. Delta keeps logging X3 errors
# during X4 and X5. X5 also records health and resets across variants.
def caused_capture() -> str:
    run_id = "caused-run"
    lines = [line(run_record(run_id, dict(CONFIG, RelaxLimits=False, Scenarios="Security"),
                             scenarios=[s for s, _ in SEC_SCEN]))]
    for lib, kind, version in LIBS:
        for scen, label in SEC_SCEN:
            rec = attack(lib, kind, version, scen, label, run_id)
            s = rec["Summary"]
            caused = s["ServerErrors"]
            if lib == "Delta" and scen in ("OversizedCalls", "NestedBombs"):
                s["ServerErrors"], caused = 1645, 0
                s["IdleErrors"], s["IdleErrorsPerSec"] = 118, 59.0
            s["ServerErrorsCaused"] = caused
            s.setdefault("IdleErrors", 0)
            s.setdefault("IdleErrorsPerSec", 0)
            if scen == "NestedBombs":
                variants = rec["Security"]["Variants"]
                finals = [v["NormalAfterReset"] if v.get("NormalAfterReset") is not None else v["NormalAfter"] for v in variants]
                s["FinalNormalAfter"] = min(finals)
                resets = [v for v in variants if v.get("NormalAfterReset") is not None]
                if resets:
                    s.update(ResetVariants=len(resets), NormalAfterReset=min(v["NormalAfterReset"] for v in resets),
                             ResetBy=f"ResetClient, then 1 s (after {len(resets)} of {len(variants)} variants)")
            lines.append(line(rec))
    lines.append(line({"Type": "Done", "RunId": run_id}))
    return "\n".join(lines) + "\n"


def write_inputs(folder: Path) -> tuple[Path, Path]:
    folder.mkdir(parents=True, exist_ok=True)
    cur, prev = folder / "synthetic.txt", folder / "synthetic-prev.txt"
    cur.write_text(synthetic_capture(), encoding="utf-8")
    prev.write_text(synthetic_capture(previous=True), encoding="utf-8")
    return cur, prev


# Run the page's computation in Node and print the standings as JSON.
HARNESS = r"""
const fs = require('fs'); const vm = require('vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const data = JSON.parse(html.match(/<script type="application\/json" id="report-data">([\s\S]*?)<\/script>/)[1]);
const code = html.match(/<script id="report-compute">([\s\S]*?)<\/script>/)[1];
const ctx = {}; vm.createContext(ctx); vm.runInContext(code, ctx);
const opts = JSON.parse(process.argv[2] || '{}');
const C = ctx.ReportCompute.compute(data, opts);
const pick = (st) => st && { measured: st.measured, recorded: st.recorded, reasons: st.reasons, pairs: st.pairs, n: st.n, used: st.used, skipped: st.skipped, partial: st.partial,
  scenarios: st.scenarios, metrics: (st.metrics || []).map((m) => m.metric && m.metric.key),
  rows: (st.rows || []).map((r) => ({ lib: r.lib, position: r.position, score: r.score, ranks: r.ranks, tests: r.tests })),
  excluded: (st.excluded || []).map((e) => ({ lib: e.lib, why: e.why })),
  tests: (st.tests || []).map((t) => ({ id: t.id, facts: t.facts.map((f) => f.key), ranks: t.scored.map((x) => [x.lib, x.rank]),
    factRanks: Object.fromEntries(t.scored.map((x) => [x.lib, x.ranks])), unranked: t.unranked.map((u) => [u.lib, u.reason]) })) };
const out = { primary: C.primary, family: C.family, links: [...C.links], lossRule: C.lossRule, healthRule: C.healthRule, limits: C.limits,
  limitsList: C.limitsList, overall: pick(C.overall), prevOverall: pick(C.prevOverall), cats: {}, prevCats: {}, metrics: {},
  prevMetrics: {}, ranked: [...C.ranked].sort(), variants: {} };
// each variant (a second entry of a library): its standings with it in its ranked entry's place
for (const [v, s] of Object.entries(C.variantStand || {})) out.variants[v] = { of: s.of,
  cats: Object.fromEntries(Object.entries(s.cats).map(([k, r]) => [k, r && r.position !== undefined ? r.position : null])),
  overall: s.overall && s.overall.position !== undefined ? s.overall.position : null };
for (const [k, v] of Object.entries(C.cats)) out.cats[k] = pick(v);
for (const [k, v] of Object.entries(C.prevCats || {})) out.prevCats[k] = pick(v);
for (const [k, v] of Object.entries(C.metrics)) out.metrics[k] = pick(v);
for (const [k, v] of Object.entries(C.prevMetrics || {})) out.prevMetrics[k] = pick(v);
console.log(JSON.stringify(out));
"""

# Evaluate an expression against the page's computation functions in RC.
EVAL = r"""
const fs = require('fs'); const vm = require('vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const code = html.match(/<script id="report-compute">([\s\S]*?)<\/script>/)[1];
const ctx = {}; vm.createContext(ctx); vm.runInContext(code, ctx);
ctx.RC = ctx.ReportCompute;
console.log(JSON.stringify(vm.runInContext('(' + process.argv[2] + ')', ctx)));
"""

# Read what a viewer sees, including the fallback when a section fails to draw. Give
# Node a minimal DOM and flush queued chart draws after each click. Each click names the
# section, the control group's aria-label and the button text. If no button matches,
# toggle the checkbox whose label starts with that text.
RENDER = r"""
const fs = require('fs'); const vm = require('vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const pick = (id) => { const at = html.indexOf('>', html.indexOf('id="' + id + '"')) + 1; return html.slice(at, html.indexOf('</' + 'script>', at)); };
const ids = new Map();
class Node_ {
  constructor(tag) { this.tagName = tag; this.children = []; this.attrs = {}; this.style = {}; this.dataset = {}; this.parent = null; this.hidden = false; }
  get id() { return this.attrs.id || ''; }
  get isConnected() { let n = this; while (n.parent) n = n.parent; return n === root; }
  append(...kids) { for (const k of kids) { const n = k instanceof Node_ ? k : new Text_(String(k)); n.parent = this; this.children.push(n); } }
  appendChild(k) { this.append(k); return k; }
  replaceChildren(...kids) { for (const c of this.children) c.parent = null; this.children = []; this.append(...kids); }
  set textContent(v) { this.replaceChildren(String(v)); }
  get textContent() { return this.children.map((c) => c.textContent).join(''); }
  set className(v) { this.attrs.class = v; }
  get className() { return this.attrs.class || ''; }
  setAttribute(k, v) { this.attrs[k] = String(v); if (k === 'id') ids.set(String(v), this); }
  getAttribute(k) { return this.attrs[k]; }
  addEventListener(type, fn) { (this.on = this.on || {})[type] = fn; }
  querySelectorAll(tag) { const out = []; const walk = (n) => { for (const c of n.children) { if (c.tagName === tag) out.push(c); walk(c); } }; walk(this); return out; }
  getBoundingClientRect() { return { left: 0, top: 0, width: 800, height: 20 }; }
  get clientWidth() { return 1100; }
  get offsetWidth() { return 300; }
  get offsetHeight() { return 100; }
  scrollIntoView() {}
}
class Text_ extends Node_ { constructor(t) { super('#text'); this.t = t; } get textContent() { return this.t; } }
// block elements end a line, so the printed text keeps sentences and table cells apart
const BLOCK = new Set(['div', 'p', 'li', 'tr', 'h1', 'h2', 'h3', 'summary', 'td', 'th', 'text', 'span']);
function text(n) { if (n instanceof Text_) return n.t; const inner = n.children.map(text).join(''); return BLOCK.has(n.tagName) && n.tagName !== 'span' ? inner + '\n' : n.tagName === 'span' ? inner + ' ' : inner; }
const root = new Node_('html');
const body = new Node_('body'); root.append(body);
const page = new Node_('div'); page.setAttribute('id', 'page'); body.append(page);
for (const id of ['sec-header', 'toc', 'sec-tiles', 'overall', 'bandwidth', 'cpu', 'latency', 'statesync', 'heatmap', 'explorer', 'workloads', 'security', 'degraded', 'libraries', 'since', 'notes', 'foot', 'tip']) {
  const n = new Node_(id === 'tip' ? 'div' : 'section'); n.setAttribute('id', id); page.append(n);
}
const data = new Node_('script'); data.setAttribute('id', 'report-data'); data.textContent = pick('report-data'); body.append(data);
const queue = [];
const ctx = {
  console, location: { hash: '' }, localStorage: { getItem: () => null, setItem() {}, removeItem() {} },
  queueMicrotask: (f) => queue.push(f), ResizeObserver: class { observe() {} },
  getComputedStyle: () => ({ fontFamily: 'sans-serif', getPropertyValue: () => '#2a78d6' }),
  innerWidth: 1280, innerHeight: 900, addEventListener() {}, matchMedia: () => ({ addEventListener() {} }), Node: Node_,
  document: {
    body, documentElement: root, getElementById: (id) => ids.get(id) || null,
    createElement: (tag) => (tag === 'canvas' ? { getContext: () => ({ font: '', measureText: (s) => ({ width: String(s).length * 7 }) }) } : new Node_(tag)),
    createElementNS: (ns, tag) => new Node_(tag),
  },
};
ctx.window = ctx;
vm.createContext(ctx);
vm.runInContext(pick('report-compute'), ctx);
vm.runInContext(pick('report-render'), ctx);
let drawn = 0;
const flush = () => { for (; drawn < queue.length; drawn++) queue[drawn](); };
flush();
const find = (n, pred) => { for (const c of n.children) { if (pred(c)) return c; const f = find(c, pred); if (f) return f; } return null; };
for (const [sec, group, label] of JSON.parse(process.argv[3] || '[]')) {
  const g = find(ids.get(sec), (c) => c.attrs['aria-label'] === group);
  const b = g && find(g, (c) => c.tagName === 'button' && c.textContent === label);
  // a checkbox: the label that starts with the text, its box toggled
  const box = !b && g ? find(g, (c) => c.tagName === 'input' && c.parent.tagName === 'label' && c.parent.textContent.startsWith(label)) : null;
  if (box && box.on && box.on.change) { box.checked = !(box.checked !== undefined ? box.checked : box.attrs.checked !== undefined); box.on.change(); flush(); continue; }
  if (!b || !b.on || !b.on.click) throw new Error('no button "' + label + '" in ' + group + ' of ' + sec);
  b.on.click();
  flush();
}
const out = {};
for (const id of ['sec-header', 'toc', 'sec-tiles', 'overall', 'bandwidth', 'cpu', 'latency', 'statesync', 'heatmap', 'explorer', 'workloads', 'security', 'degraded', 'libraries', 'since', 'notes']) {
  const n = ids.get(id);
  if (process.argv[2] === 'classes') {
    // 'tag.class' and 'fill:<colour>' -> how many elements of the section carry it
    const seen = {};
    const walk = (x) => { for (const c of x.children) { for (const k of (c.attrs.class || '').split(' ').filter(Boolean)) seen[c.tagName + '.' + k] = (seen[c.tagName + '.' + k] || 0) + 1; if (c.attrs.fill) seen['fill:' + c.attrs.fill] = (seen['fill:' + c.attrs.fill] || 0) + 1; walk(c); } };
    walk(n);
    out[id] = seen;
  } else out[id] = n.hidden ? null : text(n).replace(/[ \t]+\n/g, '\n').replace(/\n{2,}/g, '\n');
}
console.log(JSON.stringify(out));
"""


# Map each regular column in results.md to its row key and format.
MD_COLUMNS = {c[0]: (c[1], c[2]) for c in collect.COLUMNS + collect.MEASURED_COLUMNS
              + [c for cols in getattr(collect, "EXTRA_COLUMNS", {}).values() for c in cols]}
MD_SKIP = {"Lib", "Run", "Round", "Kind", "Note"}


def markdown_cells(md: str) -> dict:
    """Group rows by library and scenario. Key cells by column title."""
    out = defaultdict(list)
    scen = header = None
    for ln in md.splitlines():
        m = re.match(r"^## (\w+)$", ln)
        if m:
            scen, header = m.group(1), None
            continue
        if ln.startswith("## "):
            scen = None
        if not scen or not ln.startswith("|"):
            continue
        cells = [c.strip() for c in ln.strip().strip("|").split("|")]
        if header is None:
            header = cells
        elif not set(ln) <= set("|-: "):
            row = dict(zip(header, cells))
            out[(row["Library"], scen)].append(row)
    return out


def collect_cli_markdown(path: Path, out_dir: Path) -> str:
    """Render results.md as the CLI does, starting from results.json data."""
    if path.suffix == ".json":
        return collect.render_md(*collect.build(json.loads(path.read_text(encoding="utf-8"))))
    subprocess.run([sys.executable, str(TOOLS / "collect.py"), str(path), "--tables", "--out", str(out_dir)],
                   check=True, capture_output=True, text=True)
    return (out_dir / "results.md").read_text(encoding="utf-8")


def quiet_main(argv):
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        report.main(argv)


def page_scripts(html: str) -> str:
    return "\n".join(s for _, s in re.findall(r'<script id="(report-[a-z]+)">(.*?)</script>', html, re.S))


def standings(html_path: Path, opts=None) -> dict:
    out = subprocess.run([NODE, "-e", HARNESS, str(html_path), json.dumps(opts or {})], capture_output=True, text=True,
                         encoding="utf-8", check=True)
    return json.loads(out.stdout)


def rendered(html_path: Path, clicks=None) -> dict:
    """Return section text by id after clicks. Hidden sections give None."""
    out = subprocess.run([NODE, "-e", RENDER, str(html_path), "text", json.dumps(clicks or [])], capture_output=True,
                         text=True, encoding="utf-8")
    if out.returncode:
        raise AssertionError("the page's render block failed under node:\n" + out.stderr[-2000:])
    return json.loads(out.stdout)


def rendered_classes(html_path: Path) -> dict:
    """Count element classes and SVG fill colours in each rendered section."""
    out = subprocess.run([NODE, "-e", RENDER, str(html_path), "classes"], capture_output=True, text=True, encoding="utf-8")
    if out.returncode:
        raise AssertionError("the page's render block failed under node:\n" + out.stderr[-2000:])
    return json.loads(out.stdout)


def evaluate(html_path: Path, expr: str):
    out = subprocess.run([NODE, "-e", EVAL, str(html_path), expr], capture_output=True, text=True, encoding="utf-8",
                         check=True)
    return json.loads(out.stdout)


def positions(st: dict) -> dict:
    return {r["lib"]: r["position"] for r in st["rows"]}


def same_number(a, b) -> bool:
    if isinstance(a, float) and math.isnan(a):
        return isinstance(b, float) and math.isnan(b)
    return a == b


class ReportDataTests(unittest.TestCase):
    """Check the report's rows against collect.py."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-"))
        cls.cur, cls.prev = write_inputs(cls.tmp)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def assert_same_as_collect_cli(self, path: Path) -> int:
        """Compare every regular results.md cell with the report value in the same
        format. Repeated pairs appear once with their median across runs or rounds.
        """
        md = collect_cli_markdown(path, self.tmp / ("cli-" + path.stem))
        rows = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(path)])["rows"]}
        checked = 0
        for (lib, scen), printed in markdown_cells(md).items():
            if len(printed) != 1:
                continue
            row = rows[(lib, scen)]
            for title, text in printed[0].items():
                key, spec = MD_COLUMNS.get(title, (None, None))
                if key is None or key in MD_SKIP:
                    continue
                # A stall can replace loss and latency with a status.
                want = row["stall"] if row.get("stall") and key in ("LossPct", "LatP50Ms", "LatP99Ms") else collect.fmt(row.get(key), spec)
                self.assertEqual(want, text, f"{lib} {scen} {title}")
                checked += 1
        return checked

    def test_same_cells_as_the_collect_cli_on_the_synthetic_capture(self):
        self.assertGreater(self.assert_same_as_collect_cli(self.cur), 1000)

    def test_file_dates_are_warned_about(self):
        cur, prev = self.tmp / "dated.txt", self.tmp / "dated-prev.txt"
        cur.write_text(synthetic_capture(), encoding="utf-8")
        prev.write_text(synthetic_capture(previous=True), encoding="utf-8")
        os.utime(cur, (1792000000, 1792000000))
        # A checkout can give the previous capture a later modification date.
        os.utime(prev, (1792300000, 1792300000))
        rep = report.build_report([str(cur)], [str(prev)])
        warnings = report.date_warnings(rep)
        self.assertEqual(len(warnings), 3)
        self.assertIn("--date not given", warnings[0])
        self.assertIn("is after this run's", warnings[2])
        self.assertEqual(report.date_warnings(report.build_report([str(cur)], [str(prev)], date="2026-10-20",
                                                                  previous_date="2026-10-17")), [])

    def assert_same_as_collect(self, paths, tables=True):
        texts = []
        for p in paths:
            inp = report.read_input(str(p), tables)
            texts.append(inp["records"])
        dataset = report.build_dataset([str(p) for p in paths], tables)
        rows = {(r["lib"], r["scen"]): r for r in dataset["rows"]}
        checked = 0
        for records in texts:
            results = collect.build(records)[0]
            for rec in results.values():
                if collect.is_security(rec):
                    continue
                expected = collect.report_row(rec)
                got = rows[(rec["Lib"], rec["Scenario"])]
                for key, value in expected.items():
                    if key in report.ROW_SKIP or not report.finite(value):
                        continue
                    self.assertTrue(same_number(got.get(key), value), f"{rec['Lib']} {rec['Scenario']} {key}: {got.get(key)} != {value}")
                    checked += 1
                self.assertEqual(got["status"], "unsupported" if expected.get("Unsupported") else
                                 "failed" if expected.get("Invalid") else "ok")
        return checked

    def test_same_numbers_as_collect_on_the_synthetic_capture(self):
        self.assertGreater(self.assert_same_as_collect([self.cur]), 500)

    def test_a_log_in_another_format_is_refused(self):
        def read(recs):
            path = self.tmp / "format.txt"
            path.write_text(capture_text(recs), encoding="utf-8")
            return report.read_input(str(path))
        for fmt in (21, 24):
            with self.assertRaises(SystemExit) as stop:
                read([run_record("r", {}, fmt=fmt)])
            self.assertIn(f"format.txt: this log has format {fmt} and this tool reads format 22 and 23", stop.exception.code)
        # Format 22 differs from 23 only in the bracket readings: its game did not hold
        # them at one CPU speed.
        self.assertEqual(len(read([run_record("r", {}, fmt=22), bare_result("Alpha", 1, 1.0)])["records"]), 2)
        def bracket(fmt, **span):
            server = {"SpanCpu": {"Method": "bracket", "BracketMsPerSec": 1.0, **span}}
            return [run_record("r", {}, fmt=fmt), dict(bare_result("Alpha", 1, 1.0), Server=server)]
        self.assertEqual(len(read(bracket(22, BracketIdleFactors=[1.0, 1.0]))["records"]), 2)
        self.assertEqual(len(read(bracket(23))["records"]), 2)
        with self.assertRaises(SystemExit) as stop:
            read(bracket(22))
        self.assertIn("the CPU readings of this log are not held at one CPU speed", stop.exception.code)

    def test_sending_traffic_follows_the_direction(self):
        row = {"SrvOutKBps": 3.0, "CliOutKBps": -0.2}
        self.assertEqual(report.sender_kbps(row, "S2C"), 3.0)
        self.assertEqual(report.sender_kbps(row, "C2S"), 0) # only idle noise
        self.assertEqual(report.sender_kbps(row, "Both"), 3.0)
        self.assertIsNone(report.sender_kbps({"SrvOutKBps": 1.0, "CliOutKBps": None}, "Both"))

    def test_runs_merge_by_run_id(self):
        # Supplying text and results.json from one run must count each pair once.
        records = collect.parse_lines([synthetic_capture()])
        as_json = self.tmp / "results.json"
        as_json.write_text(json.dumps(records), encoding="utf-8")
        once = report.build_dataset([str(self.cur)])
        twice = report.build_dataset([str(self.cur), str(as_json)])
        self.assertEqual(len(twice["runs"]), 2) # main and security
        self.assertEqual([r["runId"] for r in twice["runs"]], ["main-run", "security-run"])
        self.assertEqual(len(twice["rows"]), len(once["rows"]))
        self.assertTrue(all(r["rounds"] == 1 for r in twice["rows"]))
        self.assertEqual(twice["runs"][1]["securityLimits"], "shipped")
        self.assertEqual({r["limits"] for r in twice["security"]}, {"shipped"})

    def test_signet_modes_are_labelled_like_collect(self):
        off = synthetic_capture(previous=True).replace('"prev-run"', '"off-run"').replace('"SignetMode": "Integrity"', '"SignetMode": "Off"')
        off = off.replace('"Version": "0.1.0 Integrity"', '"Version": "0.1.0 Off"')
        path = self.tmp / "off.txt"
        path.write_text(off, encoding="utf-8")
        dataset = report.build_dataset([str(self.cur), str(path)])
        libs = {r["lib"] for r in dataset["rows"]}
        self.assertIn("Signet Integrity", libs)
        self.assertIn("Signet Off", libs)

    def test_repeat_uses_the_median_per_pair(self):
        lines = [line(run_record("r3", dict(CONFIG, Repeat=3)))]
        for rnd, value in ((1, 1.0), (2, 5.0), (3, 2.0)):
            rec = result("Alpha", "Schema", "1.0", "SmallEvents", "r3", round_=rnd)
            rec["Summary"]["CliOutKBps"] = value
            rec["Server"]["Net"]["RecvKBps"] = value
            lines.append(line(rec))
        path = self.tmp / "repeat.txt"
        path.write_text("\n".join(lines), encoding="utf-8")
        dataset = report.build_dataset([str(path)])
        row = dataset["rows"][0]
        self.assertEqual(row["rounds"], 3)
        self.assertEqual(row["CliOutKBps"], 2.0)
        self.assertEqual(row["SenderKBps"], 2.0)
        self.assertEqual(dataset["runs"][0]["rounds"], 3)

    def test_a_failed_round_fails_the_pair(self):
        lines = [line(run_record("r2", dict(CONFIG, Repeat=2)))]
        for rnd in (1, 2):
            rec = result("Alpha", "Schema", "1.0", "SmallEvents", "r2", round_=rnd)
            if rnd == 2:
                rec["Validation"] = {"Ok": False}
            lines.append(line(rec))
        path = self.tmp / "failed.txt"
        path.write_text("\n".join(lines), encoding="utf-8")
        row = report.build_dataset([str(path)])["rows"][0]
        self.assertEqual((row["status"], row["failedRounds"]), ("failed", 1))

    def test_unsupported_pairs_keep_the_missing_capabilities(self):
        dataset = report.build_dataset([str(self.cur)])
        row = next(r for r in dataset["rows"] if r["lib"] == "Gamma" and r["scen"] == "InstanceRefs")
        self.assertEqual(row["status"], "unsupported")
        self.assertEqual(row["missing"], ["Server.SendTargets", "Client.OnTargets"])

    def test_security_rows_name_their_limits_and_final_delivery(self):
        dataset = report.build_dataset([str(self.cur)])
        sec = {(r["lib"], r["scen"]): r for r in dataset["security"]}
        # Count normal deliveries after reset.
        self.assertEqual(sec[("Signet Integrity", "MalformedCalls")]["FinalNormalAfter"], 10)
        # Keep the lowest delivery count across variants.
        self.assertEqual(sec[("Signet Integrity", "NestedBombs")]["FinalNormalAfter"], 10)
        self.assertEqual(sec[("Delta", "NestedBombs")]["FinalNormalAfter"], 0)
        self.assertEqual(sec[("Alpha", "CraftedValues")]["DeliveredBefore"], "yes")
        self.assertEqual(dataset["securityMethods"]["CraftedValues"], "X1 method text")

    def test_titles_come_from_the_run_config(self):
        dataset = report.build_dataset([str(self.cur)])
        titles = {s["id"]: s["title"] for s in dataset["scenarios"]}
        self.assertEqual(titles["EntitiesMoving20"], "100 moving entities to every client at 20 Hz")
        self.assertEqual(titles["RemoteSpyRefire"], "Remote spy: one captured message re-fired 1000 times in 1 s")
        self.assertEqual(report.scenario_title("Booleans", None), "Random booleans to every client")
        self.assertEqual(titles["SmallEventsStress"], "1200 (u8, f32) events per second from each client")
        self.assertEqual(report.scenario_title("SmallEventsStress", {"SmallRate": 60}),
                         "(u8, f32) stress events from each client")

    def test_the_page_carries_the_data_safely(self):
        rep = report.build_report([str(self.cur)], title="A </script> title")
        rep["current"]["rows"][0]["note"] = "</script><!-- tricky"
        html = report.render_html(rep)
        self.assertEqual(html.count("</script>"), 3) # data, computation and rendering
        self.assertIn("<title>A &lt;/script&gt; title</title>", html)
        blob = re.search(r'<script type="application/json" id="report-data">(.*?)</script>', html, re.S).group(1)
        self.assertEqual(json.loads(blob)["current"]["rows"][0]["note"], "</script><!-- tricky")
        self.assertNotIn("__REPORT_", html)

    def test_cpu_summary_and_probe_reach_the_page_data(self):
        path = self.tmp / "cpu.txt"
        path.write_text(cpu_capture(), encoding="utf-8")
        # Include capped cells in the comparison.
        self.assertGreater(self.assert_same_as_collect_cli(path), 500)
        self.assertGreater(self.assert_same_as_collect([path]), 500)
        dataset = report.build_dataset([str(path)])
        probe = dataset["runs"][0]["probe"]
        self.assertEqual(probe["server"], {"readable": True, "signal": "Heartbeat", "tick": True, "other": True,
                                           "deferred": False, "items": 0, "sources": ["HeartbeatTime", "FrameTime"],
                                           "burnMs": 2, "deltas": {"Heartbeat": 2.0, "PostSimulation": 2.0, "Deferred": 0.0},
                                           "itemsSeen": 0})
        self.assertEqual(list(probe["clients"]), ["1", "2"]) # client number only
        self.assertEqual(probe["clients"]["1"]["deferred"], False)
        self.assertFalse(probe["clients"]["2"]["readable"])
        rows = {(r["lib"], r["scen"]): r for r in dataset["rows"]}
        capped = rows[("Signet Integrity", "Burst")]
        self.assertEqual((capped["CliFrameCost"], capped["CliFrameCostPctShown"]), ("capped", "capped"))
        self.assertNotIn("CliFrameCostMs", capped)
        self.assertEqual(rows[("Alpha", "Burst")]["CliFrameCostMs"], 0.05)
        self.assertIsNone(report.build_dataset([str(self.cur)])["runs"][0]["probe"])

    def test_throttled_pairs_reach_the_page_data(self):
        path = self.tmp / "throttled.txt"
        path.write_text(throttled_capture({("Alpha", "Booleans"): 2, ("Beta", "Booleans"): 1}), encoding="utf-8")
        # Include throttled cells in the comparison.
        self.assertGreater(self.assert_same_as_collect_cli(path), 500)
        self.assertGreater(self.assert_same_as_collect([path]), 500)
        rows = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(path)])["rows"]}
        alpha = rows[("Alpha", "Booleans")]
        self.assertEqual((alpha["CliFpsShown"], alpha["CliLow1Shown"], alpha["CliFrameCost"]),
                         ("throttled", "throttled", "throttled"))
        self.assertNotIn("CliFps", alpha)
        self.assertNotIn("CliFrameCostMs", alpha)
        self.assertEqual(alpha["CliFrameThrottled"], 2)
        # Only the client whose rendering ran normally supplies frame metrics.
        beta = rows[("Beta", "Booleans")]
        self.assertEqual((beta["CliFrameThrottled"], beta["CliFps"], beta["CliFrameCostMs"]), (1, 60, 0.1))
        # A capture without a throttle count gets none.
        self.assertNotIn("CliFrameThrottled", {k for r in report.build_dataset([str(self.cur)])["rows"] for k in r})

    def test_caused_errors_and_the_x5_summary_reach_the_page_data(self):
        path = self.tmp / "caused.txt"
        path.write_text(caused_capture(), encoding="utf-8")
        sec = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(path)])["security"]}
        delta = sec[("Delta", "NestedBombs")]
        self.assertEqual((delta["ServerErrors"], delta["ServerErrorsCaused"], delta["IdleErrorsPerSec"]), (1645, 0, 59.0))
        signet = sec[("Signet Integrity", "NestedBombs")]
        self.assertEqual((signet["NormalAfter"], signet["FinalNormalAfter"], signet["ResetVariants"]), (0, 10, 1))
        self.assertIn("after 1 of 2 variants", signet["ResetBy"])
        # Derive the same FinalNormalAfter from the variants when the summary lacks it.
        bare = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(self.cur)])["security"]}
        for key in (("Signet Integrity", "NestedBombs"), ("Delta", "NestedBombs"), ("Alpha", "NestedBombs")):
            self.assertEqual(sec[key]["FinalNormalAfter"], bare[key]["FinalNormalAfter"], key)
        self.assertNotIn("ServerErrorsCaused", bare[("Delta", "NestedBombs")])

    def test_libraries_carry_their_versions(self):
        dataset = report.build_dataset([str(self.cur)])
        libs = {e["lib"]: e for e in dataset["libraries"]}
        self.assertEqual(libs["Alpha"], {"lib": "Alpha", "kind": "Schema", "version": "1.0", "notes": "Alpha notes"})
        # Use the setup label for this mode.
        self.assertEqual(libs["Signet Integrity"]["version"], "0.1.0 Integrity")
        self.assertEqual([e["lib"] for e in dataset["libraries"]], sorted(libs, key=str.lower))
        # Without Setup records the version comes from results.
        prev = {e["lib"]: e for e in report.build_dataset([str(self.prev)])["libraries"]}
        self.assertEqual((prev["Beta"]["version"], prev["Beta"]["kind"], prev["Beta"]["notes"]), ("2.0", "IDL", None))

    def test_the_highlight_names_signets_default_mode(self):
        self.assertEqual(report.primary_label("Signet"), "Signet Integrity")
        self.assertIsNone(report.primary_label("Alpha"))
        self.assertEqual(report.build_report([str(self.cur)])["primary"], "Signet Integrity")
        self.assertIsNone(report.build_report([str(self.cur)], highlight="Alpha")["primary"])

    def test_probe_keeps_the_calibration_and_the_item_errors(self):
        probe = {"Server": {"TickSignal": "PostSimulation", "ItemsSeen": 400, "ItemsReadable": 0, "FramerateCap": 60,
                            "ItemErrors": {"lacking capability Plugin": 400, "other": 1},
                            "HeartbeatCovers": {"BurnMs": 2, "Heartbeat": {"DeltaMs": 0.422, "Covered": False},
                                                "PostSimulation": {"DeltaMs": 0.014, "Covered": False},
                                                "Deferred": {"DeltaMs": 1.016, "Covered": True}}},
                 "Clients": {"P1": {"Error": "boom"}}}
        meta = report.probe_meta(probe)
        server = meta["server"]
        # The tick runs on PostSimulation.
        self.assertEqual((server["tick"], server["other"], server["deferred"]), (False, False, True))
        self.assertEqual(server["deltas"], {"Heartbeat": 0.422, "PostSimulation": 0.014, "Deferred": 1.016})
        self.assertEqual((server["burnMs"], server["itemsSeen"], server["framerateCap"]), (2, 400, 60))
        self.assertEqual(server["itemError"], "lacking capability Plugin")
        self.assertEqual((meta["clients"]["1"]["readable"], meta["clients"]["1"]["error"]), (False, "boom"))

    def test_cli_writes_one_self_contained_page(self):
        out = self.tmp / "out" / "report.html"
        quiet_main([str(self.cur), "--previous", str(self.prev), "--out", str(out), "--date", "2026-10-20",
                     "--previous-date", "2026-10-17"])
        html = out.read_text(encoding="utf-8")
        self.assertIn("<title>Signet benchmark report</title>", html)
        # The offline page must load without scripts, stylesheets, fonts or images from
        # the network.
        self.assertNotRegex(html, r"<script[^>]+src=|<link\b|@import|@font-face|url\(\s*[\"']?https?:|<img\b")
        data = json.loads(re.search(r'id="report-data">(.*?)</script>', html, re.S).group(1))
        self.assertEqual(data["current"]["date"], "2026-10-20")
        self.assertEqual(data["previous"]["date"], "2026-10-17")
        self.assertEqual(report.default_out(data).name, "report-2026-10-20.html")


@unittest.skipUnless(NODE, "node not installed")
class ReportPageTests(unittest.TestCase):
    """Check the standings that Node computes from the synthetic capture."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-page-"))
        cur, prev = write_inputs(cls.tmp)
        cls.html = cls.tmp / "report.html"
        quiet_main([str(cur), "--previous", str(prev), "--out", str(cls.html)])
        cls.s = standings(cls.html)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_page_scripts_pass_node_check(self):
        js = self.tmp / "page.js"
        js.write_text(page_scripts(self.html.read_text(encoding="utf-8")), encoding="utf-8")
        subprocess.run([NODE, "--check", str(js)], check=True)

    def test_highlight_matches_signets_mode_label(self):
        self.assertEqual(self.s["primary"], "Signet Integrity")
        self.assertEqual(self.s["family"], ["Signet Integrity"])

    def test_bandwidth_ranks_ties_and_payload_failures(self):
        bw = self.s["cats"]["Bandwidth"]
        self.assertEqual(positions(bw), {"Alpha": 1, "Signet Integrity": 2, "Beta": 3, "Gamma": 3})
        self.assertEqual(bw["rows"][0]["score"], 1)
        delta = next(e for e in bw["excluded"] if e["lib"] == "Delta")
        self.assertEqual(delta["why"], ["failed the payload check in S3"])

    def test_latency_is_measured_from_the_new_fields(self):
        lat = self.s["cats"]["Latency"]
        self.assertTrue(lat["measured"])
        self.assertEqual(positions(lat), {"Signet Integrity": 1, "Alpha": 2, "Beta": 3, "Gamma": 4})

    def test_security_ranks_per_test_with_equal_weights(self):
        sec = self.s["cats"]["Security"]
        self.assertEqual(self.s["limits"], "shipped")
        tests = {t["id"]: t for t in sec["tests"]}
        # X1 records no frame times.
        self.assertNotIn("SrvFrameP99Ms", tests["CraftedValues"]["facts"])
        self.assertIn("ReachedHandler", tests["RemoteSpyRefire"]["facts"])
        # Only one library can score here.
        self.assertNotIn("BlockedAfter", tests["RemoteSpyRefire"]["facts"])
        self.assertEqual(positions(sec)["Signet Integrity"], 1)
        self.assertEqual(positions(sec)["Delta"], 5)

    def test_x2_scores_the_route_that_let_more_copies_through(self):
        # Every client API lets all 1,000 copies through. Signet's raw remote check
        # cannot give it a lead. Keep both routes visible.
        recs = lines_of(synthetic_capture())
        for rec in recs:
            if rec.get("Type") == "Result" and rec.get("Scenario") == "RemoteSpyRefire":
                rec["Summary"]["ApiReachedHandler"] = 1000
        src = self.tmp / "x2-api.txt"
        src.write_text(capture_text(recs), encoding="utf-8")
        page = self.tmp / "x2-api.html"
        quiet_main([str(src), "--out", str(page)])
        x2 = next(t for t in standings(page)["cats"]["Security"]["tests"] if t["id"] == "RemoteSpyRefire")
        self.assertEqual({lib: r["ReachedHandler"] for lib, r in x2["factRanks"].items()},
                         {"Signet Integrity": 1, "Gamma": 1, "Alpha": 1, "Beta": 1, "Delta": 1})
        get = "RC.SECURITY_FACTS.find((f) => f.key === '{}').get({{ReachedHandler: 0, ApiReachedHandler: 1000}})"
        self.assertEqual(evaluate(page, get.format("ReachedHandler")), 1000)
        self.assertEqual(evaluate(page, get.format("RawReachedHandler")), 0)
        raw = next(t for t in self.s["cats"]["Security"]["tests"] if t["id"] == "RemoteSpyRefire")
        self.assertEqual(raw["factRanks"]["Signet Integrity"]["ReachedHandler"], 1, "no API count: the raw count")

    def test_the_health_rule_picks_which_clients_count_scores(self):
        # Health normally counts deliveries to a client outside the attack. This capture
        # has none.
        def facts(st):
            return {t["id"]: t["facts"] for t in st["cats"]["Security"]["tests"]}
        self.assertNotIn("StillWorking", facts(self.s)["RemoteSpyRefire"])
        self.assertEqual(self.s["healthRule"], "bystander")
        reset = standings(self.html, {"healthRule": "reset"})
        self.assertIn("StillWorking", facts(reset)["RemoteSpyRefire"], "the attacker's count after reset")
        x2 = lambda st: next(t for t in st["cats"]["Security"]["tests"] if t["id"] == "RemoteSpyRefire")
        self.assertEqual(x2(reset)["factRanks"]["Signet Integrity"]["StillWorking"], 1, "10 after its reset")
        first = standings(self.html, {"healthRule": "first"})
        self.assertEqual(x2(first)["factRanks"]["Signet Integrity"]["StillWorking"], 4, "0 before its reset")
        self.assertNotIn("StillWorking", facts(standings(self.html, {"healthRule": "unscored"}))["RemoteSpyRefire"])
        recs = lines_of(synthetic_capture())
        for rec in recs:
            if rec.get("Type") == "Result" and rec.get("Direction") == "Attack":
                rec["Summary"]["BystanderNormalAfter"] = 0 if rec["Lib"] == "Delta" else 10
        src = self.tmp / "bystander.txt"
        src.write_text(capture_text(recs), encoding="utf-8")
        page = self.tmp / "bystander.html"
        quiet_main([str(src), "--out", str(page)])
        by = standings(page)
        self.assertIn("StillWorking", facts(by)["RemoteSpyRefire"])
        self.assertEqual(x2(by)["factRanks"]["Signet Integrity"]["StillWorking"], 1, "the other client got through")
        self.assertEqual(x2(by)["factRanks"]["Delta"]["StillWorking"], 5)
        pinned = self.tmp / "bystander-reset.html"
        quiet_main([str(src), "--out", str(pinned), "--health-rule", "reset"])
        self.assertEqual(standings(pinned)["healthRule"], "reset", "report.py --health-rule")
        notes = rendered(page)["security"].replace("’", "'")
        self.assertIn("Health rule: the normal messages a client that did not attack got through", notes)

    def test_the_plain_spread_takes_lossy_remotes_and_the_round_scatter(self):
        # A plain remote still contributes to the spread after loss. The tie margin must
        # cover the entries' own variation between rounds.
        rows = ("[{lib: 'RemoteEvent', status: 'ok', LossPct: 2, SenderBytesPerMsg: 10}, "
                "{lib: 'Comm', status: 'ok', LossPct: 0, SenderBytesPerMsg: 11}, {lib: 'Remo', status: 'ok', LossPct: 0, SenderBytesPerMsg: 12}]")
        spread = ("RC.plainSpread({{byScen: new Map([['S', {}]]), spread: new Map(), ds: {}}}, "
                  "RC.METRICS.find((m) => m.key === 'SenderBytesPerMsg'), 'S')")
        self.assertEqual(evaluate(self.html, spread.format(rows, "{}")), 0.182)
        self.assertEqual(evaluate(self.html, spread.format(rows, "{roundScatter: {SenderBytesPerMsg: {S: 0.5}}}")), 0.5)
        self.assertEqual(evaluate(self.html, spread.format(rows, "{roundScatter: {SenderBytesPerMsg: {S: 0.1}}}")), 0.182)
        pairs = {(lib, "S"): [{"SenderBytesPerMsg": 10.0, "status": "ok"}, {"SenderBytesPerMsg": 10.0 * k, "status": "ok"}]
                 for lib, k in (("A", 1.0), ("B", 1.1), ("C", 0.9), ("D", 1.05), ("E", 0.95))}
        got = report.round_scatter(pairs, lambda lib: True)["SenderBytesPerMsg"]["S"]
        self.assertAlmostEqual(got, 0.112, places=3)
        self.assertEqual(report.round_scatter(pairs, lambda lib: lib != "E"), {}, "fewer than five libraries")
        pairs[("E", "S")][1]["LossPct"] = 1
        self.assertEqual(report.round_scatter(pairs, lambda lib: True), {}, "a lossy round leaves its library out")

    def test_one_idle_rule_per_scenario(self):
        # If a Quiet window is missing, subtract only Baseline for every entry in the
        # scenario.
        def rec(lib, scen, idle):
            net = {"SendKB": 10.0, "SendKBps": 1.0, "Seconds": 12.0, "BaseSendKBps": 0.5}
            if idle is not None:
                net.update(IdleSendKBps=idle, IdleSendSd=0.1)
            return {"Type": "Result", "Lib": lib, "Scenario": scen, "Direction": "C2S", "Server": {"Net": {}},
                    "Clients": [{"Net": net}], "Summary": {"CliOutKBps": 1.0}}
        mixed = [rec("A", "SmallEvents", 0.3), rec("B", "SmallEvents", None)]
        whole = [rec("A", "Burst", 0.3), rec("B", "Burst", 0.2)]
        self.assertEqual(report.one_idle_rule(mixed + whole), {"SmallEvents": 2})
        a = mixed[0]["Clients"][0]["Net"]
        self.assertEqual((a["SendKB"], a["SendKBps"], a["IdleRule"]), (7.6, 0.8, "Baseline"))
        self.assertEqual(a["IdleSendKBps"], 0.3, "its own idle level kept for the notes")
        self.assertEqual(mixed[0]["Summary"]["CliOutKBps"], 0.8)
        self.assertEqual(mixed[1]["Clients"][0]["Net"]["SendKB"], 10.0, "already net of its Baseline")
        self.assertEqual(whole[0]["Clients"][0]["Net"]["SendKB"], 10.0, "every entry with both windows: as recorded")

    def test_one_idle_rule_moves_the_keyed_traffic_once(self):
        # Scale keyed churn traffic per client with the server rate. Reusing the records
        # in another dataset must leave them unchanged.
        def rec(lib, idle):
            net = {"SendKB": 12.0, "SendKBps": 1.0, "Seconds": 12.0, "BaseSendKBps": 0.5}
            if idle is not None:
                net.update(IdleSendKBps=idle, IdleSendSd=0.1)
            return {"Type": "Result", "Lib": lib, "Scenario": "StateKeyed", "Direction": "S2C", "Server": {"Net": net},
                    "Clients": [{"Net": {}}, {"Net": {}}], "Summary": {"SrvOutKBps": 2.0, "StateKBps": 1.0}}
        recs = [rec("A", 0.3), rec("B", None)]
        self.assertEqual(report.one_idle_rule(recs), {"StateKeyed": 2})
        moved = recs[0]["Summary"]
        self.assertEqual((moved["SrvOutKBps"], moved["StateKBps"]), (1.8, 0.9))
        report.one_idle_rule(recs)
        self.assertEqual((moved["SrvOutKBps"], moved["StateKBps"]), (1.8, 0.9), "a second dataset of the same records")
        self.assertEqual(recs[0]["Server"]["Net"]["SendKBps"], 0.8)

    def test_idle_levels_stand_at_their_rounds_median_speed(self):
        # Vary the time for the same work by window. Each library's idle cost should
        # read at the round's median speed.
        def side(speeds, lib, name=None):
            def window(speed):
                return {"Seconds": 2.0, "Sums": {"ResN": 100, "LibMs": 100 * lib * speed, "ResMs": 100 * speed}}
            return {"Name": name, "SpanCpu": {"Method": "bracket", "BracketIdleMs": lib, "SpanFramesPerSec": 60},
                    "Baseline": window(speeds[0]), "Quiet": window(speeds[1])}
        def rec(lib, speeds, cost, round_no=1):
            return {"Type": "Result", "Lib": lib, "Scenario": "Burst", "CaptureRun": 1, "Round": round_no,
                    "Server": side(speeds, cost), "Clients": [side([2 * s for s in speeds], cost, "A")]}
        recs = [rec("A", (1, 1.1), 0.02), rec("B", (1, 1), 0.05), rec("C", (0.95, 1), 0.02), rec("C", (3, 3), 0.02, 2)]
        speeds = collect.idle_speeds(dict(enumerate(recs)))
        # The whole idle frame already includes the bracket.
        self.assertEqual([round(v, 6) for v in speeds[1, 1, "Srv", None]], [1, 1.1, 1, 1, 0.95, 1])
        self.assertEqual(len(speeds[1, 2, "Cli", "A"]), 2)
        medians = {("Srv", None): 1.0, ("Cli", "A"): 2.0}
        for r in recs[:3]:
            cost = {"A": 0.02, "B": 0.05, "C": 0.02}[r["Lib"]]
            point = report.idle_point(r, medians)
            self.assertAlmostEqual(point["Srv"][0], cost, places=9)
            self.assertAlmostEqual(point["Cli"][0], 2 * cost, places=9)
        # Cap the correction. Without a median or a complete frame time, keep the
        # reading.
        self.assertAlmostEqual(report.idle_point(recs[3], medians)["Srv"][0], 0.06 * 0.8, places=9)
        self.assertAlmostEqual(report.idle_point(recs[3])["Srv"][0], 0.06, places=9)
        del recs[0]["Server"]["Quiet"]["Sums"]["ResMs"]
        self.assertAlmostEqual(report.idle_point(recs[0], medians)["Srv"][0], 0.021, places=9)

    def test_idle_level_reads_the_window_sums_and_the_manual_flush(self):
        # BracketIdleMs rounds to microseconds. One microsecond per frame is 0.24 ms/s
        # at 240 FPS, so use the window sums. Include manual flushes called by the
        # harness.
        side = {"SpanCpu": {"BracketIdleMs": 0.012, "Method": "bracket", "SpanFramesPerSec": 240},
                "Baseline": {"Seconds": 2.0, "Sums": {"LibMs": 5.658, "ResN": 480}, "Flush": {"TotalMs": 5.72}},
                "Quiet": {"Seconds": 2.997, "Sums": {"LibMs": 8.754, "ResN": 715}, "Flush": {"TotalMs": 8.351}}}
        level, flush = report.idle_level(side)
        self.assertAlmostEqual(level, (5.658 / 480 + 8.754 / 715) / 2, places=12)
        self.assertAlmostEqual(flush, (5.72 / 2.0 + 8.351 / 2.997) / 2, places=12)
        self.assertEqual(report.idle_level({"SpanCpu": {"BracketIdleMs": 0.012}}), (0.012, 0.0))
        rec = {"Server": side, "Clients": [side, dict(side, Baseline=None, Quiet=None)]}
        point = report.idle_point(rec)
        self.assertEqual(point["Srv"], (level, 240, flush))
        self.assertAlmostEqual(point["Cli"][0], (level + 0.012) / 2, places=12)
        self.assertAlmostEqual(point["Cli"][2], flush / 2, places=12)

    def test_a_test_a_blocked_library_could_not_take_counts_as_last(self):
        # Delta starts X3 blocked. Omitting X3 from the mean would reward a blocked
        # library, so score it one place behind the last ranked entry.
        recs = lines_of(synthetic_capture())
        for rec in recs:
            if rec.get("Type") == "Result" and rec.get("Lib") == "Delta" and rec.get("Scenario") == "MalformedCalls":
                rec["Summary"]["DeliveredBefore"] = False
        src = self.tmp / "blocked.txt"
        src.write_text(capture_text(recs), encoding="utf-8")
        page = self.tmp / "blocked.html"
        quiet_main([str(src), "--out", str(page)])
        sec = standings(page)["cats"]["Security"]
        x3 = next(t for t in sec["tests"] if t["id"] == "MalformedCalls")
        delta = next(r for r in sec["rows"] if r["lib"] == "Delta")
        self.assertEqual(delta["ranks"]["MalformedCalls"], len(x3["ranks"]) + 1)
        self.assertEqual(delta["tests"], len(sec["tests"]))

    def test_rounds_merge_with_the_worst_loss(self):
        # Keep the worst loss across rounds and take the median of ordinary readings.
        merged = report.median_merge([{"LossPct": 0, "X": 1}, {"LossPct": 0, "X": 2}, {"LossPct": 5, "X": 9}])
        self.assertEqual((merged["LossPct"], merged["X"]), (5, 2))
        # A failed state sync in any round leaves the pair failed without a convergence
        # time.
        ok = {"StateIncorrect": 0, "StateUnconverged": 0, "StateConvergeMs": 34.4}
        merged = report.median_merge([ok, dict(ok, StateConvergeMs=30.0), {"StateIncorrect": 1, "StateUnconverged": 1}])
        self.assertEqual((merged["StateIncorrect"], merged["StateUnconverged"]), (1, 1))
        self.assertNotIn("StateConvergeMs", merged)
        self.assertEqual(report.median_merge([ok, dict(ok, StateConvergeMs=30.0)])["StateConvergeMs"], 32.2)

    def test_a_shared_place_says_joint(self):
        # Beta and Gamma tie for third on bandwidth.
        page = self.tmp / "joint.html"
        quiet_main([str(self.tmp / "synthetic.txt"), "--highlight", "Beta", "--out", str(page)])
        text = rendered(page)
        self.assertIn("joint 3rd (with 1 other) of 4 on bandwidth, 3rd of 4 on latency", text["sec-header"])
        self.assertIn("Bandwidth joint 3rd of 4, with 1 other", text["sec-tiles"])

    def test_overall_is_the_mean_of_category_positions(self):
        ov = self.s["overall"]
        self.assertEqual(ov["used"], ["Bandwidth", "Latency", "Security"])
        score = {r["lib"]: r["score"] for r in ov["rows"]}
        self.assertEqual(score["Signet Integrity"], (2 + 1 + 1) / 3)
        # Sharing third and fourth places gives each library a rank of 3.5.
        self.assertEqual(score["Beta"], (3.5 + 3 + 4) / 3)
        self.assertNotIn("Delta", score) # unranked on bandwidth
        only_bw = standings(self.html, {"include": ["Bandwidth"]})
        self.assertEqual(positions(only_bw["overall"]), positions(self.s["cats"]["Bandwidth"]))

    def test_previous_run_rings_use_the_same_formula(self):
        prev_bw = self.s["prevCats"]["Bandwidth"]
        # Double the traffic puts Signet behind Alpha and the tied Beta and Gamma.
        self.assertEqual(positions(prev_bw), {"Alpha": 1, "Beta": 2, "Gamma": 2, "Signet Integrity": 4})
        self.assertFalse(self.s["prevCats"]["Latency"]["measured"])
        # The previous capture lacks a score in at least one included category.
        self.assertIsNone(self.s["prevOverall"])

    def test_loss_rules(self):
        lines = [line(run_record("loss", dict(CONFIG)))]
        for lib, kind, version in LIBS[:4]:
            rec = result(lib, kind, version, "SmallEvents", "loss")
            # Losing half the messages makes this the lowest traffic reading.
            if lib == "Alpha":
                rec["Summary"]["LossPct"] = 50
            lines.append(line(rec))
        src = self.tmp / "loss.txt"
        src.write_text("\n".join(lines) + "\n", encoding="utf-8")
        page = self.tmp / "loss.html"
        quiet_main([str(src), "--out", str(page), "--date", "2026-10-20"])
        self.assertEqual(positions(standings(page)["cats"]["Bandwidth"]),
                         {"Signet Integrity": 1, "Beta": 2, "Gamma": 2, "Alpha": 4})
        excl = standings(page, {"lossRule": "exclude"})["cats"]["Bandwidth"]
        self.assertEqual(positions(excl), {"Signet Integrity": 1, "Beta": 2, "Gamma": 2})
        self.assertEqual(excl["excluded"], [{"lib": "Alpha", "why": ["lost messages in S3"]}])

    def test_frame_times_tie_within_the_tolerance(self):
        ranks = evaluate(self.html, "Object.fromEntries(RC.competition([{ lib: 'a', v: 16.667 }, { lib: 'b', v: 16.69 },"
                                    " { lib: 'c', v: 18.5 }, { lib: 'd', v: 19.0 }], true, 2))")
        self.assertEqual(ranks, {"a": 1, "b": 1, "c": 1, "d": 3})
        x3 = next(t for t in self.s["cats"]["Security"]["tests"] if t["id"] == "MalformedCalls")
        # Only stalls over 100 ms count. Frame p99s from 16.9 to 40 ms tie.
        stall = {lib: r["FrameStallMs"] for lib, r in x3["factRanks"].items()}
        self.assertEqual(stall, {"Signet Integrity": 1, "Alpha": 1, "Beta": 1, "Gamma": 1, "Delta": 1})
        self.assertNotIn("SrvFrameP99Ms", x3["facts"])

    def test_a_client_blocked_before_a_test_is_not_measured_there(self):
        lines = [line(run_record("sec", dict(CONFIG, RelaxLimits=False, Scenarios="Security")))]
        for lib, kind, version in LIBS:
            for scen, label in SEC_SCEN:
                rec = attack(lib, kind, version, scen, label, "sec")
                if lib == "Gamma" and scen != "CraftedValues": # blocked from X1 on
                    rec["Summary"].update(DeliveredBefore=False, NormalAfter=0, InvalidValues=0, ReachedHandler=0)
                lines.append(line(rec))
        src = self.tmp / "blocked.txt"
        src.write_text("\n".join(lines) + "\n", encoding="utf-8")
        page = self.tmp / "blocked.html"
        quiet_main([str(src), "--out", str(page), "--date", "2026-10-20"])
        sec = standings(page)["cats"]["Security"]
        tests = {t["id"]: t for t in sec["tests"]}
        self.assertIn(["Gamma", "blocked before"], tests["RemoteSpyRefire"]["unranked"])
        # A blocked library cannot win for admitting no copies.
        self.assertNotIn("Gamma", dict(tests["RemoteSpyRefire"]["ranks"]))
        self.assertIn("Gamma", dict(tests["CraftedValues"]["ranks"]))
        # Count each missed test one place behind its last ranked library.
        gamma = next(r for r in sec["rows"] if r["lib"] == "Gamma")
        behind = {t: len(tests[t]["ranks"]) + 1 for t in tests if t != "CraftedValues"}
        self.assertEqual(gamma["ranks"], dict(behind, CraftedValues=dict(tests["CraftedValues"]["ranks"])["Gamma"]))
        self.assertEqual(gamma["score"], sum(gamma["ranks"].values()) / 5)
        self.assertEqual(sec["partial"], [])

    def test_previous_labels_link_whatever_is_highlighted(self):
        # Compare the previous Signet Off with Signet Integrity for every highlight. Its
        # traffic there is twice this run's, so the previous order is visibly another.
        prev = synthetic_capture(previous=True).replace('"Version": "0.1.0 Integrity"', '"Version": "0.1.0 Off"')
        src = self.tmp / "off-prev.txt"
        src.write_text(prev, encoding="utf-8")
        seen = []
        for hl in ("Signet", "Alpha"):
            page = self.tmp / f"hl-{hl}.html"
            quiet_main([str(self.tmp / "synthetic.txt"), "--previous", str(src), "--highlight", hl, "--out", str(page),
                        "--date", "2026-10-20", "--previous-date", "2026-10-17"])
            s = standings(page)
            self.assertIn(["Signet Integrity", "Signet Off"], s["links"])
            seen.append(positions(s["prevCats"]["Bandwidth"]))
        self.assertEqual(seen[0], seen[1])
        self.assertEqual(seen[0]["Signet Off"], 4)

    def test_security_ranks_the_errors_the_attack_caused(self):
        src = self.tmp / "caused.txt"
        src.write_text(caused_capture(), encoding="utf-8")
        page = self.tmp / "caused.html"
        quiet_main([str(src), "--out", str(page), "--date", "2026-10-20"])
        tests = {t["id"]: t for t in standings(page)["cats"]["Security"]["tests"]}
        errors = {lib: r["ServerErrors"] for lib, r in tests["OversizedCalls"]["factRanks"].items()}
        # Delta's 1,645 errors continue from X3. They add no penalty to this test.
        self.assertEqual(errors["Delta"], errors["Alpha"])
        self.assertEqual(errors["Delta"], 1)
        self.assertGreater(errors["Beta"], 1) # four new errors

    def test_the_primary_entry_is_the_default_mode_beside_off(self):
        # Prefer the default mode even when Off has as many results and a shorter name.
        off = synthetic_capture().replace('"main-run"', '"off-main"').replace('"security-run"', '"off-security"')
        off = off.replace('"SignetMode": "Integrity"', '"SignetMode": "Off"').replace('"Version": "0.1.0 Integrity"', '"Version": "0.1.0 Off"')
        src = self.tmp / "with-off.txt"
        src.write_text(off, encoding="utf-8")
        page = self.tmp / "with-off.html"
        quiet_main([str(self.tmp / "synthetic.txt"), str(src), "--out", str(page), "--date", "2026-10-20"])
        s = standings(page)
        self.assertEqual(s["family"], ["Signet Integrity", "Signet Off"])
        self.assertEqual(s["primary"], "Signet Integrity")
        # Without the default mode, choose the ordinary entry with the most results.
        quiet_main([str(src), "--out", str(page), "--date", "2026-10-20"])
        self.assertEqual(standings(page)["primary"], "Signet Off")

    def test_the_page_draws_every_section_with_no_cpu_rank(self):
        # Partial summaries and capped clients leave no CPU rank. Change one version,
        # add a library and remove one to exercise all three comparisons.
        why = "the frame span misses threads deferred twice"
        cur = self.tmp / "render-cur.txt"
        cur_text = span_capture(partial={lib: (why, why) for lib in SPAN_SRV}, all_capped=True)
        cur.write_text(cur_text.replace('"CliFrameCapped": 2', '"CliFrameCapped": 2, "CliFrameThrottled": 0'), encoding="utf-8")
        prev_text = synthetic_capture(previous=True).replace('"Version": "1.0"', '"Version": "0.9"')
        prev_text = prev_text.replace('"Lib": "Gamma"', '"Lib": "Omega"')
        prev = self.tmp / "render-prev.txt"
        prev.write_text(prev_text, encoding="utf-8")
        page = self.tmp / "render.html"
        quiet_main([str(cur), "--previous", str(prev), "--out", str(page), "--date", "2026-10-20", "--previous-date",
                    "2026-10-17"])
        out = rendered(page)
        for sid, txt in out.items():
            self.assertNotIn("could not be drawn", txt or "", sid)
        self.assertIn("Signet Integrity is", out["sec-header"])
        self.assertIn("CPU (server CPU partial, client CPU partial and client frame cost capped)", out["sec-header"])
        self.assertIn("recorded but not ranked in this run", out["sec-header"])
        self.assertIn("not ranked in this run", out["sec-tiles"])
        self.assertIn("CPU (not ranked in this run)", out["overall"])
        self.assertIn("Skipped (recorded, not ranked in this run; see its section): CPU", out["overall"])
        cpu = out["cpu"]
        self.assertIn("CPU is not ranked in this run", cpu)
        self.assertIn("The span CPU summary in S1@20", cpu)
        self.assertIn("capped", cpu) # no numeric frame cost
        self.assertIn("partial", cpu)
        self.assertNotIn("Send-call cost (µs per call, lower is better)", cpu)
        self.assertIn("Client frame p99", out["explorer"]) # milliseconds
        libs = out["libraries"]
        self.assertIn("0.9", libs) # both versions
        self.assertIn("updated", libs)
        self.assertIn("not in this run", libs) # previous run only
        since = out["since"]
        self.assertIn("Updated libraries (1). Alpha 0.9 → 1.0", since)
        self.assertRegex(since, r"New in this run \(\d\)\. .*Gamma \(3\.0\)")
        # Delta is absent from this capture.
        self.assertIn("Only in the previous run (2). Delta (0.1), Omega (3.0)", since)
        self.assertIn("Client rendering throttled: none.", out["notes"])
        self.assertIn("CPU: recorded, not ranked in this run.", out["notes"])

    def test_workloads_rank_bytes_per_message_by_default(self):
        out = rendered(self.html)
        for sid, txt in out.items():
            self.assertNotIn("could not be drawn", txt or "", sid)
        self.assertIn("S9 · Bytes per message sent", out["workloads"])
        self.assertIn("Bytes per message sent by default", out["workloads"])
        self.assertIn("Libraries", out["toc"])

    def test_a_run_without_a_category_skips_it(self):
        page = self.tmp / "bandwidth-only.html"
        quiet_main([str(self.tmp / "synthetic-prev.txt"), "--out", str(page)])
        s = standings(page)
        for cat in ("CPU", "Latency", "Security"):
            self.assertFalse(s["cats"][cat]["measured"], cat)
        self.assertEqual(s["overall"]["used"], ["Bandwidth"])
        self.assertEqual(s["overall"]["skipped"], ["CPU", "Latency", "Security"])



# Standings and comparisons ----------------------------------------------------

class PlaceTests(unittest.TestCase):
    """Check how the page describes uncertainty and the run behind each rank."""

    LIBS = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta", "Eta"]

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.dir = Path(cls.tmp.name)

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def rows(self, apart, swing):
        """Build two rounds in three scenarios for seven libraries. Space readings by
        apart and vary each by swing either side of its mean. Raise the entire second
        round by 10%.
        """
        pairs = {}
        for s, sid in enumerate(("EntitiesMoving20", "SmallEvents", "Booleans")):
            for i, lib in enumerate(self.LIBS):
                by = swing * (1 if (i + s) % 2 else -1) * (1 + i % 3) / 2
                pairs[lib, sid] = [{"SenderBytesPerMsg": (100 + apart * i) * k * (1 + e), "_run": 1, "_round": n, "_invalid": False}
                                   for n, k, e in ((1, 1.0, -by), (2, 1.1, by))]
        return pairs

    def ranges(self, apart, swing, repeats=100):
        pairs = self.rows(apart, swing)
        ds = {"rows": [{"lib": lib, "scen": sid, "status": "ok", "rounds": 2, "SenderBytesPerMsg": sum(r["SenderBytesPerMsg"] for r in rs) / 2}
                       for (lib, sid), rs in pairs.items()],
              "security": [], "runs": [], "scenarios": [{"id": s, "label": s, "group": "Core", "direction": "S2C"} for s in
                                                       ("EntitiesMoving20", "SmallEvents", "Booleans")],
              "roundResiduals": report.round_residuals(pairs, [], lambda lib: True)}
        page = self.dir / "ranges.html"
        page.write_text((TOOLS / "report_template.html").read_text(encoding="utf-8"), encoding="utf-8")
        return evaluate(page, f"(() => {{ const C = RC.compute({{ current: {json.dumps(ds)}, previous: null, highlight: 'Alpha' }}, {{}}); "
                              f"return RC.placeRanges(C, RC.drawPlaces(C, {repeats})); }})()")

    def test_round_residuals_leave_out_what_the_whole_field_moved(self):
        cell = report.round_residuals(self.rows(50, 0), [], lambda lib: True)["SenderBytesPerMsg"]["Booleans"]
        self.assertEqual(cell["level"], 262.5)
        self.assertLess(max(map(abs, cell["u"])), 0.001, "the second round's 10 % is every library's")
        self.assertEqual(len(cell["u"]), 14)
        flat = {(lib, "S"): [{"LatP50Ms": 50 - d, "_run": 1, "_round": 1, "_invalid": False}, {"LatP50Ms": 50 + d, "_run": 1, "_round": 2, "_invalid": False}]
                for lib, d in zip("ABCDE", (0, 1, -1, 2, -2))}
        cell = report.round_residuals(flat, [], lambda lib: True)["LatP50Ms"]["S"]
        self.assertIsNone(cell["level"], "latency in its own unit")
        # Deviations from a two-round mean need a factor of sqrt(2) to recover the
        # spread of single rounds.
        self.assertEqual(cell["u"], [-2.8284, -2.8284, -1.4142, -1.4142, 0, 0, 1.4142, 1.4142, 2.8284, 2.8284])
        self.assertEqual(report.round_residuals(flat, [], lambda lib: lib != "A"), {}, "fewer than five libraries")
        for change in ({"_invalid": True}, {"LossPct": 1}, {"_run": 2}):
            other = {**flat, ("A", "S"): [flat["A", "S"][0], dict(flat["A", "S"][1], **change)]}
            self.assertEqual(report.round_residuals(other, [], lambda lib: True), {}, change)
        cpu = {(lib, "S"): [{"SrvSpanCpuMsPerSec": 5.0, "_run": 1, "_round": n, "_invalid": False} for n in (1, 2)] for lib in "ABCDE"}
        self.assertIn("SrvSpanCpuMsPerSec", report.round_residuals(cpu, [], lambda lib: True))
        cpu["A", "S"][1]["SrvSpanCpuDisturbed"] = "floor"
        self.assertEqual(report.round_residuals(cpu, [], lambda lib: True), {}, "a reading that did not settle")

    def test_a_place_is_as_sure_as_the_rounds_agree(self):
        sure = self.ranges(50, 0.001)["Bandwidth"]
        self.assertEqual(sure["apart"], 1)
        self.assertEqual([sure["libs"][lib] for lib in self.LIBS], [[i, i] for i in range(1, 8)])
        loose = self.ranges(4, 0.15)["Bandwidth"]
        self.assertTrue(loose["apart"] is None or loose["apart"] >= 3, loose)
        for i, lib in enumerate(self.LIBS, 1):
            lo, hi = loose["libs"][lib]
            self.assertLessEqual(lo, hi)
            self.assertGreaterEqual(hi - lo, 2, lib)
        self.assertTrue(loose["libs"]["Delta"][0] < 4 < loose["libs"]["Delta"][1], "both ways")
        self.assertEqual(loose, self.ranges(4, 0.15)["Bandwidth"], "the same capture gives the same page")

    def test_the_page_says_how_sure_its_places_are(self):
        recs = []
        for n in (1, 2):
            for scen in ("EntitiesMoving20", "SmallEvents", "Burst"):
                for i, (lib, kind, version) in enumerate(LIBS + [("RemoteEvent", "Baseline", "engine")]):
                    TRAFFIC.setdefault(lib, 9.0), SEND_US.setdefault(lib, 5), HB_MS.setdefault(lib, 0.5), LAT.setdefault(lib, 70.0)
                    rec = result(lib, kind, version, scen, "two-rounds", scale=1 + 0.02 * n * (i % 3), round_=n)
                    rec["Summary"]["LatP50Ms"] += 3 * n * (i % 2)
                    rec["Summary"]["CliSpanFrameCostMs"] = 0.1 * i
                    recs.append(rec)
        path, page = self.dir / "two.txt", self.dir / "two.html"
        path.write_text(capture_text([run_record("two-rounds", dict(CONFIG, Repeat=2))] + recs), encoding="utf-8")
        quiet_main([str(path), "--date", "2026-12-25", "--out", str(page)])
        # The page knows no scatter between rounds for frame cost. Omit CPU to get overall
        # rank ranges.
        text = rendered(page)["overall"]
        self.assertIn("Not known for the overall standing: this run does not show how much CPU varies between rounds. Take it out", text)
        self.assertNotIn("Middle 90% of simulated places", text)
        text = rendered(page, [["overall", "Categories in the overall standing", "CPU"]])
        for section in ("overall", "latency"):
            self.assertIn("How sure a place is.", text[section])
            self.assertRegex(text[section], "Pairs kept their order in at least 19 of 20 copies (from \\d+ places apart|even at neighbouring places|at no distance)")
        self.assertIn("Middle 90% of simulated places", text["overall"])
        one = self.dir / "one.txt"
        one.write_text(capture_text([run_record("two-rounds", dict(CONFIG))] + [r for r in recs if r["Round"] == 1]), encoding="utf-8")
        quiet_main([str(one), "--date", "2026-12-25", "--out", str(page)])
        text = rendered(page)
        self.assertNotIn("How sure a place is.", text["bandwidth"] + text["latency"], "one round shows no scatter")
        self.assertNotIn("Middle 90% of simulated places", text["overall"])

    def test_rounds_that_disagree_are_named(self):
        def rows(shifts, realm="Server"):
            return [{"lib": lib, "roundCpu": {"realm": realm, "rounds": [[10, 1, False], [10 * x, 1, False]]}} for lib, x in shifts for _ in range(2)]
        page = TOOLS / "report_template.html"
        def shift(rs, libs="ABCDEF"):
            return evaluate(page, f"RC.roundShift({json.dumps(rs)}, new Set({json.dumps(list(libs))}))")
        field = [("A", 1.1), ("B", 1.1), ("C", 1.2), ("D", 1.0), ("E", 2.0), ("F", 0.7)]
        got = shift(rows(field))
        self.assertAlmostEqual(got["field"], 1.1)
        self.assertEqual([lib for lib, _ in got["moved"]], ["E", "F"])
        self.assertEqual([lib for lib, _ in shift(rows(field), "ABCDE")["moved"]], ["E"], "ranked entries only")
        self.assertEqual(shift(rows([(lib, 1.5) for lib in "ABCDEF"]))["moved"], [], "what the whole field moved is nobody's")
        self.assertIsNone(shift(rows(field, "Client")))
        self.assertIsNone(shift(rows(field[:4])), "no field to compare with")
        self.assertEqual(shift(rows(field)[:-1])["moved"][-1][0], "E", "one cell is no shift")

    def test_a_page_of_one_player_says_what_it_cannot_show(self):
        page = self.dir / "players.html"
        for players, measured, said in ((1, 1, True), (1, 2, False), (4, 4, False)):
            def set_players(r):
                r["Players"] = measured
                r["Clients"] = r["Clients"][:measured]
                return False
            path = self.lossy_input(set_players, Players=players)
            quiet_main([str(path), "--date", "2026-12-25", "--out", str(page)])
            text = rendered(page)
            self.assertEqual("One player." in text["notes"], said, players)
            self.assertEqual("Measured with one player" in text["overall"], said, players)

    def test_a_run_by_scenario_says_its_order_and_reads_the_idle_line_over_the_run(self):
        path, page = self.lossy_input(lambda r: False), self.dir / "across.html"
        text = path.read_text(encoding="utf-8")
        quiet_main([str(path), "--date", "2026-12-25", "--out", str(page)])
        self.assertNotIn("Order of the run.", rendered(page)["notes"])
        across = self.dir / "across.txt"
        self.assertIn('"Config": {', text)
        across.write_text(text.replace('"Config": {', '"Config": {"ByScenario": true, ', 1), encoding="utf-8")
        quiet_main([str(across), "--date", "2026-12-25", "--out", str(page)])
        self.assertIn("Order of the run.", rendered(page)["notes"])
        seen, real = [], report.idle_rows
        try:
            report.idle_rows = lambda points: seen.append(points) or real(points)
            report.build_dataset([str(path)])
        finally:
            report.idle_rows = real
        points = max(seen, key=len)
        self.assertEqual([p["pos"] for p in points], list(range(len(points))), "places in the run, across rounds")

    def lossy_input(self, drop, **run):
        """Build two rounds of three scenarios for five libraries. Omit results selected
        by drop.
        """
        cfg = dict(CONFIG, Repeat=2)
        head = dict(run_record("plan", cfg, scenarios=["EntitiesMoving20", "SmallEvents", "Burst"]), LaterRounds=["Burst"],
                    Libraries=[f"{lib} {version}" for lib, _, version in LIBS], **run)
        recs = [result(lib, kind, version, scen, "plan", round_=n) for scen, n in
                (("EntitiesMoving20", 1), ("SmallEvents", 1), ("Burst", 1), ("Burst", 2)) for lib, kind, version in LIBS]
        path = self.dir / "plan.txt"
        path.write_text(capture_text([head] + [r for r in recs if not drop(r)] + [{"Type": "Done", "RunId": "plan"}]), encoding="utf-8")
        return path

    def test_what_only_a_client_gives_is_counted_apart(self):
        path = self.lossy_input(lambda r: r["Lib"] == "Alpha" and r["Scenario"] == "SmallEvents")
        with path.open("a", encoding="utf-8") as f:
            f.write(line({"Type": "ClientResult", "RunId": "plan", "Lib": "Alpha", "Scenario": "SmallEvents", "Key": "1/Alpha/SmallEvents",
                          "Client": "Player1", "Data": {"Received": 1}}, "Client") + "\n")
        self.assertEqual(report.build_dataset([str(path)])["runs"][0]["clientOnly"], 1)

    def test_a_capture_without_its_run_record_says_what_that_costs(self):
        path, page = self.lossy_input(lambda r: False), self.dir / "headless.html"
        path.write_text("\n".join(path.read_text(encoding="utf-8").splitlines()[1:]), encoding="utf-8")
        quiet_main([str(path), "--date", "2026-12-25", "--out", str(page)])
        self.assertIn("so places can differ from the whole capture’s", rendered(page)["notes"])


def lines_of(text: str) -> list[dict]:
    return [json.loads(ln[ln.index(collect.PREFIX) + len(collect.PREFIX):ln.rindex("  -  ")])
            for ln in text.splitlines() if collect.PREFIX in ln]


def capture_text(records: list[dict]) -> str:
    return "\n".join(line(r) for r in records) + "\n"


def with_variants(base_text: str, scale_signed=0.25, scale_off=0.1) -> str:
    """Add the signed copy to the main run and Off on another server. Both send less
    than any ranked library and the signed copy has the best latency.
    """
    recs = lines_of(base_text)
    out = []
    for rec in recs:
        out.append(rec)
        if rec.get("Type") == "Result" and rec.get("Lib") == "Signet" and rec.get("RunId") == "main-run":
            signed = json.loads(json.dumps(rec))
            signed["Lib"], signed["Version"] = "SignetSigned", "0.1.0 Integrity signed S2C"
            for side in [signed["Server"]["Net"]] + [c["Net"] for c in signed["Clients"]]:
                side["SendKB"] *= scale_signed
            for k in ("SrvOutKBps", "CliOutKBps"):
                signed["Summary"][k] *= scale_signed
            if "LatP50Ms" in signed["Summary"]:
                signed["Summary"]["LatP50Ms"] = 1.0
                signed["Summary"]["LatP99Ms"] = 2.0
            out.append(signed)
        if rec.get("Type") == "Result" and rec.get("Lib") == "Signet" and rec.get("Direction") == "Attack":
            signed = json.loads(json.dumps(rec))
            signed["Lib"], signed["Version"] = "SignetSigned", "0.1.0 Integrity signed S2C"
            signed["Summary"]["ReachedHandler"] = 0
            out.append(signed)
    off_id = "off-run"
    out.append(run_record(off_id, dict(CONFIG, SignetMode="Off"), mode="Off"))
    for rec in recs:
        if rec.get("Type") == "Result" and rec.get("Lib") == "Signet" and rec.get("RunId") == "main-run":
            off = json.loads(json.dumps(rec))
            off["Version"], off["RunId"], off["RunInfo"] = "0.1.0 Off", off_id, {"RunId": off_id, "SignetMode": "Off"}
            for side in [off["Server"]["Net"]] + [c["Net"] for c in off["Clients"]]:
                side["SendKB"] *= scale_off
            for k in ("SrvOutKBps", "CliOutKBps"):
                off["Summary"][k] *= scale_off
            out.append(off)
    return capture_text(out)


def with_same_server_off(base_text: str, scale_off=0.1) -> str:
    """Run SignetOff beside Signet Integrity and give Off the lowest traffic."""
    out = []
    for rec in lines_of(base_text):
        out.append(rec)
        if rec.get("Type") == "Result" and rec.get("Lib") == "Signet" and rec.get("RunId") == "main-run":
            off = json.loads(json.dumps(rec))
            off["Lib"], off["Version"] = "SignetOff", "0.1.0 Off"
            if off.get("Direction") != "Attack":
                for side in [off["Server"]["Net"]] + [c["Net"] for c in off["Clients"]]:
                    side["SendKB"] *= scale_off
                for k in ("SrvOutKBps", "CliOutKBps"):
                    off["Summary"][k] *= scale_off
            out.append(off)
    return capture_text(out)


def with_same_server_signed(base_text: str, scale=0.1, lib="SignetSigned", version="0.1.0 Integrity signed S2C") -> str:
    """Give SignetSigned or another Integrity variant the lowest traffic on the same
    server. Ranking the variant separately would move every ordinary entry down.
    """
    out = []
    for rec in lines_of(base_text):
        out.append(rec)
        if rec.get("Type") == "Result" and rec.get("Lib") == "Signet" and rec.get("RunId") == "main-run":
            signed = json.loads(json.dumps(rec))
            signed["Lib"], signed["Version"] = lib, version
            if signed.get("Direction") != "Attack":
                for side in [signed["Server"]["Net"]] + [c["Net"] for c in signed["Clients"]]:
                    side["SendKB"] *= scale
                for k in ("SrvOutKBps", "CliOutKBps"):
                    signed["Summary"][k] *= scale
            out.append(signed)
    return capture_text(out)


def side_run(base_text: str, run_id="side-run", anchors=("Alpha",), off=True, signed=False, scale=5.0) -> list[dict]:
    """Build a separate run of a few libraries: the anchors, Integrity and the selected
    variants. Scale traffic to distinguish readings from the two servers.
    """
    out = [run_record(run_id, dict(CONFIG))]
    for rec in lines_of(base_text):
        if rec.get("Type") != "Result" or rec.get("RunId") != "main-run" or rec.get("Direction") == "Attack":
            continue
        if rec["Lib"] not in set(anchors) | {"Signet"}:
            continue
        copies = [(rec["Lib"], rec["Version"])]
        if rec["Lib"] == "Signet":
            copies += ([("SignetOff", "0.1.0 Off")] if off else []) + ([("SignetSigned", "0.1.0 Integrity signed S2C")] if signed else [])
        for lib, version in copies:
            c = json.loads(json.dumps(rec))
            c["Lib"], c["Version"], c["RunId"] = lib, version, run_id
            c["RunInfo"] = {"RunId": run_id, "SignetMode": "Integrity"}
            if "Server" in c:
                for side in [c["Server"]["Net"]] + [x["Net"] for x in c["Clients"]]:
                    side["SendKB"] *= scale
                for k in ("SrvOutKBps", "CliOutKBps"):
                    c["Summary"][k] *= scale
            out.append(c)
    out.append({"Type": "Done", "RunId": run_id})
    return out


def off_security_run(base_text: str, run_id="sec-off-run") -> list[dict]:
    """Copy Signet's attacks into a run in Off mode with shipped limits on its own
    server.
    """
    out = [run_record(run_id, dict(CONFIG, RelaxLimits=False, Scenarios="Security", SignetMode="Off"), mode="Off",
                      scenarios=[s for s, _ in SEC_SCEN])]
    for rec in lines_of(base_text):
        if rec.get("Type") == "Result" and rec.get("Lib") == "Signet" and rec.get("Direction") == "Attack":
            c = json.loads(json.dumps(rec))
            c["Version"], c["RunId"], c["RunInfo"] = "0.1.0 Off", run_id, {"RunId": run_id, "SignetMode": "Off"}
            out.append(c)
    out.append({"Type": "Done", "RunId": run_id})
    return out


class FairnessDataTests(unittest.TestCase):
    """Check how collect.py and report.py choose comparable readings."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-fair-"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_one_entry_per_library_comes_from_collects_signet_labels(self):
        # Rank the ordinary default mode and treat other Signet labels as variants.
        # Signed server frames still belong to Signet Integrity.
        counts = {"Signet Integrity": 18, "Signet Integrity (signed S2C)": 18, "Signet Off": 13, "Blink": 18}
        self.assertEqual(report.entry_variants(counts), {
            "Signet Integrity (signed S2C)": {"of": "Signet Integrity", "mode": "Integrity",
                                              "signed": True},
            "Signet Off": {"of": "Signet Integrity", "mode": "Off"}})
        # A lone ordinary label has no variants.
        self.assertEqual(report.entry_variants({"Signet Off": 9, "Blink": 9}), {})
        self.assertEqual(report.entry_variants({"Blink": 9, "Zap": 9}), {})
        # The Blake3 MAC also identifies a variant.
        counts = {"Signet Integrity": 18, "Signet Integrity (Blake3 MAC)": 18}
        self.assertEqual(report.entry_variants(counts), {
            "Signet Integrity (Blake3 MAC)": {"of": "Signet Integrity", "mode": "Integrity",
                                              "blake3": True}})
        self.assertIsNone(collect.signet_entry("Signet"))
        path = self.tmp / "variants.txt"
        path.write_text(with_variants(synthetic_capture()), encoding="utf-8")
        self.assertEqual(sorted(report.build_dataset([str(path)])["variants"]), ["Signet Integrity (signed S2C)", "Signet Off"])

    def test_a_variant_from_another_run_is_marked_other_host(self):
        # A run identifies a server. Compare the sets of runs behind the two medians.
        # Equal sets share a host and disjoint sets do not. Any other overlap counts as
        # partial, even if only the ranked entry has extra runs.
        self.assertEqual(report.host_relation([2], [2]), "same")
        self.assertEqual(report.host_relation([1, 2], [2, 1]), "same")
        self.assertEqual(report.host_relation([2], [1, 2, 3]), "partly other")
        self.assertEqual(report.host_relation([2], [1]), "other")
        self.assertEqual(report.host_relation([1, 2], [1]), "partly other")
        rows = [{"lib": "E", "scen": "S", "runs": [1]}, {"lib": "V", "scen": "S", "runs": [2]},
                {"lib": "E", "scen": "T", "runs": [1, 2]}, {"lib": "V", "scen": "T", "runs": [2]},
                {"lib": "E", "scen": "W", "runs": [2]}, {"lib": "V", "scen": "W", "runs": [2]},
                {"lib": "V", "scen": "U", "runs": [2]}, # no matching entry
                {"lib": "E", "scen": "X1", "limits": "shipped", "runs": [3]},
                {"lib": "V", "scen": "X1", "limits": "raised", "runs": [4]}]
        variants = {"V": {"of": "E", "mode": "Off"}}
        report.variant_hosts(variants, rows)
        self.assertEqual([r.get("host") for r in rows], [None, "other", None, "partly other", None, "same", None, None, None])
        self.assertEqual(["host" in r for r in rows], [False, True, False, True, False, True, True, False, True])
        self.assertEqual(variants["V"]["host"], "partly other")
        report.variant_hosts({}, rows) # no variants
        # Compare Off on a separate server with Off alongside Integrity.
        away = self.tmp / "off-away.txt"
        away.write_text(with_variants(synthetic_capture()), encoding="utf-8")
        ds = report.build_dataset([str(away)])
        self.assertEqual(ds["variants"]["Signet Off"]["host"], "other")
        self.assertEqual(ds["variants"]["Signet Integrity (signed S2C)"]["host"], "same")
        self.assertEqual({r["host"] for r in ds["rows"] + ds["security"] if r["lib"] == "Signet Off"}, {"other"})
        self.assertFalse(any("host" in r for r in ds["rows"] + ds["security"] if r["lib"] not in ds["variants"]))
        here = self.tmp / "off-here.txt"
        here.write_text(with_same_server_off(synthetic_capture()), encoding="utf-8")
        ds = report.build_dataset([str(here)])
        self.assertEqual(ds["variants"], {"Signet Off": {"of": "Signet Integrity", "mode": "Off",
                                                         "host": "same"}})
        offs = [r for r in ds["rows"] + ds["security"] if r["lib"] == "Signet Off"]
        self.assertTrue(offs and all(r["host"] == "same" and r["runs"] == [1] for r in offs))
        # Supplying both runs gives Off a partial match.
        ds = report.build_dataset([str(here), str(away)])
        self.assertEqual(ds["variants"]["Signet Off"]["host"], "partly other")

    def build(self, name, records_or_text):
        path = self.tmp / (name + ".txt")
        path.write_text(records_or_text if isinstance(records_or_text, str) else capture_text(records_or_text),
                        encoding="utf-8")
        return report.build_dataset([str(path)])

    def test_uneven_runs_keep_the_run_that_measured_the_field(self):
        # The side run repeats only Alpha and Signet Integrity. Pooling both servers
        # would change those medians alone. Keep the run with the most ranked libraries
        # and name the omitted rounds.
        base = synthetic_capture()
        rows_of = lambda ds: {(r["lib"], r["scen"]): r for r in ds["rows"]}  # noqa: E731
        plain = rows_of(self.build("uneven-plain", base))
        ds = self.build("uneven", lines_of(base) + side_run(base))
        rows = rows_of(ds)
        for key, r in plain.items():
            for field in ("runs", "rounds", "SenderBytesPerMsg", "SrvOutKBps", "CliOutKBps", "status"):
                self.assertEqual(rows[key].get(field), r.get(field), (key, field))
        scen = sorted({s for (lib, s) in plain if lib == "Alpha"})
        self.assertEqual(sorted((u["lib"], u["scen"]) for u in ds["unevenRuns"]),
                         sorted((lib, s) for lib in ("Alpha", "Signet Integrity") for s in scen))
        self.assertTrue(all(u["kept"] == [1] and u["left"] == [3] and u["leftRounds"] == 1 and not u["variant"]
                            for u in ds["unevenRuns"]))
        self.assertEqual({(tuple(r["leftRuns"]), r["leftRounds"]) for r in ds["rows"] if "leftRuns" in r}, {((3,), 1)})
        self.assertFalse(any("leftRuns" in r for r in ds["rows"] if r["lib"] not in ("Alpha", "Signet Integrity")))
        # Off appears only in the side run, so compare it with Integrity across servers.
        self.assertEqual(ds["variants"]["Signet Off"]["host"], "other")
        self.assertEqual({r["host"] for r in ds["rows"] if r["lib"] == "Signet Off"}, {"other"})
        line_ = report.summary_line({"current": ds, "previous": None}, Path("r.html"))
        self.assertIn(f"{2 * len(scen)} rounds of run(s) 3 left out of {2 * len(scen)} pairs", line_)
        # With the side run alone both entries share a server.
        alone = self.build("uneven-alone", side_run(base))
        self.assertEqual(alone["unevenRuns"], [])
        self.assertEqual(alone["variants"]["Signet Off"]["host"], "same")
        self.assertEqual(rows_of(alone)[("Alpha", "EntitiesMoving20")]["SenderBytesPerMsg"],
                         5 * plain[("Alpha", "EntitiesMoving20")]["SenderBytesPerMsg"])
        # Input order must leave the larger field in use.
        first = self.tmp / "uneven-first.txt"
        first.write_text(capture_text(side_run(base)), encoding="utf-8")
        then = self.tmp / "uneven-then.txt"
        then.write_text(base, encoding="utf-8")
        ds = report.build_dataset([str(first), str(then)])
        self.assertEqual(rows_of(ds)[("Alpha", "EntitiesMoving20")]["runs"], [2])
        self.assertEqual(rows_of(ds)[("Alpha", "EntitiesMoving20")]["SenderBytesPerMsg"],
                         plain[("Alpha", "EntitiesMoving20")]["SenderBytesPerMsg"])
        # Every library ran twice, so keep both rounds.
        every = self.build("uneven-every", lines_of(base) + side_run(base, anchors=[lib for lib, _, _ in LIBS], off=False))
        self.assertEqual(every["unevenRuns"], [])
        self.assertTrue(all(r["rounds"] == 2 and r["runs"] == [1, 3] for r in every["rows"]))

    def test_a_variant_keeps_the_runs_its_trimmed_entry_kept(self):
        # Keep the signed copy on the same server as its ranked entry when possible. Off
        # shares no run with that entry, so keep its own rounds and mark the host
        # difference.
        base = with_variants(synthetic_capture())
        ds = self.build("follow", lines_of(base) + side_run(synthetic_capture(), off=False, signed=True))
        signed = [r for r in ds["rows"] if r["lib"] == "Signet Integrity (signed S2C)"]
        self.assertTrue(signed and all(r["runs"] == [1] and r["host"] == "same" and r["leftRuns"] == [4] for r in signed))
        self.assertEqual(ds["variants"]["Signet Integrity (signed S2C)"]["host"], "same")
        self.assertTrue(any(u["variant"] and u["lib"] == "Signet Integrity (signed S2C)" for u in ds["unevenRuns"]))
        self.assertEqual(ds["variants"]["Signet Off"]["host"], "other")
        self.assertFalse(any("leftRuns" in r for r in ds["rows"] if r["lib"] == "Signet Off"))
        # Security runs must match both the test and its limits.
        pairs = {("A", "X1", "shipped"): [{"_run": 1}], ("B", "X1", "shipped"): [{"_run": 1}, {"_run": 4}],
                 ("B", "X1", "raised"): [{"_run": 4}], ("V", "X1", "shipped"): [{"_run": 1}, {"_run": 4}],
                 ("V", "X1", "raised"): [{"_run": 4}, {"_run": 5}]}
        out = report.even_runs(pairs, lambda k: (k[1], k[2]), lambda lib: lib != "V", {"V": {"of": "B"}})
        self.assertEqual(sorted((u["lib"], u["limits"], u["kept"], u["left"]) for u in out),
                         [("B", "shipped", [1], [4]), ("V", "shipped", [1], [4])])
        # The ranked entry keeps both rounds here.
        self.assertEqual(pairs[("V", "X1", "raised")], [{"_run": 4}, {"_run": 5}])
        # Keep the smallest number of runs shared by the field. Prefer earlier runs when
        # field sizes tie.
        pairs = {("A", "S"): [{"_run": 1}], ("B", "S"): [{"_run": 2}, {"_run": 1}], ("C", "S"): [{"_run": 2}]}
        report.even_runs(pairs, lambda k: k[1], lambda lib: True, {})
        self.assertEqual(pairs[("B", "S")], [{"_run": 1}])
        pairs = {("A", "S"): [{"_run": r} for r in (1, 2)], ("B", "S"): [{"_run": r} for r in (3, 1, 2)]}
        report.even_runs(pairs, lambda k: k[1], lambda lib: True, {})
        self.assertEqual(pairs[("B", "S")], [{"_run": 1}, {"_run": 2}])

    def test_each_variant_row_is_marked_by_its_own_runs(self):
        # Off shares a server for ordinary rows only. Mark each row separately and the
        # variant as a partial match.
        base = synthetic_capture()
        ds = self.build("rows-own", lines_of(with_same_server_off(base)) + off_security_run(base))
        self.assertEqual({r["host"] for r in ds["rows"] if r["lib"] == "Signet Off"}, {"same"})
        self.assertEqual({r["host"] for r in ds["security"] if r["lib"] == "Signet Off"}, {"other"})
        self.assertEqual(ds["variants"]["Signet Off"]["host"], "partly other")

    def test_bytes_per_message_divide_by_what_the_sender_sent(self):
        # Divide the sender's Net.SendKB times 1,000 by Sent. Count a server send per
        # recipient and add both directions.
        rec = result("Alpha", "Schema", "1.0", "EntitiesMoving20", "r")
        rec["Server"]["Net"]["SendKB"], rec["Server"]["Sent"] = 12.0, 60
        self.assertEqual(collect.report_row(rec)["SenderBytesPerMsg"], 12.0 * 1000 / (60 * 2))
        c2s = result("Alpha", "Schema", "1.0", "SmallEvents", "r")
        # Give the slower client fewer sends.
        for c, (kb, sent) in zip(c2s["Clients"], ((1.5, 180), (1.2, 150))):
            c["Net"]["SendKB"], c["Sent"] = kb, sent
        self.assertEqual(collect.report_row(c2s)["SenderBytesPerMsg"], round(2.7 * 1000 / 330, 3))
        both = result("Alpha", "Schema", "1.0", "MixedStrings", "r")
        both["Server"]["Net"]["SendKB"], both["Server"]["Sent"] = 6.0, 60
        for c in both["Clients"]:
            c["Net"]["SendKB"], c["Sent"] = 3.0, 60
        self.assertEqual(collect.report_row(both)["SenderBytesPerMsg"], round(6000 / 120 + 6000 / 120, 3))
        # Idle noise can make the area negative. Clamp it to zero but leave missing
        # counts or unavailable counters unmeasured.
        c2s["Clients"][0]["Net"]["SendKB"] = -9.0
        self.assertEqual(collect.report_row(c2s)["SenderBytesPerMsg"], 0)
        del c2s["Clients"][1]["Sent"]
        self.assertNotIn("SenderBytesPerMsg", collect.report_row(c2s))
        rec["Server"]["Net"]["SendAvailable"] = False
        self.assertNotIn("SenderBytesPerMsg", collect.report_row(rec))
        self.assertNotIn("SenderBytesPerMsg", collect.report_row(result("Alpha", "Schema", "1.0", "RpcRoundTrip", "r")))
        # Compare the page with collect.py.
        path = self.tmp / "per-msg.txt"
        path.write_text(capture_text([run_record("r", dict(CONFIG)), both]), encoding="utf-8")
        self.assertEqual(report.build_dataset([str(path)])["rows"][0]["SenderBytesPerMsg"], 100.0)

    def test_noisy_cpu_baselines_reach_the_page_data(self):
        # Preserve the Noisy flag when a negative term outside the noise margin
        # contributes zero to the CPU total.
        rec = result("Alpha", "Schema", "1.0", "Booleans", "r")
        rec["Server"]["Cpu"] = {"MsPerSec": 0, "Noisy": "Heartbeat"}
        rec["Clients"][1]["Cpu"] = {"MsPerSec": 0, "Noisy": "Heartbeat,Send"}
        rec["Clients"][0]["Cpu"] = {"MsPerSec": 0.2, "Noisy": "Heartbeat"}
        row = report.core_row(rec, 1)
        self.assertEqual((row["SrvCpuNoisy"], row["CliCpuNoisy"]), ("Heartbeat", "Heartbeat,Send"))
        self.assertNotIn("CliFrameCostNoisy", row)
        self.assertNotIn("SrvCpuNoisy", report.core_row(result("Alpha", "Schema", "1.0", "Booleans", "r"), 1))
        # Frame cost can stay negative. Its noise affects only frame cost, and noise in
        # the total's terms affects only the total.
        rec["Clients"][1]["Cpu"] = {"MsPerSec": 0.3, "FrameCostMs": -0.8, "Noisy": "FrameCost"}
        rec["Clients"][0]["Cpu"] = {"MsPerSec": 0.2}
        row = report.core_row(rec, 1)
        self.assertEqual(row["CliFrameCostNoisy"], "FrameCost")
        self.assertNotIn("CliCpuNoisy", row)
        rec["Clients"][0]["Cpu"] = {"MsPerSec": 0, "Noisy": "Heartbeat,FrameCost"}
        row = report.core_row(rec, 1)
        self.assertEqual((row["CliCpuNoisy"], row["CliFrameCostNoisy"]), ("Heartbeat", "FrameCost"))

    def test_p99_samples_count_per_receiving_client(self):
        # The row reports the worst client's p99 but LatN adds all clients' counts. Test
        # the 100-sample minimum against the smallest contributing count.
        def lat_rec(scen, per_client, **summary):
            rec = result("Alpha", "Schema", "1.0", scen, "r", summary=dict(LatP99Ms=30.0, **summary))
            for c, n in zip(rec["Clients"], per_client):
                c["Latency"] = {"N": n, "P50": 20.0, "P99": 30.0} if n is not None else {"Unpaired": True, "Reason": "loss"}
            return rec
        self.assertEqual(report.core_row(lat_rec("Booleans", (61, 64), LatN=125), 1)["LatP99N"], 61)
        # A client without a paired latency contributes neither samples nor p99.
        self.assertEqual(report.core_row(lat_rec("Booleans", (None, 150), LatN=150), 1)["LatP99N"], 150)
        # For uploads the server pools all clients' samples.
        self.assertEqual(report.core_row(lat_rec("SmallEvents", (None, None), LatN=122), 1)["LatP99N"], 122)
        # Both directions must qualify. Here the smaller count is 60 per client down
        # against 121 pooled up.
        both = lat_rec("MixedStrings", (60, 61), LatN=242, LatS2CN=121, LatC2SN=121)
        self.assertEqual(report.core_row(both, 1)["LatP99N"], 60)
        # Without client counts, divide the direction's count by the player count.
        bare = result("Alpha", "Schema", "1.0", "Booleans", "r", summary=dict(LatP99Ms=30.0, LatN=122))
        self.assertEqual(report.core_row(bare, 1)["LatP99N"], 61)
        self.assertNotIn("LatP99N", report.core_row(result("Alpha", "Schema", "1.0", "Booleans", "r", new=False), 1))

    def test_a_bursts_events_are_one_draw(self):
        # Events in one S7 burst leave in the same frame and share a latency. Count
        # independent draws in whole bursts of the configured size.
        rec = result("Alpha", "Schema", "1.0", "Burst", "r", summary=dict(LatN=10000))
        self.assertEqual(report.latency_draws(rec, {"BurstSize": 1000}), 10)
        self.assertEqual(report.core_row(rec, 1, {"BurstSize": 1000})["LatDraws"], 10)
        self.assertEqual(report.latency_draws(rec, {"BurstSize": 200}), 50)
        # One missing event costs a whole burst.
        short = result("Alpha", "Schema", "1.0", "Burst", "r", summary=dict(LatN=29999))
        self.assertEqual(report.latency_draws(short, {"BurstSize": 1000}), 29.999)
        self.assertEqual(report.merge_pair("Alpha", "Burst", [report.core_row(short, 1, {"BurstSize": 1000})])["LatDraws"], 29.999)
        # A missing or unusable size calls for the benchmark default.
        self.assertEqual(report.latency_draws(rec, None), 10)
        self.assertEqual(report.latency_draws(rec, {"BurstSize": 0}), 10)
        self.assertEqual(report.core_row(rec, 1)["LatDraws"], 10)
        # Other scenarios send separately, so the burst minimum does not apply.
        other = result("Alpha", "Schema", "1.0", "SmallEvents", "r", summary=dict(LatN=20))
        self.assertIsNone(report.latency_draws(other, {"BurstSize": 1000}))
        self.assertNotIn("LatDraws", report.core_row(other, 1, {"BurstSize": 1000}))
        self.assertNotIn("LatDraws", report.core_row(result("Alpha", "Schema", "1.0", "Burst", "r", new=False), 1))
        unpaired = result("Alpha", "Schema", "1.0", "Burst", "r", summary=dict(LatN=0))
        self.assertIsNone(report.latency_draws(unpaired, {"BurstSize": 1000}))
        # The median draws on all rounds, so pool their burst counts.
        rounds = [report.core_row(result("Alpha", "Schema", "1.0", "Burst", "r", round_=k, summary=dict(LatN=10000)), 1,
                                  {"BurstSize": 1000}) for k in (1, 2, 3)]
        self.assertEqual(report.merge_pair("Alpha", "Burst", rounds)["LatDraws"], 30)
        # A round without latency contributes no bursts.
        rounds[2] = report.core_row(result("Alpha", "Schema", "1.0", "Burst", "r", round_=3, new=False), 1, {"BurstSize": 1000})
        self.assertEqual(report.merge_pair("Alpha", "Burst", rounds)["LatDraws"], 20)

    def test_clients_are_numbered_never_named(self):
        # The report can be shared. Replace client names with numbers even in free text.
        recs = lines_of(cpu_capture())
        for rec in recs:
            if rec.get("Type") == "Result" and rec["Lib"] == "Beta" and rec["Scenario"] == "SmallEvents":
                rec["Summary"]["Note"] = "Player2: 2 send errors; Player1: 1 corrupt"
                rec["Summary"]["LatWhy"] = "Player2 unpaired"
        path = self.tmp / "named.txt"
        path.write_text(capture_text(recs), encoding="utf-8")
        ds = report.build_dataset([str(path)])
        self.assertNotIn("Player1", json.dumps(ds))
        self.assertNotIn("Player2", json.dumps(ds))
        row = next(r for r in ds["rows"] if r["lib"] == "Beta" and r["scen"] == "SmallEvents")
        self.assertEqual(row["note"], "client 2: 2 send errors; client 1: 1 corrupt")
        self.assertEqual(list(ds["runs"][0]["probe"]["clients"]), ["1", "2"])
        self.assertEqual(report.anonymizer({"ab": "client 1"})("ab, abc, xab: ab"), "client 1, abc, xab: client 1")

    def test_two_previous_files_the_main_and_the_security_run(self):
        # The previous batch can include separate main and security captures.
        text = synthetic_capture()
        cut = text.index('"security-run"')
        cut = text.rindex("\n", 0, cut) + 1
        main, sec = self.tmp / "prev-main.txt", self.tmp / "prev-security.txt"
        main.write_text(text[:cut], encoding="utf-8")
        sec.write_text(text[cut:], encoding="utf-8")
        cur = self.tmp / "cur.txt"
        cur.write_text(text, encoding="utf-8")
        out = self.tmp / "two-prev.html"
        quiet_main([str(cur), "--previous", str(main), str(sec), "--date", "2026-10-20 live", "--previous-date",
                    "2026-10-18 Play Solo", "--out", str(out)])
        data = json.loads(re.search(r'id="report-data">(.*?)</script>', out.read_text(encoding="utf-8"), re.S).group(1))
        prev = data["previous"]
        self.assertEqual([r["runId"] for r in prev["runs"]], ["main-run", "security-run"])
        self.assertGreater(len(prev["rows"]), 0)
        self.assertGreater(len(prev["security"]), 0)
        self.assertEqual((data["current"]["date"], prev["date"]), ("2026-10-20 live", "2026-10-18 Play Solo"))

    def test_workload_tables_sort_by_bytes_per_message_sent(self):
        # A library that sends one inventory in four has low KB/s. Sorting S9 to S11 by
        # bytes per message avoids rewarding the missed sends.
        def s9(lib, kbps, kb, sent):
            rec = result("Alpha", "Dynamic", "1", "LargePayload", "r")
            rec["Lib"] = lib
            rec["Summary"].update(SrvOutKBps=kbps, CliOutKBps=0.1)
            rec["Server"]["Net"]["SendKB"], rec["Server"]["Sent"] = kb, sent
            for c in rec["Clients"]:
                c["Net"]["SendKB"], c["Sent"] = 1.0, 5
            return rec
        md = collect.render_md(*collect.build([s9("Stalled", 7.7, 60.0, 1), s9("Steady", 20.0, 160.0, 4)]))
        table = md[md.index("## LargePayload"):]
        self.assertIn("Sorted by delivery status, then SenderBytesPerMsg", table)
        self.assertLess(table.index("| Steady |"), table.index("| Stalled |"))
        self.assertIn("| B/msg sent, both ways |", table)


@unittest.skipUnless(NODE, "node not installed")
class FairnessPageTests(unittest.TestCase):
    """Check which entries and scenarios contribute to the page's standings."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-fair-page-"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page(self, name, text, *extra, previous=None):
        src = self.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        args = [str(src)]
        if previous is not None:
            prev = self.tmp / (name + "-prev.txt")
            prev.write_text(previous, encoding="utf-8")
            args += ["--previous", str(prev)]
        out = self.tmp / (name + ".html")
        quiet_main(args + ["--out", str(out), "--date", "2026-10-20"] + list(extra))
        return out

    def test_second_entries_are_shown_never_ranked(self):
        # Both variants beat the field on traffic and the signed copy wins on latency.
        # Scoring them in Integrity's place must leave every ordinary rank unchanged.
        plain = standings(self.page("plain", synthetic_capture()))
        page = self.page("variants", with_variants(synthetic_capture()))
        s = standings(page)
        for cat in ("Bandwidth", "Latency", "Security"):
            self.assertEqual(positions(s["cats"][cat]), positions(plain["cats"][cat]), cat)
            self.assertNotIn("Signet Off", positions(s["cats"][cat]))
        self.assertEqual(positions(s["overall"]), positions(plain["overall"]))
        self.assertEqual(s["ranked"], sorted(set(plain["ranked"])))
        self.assertEqual(s["variants"]["Signet Integrity (signed S2C)"]["of"], "Signet Integrity")
        self.assertEqual(s["variants"]["Signet Integrity (signed S2C)"]["cats"]["Bandwidth"], 1)
        self.assertEqual(s["variants"]["Signet Off"]["cats"]["Bandwidth"], 1)
        self.assertEqual(s["variants"]["Signet Integrity (signed S2C)"]["cats"]["Latency"], 1)
        # Changing the highlight cannot change which variants rank.
        other = standings(self.page("variants-alpha", with_variants(synthetic_capture()), "--highlight", "Alpha"))
        self.assertEqual(positions(other["cats"]["Bandwidth"]), positions(plain["cats"]["Bandwidth"]))
        # Per scenario, show what the variant would score in the entry's place.
        ranks = computed(page, "C.sceneRanks(M('SenderBytesPerMsg'), 'EntitiesMoving20')")
        self.assertNotIn("Signet Off", ranks["ranks"])
        self.assertEqual(ranks["shadow"]["Signet Off"], 1)
        self.assertEqual(ranks["ranks"]["Alpha"], 1)
        out = rendered(page)
        for sid, txt in out.items():
            self.assertNotIn("could not be drawn", txt or "", sid)
        self.assertIn("–  Signet Off", out["bandwidth"])
        self.assertIn("One entry per library.", out["notes"])
        self.assertIn("not ranked", out["explorer"])

    def test_the_signed_entry_is_shown_beside_signet_never_ranked(self):
        # SignetSigned sends the least on the same server. Show the signed server frames
        # and score the variant in Integrity's place without moving other entries down.
        plain = standings(self.page("signed-plain", synthetic_capture()))
        page = self.page("signed", with_same_server_signed(synthetic_capture()))
        s = standings(page)
        label = "Signet Integrity (signed S2C)"
        for cat in ("Bandwidth", "Latency", "Security"):
            self.assertEqual(positions(s["cats"][cat]), positions(plain["cats"][cat]), cat)
            self.assertNotIn(label, positions(s["cats"][cat]))
        self.assertEqual(positions(s["overall"]), positions(plain["overall"]))
        self.assertEqual(s["ranked"], sorted(set(plain["ranked"])))
        self.assertEqual(s["variants"][label]["of"], "Signet Integrity")
        self.assertEqual(s["variants"][label]["cats"]["Bandwidth"], 1)
        out = rendered(page)
        for sid, txt in out.items():
            self.assertNotIn("could not be drawn", txt or "", sid)
        self.assertIn("–  " + label, out["bandwidth"])
        self.assertIn("server-to-client frames signed, as client-to-server frames are", out["notes"])
        self.assertNotIn("other host", out["notes"].split("One entry per library.")[1].split(".")[0])

    def test_the_blake3_entry_is_shown_beside_signet_never_ranked(self):
        # The Blake3 MAC selects another variant of Integrity.
        plain = standings(self.page("blake3-plain", synthetic_capture()))
        page = self.page("blake3", with_same_server_signed(synthetic_capture(), lib="SignetBlake3",
                                                            version="0.1.0 Integrity Blake3 MAC"))
        s = standings(page)
        label = "Signet Integrity (Blake3 MAC)"
        for cat in ("Bandwidth", "Latency", "Security"):
            self.assertEqual(positions(s["cats"][cat]), positions(plain["cats"][cat]), cat)
        self.assertEqual(positions(s["overall"]), positions(plain["overall"]))
        self.assertEqual(s["variants"][label]["of"], "Signet Integrity")
        out = rendered(page)
        for sid, txt in out.items():
            self.assertNotIn("could not be drawn", txt or "", sid)
        self.assertIn("–  " + label, out["bandwidth"])
        self.assertIn("Blake3 tag on every signed frame", out["notes"])

    def test_variants_without_the_ordinary_entry_stay_unranked(self):
        # With only SignetBlake3 and SignetSigned there is no ordinary entry to replace.
        # Show both variants without a standing.
        text = with_same_server_signed(with_same_server_signed(synthetic_capture()), lib="SignetBlake3",
                                       version="0.1.0 Integrity Blake3 MAC")
        text = capture_text([r for r in lines_of(text) if r.get("Lib") != "Signet"])
        page = self.page("no-primary", text)
        s = standings(page)
        labels = ["Signet Integrity (Blake3 MAC)", "Signet Integrity (signed S2C)"]
        for cat in ("Bandwidth", "Latency", "Security"):
            self.assertFalse(set(labels) & set(positions(s["cats"][cat])), cat)
        self.assertFalse(set(labels) & set(positions(s["overall"])))
        self.assertFalse([lib for lib in s["ranked"] if lib.startswith("Signet")])
        self.assertEqual(s["variants"], {})
        path = self.tmp / "no-primary.txt"
        path.write_text(text, encoding="utf-8")
        variants = report.build_dataset([str(path)])["variants"]
        self.assertEqual({k: (v["of"], v.get("absent")) for k, v in variants.items()},
                         {k: ("Signet Integrity", True) for k in labels})
        out = rendered(page)
        for sid, txt in out.items():
            self.assertNotIn("could not be drawn", txt or "", sid)
        self.assertIn("Signet Integrity for Signet, and it has no results here", out["notes"])
        self.assertIn(labels[0], out["heatmap"])
        self.assertIn("Bandwidth not ranked Not ranked: one entry per library is, Signet Integrity for this one, and it "
                      "has no results here", out["sec-tiles"])
        # Off ranks in a Mode Off run. Beside Integrity on the same server it is a
        # variant.
        self.assertEqual(report.entry_variants({"Signet Off": 9}, off_beside=True),
                         {"Signet Off": {"of": "Signet Integrity", "mode": "Off", "absent": True}})
        self.assertEqual(report.entry_variants({"Signet Off": 9}), {})
        self.assertTrue(report.entry_variants({"Signet Integrity (signed S2C)": 9})["Signet Integrity (signed S2C)"]["absent"])

    def test_other_host_is_marked_and_ranks_nobody(self):
        # Only the separate run needs an "other host" label. Neither arrangement changes
        # the standings.
        plain = standings(self.page("host-plain", synthetic_capture()))
        away = self.page("host-away", with_variants(synthetic_capture()))
        here = self.page("host-here", with_same_server_off(synthetic_capture()))
        for page in (away, here):
            s = standings(page)
            for cat in ("Bandwidth", "Latency", "Security"):
                self.assertEqual(positions(s["cats"][cat]), positions(plain["cats"][cat]), cat)
            self.assertEqual(s["variants"]["Signet Off"]["cats"]["Bandwidth"], 1)
        out = rendered(away)
        self.assertIn("–  Signet Off (other host)", out["bandwidth"])
        self.assertIn("Other host. Signet Off was measured in another run than Signet Integrity", out["notes"])
        self.assertIn("Signet Off (its Off mode, measured in another run, on another host)", out["notes"])
        self.assertIn("Signet Integrity (signed S2C) (server-to-client frames signed, as client-to-server frames are, on the same server)", out["notes"])
        self.assertIn("other host", out["explorer"])
        out = rendered(here)
        for sid, txt in out.items():
            self.assertNotIn("could not be drawn", txt or "", sid)
            self.assertNotIn("other host", txt or "", sid)
        self.assertIn("–  Signet Off", out["bandwidth"])
        self.assertIn("Signet Off (its Off mode, on the same server)", out["notes"])
        self.assertNotIn("Other host.", out["notes"])

    def test_uneven_runs_rank_like_the_main_run_alone(self):
        # On the second server Integrity and the anchor library send five times as much.
        # The page must explain the omission and keep the main run's standings.
        base = synthetic_capture()
        plain = standings(self.page("uneven-plain", base))
        page = self.page("uneven", capture_text(lines_of(base) + side_run(base)))
        s = standings(page)
        for cat in ("Bandwidth", "Latency", "Security"):
            self.assertEqual(positions(s["cats"][cat]), positions(plain["cats"][cat]), cat)
        self.assertEqual(positions(s["overall"]), positions(plain["overall"]))
        out = rendered(page)
        for sid, txt in out.items():
            self.assertNotIn("could not be drawn", txt or "", sid)
        self.assertIn("Uneven runs. ", out["notes"])
        self.assertIn("Left out: Alpha (12 rounds of run 3, 12 pairs); Signet Integrity (12 rounds of run 3, 12 pairs).",
                      out["notes"])
        self.assertIn("–  Signet Off (other host)", out["bandwidth"])
        self.assertNotIn("Uneven runs.", rendered(self.page("uneven-alone", capture_text(side_run(base))))["notes"])

    def test_each_standing_marks_the_host_of_its_own_rows(self):
        # Off shares a server for bandwidth but uses another for security. Only security
        # gets the other host label. The overall chart and notes describe a partial
        # match.
        base = synthetic_capture()
        page = self.page("standing-host", capture_text(lines_of(with_same_server_off(base)) + off_security_run(base)))
        out = rendered(page)
        self.assertIn("–  Signet Off", out["bandwidth"])
        self.assertNotIn("other host", out["bandwidth"])
        self.assertIn("–  Signet Off (other host)", out["security"])
        self.assertIn("–  Signet Off (partly other host)", out["overall"])
        self.assertIn("Signet Off was partly measured in another run than Signet Integrity", out["notes"])

    def latency_capture(self, p50, p99=None, n=None, lost=()):
        recs = [run_record("lat", dict(CONFIG))]
        for lib, kind, version in LIBS[:4]:
            for scen in ("SmallEvents", "Booleans"):
                summary = {"LatP50Ms": p50[lib], "LatP99Ms": (p99 or p50)[lib] + 5, "LatN": (n or {}).get((lib, scen), 200)}
                if (lib, scen) in lost:
                    summary.update(LossPct=40)
                    for k in ("LatP50Ms", "LatP99Ms"):
                        summary.pop(k)
                rec = result(lib, kind, version, scen, "lat", summary=summary)
                if (lib, scen) in lost:
                    rec["Summary"].pop("LatP50Ms", None)
                    rec["Summary"].pop("LatP99Ms", None)
                recs.append(rec)
        return capture_text(recs)

    def test_latency_ties_within_its_tolerances(self):
        # Frame timing can shift delivery. Tie p50s within 4 ms and p99s within half a
        # frame.
        page = self.page("lat-tie", self.latency_capture({"Alpha": 30.0, "Beta": 33.5, "Gamma": 36.0, "Signet": 41.0},
                                                         p99={"Alpha": 30.0, "Beta": 38.0, "Gamma": 39.0, "Signet": 50.0}))
        s = standings(page)
        p50 = {r["lib"]: r["ranks"]["SmallEvents"] for r in s["metrics"]["LatP50Ms"]["rows"]}
        self.assertEqual(p50, {"Alpha": 1, "Beta": 1, "Gamma": 2, "Signet Integrity": 4})
        p99 = {r["lib"]: r["ranks"]["SmallEvents"] for r in s["metrics"]["LatP99Ms"]["rows"]}
        self.assertEqual(p99, {"Alpha": 1, "Beta": 1, "Gamma": 2, "Signet Integrity": 4})
        self.assertEqual(computed(page, "[RC.LAT_P50_TOL, Math.round(RC.LAT_P99_TOL * 1000) / 1000]"), [4, 8.333])

    def test_p99_needs_100_samples_in_every_pair(self):
        # Below 100 samples the nearest-rank p99 is the slowest message. Drop the
        # scenario from p99 for everyone and keep it for p50.
        lat = {"Alpha": 10.0, "Beta": 30.0, "Gamma": 50.0, "Signet": 70.0}
        s = standings(self.page("lat-n", self.latency_capture(lat, n={("Gamma", "Booleans"): 61})))
        self.assertEqual(s["metrics"]["LatP99Ms"]["scenarios"], ["SmallEvents"])
        self.assertEqual(s["metrics"]["LatP50Ms"]["scenarios"], ["SmallEvents", "Booleans"])
        everyone = {(lib, scen): 61 for lib, _, _ in LIBS[:4] for scen in ("SmallEvents", "Booleans")}
        s = standings(self.page("lat-n-all", self.latency_capture(lat, n=everyone)))
        self.assertFalse(s["metrics"]["LatP99Ms"]["measured"])
        self.assertEqual(s["metrics"]["LatP99Ms"]["reasons"][0]["text"], "a pair has fewer than 100 samples")
        self.assertEqual(s["cats"]["Latency"]["metrics"], ["LatP50Ms", "LatP99Ms"])
        self.assertTrue(s["cats"]["Latency"]["measured"])

    def test_p99_floor_counts_each_receiving_client_and_the_smaller_direction(self):
        # S4 has 122 samples but each client's p99 rests on 61. S5 has 60 per client
        # down and 121 pooled up. Both miss the minimum. S3 qualifies with 122 pooled at
        # the server.
        recs = [run_record("lat-dir", dict(CONFIG))]
        for lib, kind, version in LIBS[:4]:
            for scen, summary, per_client in (("SmallEvents", {"LatN": 122}, None), ("Booleans", {"LatN": 122}, 61),
                                              ("MixedStrings", {"LatN": 241, "LatS2CN": 120, "LatC2SN": 121}, 60)):
                rec = result(lib, kind, version, scen, "lat-dir", summary=dict(summary, LatP95Ms=LAT[lib] + 4))
                if scen == "MixedStrings":
                    rec["Summary"].update(LatS2CP99Ms=LAT[lib] + 5, LatC2SP99Ms=LAT[lib] + 4)
                for c in rec["Clients"]:
                    if per_client:
                        c["Latency"] = {"N": per_client, "P50": LAT[lib], "P99": LAT[lib] + 5}
                recs.append(rec)
        page = self.page("lat-dir", capture_text(recs))
        s = standings(page)
        self.assertEqual(s["metrics"]["LatP99Ms"]["scenarios"], ["SmallEvents"])
        self.assertEqual(s["metrics"]["LatP50Ms"]["scenarios"], ["SmallEvents", "Booleans", "MixedStrings"])
        rows = {r["scen"]: r for r in computed(page, "C.cur.ds.rows.filter((r) => r.lib === 'Alpha')")}
        self.assertEqual({k: rows[k]["LatP99N"] for k in rows}, {"SmallEvents": 122, "Booleans": 61, "MixedStrings": 60})
        self.assertIn("per receiving client", rendered(page)["latency"])

    def burst_capture(self, bursts, p50, rounds=1, size=1000, short=None):
        """Set S7 medians for four libraries alongside S3. Use short to shorten one
        library's window.
        """
        recs = [run_record("burst", dict(CONFIG, BurstSize=size))]
        for lib, kind, version in LIBS[:4]:
            for k in range(1, rounds + 1):
                for scen in ("SmallEvents", "Burst"):
                    lat = p50[lib] if scen == "Burst" else 20.0
                    n = (short[1] if short and short[0] == lib else bursts) * size if scen == "Burst" else 200
                    recs.append(result(lib, kind, version, scen, "burst", round_=k,
                                       summary={"LatP50Ms": lat, "LatP99Ms": lat + 5, "LatN": n}))
        return capture_text(recs)

    def test_a_burst_scenarios_median_needs_30_bursts(self):
        # Ten bursts sample the server's frame only ten times. The median can move more
        # than the tie margin. Drop S7 from p50 but keep its many message samples for
        # p99.
        lat = {"Alpha": 9.0, "Beta": 14.0, "Gamma": 14.5, "Signet": 13.8}
        page = self.page("burst-10", self.burst_capture(10, lat))
        s = standings(page)
        self.assertEqual(s["metrics"]["LatP50Ms"]["scenarios"], ["SmallEvents"])
        self.assertEqual(s["metrics"]["LatP99Ms"]["scenarios"], ["SmallEvents", "Burst"])
        self.assertEqual({r["lib"]: r["position"] for r in s["metrics"]["LatP50Ms"]["rows"]},
                         {"Alpha": 1, "Beta": 1, "Gamma": 1, "Signet Integrity": 1})
        why = "a pair’s value rests on 10 bursts, fewer than 30 (a burst’s events share one latency)"
        self.assertEqual(computed(page, "C.sceneRanks(RC.METRICS.find((m) => m.key === 'LatP50Ms'), 'Burst').why"),
                         "not ranked here: " + why)
        self.assertIsNone(computed(page, "C.sceneRanks(RC.METRICS.find((m) => m.key === 'LatP99Ms'), 'Burst').why"))
        self.assertEqual(computed(page, "C.cur.ds.rows.filter((r) => r.scen === 'Burst').map((r) => r.LatDraws)"), [10] * 4)
        text = rendered(page)
        self.assertIn("S7: " + why, text["latency"])
        self.assertIn("A burst scenario counts only where every pair’s value rests on 30 or more bursts", text["latency"])
        self.assertIn("a burst scenario ranked only where every pair has 30 or more bursts (not in S7)", text["notes"])
        # Thirty bursts qualify, so gaps beyond the tie margin affect rank.
        page = self.page("burst-30", self.burst_capture(30, lat))
        s = standings(page)
        self.assertEqual(s["metrics"]["LatP50Ms"]["scenarios"], ["SmallEvents", "Burst"])
        self.assertEqual({r["lib"]: r["ranks"]["Burst"] for r in s["metrics"]["LatP50Ms"]["rows"]},
                         {"Alpha": 1, "Beta": 2, "Gamma": 2, "Signet Integrity": 2})
        self.assertIsNone(computed(page, "C.sceneRanks(RC.METRICS.find((m) => m.key === 'LatP50Ms'), 'Burst').why"))
        self.assertNotIn("fewer than 30", rendered(page)["latency"])
        self.assertEqual(computed(page, "RC.P50_MIN_DRAWS"), 30)
        # One pair a burst short removes S7 for everyone.
        self.assertEqual(standings(self.page("burst-29", self.burst_capture(29, lat)))["metrics"]["LatP50Ms"]["scenarios"],
                         ["SmallEvents"])
        one = self.page("burst-one", self.burst_capture(30, lat, short=("Gamma", 12)))
        self.assertEqual(standings(one)["metrics"]["LatP50Ms"]["scenarios"], ["SmallEvents"])
        self.assertIn("rests on 12 bursts, fewer than 30", rendered(one)["latency"])
        # A partial final burst still leaves only 29 draws.
        recs = lines_of(self.burst_capture(30, lat))
        for rec in recs:
            if rec.get("Type") == "Result" and rec["Lib"] == "Gamma" and rec["Scenario"] == "Burst":
                rec["Summary"]["LatN"] = 29999
        near = self.page("burst-near", capture_text(recs))
        self.assertEqual(standings(near)["metrics"]["LatP50Ms"]["scenarios"], ["SmallEvents"])
        self.assertIn("rests on 29.999 bursts, fewer than 30", rendered(near)["latency"])
        # Three rounds of ten bursts qualify. Count bursts at the configured size.
        self.assertEqual(standings(self.page("burst-3x10", self.burst_capture(10, lat, rounds=3)))["metrics"]["LatP50Ms"]["scenarios"],
                         ["SmallEvents", "Burst"])
        self.assertEqual(standings(self.page("burst-200", self.burst_capture(30, lat, size=200)))["metrics"]["LatP50Ms"]["scenarios"],
                         ["SmallEvents", "Burst"])

    def test_the_draw_floor_is_a_burst_scenarios_only(self):
        # Separate sends have no burst minimum for the median.
        lat = {"Alpha": 10.0, "Beta": 30.0, "Gamma": 50.0, "Signet": 70.0}
        few = {(lib, scen): 20 for lib, _, _ in LIBS[:4] for scen in ("SmallEvents", "Booleans")}
        s = standings(self.page("draws-other", self.latency_capture(lat, n=few)))
        self.assertEqual(s["metrics"]["LatP50Ms"]["scenarios"], ["SmallEvents", "Booleans"])

    def test_a_pair_that_lost_messages_ranks_behind_instead_of_dropping_out(self):
        # Loss prevents latency pairing. Rank the library last there so it still
        # receives latency and overall scores.
        lat = {"Alpha": 10.0, "Beta": 30.0, "Gamma": 50.0, "Signet": 70.0}
        s = standings(self.page("lat-lost", self.latency_capture(lat, lost={("Alpha", "Booleans")})))
        lat_st = s["cats"]["Latency"]
        self.assertIn("Alpha", positions(lat_st))
        p50 = {r["lib"]: r["ranks"]["Booleans"] for r in s["metrics"]["LatP50Ms"]["rows"]}
        self.assertEqual(p50["Alpha"], 4)
        self.assertEqual(p50["Beta"], 1)
        self.assertEqual(lat_st["excluded"], [])
        # The exclude rule drops the library.
        excl = standings(self.tmp / "lat-lost.html", {"lossRule": "exclude"})
        self.assertNotIn("Alpha", positions(excl["cats"]["Latency"]))

    def test_security_scores_stalls_and_heap_not_frame_jitter(self):
        # Frame p99s below 100 ms tie. A 150 ms stall and an 800 MB heap score worse.
        # Idle frame p99 supplies context only and need not be recorded.
        recs = lines_of(synthetic_capture())
        for rec in recs:
            if rec.get("Direction") == "Attack" and rec["Scenario"] == "MalformedCalls":
                if rec["Lib"] == "Gamma":
                    rec["Summary"]["SrvFrameP99Ms"] = 150.0
                if rec["Lib"] == "Beta":
                    rec["Summary"]["LuaKBPeak"] = 800000
            if rec.get("Direction") == "Attack" and rec["Lib"] in ("Alpha", "Beta"):
                rec["Summary"]["IdleFrameP99Ms"] = 17.2
        page = self.page("stall", capture_text(recs))
        x3 = next(t for t in standings(page)["cats"]["Security"]["tests"] if t["id"] == "MalformedCalls")
        self.assertIn("FrameStallMs", x3["facts"])
        self.assertIn("HeapOverMB", x3["facts"])
        self.assertNotIn("IdleFrameP99Ms", x3["facts"])
        stall = {lib: r["FrameStallMs"] for lib, r in x3["factRanks"].items()}
        self.assertEqual(stall["Gamma"], 5)
        self.assertEqual({v for lib, v in stall.items() if lib != "Gamma"}, {1})
        heap = {lib: r["HeapOverMB"] for lib, r in x3["factRanks"].items()}
        self.assertEqual(heap["Beta"], 5)
        self.assertEqual({v for lib, v in heap.items() if lib != "Beta"}, {1})
        self.assertIn("Idle frame p99", rendered(page)["security"])

    def plain_remote(self, run_id="security-run", lib="RemoteEvent") -> list[dict]:
        """Add a bare RemoteEvent or a wrapper that sends its bytes unchanged."""
        out = []
        for scen, label in SEC_SCEN:
            rec = attack("Alpha", "Baseline" if lib == "RemoteEvent" else "Wrapper", "engine", scen, label, run_id)
            rec["Lib"] = rec["Summary"]["Lib"] = lib
            out.append(rec)
        return out

    def frame_capture(self, name, runs, scen="MalformedCalls") -> Path:
        """Build one security test by run, library and round. A round gives frame p99 in
        ms, or (frame, False) if delivery already failed. X5 maps bombs to frame
        times and uses the worst as its p99. Append @Api for the API route. Return
        the page.
        """
        label = dict(SEC_SCEN)[scen]
        lines = []
        for run_id, entries in runs.items():
            lines.append(line(run_record(run_id, dict(CONFIG, RelaxLimits=False, Scenarios="Security"))))
            for lib, rounds in entries.items():
                for i, frame in enumerate(rounds if isinstance(rounds, list) else [rounds], 1):
                    rec = (self.plain_remote(run_id, lib)[[s for s, _ in SEC_SCEN].index(scen)] if lib in report.PLAIN_REMOTE
                           else attack(lib if lib in SECURITY else "Alpha", "Schema", "1.0", scen, label, run_id))
                    rec["Lib"] = rec["Summary"]["Lib"] = lib
                    rec["Round"] = rec["Summary"]["Round"] = i
                    if isinstance(frame, tuple):
                        frame, rec["Summary"]["DeliveredBefore"] = frame
                    if isinstance(frame, dict):
                        rec["Summary"]["SrvFrameP99Ms"] = max(frame.values())
                        rec["Security"]["Variants"] = [
                            {"Variant": bomb.partition("@")[0], "Route": bomb.partition("@")[2] or "Remote", "SrvFrameP99Ms": ms,
                             "NormalAfter": 10} for bomb, ms in frame.items()]
                    else:
                        rec["Summary"]["SrvFrameP99Ms"] = frame
                    lines.append(line(rec))
        return self.page(name, "\n".join(lines) + "\n")

    def over_plain(self, name) -> dict:
        return {r["lib"]: r.get("FrameOverPlainMs") for r in report.build_dataset([str(self.tmp / (name + ".txt"))])["security"]}

    def test_the_frame_fact_counts_what_a_library_adds_to_the_plain_remotes(self):
        # A Roblox server's engine alone took 104 ms for X5's 50,000 keys (measured
        # 2026-11-14). Count only the excess above that reference plus 100 ms. Frames
        # from 104 to 139 ms tie and 250 ms costs 46 ms.
        p99 = {"RemoteEvent": 104.0, "Alpha": 110.0, "Beta": 139.4, "Gamma": 250.0, "Signet": 113.8, "Delta": 104.0}
        recs = lines_of(synthetic_capture())
        base = self.plain_remote()
        for rec in recs + base:
            if rec.get("Direction") == "Attack" and rec["Scenario"] == "MalformedCalls":
                rec["Summary"]["SrvFrameP99Ms"] = p99[rec["Lib"]]
        page = self.page("stall-base", capture_text(recs[:-1] + base + recs[-1:]))
        x3 = next(t for t in standings(page)["cats"]["Security"]["tests"] if t["id"] == "MalformedCalls")
        stall = {lib: r["FrameStallMs"] for lib, r in x3["factRanks"].items()}
        self.assertEqual(stall["Gamma"], 6)
        self.assertEqual({v for lib, v in stall.items() if lib != "Gamma"}, {1})
        rows = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(self.tmp / "stall-base.txt")])["security"]}
        self.assertEqual(rows[("Gamma", "MalformedCalls")]["FrameOverPlainMs"], 146.0)
        self.assertEqual(rows[("RemoteEvent", "MalformedCalls")]["FrameOverPlainMs"], 0)
        self.assertNotIn("FrameOverPlainMs", rows[("Gamma", "CraftedValues")])
        self.assertFalse(any(k.startswith("_") for r in rows.values() for k in r))
        drawn = rendered(page, [["security", "Test", "X3"]])["security"]
        self.assertIn("Frame over plain remotes", drawn)
        self.assertIn("the median of those measured in the same run, of RemoteEvent, set side by side", drawn)
        self.assertIn("Fewer than 3 of them were measured in X2, X3, X4 and X5, so one slow frame of theirs moves the "
                      "reference there.", drawn)
        self.assertNotIn("no plain remote’s frame time", drawn.split("Signet Integrity other libraries")[0])
        # Without a plain remote the reference is zero, so all five exceed the
        # threshold.
        alone = self.page("stall-alone", capture_text(recs))
        x3 = next(t for t in standings(alone)["cats"]["Security"]["tests"] if t["id"] == "MalformedCalls")
        self.assertEqual({lib: r["FrameStallMs"] for lib, r in x3["factRanks"].items()},
                         {"Delta": 1, "Alpha": 2, "Signet Integrity": 3, "Beta": 4, "Gamma": 5})
        data = report.build_dataset([str(self.tmp / "stall-alone.txt")])
        self.assertFalse(any("FrameOverPlainMs" in r for r in data["security"]))
        self.assertEqual(data["securityPlain"], [])
        self.assertIn("No plain remote’s frame time was recorded with these limits, so the fact counts above 100 ms.",
                      rendered(alone)["security"])

    def test_x5_compares_its_frame_times_bomb_by_bomb(self):
        # A slow engine frame on one bomb must not mask another bomb's stall. Beta
        # exceeds the worst reference by 46 ms but its matching reference by 132 ms.
        # Alpha exceeds its own by only 35 ms.
        frames = {"RemoteEvent": (104.0, 18.0), "Alpha": (139.4, 20.0), "Beta": (110.0, 150.0), "Delta": (104.0, 18.0)}
        recs = lines_of(synthetic_capture())
        base = self.plain_remote()
        for rec in recs + base:
            if rec.get("Direction") == "Attack" and rec["Scenario"] == "NestedBombs" and rec["Lib"] in frames:
                keys, deep = frames[rec["Lib"]]
                rec["Summary"]["SrvFrameP99Ms"] = max(keys, deep)
                rec["Security"]["Variants"] = [
                    {"Variant": "50,000 keys", "Route": "Remote", "SrvFrameP99Ms": keys, "NormalAfter": 10},
                    {"Variant": "nested 50 deep", "Route": "Remote", "SrvFrameP99Ms": deep, "NormalAfter": 10}]
                # Only Delta runs this bomb.
                if rec["Lib"] == "Delta":
                    rec["Summary"]["SrvFrameP99Ms"] = 300.0
                    rec["Security"]["Variants"].append(
                        {"Variant": "a newer bomb", "Route": "Remote", "SrvFrameP99Ms": 300.0, "NormalAfter": 10})
        page = self.page("stall-bombs", capture_text(recs[:-1] + base + recs[-1:]))
        rows = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(self.tmp / "stall-bombs.txt")])["security"]}
        over = {lib: rows[(lib, "NestedBombs")]["FrameOverPlainMs"] for lib in ("RemoteEvent", "Alpha", "Beta", "Gamma", "Delta")}
        # Gamma lacks per-bomb times and Delta runs a bomb with no matching reference.
        # Use the plain remote's worst frame for both.
        self.assertEqual(over, {"RemoteEvent": 0, "Alpha": 35.4, "Beta": 132.0, "Gamma": -79.0, "Delta": 196.0})
        x5 = next(t for t in standings(page)["cats"]["Security"]["tests"] if t["id"] == "NestedBombs")
        stall = {lib: r["FrameStallMs"] for lib, r in x5["factRanks"].items()}
        self.assertEqual((stall["Beta"], stall["Delta"]), (5, 6))
        self.assertEqual({v for lib, v in stall.items() if lib not in ("Beta", "Delta")}, {1})

    def test_the_frame_fact_takes_the_plain_remotes_of_the_same_run(self):
        # Compare each server with its own plain remotes. A run without one uses the
        # dataset median of 26 ms. Name the references on the page.
        page = self.frame_capture("stall-runs", {"sec-a": {"RemoteEvent": 104.0, "Alpha": 150.0},
                                                 "sec-b": {"RemoteEvent": 20.0, "Beta": 150.0}, "sec-c": {"Gamma": 150.0},
                                                 "sec-d": {"RemoteEvent": 26.0}})
        self.assertEqual(self.over_plain("stall-runs"), {"RemoteEvent": 0.0, "Alpha": 46.0, "Beta": 130.0, "Gamma": 124.0})
        data = report.build_dataset([str(self.tmp / "stall-runs.txt")])
        self.assertEqual(data["securityPlain"], [{"scen": "MalformedCalls", "limits": "shipped", "libs": ["RemoteEvent"]}])
        self.assertEqual({r["lib"] for r in data["security"] if r.get("plainAway")}, {"Gamma"})
        self.assertIn("Set against the plain remotes of another run for at least one attack, their own run having none "
                      "for it (another server, so an estimate): Gamma.", rendered(page)["security"])

    def test_the_reference_is_the_median_of_the_plain_remotes(self):
        # RbxNet's 300 ms frame still leaves the median of 104, 110 and 300 at 110 ms.
        # Charge RbxNet for the excess too.
        page = self.frame_capture("stall-median", {"sec": {"RemoteEvent": 104.0, "Comm": 110.0, "RbxNet": 300.0,
                                                           "Alpha": 215.0, "Beta": 205.0}})
        self.assertEqual(self.over_plain("stall-median"),
                         {"RemoteEvent": -6.0, "Comm": 0.0, "RbxNet": 190.0, "Alpha": 105.0, "Beta": 95.0})
        x3 = standings(page)["cats"]["Security"]["tests"][0]
        self.assertEqual({lib: r["FrameStallMs"] for lib, r in x3["factRanks"].items()},
                         {"RemoteEvent": 1, "Comm": 1, "Beta": 1, "Alpha": 4, "RbxNet": 5})
        self.assertEqual(report.build_dataset([str(self.tmp / "stall-median.txt")])["securityPlain"][0]["libs"],
                         ["Comm", "RbxNet", "RemoteEvent"])
        self.assertNotIn("Fewer than", rendered(page)["security"])
        # The page and the collector must agree on which remotes send identical bytes.
        self.assertEqual(evaluate(page, "RC.PLAIN_REMOTE"), list(report.PLAIN_REMOTE))
        # Give each remote one vote. Three rounds at 100 and one at 200 give a reference
        # of 150.
        self.frame_capture("stall-median-rounds", {"sec": {"RemoteEvent": [100.0, 100.0, 100.0], "Comm": 200.0, "Alpha": 260.0}})
        self.assertEqual(self.over_plain("stall-median-rounds")["Alpha"], 110.0)

    def test_a_plain_remote_the_page_does_not_measure_is_no_reference(self):
        # Delivery failed before the test. The 500 ms frame cannot serve as a reference,
        # so count from zero.
        recs = [run_record("sec", dict(CONFIG, RelaxLimits=False, Scenarios="Security"))]
        for lib, p99, delivered in (("RemoteEvent", 500.0, False), ("Alpha", 400.0, True), ("Beta", 20.0, True)):
            rec = self.plain_remote("sec")[2] if lib == "RemoteEvent" else attack(lib, "Schema", "1.0", "MalformedCalls", "X3", "sec")
            rec["Summary"].update(SrvFrameP99Ms=p99, DeliveredBefore=delivered)
            recs.append(rec)
        page = self.page("stall-unmeasured", capture_text(recs))
        data = report.build_dataset([str(self.tmp / "stall-unmeasured.txt")])
        self.assertFalse(any("FrameOverPlainMs" in r for r in data["security"]))
        self.assertEqual(data["securityPlain"], [])
        x3 = standings(page)["cats"]["Security"]["tests"][0]
        self.assertEqual({lib: r["FrameStallMs"] for lib, r in x3["factRanks"].items()}, {"Beta": 1, "Alpha": 2})

    def test_rounds_are_merged_bomb_by_bomb(self):
        # Alpha hits 300 ms on a different bomb each round. Each bomb's median stays
        # low. Beta repeats the same stall in two rounds out of three.
        quiet = {"keys": 20.0, "deep": 20.0}
        self.frame_capture("stall-rounds", {"sec": {
            "RemoteEvent": [quiet, quiet, quiet],
            "Alpha": [{"keys": 300.0, "deep": 20.0}, {"keys": 20.0, "deep": 300.0}, quiet],
            "Beta": [{"keys": 300.0, "deep": 20.0}, {"keys": 300.0, "deep": 20.0}, quiet]}}, "NestedBombs")
        self.assertEqual(self.over_plain("stall-rounds"), {"RemoteEvent": 0.0, "Alpha": 0.0, "Beta": 280.0})
        # A plain remote with opposite results in two rounds should incur no penalty for
        # its own variation.
        self.frame_capture("stall-crossed", {"sec": {"RemoteEvent": [{"keys": 300.0, "deep": 20.0}, {"keys": 20.0, "deep": 300.0}]}},
                           "NestedBombs")
        self.assertEqual(self.over_plain("stall-crossed"), {"RemoteEvent": 0.0})

    def test_a_bomb_takes_another_runs_reference_where_its_own_run_has_none(self):
        # For a missing bomb use the 20 ms reference from the run that fired it. The
        # local 500 ms reference belongs to a different bomb.
        page = self.frame_capture(
            "stall-bomb-runs", {"sec-a": {"RemoteEvent": {"keys": 500.0}, "Alpha": {"keys": 500.0, "deep": 1000.0}},
                                "sec-b": {"RemoteEvent": {"keys": 20.0, "deep": 20.0}}}, "NestedBombs")
        self.assertEqual(self.over_plain("stall-bomb-runs")["Alpha"], 980.0)
        rows = report.build_dataset([str(self.tmp / "stall-bomb-runs.txt")])["security"]
        self.assertEqual({r["lib"] for r in rows if r.get("plainAway")}, {"Alpha"})
        self.assertIn("(another server, so an estimate): Alpha.", rendered(page)["security"])

    def test_the_same_bomb_on_two_routes_is_two_attacks(self):
        # Compare raw remote and API routes separately even for the same bomb.
        self.frame_capture("stall-routes", {"sec": {"RemoteEvent": {"keys": 20.0, "keys@Api": 200.0},
                                                    "Alpha": {"keys": 200.0, "keys@Api": 200.0}}}, "NestedBombs")
        self.assertEqual(self.over_plain("stall-routes"), {"RemoteEvent": 0.0, "Alpha": 180.0})

    def test_a_quiet_bomb_without_a_reference_brings_no_charge(self):
        # Use the worst reference for a bomb no plain remote fired. Keep the comparison
        # by bomb so different slow bombs across rounds cannot create a repeated stall.
        quiet = {"keys": 20.0, "deep": 20.0, "wide": 20.0}
        self.frame_capture("stall-quiet", {"sec": {
            "RemoteEvent": [quiet, quiet, quiet],
            "Alpha": [dict(quiet, keys=300.0, newer=20.0), dict(quiet, deep=300.0, newer=20.0),
                      dict(quiet, wide=300.0, newer=20.0)]}}, "NestedBombs")
        self.assertEqual(self.over_plain("stall-quiet"), {"RemoteEvent": 0.0, "Alpha": 0.0})

    def test_a_record_without_a_p99_counts_its_worst_bomb(self):
        # Without plain remotes or a row p99, the worst bomb still counts. A 300 ms
        # frame costs 200 ms.
        recs = [run_record("sec", dict(CONFIG, RelaxLimits=False, Scenarios="Security"))]
        for lib, bombs in (("Alpha", (20.0, 300.0)), ("Beta", (20.0, 20.0))):
            rec = attack(lib, "Schema", "1.0", "NestedBombs", "X5", "sec")
            del rec["Summary"]["SrvFrameP99Ms"]
            rec["Security"]["Variants"] = [{"Variant": name, "Route": "Remote", "SrvFrameP99Ms": ms, "NormalAfter": 10}
                                           for name, ms in zip(("keys", "deep"), bombs)]
            recs.append(rec)
        page = self.page("stall-bare", capture_text(recs))
        rows = {r["lib"]: r for r in report.build_dataset([str(self.tmp / "stall-bare.txt")])["security"]}
        self.assertEqual((rows["Alpha"]["SrvFrameP99Ms"], rows["Alpha"].get("FrameOverPlainMs")), (300.0, None))
        x5 = standings(page)["cats"]["Security"]["tests"][0]
        self.assertEqual({lib: r["FrameStallMs"] for lib, r in x5["factRanks"].items()}, {"Beta": 1, "Alpha": 2})

    def test_a_round_that_did_not_measure_the_test_is_left_out_of_its_row(self):
        # Only rounds with delivery before the test count. Alpha keeps the quiet round
        # and Beta keeps the 500 ms round. Gamma has none and remains unmeasured.
        page = self.frame_capture("stall-blocked", {"sec": {
            "RemoteEvent": 20.0, "Alpha": [20.0, (500.0, False)], "Beta": [500.0, (20.0, False), (20.0, False)],
            "Gamma": [(500.0, False)]}})
        rows = {r["lib"]: r for r in report.build_dataset([str(self.tmp / "stall-blocked.txt")])["security"]}
        self.assertEqual({lib: (r["FrameOverPlainMs"], r["DeliveredBefore"]) for lib, r in rows.items()},
                         {"RemoteEvent": (0.0, "yes"), "Alpha": (0.0, "yes"), "Beta": (480.0, "yes"), "Gamma": (480.0, "no")})
        self.assertIn("1 of 2 rounds not measured", rows["Alpha"]["note"])
        self.assertIn("2 of 3 rounds not measured", rows["Beta"]["note"])
        x3 = standings(page)["cats"]["Security"]["tests"][0]
        self.assertEqual({lib: r["FrameStallMs"] for lib, r in x3["factRanks"].items()}, {"RemoteEvent": 1, "Alpha": 1, "Beta": 3})
        self.assertIn(["Gamma", "blocked before"], x3["unranked"])

    def test_rounds_of_different_shapes_are_all_counted(self):
        # A table row can lack bomb timings and a reference can lack p99. Use the
        # reference's worst bomb for both rounds. The gaps of 0 and 980 ms must both
        # enter the median.
        bombs = [{"Variant": "keys", "Route": "Remote", "SrvFrameP99Ms": 20.0, "NormalAfter": 10}]
        recs = [run_record("sec", dict(CONFIG, RelaxLimits=False, Scenarios="Security"))]
        plain = self.plain_remote("sec")[4]
        del plain["Summary"]["SrvFrameP99Ms"]
        plain["Security"]["Variants"] = bombs
        first = attack("Alpha", "Schema", "1.0", "NestedBombs", "X5", "sec")
        first["Summary"]["SrvFrameP99Ms"] = 20.0
        first["Security"]["Variants"] = bombs
        second = attack("Alpha", "Schema", "1.0", "NestedBombs", "X5", "sec")
        second["Round"] = second["Summary"]["Round"] = 2
        second["Summary"]["SrvFrameP99Ms"] = 1000.0
        second["Security"]["Variants"] = []
        self.page("stall-shapes", capture_text(recs + [plain, first, second]))
        self.assertEqual(self.over_plain("stall-shapes"), {"RemoteEvent": 0.0, "Alpha": 490.0})

    def test_the_page_says_what_each_test_was_set_against(self):
        # Describe only the references available for this test and these limits.
        recs = lines_of(synthetic_capture())
        base = self.plain_remote()
        # Only X2 has a plain remote here.
        some = self.page("stall-some", capture_text(recs[:-1] + [base[1]] + recs[-1:]))
        self.assertIn("X3, X4 and X5 have no plain remote’s frame time with these limits and count above 100 ms.",
                      rendered(some)["security"])
        untimed = [dict(r, Summary={k: v for k, v in r["Summary"].items() if k != "SrvFrameP99Ms"}) for r in base]
        none = "No plain remote’s frame time was recorded with these limits, so the fact counts above 100 ms."
        self.assertIn(none, rendered(self.page("stall-untimed", capture_text(recs[:-1] + untimed + recs[-1:])))["security"])
        raised = [dict(r, RelaxLimits=True) for r in base] # different limits
        page = self.page("stall-limits", capture_text(recs[:-1] + raised + recs[-1:]))
        self.assertIn(none, rendered(page)["security"])
        for drawn in (rendered(some), rendered(page)):
            self.assertIn("more than 100 ms above the plain remotes’ frame time in the same test (above 100 ms in a test "
                          "without one; the security section says which)", drawn["notes"])

    def test_bandwidth_ranks_bytes_per_message_sent_with_the_plain_remote_spread(self):
        # Sending half the schedule halves KB/s but leaves bytes per message unchanged.
        # Plain remotes send the same bytes, so differences within their spread tie.
        def page_with(third, name):
            recs = [run_record(name, dict(CONFIG))]
            per_msg = {"RemoteEvent": 100.0, "Comm": 101.0, third: 102.0, "Alpha": 101.5, "Beta": 110.0, "Stalled": 120.0}
            for lib, b in per_msg.items():
                rec = result("Alpha", "Wrapper", "1", "SmallEvents", name)
                rec["Lib"] = lib
                sent = 50 if lib == "Stalled" else 100 # half the schedule
                for c in rec["Clients"]:
                    c["Sent"], c["Net"]["SendKB"] = sent, b * sent / 1000
                rec["Summary"]["CliOutKBps"] = b * sent * 2 / 1000 / 12
                recs.append(rec)
            return self.page(name, capture_text(recs))

        page = page_with("RbxNet", "bw")
        s = standings(page)
        self.assertEqual(s["cats"]["Bandwidth"]["metrics"], ["SenderBytesPerMsg"])
        bw = {r["lib"]: r["ranks"]["SmallEvents"] for r in s["metrics"]["SenderBytesPerMsg"]["rows"]}
        rel = computed(page, "RC.plainSpread(C.cur, M('SenderBytesPerMsg'), 'SmallEvents')")
        # Use twice the standard deviation relative to the mean of 100, 101 and 102.
        self.assertAlmostEqual(rel, 0.02, places=3)
        self.assertEqual(bw, {"RemoteEvent": 1, "Comm": 1, "RbxNet": 1, "Alpha": 1, "Beta": 5, "Stalled": 6})
        kbps = computed(page, "Object.fromEntries(C.cur.byScen.get('SmallEvents').map((r) => [r.lib, r.SenderKBps]))")
        self.assertEqual(min(kbps, key=kbps.get), "Stalled")
        # Name the plain remotes actually measured.
        self.assertIn("(RemoteEvent, Comm, RbxNet: the same wire bytes", rendered(page)["bandwidth"])

    def test_a_pair_without_send_counts_leaves_its_library_unranked(self):
        # Bytes per message need the send count. Another metric must not stand in.
        recs = lines_of(synthetic_capture())
        for rec in recs:
            if rec.get("Type") == "Result" and rec["Lib"] == "Beta" and rec["Scenario"] == "SmallEvents":
                for c in rec["Clients"]:
                    c.pop("Sent")
        s = standings(self.page("bw-gaps", capture_text(recs)))
        self.assertEqual(s["cats"]["Bandwidth"]["metrics"], ["SenderBytesPerMsg"])
        self.assertEqual(positions(s["cats"]["Bandwidth"]), {"Alpha": 1, "Signet Integrity": 2, "Gamma": 3})
        self.assertEqual({e["lib"]: e["why"] for e in s["cats"]["Bandwidth"]["excluded"]}["Beta"], ["no bytes per message sent in S3"])

    def test_send_call_time_and_cpu_parts_are_never_ranked(self):
        # Suppress per-scenario ranks for display-only metrics. Check each side's CPU
        # directions separately.
        page = self.page("norank", span_capture())
        for key in ("SendUs", "CliSendUs", "SrvCpuSendMsPerSec", "CliCpuHeartbeatMsPerSec", "SrvHeartbeatMs", "SrvCpuMsPerSec"):
            r = computed(page, f"C.sceneRanks(M('{key}'), 'EntitiesMoving20')")
            self.assertTrue(r["why"].startswith("shown, never ranked"), key)
            self.assertEqual(r["ranks"], {}, key)
        self.assertIn("this realm receives game messages", computed(page, "C.sceneRanks(M('SrvSpanCpuMsPerSec'), 'SmallEvents').why"))
        self.assertIsNone(computed(page, "C.sceneRanks(M('SrvSpanCpuMsPerSec'), 'EntitiesMoving20').why"))
        about = computed(page, "M('SrvHeartbeatMs').about")
        self.assertIn("not net of the idle baseline", about)
        # The engine's Heartbeat time can cover other work from one run to the next.
        self.assertIn("can change from run to run", about)
        heat = rendered(page)["heatmap"]
        self.assertNotIn("Send-call cost", heat)
        self.assertNotIn("Server CPU: send calls", heat)

    def test_noisy_cpu_pairs_are_not_ranked(self):
        # A noisy baseline can push the total to zero. Drop the scenario for everyone so
        # the reading neither wins nor excludes a library from CPU and overall scores.
        recs = lines_of(span_capture())
        for rec in recs:
            if rec.get("Type") == "Result" and rec["Lib"] == "Gamma" and rec["Scenario"] == "Booleans":
                rec["Server"]["SpanCpu"] = {"MsPerSec": 0, "Noisy": "Span"}
                rec["Summary"]["SrvSpanCpuMsPerSec"] = 0
        s = standings(self.page("noisy", capture_text(recs)))
        srv = s["metrics"]["SrvSpanCpuMsPerSec"]
        self.assertEqual(srv["scenarios"], ["EntitiesMoving20", "EntitiesMoving60"])
        self.assertEqual(positions(srv)["Gamma"], 3)
        self.assertEqual(srv["excluded"], [])

    def test_a_noisy_frame_cost_is_not_ranked_and_leaves_the_cpu_total_ranked(self):
        # A noisy frame cost stays negative. Drop its scenario from frame cost for
        # everyone. Client CPU still ranks because it excludes that term.
        recs = lines_of(span_capture())
        for rec in recs:
            if rec.get("Type") == "Result" and rec["Lib"] == "Gamma" and rec["Scenario"] == "SmallEvents":
                rec["Summary"].update(CliSpanFrameCostMs=-0.8, CliSpanFrameCostPct=-4.8)
                rec["Clients"][0]["SpanCpu"] = {"MsPerSec": 0.2, "FrameCostMs": -0.8, "Noisy": "FrameCost"}
                rec["Clients"][1]["SpanCpu"] = {"MsPerSec": 0.2, "FrameCostMs": -0.8}
        page = self.page("noisy-frame", capture_text(recs))
        s = standings(page)
        cost = s["metrics"]["CliSpanFrameCostMs"]
        self.assertTrue(cost["measured"])
        self.assertNotIn("SmallEvents", cost["scenarios"])
        self.assertEqual(cost["excluded"], [])
        self.assertIn("SmallEvents", s["metrics"]["CliSpanCpuMsPerSec"]["scenarios"])
        self.assertEqual(positions(s["metrics"]["CliSpanCpuMsPerSec"])["Gamma"], 2)
        self.assertNotIn("Gamma", computed(page, "C.sceneRanks(M('CliSpanFrameCostPct'), 'SmallEvents').ranks"))
        self.assertIn("Noisy CPU baselines (1 pair).", rendered(page)["notes"])

    def test_a_previous_run_of_another_setup_is_named_next_to_every_change(self):
        # The setups differ between Studio and a Roblox server. Explain the difference
        # and use neutral arrows.
        prev = synthetic_capture(previous=True).replace('"Studio": false', '"Studio": true')
        page = self.page("setup", synthetic_capture(), "--previous-date", "2026-10-20", previous=prev)
        out = rendered(page)
        self.assertIn("a different setup: Studio, 2 clients, 10 s windows then, Roblox server, 2 clients, 10 s windows now",
                      out["sec-header"])
        self.assertIn("a different setup", out["sec-tiles"])
        self.assertNotRegex(out["sec-tiles"] + out["overall"], "[▲▼]")
        self.assertRegex(out["sec-tiles"], "[△▽=]")
        # Include the setup to distinguish runs on the same day.
        self.assertIn("Since 2026-10-20, Studio", out["since"])
        self.assertIn("this run (2026-10-20, Roblox server)", out["since"])
        # With matching setups, colour the arrows and still distinguish same-day labels.
        same = rendered(self.page("same-setup", synthetic_capture(), "--previous-date", "2026-10-20",
                                  previous=synthetic_capture(previous=True)))
        self.assertNotIn("a different setup", same["sec-tiles"])
        self.assertIn("Since 2026-10-20, Roblox server (previous)", same["since"])

    def test_changes_against_another_setup_are_never_coloured(self):
        # Shared places count at their mean, so changing Signet's traffic alone leaves
        # Beta in place. Quarter Beta's previous traffic to make Alpha and Beta swap.
        # Colour changes only for matching setups.
        recs = lines_of(synthetic_capture())
        for rec in recs:
            if rec.get("Type") == "Result" and rec.get("Lib") in ("Signet", "Beta") and rec.get("RunId") == "main-run":
                for side in [rec["Server"]["Net"]] + [c["Net"] for c in rec["Clients"]]:
                    side["SendKB"] *= 4 if rec["Lib"] == "Signet" else 0.25
        prev = capture_text(recs)
        same = rendered_classes(self.page("colour-same", synthetic_capture(), "--previous-date", "2026-10-19", previous=prev))
        self.assertGreater(same["overall"].get("td.good", 0) + same["overall"].get("td.bad", 0), 0)
        self.assertGreater(same["since"].get("fill:var(--good)", 0) + same["since"].get("fill:var(--bad)", 0), 0)
        studio = prev.replace('"Studio": false', '"Studio": true')
        other = rendered_classes(self.page("colour-other", synthetic_capture(), "--previous-date", "2026-10-19", previous=studio))
        for sid, seen in other.items():
            # The explorer compares libraries within the current run.
            for k in ("span.up", "span.down", "fill:var(--good)", "fill:var(--bad)") + (() if sid == "explorer" else ("td.good", "td.bad")):
                self.assertNotIn(k, seen, sid)
        self.assertGreater(other["overall"].get("td.dim", 0), same["overall"].get("td.dim", 0))
        self.assertRegex(rendered(self.tmp / "colour-same.html")["overall"], "[▲▼]")
        text = rendered(self.tmp / "colour-other.html")
        self.assertNotRegex(text["overall"] + text["sec-tiles"] + text["since"], "[▲▼]")
        self.assertRegex(text["overall"], "[△▽]")
        self.assertIn("Change (a different setup)", text["overall"])

    def test_overall_says_what_each_category_weighs(self):
        # Without CPU, latency accounts for a third of the overall score.
        why = "Stats.HeartbeatTime misses callbacks on the tick's signal"
        text = cpu_capture(partial={lib: (why, why) for lib, _, _ in CPU_LIBS}, all_capped=True)
        sec = synthetic_capture()
        text += sec[sec.index(line(run_record("security-run", dict(CONFIG, RelaxLimits=False, Scenarios="Security"),
                                               scenarios=[s for s, _ in SEC_SCEN]))):]
        out = rendered(self.page("weights", text))
        self.assertIn("Each of the 3 categories weighs one third (CPU left out, so latency weighs one third of the overall).",
                      out["overall"])

    def test_state_sync_has_its_own_standing_outside_the_overall(self):
        # State sync contributes to the overall score only when selected. Keep incorrect
        # results visible without a rank and distinguish missing adapters. Omit the
        # section when no run includes S12.
        base = synthetic_capture()
        done = line({"Type": "Done", "RunId": "main-run"})
        ages = {"Alpha": (30, 90), "Beta": (20, 40), "Gamma": (25, 60), "Signet": (22, 45)}
        keyed = {"Alpha": (10, 1.0, 1), "Beta": (50, 2.0, 0), "Gamma": (40, 3.0, 0), "Signet": (30, 1.5, 0)}
        extra = []
        for lib, kind, version in LIBS:
            for scen in ("StateCrowd", "StateKeyed"):
                if lib == "Delta":
                    extra.append(line({"Type": "Result", "Round": 1, "Lib": lib, "Version": version, "Kind": kind,
                                       "Scenario": scen, "Label": "S12", "Supported": False, "NotAdapted": True,
                                       "Missing": ["Server.SendCrowd"], "RunId": "main-run"}))
                    continue
                if scen == "StateCrowd":
                    p50, p99 = ages[lib]
                    fields = {"LossPct": None, "StateAgeMeanMs": p50 + 2, "StateAgeP50Ms": p50, "StateAgeP99Ms": p99,
                              "StateAgeMaxMs": p99 + 10,
                              "StateSamples": 18000, "StateStarved": 0, "StateRegressions": 0, "StateAppliedPct": 100}
                else:
                    ms, kbps, wrong = keyed[lib]
                    fields = {"LossPct": None, "StateConvergeMs": ms, "StateKBps": kbps, "StateIncorrect": wrong,
                              "StateMatch": wrong == 0}
                extra.append(line(result(lib, kind, version, scen, "main-run", new=False, summary=fields)))
        text = base.replace(done, "\n".join(extra) + "\n" + done)
        page = self.page("state-sync", text)
        s = standings(page)
        st = s["cats"]["StateSync"]
        self.assertTrue(st["measured"])
        # Include crowd age, late join convergence, traffic per client and server CPU
        # for both scenarios where applicable.
        self.assertEqual(sorted(st["metrics"]), ["StateAgeMeanMs", "StateAgeP99Ms", "StateConvergeMs", "StateCrowdKBps",
                                                 "StateKBps", "StateSrvCpuMsPerSec"])
        # Alpha ends with different records from the server. Delta lacks an S12 adapter.
        self.assertEqual(sorted(positions(st)), ["Beta", "Gamma", "Signet Integrity"])
        self.assertEqual(positions(st)["Signet Integrity"], 1)
        self.assertNotIn("StateSync", s["overall"]["used"])
        ticked = standings(page, {"include": ["Bandwidth", "Latency", "StateSync", "Security"]})
        self.assertIn("StateSync", ticked["overall"]["used"])
        out = rendered(page)
        self.assertIn("State sync standing", out["statesync"])
        self.assertIn("not adapted yet", out["statesync"])
        self.assertIn("State sync", out["overall"])
        without = rendered(self.page("no-state-sync", base))
        self.assertFalse(without["statesync"])
        self.assertNotIn("State sync", without["overall"])
        # Omit State sync from the header and notes as well.
        self.assertNotIn("State sync", without["notes"])
        self.assertNotIn("state sync", without["sec-header"])
        self.assertIn("State sync", out["notes"] + out["sec-header"] + out["statesync"])

    def test_state_keyed_traffic_ties_within_the_idle_noise(self):
        # For keyed churn, divide the greater of 0.5 KB/s and three times the server's
        # idle send spread by the player count. Tie readings within the two floors
        # combined.
        self.assertEqual(report.state_kbps_floor({"Server": {"Net": {"IdleSendSd": 0.3, "BaseSendSd": 0.01}}, "Players": 1}), 0.9)
        self.assertEqual(report.state_kbps_floor({"Server": {"Net": {"BaseSendSd": 0.05}}, "Players": 2}), 0.25)
        self.assertIsNone(report.state_kbps_floor({"Server": {}, "Players": 1}))
        self.assertIsNone(report.state_kbps_floor({"Server": {"Net": {"IdleSendSd": 0.3}}}))
        base = synthetic_capture()
        done = line({"Type": "Done", "RunId": "main-run"})
        # One client and an idle spread of 0.3 KB/s give a floor of 0.9 per entry and
        # 1.27 combined.
        kbps = {"Alpha": 1.2, "Beta": 1.9, "Gamma": 2.6, "Signet": 4.0, "Delta": 30.0}
        extra = []
        for lib, kind, version in LIBS:
            rec = result(lib, kind, version, "StateKeyed", "main-run", new=False,
                         summary={"LossPct": None, "StateConvergeMs": 40, "StateKBps": kbps[lib], "StateIncorrect": 0,
                                  "StateMatch": True})
            rec["Players"] = 1
            rec["Clients"] = rec["Clients"][:1]
            rec["Server"]["Net"]["IdleSendSd"] = 0.3
            extra.append(line(rec))
        page = self.page("state-kbps-noise", base.replace(done, "\n".join(extra) + "\n" + done))
        floors = computed(page, "Object.fromEntries(C.cur.byScen.get('StateKeyed').map((r) => [r.lib, r.StateKBpsNoise]))")
        self.assertEqual(set(floors.values()), {0.9})
        ranks = computed(page, "RC.scenarioRanks(C.cur, M('StateKBps'), 'StateKeyed').ranks")
        # Adjacent gaps of 0.7 tie. The 1.4 gap from Alpha to Gamma does not.
        self.assertEqual(ranks, {"Alpha": 1, "Beta": 1, "Gamma": 2, "Signet Integrity": 4, "Delta": 5})
        out = rendered(page)
        self.assertIn("3 times the spread of the server’s idle sending rate", out["notes"] + out["statesync"])

    def test_state_crowd_traffic_ranks_in_state_sync(self):
        # Crowd traffic also ranks per client. Only idle noise applies here because the
        # field has no plain remotes.
        base = synthetic_capture()
        done = line({"Type": "Done", "RunId": "main-run"})
        kbps = {"Alpha": 80.0, "Beta": 80.4, "Gamma": 160.0, "Signet": 84.0, "Delta": 240.0}
        extra = []
        for lib, kind, version in LIBS:
            rec = result(lib, kind, version, "StateCrowd", "main-run", new=False,
                         summary={"LossPct": None, "StateAgeMeanMs": 25, "StateAgeP50Ms": 24, "StateAgeP99Ms": 40,
                                  "StateSamples": 18000, "StateStarved": 0, "StateRegressions": 0,
                                  "StateAppliedPct": 100, "SrvOutKBps": kbps[lib]})
            rec["Players"] = 1
            rec["Clients"] = rec["Clients"][:1]
            rec["Server"]["Net"]["IdleSendSd"] = 0.3
            extra.append(line(rec))
        page = self.page("state-crowd-kbps", base.replace(done, "\n".join(extra) + "\n" + done))
        vals = computed(page, "Object.fromEntries(C.cur.byScen.get('StateCrowd').map((r) => [r.lib, [r.StateCrowdKBps, r.StateCrowdKBpsNoise]]))")
        self.assertEqual(vals["Gamma"], [160.0, 0.9])
        ranks = computed(page, "RC.scenarioRanks(C.cur, M('StateCrowdKBps'), 'StateCrowd').ranks")
        self.assertEqual(ranks, {"Alpha": 1, "Beta": 1, "Signet Integrity": 3, "Gamma": 4, "Delta": 5})

    def test_a_state_cpu_reading_too_wide_to_settle_ranks_no_one(self):
        # A single S12 server reading can fail the CPU settling check. Use the row's own
        # value and distinguish runs that measure again.
        page = self.page("state-cpu-void", synthetic_capture())
        row = "{status: 'ok', SrvSpanCpuMsPerSec: %s, SrvSpanCpuNoiseMsPerSec: %s, SrvSpanCpuMethod: 'bracket'%s}"
        out = computed(page, "[" + ", ".join("M('StateSrvCpuMsPerSec').void(" + row % args + ")" for args in (
            ("437.9", "1321.6", ""), ("3.349", "0.878", ""), ("437.9", "1321.6", ", remeasured: 2"))) + ", RC.rawOf({SrvSpanCpuMsPerSec: 1.5}, M('StateSrvCpuMsPerSec'))]")
        self.assertTrue(out[0].startswith("did not settle: its floor is wider than both 1 ms/s and 0.25"), out[0])
        self.assertEqual(out[1:], [None, None, 1.5])


# Span CPU and frame caps ------------------------------------------------------

# Server and client CPU run in opposite orders. Frame cost follows the server.
# CpuCalibration adds known work to RemoteEvent. Combined floors of 0.71 and 0.07 ms/s
# are smaller than every server and client gap.
SPAN_SRV = {"Alpha": 1.0, "Beta": 2.0, "Gamma": 3.0, "Signet": 4.0, "RemoteEvent": 5.0}
SPAN_CLI = {"Alpha": 0.5, "Beta": 0.4, "Gamma": 0.3, "Signet": 0.2, "RemoteEvent": 0.6}
SPAN_FRAME = {"Alpha": 0.05, "Beta": 0.1, "Gamma": 0.15, "Signet": 0.2, "RemoteEvent": 0.25}
LIVE_WHY = "Stats.HeartbeatTime misses callbacks on the tick's signal"


def span_realm(side: str) -> dict:
    """Cover all five frame positions but leave task.wait and the remote handler outside
    the span.
    """
    positions = {p: {"Covered": True, "ReadingsMs": [2.004, 2.011, 1.998], "PairsPerRepeat": [16, 16, 16]}
                 for p in ("PreSimulation", "PostSimulation", "Heartbeat", "Deferred", "DeferredTwice")}
    for p in ("Wait", "Remote"):
        positions[p] = {"Covered": False, "ReadingsMs": [0.001, -0.002, 0.0], "PairsPerRepeat": [16, 16, 16]}
    return {"Side": side, "TickSignal": "Heartbeat", "BurnMs": 2, "Repeats": 3, "Pairs": 16, "Band": [0.75, 1.25],
            "CloseDepth": 3, "Positions": positions, "Complete": True, "IdleSpanMs": 0.015, "Seconds": 14.2}


def span_capture(partial=None, noisy=None, all_capped=False, burn=60.0, floors=(0.5, 0.05)) -> str:
    """Build a capture with the span summary. Pass server and client reasons by library
    for partial summaries. Mark noisy server terms only on Server.SpanCpu. Optionally
    cap every client. The calibration advertises 60 ms/s and burn sets the actual
    excess over RemoteEvent. Supply server and client noise floors or None to omit
    them.
    """
    partial, noisy = partial or {}, noisy or set()
    run_id = "span-run"
    lines = [line(run_record(run_id, dict(CONFIG)))]
    covers = {"BurnMs": 2, "Heartbeat": {"DeltaMs": 0.7, "Covered": False},
              "PostSimulation": {"DeltaMs": 0.5, "Covered": False}, "Deferred": {"DeltaMs": 0.9, "Covered": False}}
    lines.append(line({"Type": "StatsProbe", "RunId": run_id,
                       "Server": {"Side": "Server", "TickSignal": "Heartbeat", "HeartbeatCovers": covers},
                       "Clients": {"Player1": {"Side": "Client", "TickSignal": "Heartbeat", "HeartbeatCovers": covers},
                                   "Player2": {"Side": "Client", "TickSignal": "Heartbeat", "HeartbeatCovers": covers}}}))
    lines.append(line({"Type": "SpanProbe", "RunId": run_id, "Method": "os.clock() span", "Server": span_realm("Server"),
                       "Clients": {"Player1": span_realm("Client"), "Player2": span_realm("Client")}}))
    entries = list(CPU_LIBS) + [("RemoteEvent", "Baseline", "builtin"), ("CpuCalibration", "Calibration", "RemoteEvent + 60 ms/s")]
    for lib, kind, version in entries:
        key = "RemoteEvent" if lib == "CpuCalibration" else lib
        extra = burn if lib == "CpuCalibration" else 0.0
        lines.append(line({"Type": "Setup", "RunId": run_id, "Lib": lib, "Version": version, "Kind": kind,
                           "Calibration": True if lib == "CpuCalibration" else None}))
        for scen in REAL:
            capped = all_capped or (lib == "Signet" and scen == "Burst")
            srv, cli = SPAN_SRV[key], SPAN_CLI[key]
            summary = {"SrvSpanCpuMsPerSec": srv + extra, "SrvSpanCpuSendMsPerSec": srv / 2, "SrvSpanCpuFlushMsPerSec": 0,
                       "SrvSpanCpuSpanMsPerSec": srv / 2 + extra, "SrvSpanCpuHandlerMsPerSec": 0, "SrvSpanCpuNoiseMsPerSec": (floors or (None, None))[0],
                       "CliSpanCpuMsPerSec": cli + extra, "CliSpanCpuSendMsPerSec": cli / 2, "CliSpanCpuFlushMsPerSec": 0,
                       "CliSpanCpuSpanMsPerSec": cli / 2 + extra, "CliSpanCpuHandlerMsPerSec": 0, "CliSpanCpuNoiseMsPerSec": (floors or (None, None))[1],
                       "CliSpanFrameCapped": 2 if capped else 0,
                       # Reverse the partial Heartbeat summary to catch any rank that
                       # uses it.
                       "SrvCpuMsPerSec": 10 - srv, "CliCpuMsPerSec": 1 - cli, "SrvCpuPartial": LIVE_WHY,
                       "CliCpuPartial": LIVE_WHY, "CliFrameCapped": 2 if capped else 0, "SendUs": 10 - SEND_US.get(key, 5.0)}
            if not capped:
                summary.update(CliSpanFrameCostMs=SPAN_FRAME[key], CliSpanFrameCostPct=SPAN_FRAME[key] / (1000 / 60) * 100,
                               CliFrameCostMs=1 - SPAN_FRAME[key], CliFrameCostPct=(1 - SPAN_FRAME[key]) / (1000 / 60) * 100)
            srv_why, cli_why = partial.get(lib, (None, None))
            if srv_why:
                summary["SrvSpanCpuPartial"] = srv_why
            if cli_why:
                summary["CliSpanCpuPartial"] = cli_why
            summary = {k: v for k, v in summary.items() if v is not None}
            rec = result("Alpha" if key == "RemoteEvent" else lib, kind, version, scen, run_id, summary=summary)
            rec["Lib"] = rec["Summary"]["Lib"] = lib
            if lib == "CpuCalibration":
                rec["Calibration"] = rec["Summary"]["Calibration"] = True
            if lib in noisy:
                rec["Server"]["SpanCpu"] = {"MsPerSec": srv / 2, "SpanMsPerSec": -2.0, "Noisy": "Span"}
            lines.append(line(rec))
    lines.append(line({"Type": "Done", "RunId": run_id}))
    return "\n".join(lines) + "\n"


class SpanDataTests(unittest.TestCase):
    """Compare span columns with collect.py and check the probe and calibration data."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-span-"))
        cls.src = cls.tmp / "span.txt"
        cls.src.write_text(span_capture(), encoding="utf-8")

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_span_summary_reaches_the_page_as_collect_prints_it(self):
        # Include span columns in the comparison.
        self.assertGreater(ReportDataTests.assert_same_as_collect_cli(self, self.src), 500)
        self.assertGreater(ReportDataTests.assert_same_as_collect(self, [self.src]), 500)
        rows = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(self.src)])["rows"]}
        alpha = rows[("Alpha", "EntitiesMoving20")]
        self.assertEqual((alpha["SrvSpanCpuMsPerSec"], alpha["CliSpanFrameCostMs"]), (1.0, 0.05))
        capped = rows[("Signet Integrity", "Burst")]
        self.assertEqual((capped["CliSpanFrameCost"], capped["CliSpanFrameCostPctShown"]), ("capped", "capped"))
        self.assertNotIn("CliSpanFrameCostMs", capped)

    def test_noisy_span_terms_are_read_from_the_records(self):
        path = self.tmp / "span-noisy.txt"
        path.write_text(span_capture(noisy={"Gamma"}), encoding="utf-8")
        rows = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(path)])["rows"]}
        self.assertEqual(rows[("Gamma", "EntitiesMoving20")]["SrvSpanCpuNoisy"], "Span")
        self.assertNotIn("SrvSpanCpuNoisy", rows[("Alpha", "EntitiesMoving20")])
        self.assertEqual(report.span_noisy({"Clients": [{"SpanCpu": {"Noisy": "Span,FrameCost"}}]}), (None, "Span", "FrameCost"))

    def test_the_span_probe_reaches_the_page_numbered(self):
        dataset = report.build_dataset([str(self.src)])
        probe = dataset["runs"][0]["spanProbe"]
        self.assertEqual(list(probe["clients"]), ["1", "2"]) # client numbers only
        server = probe["server"]
        self.assertEqual((server["complete"], server["burnMs"], server["band"], server["idleSpanMs"]), (True, 2, [0.75, 1.25], 0.015))
        self.assertEqual(server["positions"]["PreSimulation"], {"covered": True, "readings": [2.004, 2.011, 1.998]})
        self.assertFalse(server["positions"]["Remote"]["covered"])
        self.assertIsNone(report.build_dataset([str(write_inputs(self.tmp / "plain")[0])])["runs"][0]["spanProbe"])

    def test_the_calibration_entry_is_named_with_its_known_answer(self):
        dataset = report.build_dataset([str(self.src)])
        self.assertEqual(dataset["calibration"], {"CpuCalibration": {"msPerSec": 60.0, "baseline": "RemoteEvent"}})
        self.assertEqual({e["lib"]: e["kind"] for e in dataset["libraries"]}["CpuCalibration"], "Calibration")
        self.assertEqual(report.build_dataset([str(write_inputs(self.tmp / "plain")[0])])["calibration"], {})

@unittest.skipUnless(NODE, "node not installed")
class SpanPageTests(unittest.TestCase):
    """Check the page's span CPU standings and calibration text."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-span-page-"))
        cls.src = cls.tmp / "span.txt"
        cls.src.write_text(span_capture(), encoding="utf-8")
        cls.page = cls.tmp / "span.html"
        quiet_main([str(cls.src), "--out", str(cls.page), "--date", "2026-10-20"])
        cls.s = standings(cls.page)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text, *extra):
        src = self.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        page = self.tmp / (name + ".html")
        quiet_main([str(src), "--out", str(page), "--date", "2026-10-20", *extra])
        return page

    def test_the_cpu_standing_uses_the_span_summary(self):
        cpu = self.s["cats"]["CPU"]
        self.assertEqual(cpu["metrics"], ["SrvSpanCpuMsPerSec", "CliSpanCpuMsPerSec", "CliSpanFrameCostMs"])
        # Average server, client and frame cost ranks. Alpha gets (1 + 4 + 1) / 3 while
        # RemoteEvent ranks fifth throughout.
        self.assertEqual(positions(cpu), {"Alpha": 1, "Beta": 2, "Gamma": 3, "Signet Integrity": 4, "RemoteEvent": 5})
        s2c = [sid for sid in REAL if DIRECTION[sid] == "S2C"]
        c2s = [sid for sid in REAL if DIRECTION[sid] == "C2S"]
        self.assertEqual(self.s["metrics"]["SrvSpanCpuMsPerSec"]["scenarios"], s2c)
        self.assertEqual(self.s["metrics"]["CliSpanCpuMsPerSec"]["scenarios"], c2s)
        frame = self.s["metrics"]["CliSpanFrameCostMs"]
        # Signet's frame cap removes S7 for everyone.
        self.assertNotIn("Burst", frame["scenarios"])
        self.assertEqual(len(frame["scenarios"]), len(REAL) - 1)
        self.assertEqual(frame["excluded"], [])
        # Frame cost includes receipt and decoding, so it ranks in both directions.
        self.assertIn("MixedStrings", frame["scenarios"])
        # Show the reversed Heartbeat summary only for reference, even per scenario.
        why = lambda key: computed(self.page, f"C.rankWhy(M('{key}'), 'EntitiesMoving20')")
        for key in ("SrvCpuMsPerSec", "CliCpuMsPerSec", "CliFrameCostMs", "CliFrameCostPct"):
            self.assertTrue(why(key).startswith("shown, never ranked: the CPU summary from Stats.HeartbeatTime"), key)
        self.assertIsNone(why("CliSpanFrameCostPct"))
        # A library can flush outside the send call.
        self.assertTrue(why("SendUs").startswith("shown, never ranked: the time inside the send call"))

    def test_the_calibration_entry_is_never_ranked(self):
        self.assertNotIn("CpuCalibration", self.s["ranked"])
        for name, st in list(self.s["cats"].items()) + list(self.s["metrics"].items()) + [("overall", self.s["overall"])]:
            if not st:
                continue
            libs = [r["lib"] for r in st["rows"]] + [e["lib"] for e in st["excluded"]]
            self.assertNotIn("CpuCalibration", libs, name)
        self.assertNotIn("CpuCalibration", computed(self.page, "C.sceneRanks(M('SenderBytesPerMsg'), 'EntitiesMoving20').ranks"))
        self.assertIn("RemoteEvent", computed(self.page, "C.sceneRanks(M('SenderBytesPerMsg'), 'EntitiesMoving20').ranks"))
        out = rendered(self.page)
        self.assertIn("(the CPU calibration entry, not ranked)", out["explorer"])
        self.assertIn("CPU calibration entry. CpuCalibration is not a library: RemoteEvent with a fixed burn of 60 ms per "
                      "measured second", out["notes"])

    def test_the_known_answer_is_checked_against_the_noise(self):
        cpu = rendered(self.page)["cpu"]
        self.assertIn("Known answer: the CPU calibration entry", cpu)
        # Each side supplies seven scenarios.
        self.assertIn("Here 14 of 14 readings are within the noise.", cpu)
        self.assertIn("+60.0", cpu)
        # A span that sees 50 of 60 ms/s misses by more than the combined server floor
        # of 0.71.
        cpu = rendered(self.page_of("span-short", span_capture(burn=50.0)))["cpu"]
        self.assertIn("Here 0 of 14 readings are within the noise.", cpu)
        self.assertIn("9.3 beyond it", cpu)

    def test_the_span_calibration_and_the_stats_probe_are_shown(self):
        out = rendered(self.page)
        for sid, txt in out.items():
            self.assertNotIn("could not be drawn", txt or "", sid)
        cpu = out["cpu"]
        self.assertIn("The span CPU summary in S1@20", cpu)
        self.assertIn("Frame span calibration", cpu)
        self.assertIn("yes (2.00 / 2.01 / 2.00)", cpu)
        self.assertIn("The span reads task.wait resumptions and remote-event handlers outside it", cpu)
        self.assertIn("Stats probe (for reference)", cpu)
        self.assertIn("Stats.HeartbeatTime summary", cpu)
        self.assertIn("Outside the frame span.", out["notes"])
        self.assertNotIn("CPU summaries not ranked.", out["notes"])
        self.assertIn("Server CPU (Stats.HeartbeatTime summary)", out["explorer"])

    def test_partial_and_noisy_span_summaries_are_shown_never_ranked(self):
        why = "the frame span misses threads deferred twice"
        s = standings(self.page_of("span-partial", span_capture(partial={"Beta": (why, None)}, noisy={"Gamma"})))
        srv = s["metrics"]["SrvSpanCpuMsPerSec"]
        # Drop each affected server-to-client scenario for every entry.
        self.assertFalse(srv["measured"])
        texts = {r["text"] for r in srv["reasons"]}
        self.assertEqual(texts, {"partial: " + why, "noisy baseline: Span"})
        self.assertTrue(s["metrics"]["CliSpanCpuMsPerSec"]["measured"])
        self.assertEqual(s["cats"]["CPU"]["excluded"], [])
        # A noisy term enters the total as zero, so the total cannot rank either.
        s = standings(self.page_of("span-noisy", span_capture(noisy={"Gamma"})))
        srv = s["metrics"]["SrvSpanCpuMsPerSec"]
        self.assertFalse(srv["measured"])
        self.assertEqual({r["text"] for r in srv["reasons"]}, {"noisy baseline: Span"})
        # With partial summaries on both sides, frame cost alone can still rank CPU.
        everyone = {lib: (why, why) for lib in SPAN_SRV}
        s = standings(self.page_of("span-frame", span_capture(partial=everyone)))
        self.assertEqual([k for k in s["cats"]["CPU"]["metrics"] if s["metrics"][k]["measured"]], ["CliSpanFrameCostMs"])
        self.assertTrue(s["cats"]["CPU"]["measured"])
        # With all clients capped as well, leave CPU unranked and out of the overall
        # score. Do not substitute Heartbeat.
        s = standings(self.page_of("span-none", span_capture(partial=everyone, all_capped=True)))
        cpu = s["cats"]["CPU"]
        self.assertEqual((cpu["measured"], cpu["recorded"], cpu["rows"]), (False, True, []))
        self.assertEqual(s["overall"]["skipped"], ["CPU", "Security"]) # no security run
        frame = s["metrics"]["CliSpanFrameCostMs"]
        self.assertEqual((frame["measured"], frame["recorded"]), (False, True))
        # The calibration entry's pairs count here too.
        self.assertEqual(frame["reasons"], [{"text": "capped", "n": (len(SPAN_SRV) + 1) * len(REAL)}])

    def test_a_capped_frame_cost_is_recorded_not_unmeasured_in_the_notes(self):
        # The frame cap leaves both CPU metrics available. Describe frame cost as
        # recorded and capped wherever the page explains the omission.
        notes = rendered(self.page_of("span-capped", span_capture(all_capped=True)))["notes"]
        self.assertIn("CPU without client frame cost. Recorded, not ranked in this run: client frame cost capped in", notes)
        self.assertIn("The CPU standing uses server CPU and client CPU only.", notes)
        self.assertNotIn("Not measured in this run, so the CPU standing", notes)

    def test_a_previous_run_without_the_span_summary_has_no_cpu_rings(self):
        prev = self.tmp / "prev-cpu.txt"
        prev.write_text(cpu_capture(), encoding="utf-8")
        page = self.page_of("span-vs-cpu", span_capture(), "--previous", str(prev), "--previous-date", "2026-10-18")
        s = standings(page)
        self.assertFalse(s["prevCats"]["CPU"]["measured"])
        self.assertTrue(s["prevCats"]["Bandwidth"]["measured"])
        self.assertIn("has no CPU data, so there are no rings", rendered(page)["cpu"])


# Two identical Studio runs that reverse Blink and Signet's CPU order: the recorded ms/s
# and their floors of three standard errors, to check ties. Combine floors as
# sqrt(a² + b²).

REHEARSALS = {
    "first": {"EntitiesMoving20": {"Signet": (2.25, 4.79), "Blink": (4.90, 16.88), "RemoteEvent": (5.02, 6.00)},
              "EntitiesMoving60": {"Blink": (1.65, 7.99), "Signet": (6.02, 20.14), "RemoteEvent": (13.96, 7.22)},
              "Burst": {"Signet": (1.29, 5.25), "Blink": (2.05, 6.40), "RemoteEvent": (3.03, 7.73)}},
    "second": {"EntitiesMoving20": {"Signet": (0.69, 51.64), "Blink": (0.74, 30.97), "RemoteEvent": (4.07, 42.63)},
               "EntitiesMoving60": {"Signet": (1.36, 24.21), "Blink": (1.79, 53.46), "RemoteEvent": (20.52, 34.30)},
               "Burst": {"Blink": (1.51, 3.82), "RemoteEvent": (1.56, 2.79), "Signet": (10.84, 15.28)}},
}
TIE_TEMPLATE = {"Signet": "Signet", "Blink": "Beta", "RemoteEvent": "Alpha", "Zeta": "Gamma"}


def tie_capture(cells: dict, frame: dict | None = None, run_id="tie-run") -> str:
    """Build a capture from readings by scenario and library. Each cell gives ms/s and
    an optional floor for the sending side. Each frame entry supplies frame cost in ms
    and its floor on the clients' SpanCpu records. Without one, cap all clients.
    """
    lines = [line(run_record(run_id, dict(CONFIG)))]
    scens = list(dict.fromkeys(list(cells) + list(frame or {})))
    libs = list(dict.fromkeys(lib for s in scens for lib in list(cells.get(s, {})) + list((frame or {}).get(s, {}))))
    for lib in libs:
        tpl = TIE_TEMPLATE[lib]
        kind, version = {"Signet": ("Signet", "0.1.0 Integrity")}.get(lib, ("Library", "1.0"))
        for scen in scens:
            summary = {"CliSpanFrameCapped": 2}
            v = cells.get(scen, {}).get(lib)
            if v is not None:
                realm = "Srv" if DIRECTION[scen] == "S2C" else "Cli"
                summary[realm + "SpanCpuMsPerSec"] = v[0]
                summary[realm + "SpanCpuSpanMsPerSec"] = v[0]
                if v[1] is not None:
                    summary[realm + "SpanCpuNoiseMsPerSec"] = v[1]
            fc = (frame or {}).get(scen, {}).get(lib)
            if fc is not None:
                summary.update(CliSpanFrameCapped=0, CliSpanFrameCostMs=fc[0], CliSpanFrameCostPct=fc[0] / (1000 / 60) * 100)
            rec = result(tpl, kind, version, scen, run_id, summary=summary)
            rec["Lib"] = rec["Summary"]["Lib"] = lib
            if fc is not None:
                for c in rec["Clients"]:
                    c["SpanCpu"] = {"MsPerSec": 1.0, "FrameCostMs": fc[0], "FrameCostPct": fc[0] / (1000 / 60) * 100,
                                    **({"FrameCostNoiseMs": fc[1]} if fc[1] is not None else {})}
            lines.append(line(rec))
    lines.append(line({"Type": "Done", "RunId": run_id}))
    return "\n".join(lines) + "\n"


# Use ordinary competition ranks as the reference when the capture has no floors.
PLAIN_COMPETITION = r"""
function plainCompetition(entries, lower, tol, rel) {
  const r3 = (v) => Math.round(v * 1000) / 1000;
  const t = (tol || 0) + 1e-9;
  const lt = rel > 0 ? Math.log(1 + rel) + 1e-9 : 0;
  const vals = entries.map((e) => r3(e.v));
  const logs = vals.map((x) => Math.log(Math.max(x, 0)));
  const tiers = entries.map((e) => e.tier || 0);
  const out = {};
  entries.forEach((e, i) => {
    let better = 0;
    vals.forEach((x, j) => {
      if (tiers[j] !== tiers[i]) { if (tiers[j] < tiers[i]) better++; return; }
      if (lt ? (lower ? logs[j] < logs[i] - lt : logs[j] > logs[i] + lt) : (lower ? x < vals[i] - t : x > vals[i] + t)) better++;
    });
    out[e.lib] = 1 + better;
  });
  return out;
}
"""

# A fixed seed and a coarse grid give repeatable ties, missing floors and two loss
# tiers. Return the first violation. Better entries must outrank worse ones and equal
# values in a tier must tie. For distinct values with floors, count significantly better
# entries. Without floors check ordinary ranks including tolerances. Compare each
# reported tie with the pair ranked alone, including exact boundaries.
PROPERTIES = "(() => {" + PLAIN_COMPETITION + r"""
  let seed = 20261019;
  const rnd = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
  const hyp = (a, b) => Math.sqrt(a * a + b * b);
  for (let round = 0; round < 400; round++) {
    const n = 2 + Math.floor(rnd() * 9);
    const lower = rnd() < 0.8;
    const floorsFor = round % 4;  // 0: every entry, 1: some, 2: none, 3: every entry, distinct values
    const es = [];
    for (let i = 0; i < n; i++) {
      const v = floorsFor === 3 ? rnd() * 20 : Math.round(rnd() * 8) / 2;
      const f = floorsFor === 2 || (floorsFor === 1 && rnd() < 0.4) ? undefined : Math.round(rnd() * 6) / 2;
      es.push({ lib: 'L' + i, v, f, tier: rnd() < 0.15 ? 2 : 0 });
    }
    const rk = RC.competition(es, lower, 0, 0);
    const r3 = (v) => Math.round(v * 1000) / 1000;  // values compare at 3 decimals
    const direct = (j, i) => {
      const a = es[j], b = es[i];
      if ((a.tier || 0) !== (b.tier || 0)) return (a.tier || 0) < (b.tier || 0);
      const band = (a.f === undefined || b.f === undefined ? 0 : hyp(a.f, b.f)) + 1e-9;
      return lower ? r3(a.v) < r3(b.v) - band : r3(a.v) > r3(b.v) + band;
    };
    for (let j = 0; j < n; j++) for (let i = 0; i < n; i++) {
      if (i === j) continue;
      if (direct(j, i) && !(rk.get(es[j].lib) < rk.get(es[i].lib))) return 'a: ' + JSON.stringify(es) + ' ' + j + '>' + i;
      if (r3(es[i].v) === r3(es[j].v) && (es[i].tier || 0) === (es[j].tier || 0) && rk.get(es[i].lib) !== rk.get(es[j].lib)) return 'b: ' + JSON.stringify(es);
      if (j < i && (es[i].tier || 0) === (es[j].tier || 0) && es[i].f !== undefined && es[j].f !== undefined) {
        const alone = RC.competition([es[j], es[i]], lower, 0, 0);
        if ((RC.noiseTies([es[j], es[i]]).ties === 1) !== (alone.get(es[j].lib) === alone.get(es[i].lib))) return 'e: ' + JSON.stringify([es[j], es[i]]);
      }
    }
    if (floorsFor === 3) for (let i = 0; i < n; i++) {
      const want = 1 + es.filter((_, j) => j !== i && direct(j, i)).length;
      if (rk.get(es[i].lib) !== want) return 'c: ' + JSON.stringify(es);
    }
    if (floorsFor === 2) {
      for (const [tol, rel] of [[0, 0], [1.5, 0], [0, 0.2]]) {
        const want = plainCompetition(es, lower, tol, rel);
        const got = RC.competition(es, lower, tol, rel);
        if (es.some((e) => want[e.lib] !== got.get(e.lib))) return 'd: ' + JSON.stringify(es) + ' tol ' + tol + ' rel ' + rel;
      }
    }
  }
  return null;
})()
"""


class TieDataTests(unittest.TestCase):
    """Recover the frame cost floor from client records because Summary lacks it."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-tie-"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_frame_cost_floor_is_the_largest_counted_clients(self):
        rec = {"Clients": [{"SpanCpu": {"FrameCostMs": 0.1, "FrameCostNoiseMs": 0.02}},
                           {"SpanCpu": {"FrameCostMs": 0.2, "FrameCostNoiseMs": 0.05}},
                           {"SpanCpu": {"Capped": 60, "FrameCostNoiseMs": 0.9}},
                           {"SpanCpu": {"Throttled": True, "FrameCostMs": 0.3, "FrameCostNoiseMs": 0.8}}, {"Cpu": {}}]}
        self.assertEqual(report.span_frame_floor(rec), 0.05)
        self.assertIsNone(report.span_frame_floor({"Clients": [{"SpanCpu": {"Capped": 60, "FrameCostNoiseMs": 0.9}}]}))
        self.assertIsNone(report.span_frame_floor({}))
        path = self.tmp / "frame.txt"
        path.write_text(tie_capture({}, frame={"SmallEvents": {"Signet": (0.1, 0.02), "Blink": (0.2, None)}}), encoding="utf-8")
        rows = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(path)])["rows"]}
        self.assertEqual(rows[("Signet Integrity", "SmallEvents")]["CliSpanFrameCostNoiseMs"], 0.02)
        self.assertNotIn("CliSpanFrameCostNoiseMs", rows[("Blink", "SmallEvents")])
        # Without frame cost a capped pair has no floor.
        self.assertFalse(any("CliSpanFrameCostNoiseMs" in r for r in report.build_dataset([str(write_inputs(self.tmp / "plain")[0])])["rows"]))


@unittest.skipUnless(NODE, "node not installed")
class TiePageTests(unittest.TestCase):
    """Check the page's ranks and tie counts within measurement noise."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-tie-page-"))
        cls.pages = {}
        for name, cells in REHEARSALS.items():
            src = cls.tmp / (name + ".txt")
            src.write_text(tie_capture(cells, run_id="rehearsal-" + name), encoding="utf-8")
            cls.pages[name] = cls.tmp / (name + ".html")
            quiet_main([str(src), "--out", str(cls.pages[name]), "--date", "2026-10-19"])

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text):
        src = self.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        page = self.tmp / (name + ".html")
        quiet_main([str(src), "--out", str(page), "--date", "2026-10-20"])
        return page

    def ranks(self, page, key, sid):
        return computed(page, "C.sceneRanks(M('" + key + "'), '" + sid + "').ranks")

    def test_competition_ties_within_the_floors(self):
        page = self.pages["first"]

        def e(lib, v, f=None, tier=0):
            return {"lib": lib, "v": v, **({"f": f} if f is not None else {}), "tier": tier}

        def as_obj(es, lower=True):
            return dict(evaluate(page, "[...RC.competition(" + json.dumps(es) + ", " + json.dumps(lower) + ", 0, 0)]"))
        # A gap of 1.4 fits inside the combined floor of sqrt(2).
        self.assertEqual(as_obj([e("A", 1, 1), e("B", 2, 1), e("C", 2.4, 1)]), {"A": 1, "B": 1, "C": 1})
        # The limit is inclusive. Floors of 3 and 4 tie a gap of exactly 5.
        self.assertEqual(as_obj([e("A", 0, 3), e("B", 5, 4)]), {"A": 1, "B": 1})
        self.assertEqual(as_obj([e("A", 0, 3), e("B", 5.001, 4)]), {"A": 1, "B": 2})
        # A gap of 1.6 distinguishes sqrt(2) from the sum of two unit floors.
        self.assertEqual(as_obj([e("A", 0, 1), e("B", 1.6, 1)]), {"A": 1, "B": 2})
        # A gap of 2 exceeds 0.71 in either direction.
        self.assertEqual(as_obj([e("A", 1, 0.5), e("B", 3, 0.5)]), {"A": 1, "B": 2})
        self.assertEqual(as_obj([e("A", 1, 0.5), e("B", 3, 0.5)], lower=False), {"A": 2, "B": 1})
        # Ties need not be transitive. Only A beats C when both adjacent gaps are 1.2
        # but the full gap is 2.4.
        self.assertEqual(as_obj([e("A", 0, 1), e("B", 1.2, 1), e("C", 2.4, 1)]), {"A": 1, "B": 1, "C": 2})
        # If either floor is absent, compare readings rounded to three decimals.
        self.assertEqual(as_obj([e("A", 1), e("B", 1.0004), e("C", 1.2)]), {"A": 1, "B": 1, "C": 3})
        self.assertEqual(as_obj([e("A", 1, 5), e("B", 2)]), {"A": 1, "B": 2})
        # Equal values share a rank regardless of their floors.
        self.assertEqual(as_obj([e("A", 0, 0), e("B", 5, 0), e("C", 5, 10)]), {"A": 1, "B": 2, "C": 2})
        # A ties C alone but shares B's value. Since C beats B, the equal ranks can
        # differ from a direct count of better entries.
        self.assertEqual(as_obj([e("A", 5, 10), e("B", 5, 0.1), e("C", 4, 0.1)]), {"A": 2, "B": 2, "C": 1})
        # J has no floor and beats I. I must count every entry J counts.
        self.assertEqual(as_obj([e("K1", 0, 10), e("K2", 0, 10), e("J", 1), e("I", 2, 10)]), {"K1": 1, "K2": 1, "J": 3, "I": 4})
        # Loss tiers take precedence.
        self.assertEqual(as_obj([e("A", 5, 10), e("B", 0, 10, tier=2)]), {"A": 1, "B": 2})
        self.assertEqual(evaluate(page, "RC.noiseTies(" + json.dumps([e("A", 0, 1), e("B", 1.2, 1), e("C", 2.4, 1), e("D", 9)]) + ")"),
                         {"pairs": 3, "ties": 2})

        def ties(es):
            return evaluate(page, "RC.noiseTies(" + json.dumps(es) + ")")
        # The tie count and ranks must agree at the inclusive boundary, including the
        # 1e-9 allowance for rounding.
        self.assertEqual(ties([e("A", 0, 3), e("B", 5, 4)]), {"pairs": 1, "ties": 1})
        self.assertEqual(ties([e("A", 0, 3), e("B", 5.001, 4)]), {"pairs": 1, "ties": 0})
        self.assertEqual(ties([e("A", 0, 0), e("B", 5, 5 - 1e-9)]), {"pairs": 1, "ties": 1})
        self.assertEqual(as_obj([e("A", 0, 0), e("B", 5, 5 - 1e-9)]), {"A": 1, "B": 1})
        # Entries in different loss tiers cannot tie through noise.
        self.assertEqual(ties([e("A", 0, 1), e("B", 0.5, 1, tier=2), e("C", 0.2, 1)]), {"pairs": 1, "ties": 1})
        self.assertIsNone(evaluate(page, PROPERTIES))

    def test_without_floors_the_rehearsals_rank_by_value(self):
        # The same readings without floors reverse Signet and Blink between the two.
        bare = {name: {s: {lib: (v, None) for lib, (v, _) in row.items()} for s, row in cells.items()}
                for name, cells in REHEARSALS.items()}
        first, second = (standings(self.page_of("bare-" + name, tie_capture(bare[name])))["cats"]["CPU"] for name in ("first", "second"))
        self.assertEqual({r["lib"]: (r["position"], r["score"]) for r in first["rows"]},
                         {"Signet Integrity": (1, 1.25), "Blink": (2, 1.75), "RemoteEvent": (3, 3.0)})
        self.assertEqual({r["lib"]: (r["position"], r["score"]) for r in second["rows"]},
                         {"Blink": (1, 1.5), "Signet Integrity": (2, 2.0), "RemoteEvent": (3, 2.5)})

    def test_the_flip_between_the_rehearsals_disappears(self):
        first = standings(self.pages["first"])["cats"]["CPU"]
        second = standings(self.pages["second"])["cats"]["CPU"]
        self.assertEqual(first["metrics"], ["SrvSpanCpuMsPerSec", "CliSpanCpuMsPerSec", "CliSpanFrameCostMs"])
        a = {r["lib"]: r["position"] for r in first["rows"]}
        b = {r["lib"]: r["position"] for r in second["rows"]}
        self.assertEqual(a, {"Signet Integrity": 1, "Blink": 1, "RemoteEvent": 3})
        self.assertEqual(b, {"Signet Integrity": 1, "Blink": 1, "RemoteEvent": 1})
        for x in a:
            for y in a:
                self.assertFalse(a[x] < a[y] and b[x] > b[y], (x, y)) # no reversed pair
        # In S1@60 Signet ties both neighbours. Blink beats RemoteEvent by 12.3 against
        # a combined floor of 10.8.
        self.assertEqual(self.ranks(self.pages["first"], "SrvSpanCpuMsPerSec", "EntitiesMoving60"),
                         {"Blink": 1, "Signet Integrity": 1, "RemoteEvent": 2})
        cpu = rendered(self.pages["second"])["cpu"]
        self.assertIn("Ties within noise: two libraries tie in a scenario when their values are at most their noise floors "
                      "combined apart (sqrt(a² + b²) of each one’s 3-standard-error floor, the known answer’s test); 6 of 6 pairs "
                      "of libraries tie here", cpu)
        self.assertIn("For server CPU and client CPU, better means lower by more than the two libraries’ noise floors combined.", cpu)
        self.assertIn("Most libraries tie within the noise: in the scenarios ranked, 9 of 9 pairs of libraries are within "
                      "their noise floors combined, and 3 of 3 libraries share their position with another.", cpu)
        out = rendered(self.pages["first"])
        # Blink and Signet share first and RemoteEvent ranks third. Two of three entries
        # share a place.
        self.assertIn("Most libraries tie within the noise: in the scenarios ranked, 8 of 9 pairs of libraries are within "
                      "their noise floors combined, and 2 of 3 libraries share their position with another.", out["cpu"])
        self.assertIn("Server CPU: ties within noise (the two libraries’ noise floors combined: 5 of 6 pairs tie)", out["notes"])
        self.assertIn("Most libraries tie within the noise.", out["sec-tiles"])

    def test_the_most_tie_note_follows_the_view(self):
        # Changing the chart view must also change which ties the note counts.
        page = self.pages["first"]
        client = rendered(page, [["cpu", "View", "Client CPU"]])["cpu"]
        self.assertIn("Most libraries tie within the noise: in the scenarios ranked for client CPU, 3 of 3 pairs of libraries "
                      "are within their noise floors combined, and 3 of 3 libraries share their position with another.", client)
        self.assertNotIn("8 of 9 pairs", client)
        # All server readings tie in S1@20. In S1@60 the ranks are 1, 1 and 2.
        server = rendered(page, [["cpu", "View", "Server CPU"]])["cpu"]
        self.assertIn("Most libraries tie within the noise: in the scenarios ranked for server CPU, 5 of 6 pairs of libraries "
                      "are within their noise floors combined, and 2 of 3 libraries share their position with another.", server)
        back = rendered(page, [["cpu", "View", "Client CPU"], ["cpu", "View", "CPU score"]])["cpu"]
        self.assertIn("in the scenarios ranked, 8 of 9 pairs", back)
        # Explain ties beside the explorer's scale.
        explorer = rendered(page, [["explorer", "Metric", "Server CPU"]])["explorer"]
        self.assertIn("Ranked among the libraries that passed the payload check; values within the two libraries’ noise "
                      "floors combined tie (3 of 3 pairs here), and a rank is 1 + the libraries significantly better.", explorer)

    def test_the_most_tie_note_needs_more_than_half(self):
        # One server pair and two client pairs tie. Three of six is exactly half, short
        # of a majority.
        cells = {"EntitiesMoving20": {"Signet": (1.0, 0.5), "Blink": (1.5, 0.5), "RemoteEvent": (9.0, 0.5)},
                 "Burst": {"Signet": (1.0, 0.5), "Blink": (1.5, 0.5), "RemoteEvent": (2.0, 0.5)}}
        page = self.page_of("tie-half", tie_capture(cells))
        out = rendered(page)
        self.assertIn("Server CPU: ties within noise (the two libraries’ noise floors combined: 1 of 3 pairs tie)", out["notes"])
        self.assertIn("Client CPU: ties within noise (the two libraries’ noise floors combined: 2 of 3 pairs tie)", out["notes"])
        self.assertNotIn("Most libraries tie", out["cpu"])
        self.assertNotIn("Most libraries tie", out["sec-tiles"])
        # Two of three is a majority in the client view.
        self.assertIn("in the scenarios ranked for client CPU, 2 of 3 pairs", rendered(page, [["cpu", "View", "Client CPU"]])["cpu"])

    def test_a_significantly_better_entry_and_missing_floors(self):
        cells = {"EntitiesMoving20": {"Signet": (1.0, 0.5), "Blink": (1.5, 0.5), "RemoteEvent": (9.0, 0.5)},
                 "Booleans": {"Signet": (1.0, 0.5), "Blink": (1.5, 0.5), "RemoteEvent": (9.0, 0.5)}}
        page = self.page_of("tie-better", tie_capture(cells))
        cpu = standings(page)["cats"]["CPU"]
        self.assertEqual(positions(cpu), {"Signet Integrity": 1, "Blink": 1, "RemoteEvent": 3})
        self.assertNotIn("Most libraries tie", rendered(page)["cpu"]) # one tie in three
        # Without recorded floors, compare by value.
        bare = {s: {lib: (v, None) for lib, (v, _) in row.items()} for s, row in cells.items()}
        page = self.page_of("tie-bare", tie_capture(bare))
        cpu = standings(page)["cats"]["CPU"]
        self.assertEqual(positions(cpu), {"Signet Integrity": 1, "Blink": 2, "RemoteEvent": 3})
        cpu = rendered(page)["cpu"]
        self.assertIn("no library states a floor here, so values rank as recorded", cpu)
        self.assertNotIn("better means lower by more than", cpu)
        # Only pairs involving the missing floor compare by value.
        some = {s: dict(row, Blink=(row["Blink"][0], None)) for s, row in cells.items()}
        ranks = self.ranks(self.page_of("tie-some", tie_capture(some)), "SrvSpanCpuMsPerSec", "EntitiesMoving20")
        self.assertEqual(ranks, {"Signet Integrity": 1, "Blink": 2, "RemoteEvent": 3})

    def test_the_client_frame_cost_ties_within_its_floor(self):
        frame = {sid: {"Signet": (0.10, 0.02), "Blink": (0.12, 0.02), "RemoteEvent": (0.30, 0.02)} for sid in ("SmallEvents", "Booleans")}
        page = self.page_of("tie-frame", tie_capture({}, frame=frame))
        st = standings(page)["metrics"]["CliSpanFrameCostMs"]
        self.assertEqual(st["scenarios"], ["SmallEvents", "Booleans"])
        self.assertEqual({r["lib"]: r["ranks"]["SmallEvents"] for r in st["rows"]}, {"Signet Integrity": 1, "Blink": 1, "RemoteEvent": 3})
        bare = {sid: {lib: (v, None) for lib, (v, _) in row.items()} for sid, row in frame.items()}
        st = standings(self.page_of("tie-frame-bare", tie_capture({}, frame=bare)))["metrics"]["CliSpanFrameCostMs"]
        self.assertEqual({r["lib"]: r["ranks"]["SmallEvents"] for r in st["rows"]}, {"Signet Integrity": 1, "Blink": 2, "RemoteEvent": 3})


# Orchestrator Guard.EndBatch records stalls. Delta stalls S10 before S11 and S9, then X4
# before X5 on the security server. StallTest is an instrument.

STALL_INFO = {"Lib": "Delta", "Scenario": "InstanceRefs", "Phase": "Measure", "FrameS": 10.008, "LongFrames": 6,
              "LongSeconds": 60.05, "Rule": {"Frame": 2, "Hold": 60, "Frames": 3}, "NotRunLibs": []}


def stall_capture() -> str:
    def stall(rec, where, kind):
        note = (f"stalled the server (frame 10.0 s) in {where}" if kind == "stalled"
                else f"not run: stalled the server in {where}")
        out = {k: rec[k] for k in ("Type", "Round", "Lib", "Version", "Kind", "Scenario", "Label", "Direction", "Supported",
                                   "Players", "RelaxLimits", "Studio", "RunId", "RunInfo") if k in rec}
        out["Summary"] = {"Lib": rec["Lib"], "Round": 1, "Invalid": True, "Stalled": kind, "Note": note}
        if kind == "stalled":
            out["Stalled"] = dict(STALL_INFO, Scenario=where)
        else:
            out.update(NotRun="stalled the server", StalledIn=where)
        return out
    lines = []
    for text in synthetic_capture().splitlines():
        rec = json.loads(text.split(collect.PREFIX, 1)[1].rsplit("  -  ", 1)[0])
        if rec.get("Lib") == "Delta" and rec.get("Type") == "Result":
            scen = rec["Scenario"]
            if scen == "InstanceRefs":
                rec = stall(rec, "InstanceRefs", "stalled")
            elif scen in ("ManyEvents", "LargePayload"):
                rec = stall(rec, "InstanceRefs", "not run")
            elif scen == "OversizedCalls":
                rec = stall(rec, "OversizedCalls", "stalled")
            elif scen == "NestedBombs":
                rec = stall(rec, "OversizedCalls", "not run")
        if rec.get("Type") == "Done" and rec.get("RunId") == "main-run":
            lines.append(line({"Type": "Setup", "Lib": "StallTest", "Version": "RemoteEvent + server stall", "Kind": "StallTest",
                               "StallTest": True, "RunId": "main-run"}))
            entry = result("Delta", "StallTest", "RemoteEvent + server stall", "EntitiesMoving20", "main-run")
            entry["Lib"] = entry["Summary"]["Lib"] = "StallTest"
            entry["StallTest"] = entry["Summary"]["StallTest"] = True
            lines.append(line(entry))
            lines.append(line({"Type": "EndedEarly", "RunId": "main-run",
                               "Reason": "Delta stalled the server (frame 10.0 s) in InstanceRefs"}))
            rec = dict(rec, EndedEarly="Delta stalled the server (frame 10.0 s) in InstanceRefs", Stalled=STALL_INFO)
        lines.append(line(rec))
    return "\n".join(lines) + "\n"


class StallDataTests(unittest.TestCase):
    """Keep reasons for stalled and unrun pairs so neither can pass as a good result."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-stall-"))
        cls.src = cls.tmp / "stall.txt"
        cls.src.write_text(stall_capture(), encoding="utf-8")
        cls.ds = report.build_dataset([str(cls.src)])

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_stalled_and_unrun_pairs_are_failures_with_their_reason(self):
        rows = {(r["lib"], r["scen"]): r for r in self.ds["rows"]}
        s10, s9, s11 = rows[("Delta", "InstanceRefs")], rows[("Delta", "LargePayload")], rows[("Delta", "ManyEvents")]
        self.assertEqual((s10["status"], s10["stall"], s10["stallNote"]),
                         ("failed", "stalled", "stalled the server (frame 10.0 s) in InstanceRefs"))
        for row in (s9, s11):
            self.assertEqual((row["status"], row["stall"], row["stallNote"]),
                             ("failed", "not run", "not run: stalled the server in InstanceRefs"))
            self.assertNotIn("LossPct", row)
        self.assertEqual(rows[("Delta", "EntitiesMoving20")]["status"], "ok")
        self.assertNotIn("stall", rows[("Delta", "EntitiesMoving20")])
        sec = {(r["lib"], r["scen"]): r for r in self.ds["security"]}
        self.assertEqual((sec[("Delta", "OversizedCalls")]["status"], sec[("Delta", "OversizedCalls")]["stall"]), ("failed", "stalled"))
        self.assertEqual(sec[("Delta", "NestedBombs")]["stall"], "not run")
        self.assertEqual(sec[("Delta", "MalformedCalls")]["status"], "ok")
        # Show the ending and keep StallTest out of the standings.
        self.assertEqual(self.ds["runs"][0]["endedEarly"], "Delta stalled the server (frame 10.0 s) in InstanceRefs")
        self.assertNotIn("truncated", self.ds["runs"][0])
        self.assertEqual(list(self.ds["instruments"]), ["StallTest"])
        # Match the loss and latency cells in collect.py.
        self.assertGreater(ReportDataTests.assert_same_as_collect_cli(self, self.src), 1000)
        self.assertGreater(ReportDataTests.assert_same_as_collect(self, [self.src]), 500)

@unittest.skipUnless(NODE, "node not installed")
class StallPageTests(unittest.TestCase):
    """Check how the page explains a run stopped by the stall guard."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-stall-page-"))
        cls.src = cls.tmp / "stall.txt"
        cls.src.write_text(stall_capture(), encoding="utf-8")
        cls.page = cls.tmp / "stall.html"
        quiet_main([str(cls.src), "--out", str(cls.page), "--date", "2026-10-20"])
        cls.s = standings(cls.page)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_a_stall_never_ranks_and_says_why(self):
        for sid in ("InstanceRefs", "LargePayload", "ManyEvents"):
            ranks = computed(self.page, f"C.sceneRanks(M('SenderBytesPerMsg'), '{sid}').ranks")
            self.assertNotIn("Delta", ranks, sid)
            self.assertIn("Alpha", ranks, sid)
        self.assertIn("Delta", self.s["ranked"]) # other pairs still rank
        self.assertNotIn("StallTest", self.s["ranked"])
        for name, st in list(self.s["cats"].items()) + list(self.s["metrics"].items()) + [("overall", self.s["overall"])]:
            if st:
                self.assertNotIn("StallTest", [r["lib"] for r in st["rows"]] + [e["lib"] for e in st["excluded"]], name)
        x4 = next(t for t in self.s["cats"]["Security"]["tests"] if t["id"] == "OversizedCalls")
        self.assertIn(["Delta", "stalled"], x4["unranked"])
        self.assertNotIn("Delta", [lib for lib, _ in x4["ranks"]])
        x5 = next(t for t in self.s["cats"]["Security"]["tests"] if t["id"] == "NestedBombs")
        self.assertIn(["Delta", "not run"], x5["unranked"])

    def test_the_page_shows_stalled_and_not_run(self):
        out = rendered(self.page, [["explorer", "Workloads", "S10"]])
        work, notes, explorer = out["workloads"], out["notes"], out["explorer"]
        self.assertIn("stalled the server (“stalled”: the stall guard ended the batch there)", work)
        self.assertIn("S10: stalled the server (frame 10.0 s) in InstanceRefs", work)
        self.assertIn("S9: not run: stalled the server in InstanceRefs", work)
        self.assertIn("3 libraries passed the payload check, 0 failed it, 1 stalled the server or did not run after a stall, "
                      "1 unsupported.", explorer)
        # Explain the missing point and label the check, loss and latency cells
        # consistently.
        self.assertIn("\nDelta\nstalled the server (frame 10.0 s) in InstanceRefs\n", explorer)
        self.assertIn("\nDeltaDynamic\nstalled\n", explorer)
        self.assertGreaterEqual(explorer.count("\nstalled\n"), 4)
        self.assertNotIn("failed check", explorer)
        self.assertIn("\nDeltaDynamic\nnot run\nstalled\nnot run\n", work) # S9 to S11
        self.assertIn("Stalled the server (2 pairs). Delta: stalled the server (frame 10.0 s) in InstanceRefs; Delta: stalled "
                      "the server (frame 10.0 s) in OversizedCalls.", notes)
        self.assertIn("not run after it: Delta in S9, S11, X5", notes)
        self.assertIn("Run 1 ended early. Delta stalled the server (frame 10.0 s) in InstanceRefs.", notes)
        self.assertIn("Bench instruments. StallTest is the stall-test entry (bench/src/Adapters/StallTest.luau)", notes)
        self.assertNotIn("Failed payload checks (4)", notes) # only S3 fails preflight
        self.assertIn("Failed payload checks (1). Delta in S3", notes)
        self.assertIn("(the stall-test entry, not ranked)", rendered(self.page)["explorer"])

    def test_a_run_without_a_stall_says_nothing_of_one(self):
        page = self.tmp / "calm.html"
        quiet_main([str(write_inputs(self.tmp / "calm")[0]), "--out", str(page), "--date", "2026-10-20"])
        out = rendered(page, [["explorer", "Workloads", "S10"]])
        text = "\n".join(v for v in out.values() if v)
        for word in ("not run after a stall", "Stalled the server", "stall guard", "Bench instruments", "ended early"):
            self.assertNotIn(word, text)
        self.assertIn("4 libraries passed the payload check, 0 failed it, 1 unsupported.", out["explorer"])


# A recovered server can continue without Beta after its S10 stall. Leave Beta's S11
# unrun and exclude Delta's S7 and X1 separately through Config.Exclude.

WENT_ON = [{"Lib": "Beta", "Where": "InstanceRefs", "RecoverS": 10.24, "Hook": "DropQueued"}]


def went_on_capture() -> str:
    lines = []
    for text in synthetic_capture().splitlines():
        rec = json.loads(text.split(collect.PREFIX, 1)[1].rsplit("  -  ", 1)[0])
        lib, scen, main = rec.get("Lib"), rec.get("Scenario"), rec.get("RunId") == "main-run"
        if rec.get("Type") == "Result" and lib == "Delta" and scen in ("Burst", "CraftedValues"):
            rec = {k: rec[k] for k in ("Type", "Round", "Lib", "Version", "Kind", "Scenario", "Label", "RunId") if k in rec}
            rec.update(Supported=False, Excluded=True)
        elif rec.get("Type") == "Result" and main and lib == "Beta" and scen in ("InstanceRefs", "ManyEvents"):
            stalled = scen == "InstanceRefs"
            note = "stalled the server (frame 10.0 s) in InstanceRefs" if stalled else "not run: stalled the server in InstanceRefs"
            rec = {k: rec[k] for k in ("Type", "Round", "Lib", "Version", "Kind", "Scenario", "Label", "Direction",
                                       "Supported", "RunId") if k in rec}
            rec["Summary"] = {"Lib": "Beta", "Round": 1, "Invalid": True, "Stalled": "stalled" if stalled else "not run",
                              "Note": note}
            rec["RunInfo"] = {"Stalls": WENT_ON}
            if stalled:
                rec["Stalled"] = dict(STALL_INFO, Lib="Beta", Guard="PreSimulation", Hook="DropQueued", Recovered=True,
                                      RecoverS=10.24)
                del rec["Stalled"]["NotRunLibs"]
            else:
                rec.update(NotRun="stalled the server", StalledIn="InstanceRefs")
        elif rec.get("Type") == "Result" and main and lib in ("Gamma", "Signet", "Delta"):
            rec["RunInfo"] = dict(rec.get("RunInfo") or {}, Stalls=WENT_ON)
        elif rec.get("Type") == "Done" and main:
            rec["Stalls"] = WENT_ON
        lines.append(line(rec))
    return "\n".join(lines) + "\n"


class WentOnDataTests(unittest.TestCase):
    """Distinguish pairs excluded by configuration from those skipped after a stall."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-went-on-"))
        cls.src = cls.tmp / "went-on.txt"
        cls.src.write_text(went_on_capture(), encoding="utf-8")
        cls.ds = report.build_dataset([str(cls.src)])

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_stall_and_what_was_measured_after_it(self):
        rows = {(r["lib"], r["scen"]): r for r in self.ds["rows"]}
        s10, s11 = rows[("Beta", "InstanceRefs")], rows[("Beta", "ManyEvents")]
        self.assertEqual((s10["status"], s10["stall"], s10.get("stallWentOn")), ("failed", "stalled", True))
        self.assertEqual((s11["status"], s11["stall"], s11.get("stallWentOn")), ("failed", "not run", True))
        self.assertNotIn("afterStall", s10)
        self.assertNotIn("afterStall", s11)
        for lib in ("Gamma", "Signet Integrity", "Delta"):
            row = rows[(lib, "EntitiesMoving20")]
            self.assertEqual((row["status"], row["afterStall"]), ("ok", "Beta in InstanceRefs"), lib)
        self.assertNotIn("afterStall", rows[("Alpha", "EntitiesMoving20")])
        self.assertNotIn("afterStall", rows[("Beta", "EntitiesMoving20")])
        run = self.ds["runs"][0]
        self.assertEqual(run["stalls"], [{"lib": "Beta", "where": "InstanceRefs", "recoverS": 10.24}])
        self.assertNotIn("endedEarly", run)
        self.assertNotIn("stalls", self.ds["runs"][1])
        self.assertGreater(ReportDataTests.assert_same_as_collect(self, [self.src]), 500)

    def test_excluded_pairs_are_unsupported_rows_marked_excluded(self):
        rows = {(r["lib"], r["scen"]): r for r in self.ds["rows"]}
        s7 = rows[("Delta", "Burst")]
        self.assertEqual((s7["status"], s7.get("excluded")), ("unsupported", True))
        self.assertNotIn("notAdapted", s7)
        self.assertNotIn("LossPct", s7)
        self.assertNotIn("excluded", rows[("Gamma", "InstanceRefs")]) # unsupported pair
        sec = {(r["lib"], r["scen"]): r for r in self.ds["security"]}
        self.assertEqual((sec[("Delta", "CraftedValues")]["status"], sec[("Delta", "CraftedValues")].get("excluded")),
                         ("unsupported", True))
        self.assertNotIn("excluded", sec[("Delta", "MalformedCalls")])

    def test_a_run_that_ended_or_never_stalled_carries_none_of_it(self):
        for capture in (write_inputs(self.tmp / "plain")[0], self.tmp / "stall.txt"):
            if capture.name == "stall.txt":
                capture.write_text(stall_capture(), encoding="utf-8")
            ds = report.build_dataset([str(capture)])
            for row in ds["rows"] + ds["security"]:
                self.assertFalse({"excluded", "afterStall", "stallWentOn"} & set(row), capture.name)
            self.assertFalse(any("stalls" in r for r in ds["runs"]), capture.name)


@unittest.skipUnless(NODE, "node not installed")
class WentOnPageTests(unittest.TestCase):
    """Check how the page explains recovery and exclusions."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-went-on-page-"))
        cls.src = cls.tmp / "went-on.txt"
        cls.src.write_text(went_on_capture(), encoding="utf-8")
        cls.page = cls.tmp / "went-on.html"
        quiet_main([str(cls.src), "--out", str(cls.page), "--date", "2026-11-11"])

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_notes_say_the_run_went_on_and_what_followed(self):
        notes = rendered(self.page)["notes"]
        self.assertIn("Stalled the server (1 pair). Beta: stalled the server (frame 10.0 s) in InstanceRefs.", notes)
        self.assertIn("went on without the library where the server recovered (below), and otherwise ended the batch there",
                      notes)
        self.assertIn("Run 1 went on after a stall. Beta stalled the server in InstanceRefs; the server recovered in "
                      "10.2 s.", notes)
        self.assertIn("its later tests read “not run”. Measured after a stall (", notes)
        self.assertIn("Gamma in S1", notes)
        self.assertNotIn("ended early", notes)
        self.assertIn("Excluded pairs (2). Delta in S7, X1. Config.Exclude left them out: never run, never ranked, not a "
                      "failure.", notes)
        self.assertIn("Unsupported pairs (1). Gamma in S10", notes)

    def test_an_excluded_pair_reads_excluded_and_never_ranks(self):
        out = rendered(self.page, [["explorer", "Core", "S7"]])
        self.assertIn("0 failed it, 0 unsupported, 1 excluded (Config.Exclude).", out["explorer"])
        self.assertIn("\nDeltaDynamic\nexcluded\n", out["explorer"])
        self.assertNotIn("Delta", computed(self.page, "C.sceneRanks(M('SenderBytesPerMsg'), 'Burst').ranks"))
        self.assertIn("Delta", computed(self.page, "C.sceneRanks(M('SenderBytesPerMsg'), 'EntitiesMoving20').ranks"))
        # A stall does not disqualify later measurements.
        self.assertIn("Gamma", computed(self.page, "C.sceneRanks(M('SenderBytesPerMsg'), 'EntitiesMoving20').ranks"))
        work = rendered(self.page, [["explorer", "Workloads", "S10"]])["workloads"]
        self.assertIn("the stall guard ended the batch there, or went on without the library", work)

    def test_a_batch_a_stall_ended_renders_as_before(self):
        src = self.tmp / "stall.txt"
        src.write_text(stall_capture(), encoding="utf-8")
        page = self.tmp / "stall.html"
        quiet_main([str(src), "--out", str(page), "--date", "2026-11-11"])
        out = rendered(page, [["explorer", "Workloads", "S10"]])
        text = "\n".join(v for v in out.values() if v)
        for word in ("went on", "xcluded", "Measured after a stall"):
            self.assertNotIn(word, text)
        self.assertIn("ended the batch there, since every later measurement would have run beside the stalling library",
                      out["notes"])
        self.assertIn("The libraries after it in that batch run in a resumed run (Config.StartAfter).", out["notes"])


@unittest.skipUnless(NODE, "node not installed")
class IdleWindowsPageTests(unittest.TestCase):
    """Check the notes against the recorded idle windows and the staggered sends."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-idle-page-"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page(self, name, text):
        src = self.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        out = self.tmp / (name + ".html")
        quiet_main([str(src), "--out", str(out), "--date", "2026-10-22"])
        return out

    @staticmethod
    def both_windows(text, runs=("main-run",), dithered="S3, S5 and S10"):
        recs = lines_of(text)
        for rec in recs:
            if rec.get("Type") == "Run" and rec.get("RunId") in runs:
                rec["ScheduleMethod"] = ("... a dithered phase (" + dithered + " client -> server) moves slot k ... "
                                         "(Shared/Schedule)")
            if rec.get("Type") == "Result" and rec.get("RunId") in runs and (rec.get("Server") or {}).get("Net"):
                for net in [rec["Server"]["Net"]] + [c["Net"] for c in rec.get("Clients") or []]:
                    net.update(IdleSendKBps=0.45, IdleRecvKBps=0.4, IdleSendSd=0.06, IdleRecvSd=0.05, QuietSendKBps=0.4,
                               QuietRecvKBps=0.4, QuietSendSd=0.05, QuietRecvSd=0.05, QuietSeconds=1.0)
        return capture_text(recs)

    def test_both_notes_only_where_recorded(self):
        without_page = self.page("without", synthetic_capture())
        with_page = self.page("with", self.both_windows(synthetic_capture()))
        without, notes = rendered(without_page)["notes"], rendered(with_page)["notes"]
        for word in ("Idle network level.", "Client-to-server send phase."):
            self.assertNotIn(word, without)
            self.assertIn(word, notes)
        self.assertIn("net of the mean of two idle windows, the one before the pair and the Quiet window after it", notes)
        self.assertNotIn("recorded no network reads", notes)
        self.assertIn("In S3, S5 and S10 each client’s sends are dithered over one server frame (the same sequence for "
                      "every library; run 1)", notes) # no security schedule
        # The notes must leave the recorded figures and standings unchanged.
        a, b = standings(without_page), standings(with_page)
        for cat in ("Bandwidth", "Latency", "Security"):
            self.assertEqual(positions(a["cats"][cat]), positions(b["cats"][cat]), cat)
        self.assertEqual(positions(a["overall"]), positions(b["overall"]))

    def test_the_note_names_the_scenarios_the_run_dithered(self):
        new = self.page("s7", self.both_windows(synthetic_capture(), dithered="S3, S5, S7 and S10"))
        self.assertIn("In S3, S5, S7 and S10 each client’s sends are dithered over one server frame (the same sequence "
                      "for every library; run 1)", rendered(new)["notes"])
        self.assertEqual(report.dither_of("a dithered phase (S3, S5,  S7 and S10 client -> server) moves"),
                         "S3, S5, S7 and S10")
        self.assertIsNone(report.dither_of(None))
        self.assertIsNone(report.dither_of("a rate-based phase of D s at r sends/s"))

    def test_a_pair_without_its_quiet_window_sets_the_rule_of_its_scenario(self):
        recs = lines_of(self.both_windows(synthetic_capture()))
        for rec in recs:
            if rec.get("Type") == "Result" and rec.get("Lib") == "Alpha" and rec.get("Scenario") == "Booleans":
                for net in [rec["Server"]["Net"]] + [c["Net"] for c in rec["Clients"]]:
                    for k in [k for k in net if k.startswith(("Idle", "Quiet"))]:
                        del net[k]
        notes = rendered(self.page("mixed", capture_text(recs)))["notes"]
        # Use only the earlier idle window for every entry in the scenario.
        self.assertRegex(notes, r"One idle rule per scenario\. .* In S4[^(]*\(\d+ entries\) some entries lacked a valid "
                                r"window after the pair, so every entry there is net of the window before it alone\.")

    def test_a_side_without_both_windows_is_named(self):
        # One client's wait outlasts Quiet. Name that client even though the other
        # client and the server have both windows.
        recs = lines_of(self.both_windows(synthetic_capture()))
        for rec in recs:
            if rec.get("Type") == "Result" and rec.get("Lib") == "Alpha" and rec.get("Scenario") == "SmallEvents":
                net = rec["Clients"][1]["Net"]
                for k in [k for k in net if k.startswith(("Idle", "Quiet"))]:
                    del net[k]
        notes = rendered(self.page("fallback", capture_text(recs)))["notes"]
        self.assertRegex(notes, r"so one busy idle window counts half \(\d+ pairs; 1 pair with a side whose own Quiet window "
                                r"recorded no network reads, so that side’s figures are net of the window before the pair "
                                r"alone: Alpha S3[^,;()]*\(client 2\)\)")



# Receive CPU ------------------------------------------------------------------

RECV_SRV = {"Alpha": 0.4, "Beta": 0.3, "Gamma": 0.2, "Signet": 0.1, "RemoteEvent": 0.5}
RECV_CLI = {"Alpha": 0.05, "Beta": 0.04, "Gamma": 0.03, "Signet": 0.02, "RemoteEvent": 0.06}


def recv_probe(realm: dict, complete=True) -> dict:
    """Build a SpanProbe with receive calibration."""
    out = dict(realm)
    out["Recv"] = {"NewestFirst": complete, "PerBatchUs": 2.04, "PerCallUs": 0.86, "ReadingsMs": [2.006, 2.005, 2.013],
                   "Covered": True, "Complete": complete, "Bursts": [1, 8], "OrderEvents": 64,
                   **({} if complete else {"Why": "remote-event connections fire oldest first: the begin listener cannot run first"})}
    return out


def recv_capture(partial=None, complete=True, floors=(0.04, 0.01), deliveries=60.0, burn_us=50.0, excess=None) -> str:
    """Add receive terms to the span capture without changing span totals. Supply
    partial reasons per side by library and scenario. Set calibration coverage with
    complete. The known excess over RemoteEvent is burn_us times deliveries divided by
    1,000 unless overridden.
    """
    partial = partial or {}
    out = []
    for rec in lines_of(span_capture()):
        if rec.get("Type") == "SpanProbe":
            rec["Server"] = recv_probe(rec["Server"], complete)
            rec["Clients"] = {k: recv_probe(v, complete) for k, v in rec["Clients"].items()}
        if rec.get("Type") == "Setup" and rec.get("Lib") == "CpuCalibration":
            rec["Version"] = f"RemoteEvent + 60 ms/s + {burn_us:g} us/delivery"
        if rec.get("Type") == "Result":
            lib, scen = rec["Lib"], rec["Scenario"]
            key = "RemoteEvent" if lib == "CpuCalibration" else lib
            if lib == "CpuCalibration":
                rec["Version"] = f"RemoteEvent + 60 ms/s + {burn_us:g} us/delivery"
            s = rec["Summary"]
            known = burn_us / 1000 * deliveries if excess is None else excess
            extra = known if lib == "CpuCalibration" else 0.0
            srv_why, cli_why = partial.get((lib, scen), (None, None))
            if not complete:
                srv_why = srv_why or "the receive calibration: remote-event connections fire oldest first"
                cli_why = cli_why or "the receive calibration: remote-event connections fire oldest first"
            srv, cli = RECV_SRV[key] + extra, RECV_CLI[key] + extra
            s.update(SrvRecvCpuMsPerSec=srv, SrvRecvCpuNoiseMsPerSec=floors[0], SrvRecvCpuDeliveriesPerSec=deliveries,
                     SrvRecvCpuOutside=0, CliRecvCpuMsPerSec=cli, CliRecvCpuNoiseMsPerSec=floors[1],
                     CliRecvCpuDeliveriesPerSec=deliveries, CliRecvCpuOutside=0)
            if srv_why:
                s["SrvRecvCpuPartial"] = srv_why
            if cli_why:
                s["CliRecvCpuPartial"] = cli_why
        out.append(rec)
    return capture_text(out)


class RecvDataTests(unittest.TestCase):
    """Check receive columns, notes and calibration against collect.py."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-recv-"))
        cls.src = cls.tmp / "recv.txt"
        cls.src.write_text(recv_capture(), encoding="utf-8")

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_receive_columns_and_notes_print_only_where_recorded(self):
        md = collect_cli_markdown(self.src, self.tmp / "md")
        self.assertIn("Server receive CPU ms/s", md)
        self.assertIn("Receive CPU ms/s = the span summary's receive term", md)
        self.assertIn("The receive span", md)
        self.assertIn("receive span: newest first, harness 2.04 us per batch + 0.86 us per call", md)
        without = self.tmp / "span.txt"
        without.write_text(span_capture(), encoding="utf-8")
        md = collect_cli_markdown(without, self.tmp / "md-span")
        for text in ("Server receive CPU ms/s", "Receive CPU ms/s =", "receive span:", "Receive known answer"):
            self.assertNotIn(text, md)

    def test_the_receive_known_answer(self):
        results = collect.build(collect.parse_lines([self.src.read_text(encoding="utf-8")]))[0]
        rows = collect.recv_known_answer(results)
        self.assertEqual({r["Realm"] for r in rows}, {"server", "clients"})
        for r in rows:
            self.assertAlmostEqual(r["Expected"], 3.0)
            self.assertAlmostEqual(r["Excess"], 3.0)
            self.assertAlmostEqual(r["Noise"], math.sqrt(2) * (0.04 if r["Realm"] == "server" else 0.01))
        self.assertEqual(collect.calibration_recv_us({"Version": "RemoteEvent + 60 ms/s + 50 us/delivery"}), 50.0)
        self.assertEqual(collect.calibration_recv_us({"Version": "RemoteEvent + 60 ms/s"}), 0.0)
        self.assertEqual(collect.calibration_ms_per_sec({"Version": "RemoteEvent + 60 ms/s + 50 us/delivery"}), 60.0)

    def test_one_clients_receive_term_as_the_summary_reads_it(self):
        fields = collect.span_client_fields({"MsPerSec": 2.0, "RecvMsPerSec": 0.5, "RecvNoiseMsPerSec": 0.1,
                                             "RecvPartial": "1 game deliveries ran outside", "RecvDeliveriesPerSec": 60,
                                             "DeliveriesOutside": 1})
        self.assertEqual((fields["CliRecvCpuMsPerSec"], fields["CliRecvCpuNoiseMsPerSec"], fields["CliRecvCpuOutside"]),
                         (0.5, 0.1, 1))
        self.assertEqual(fields["CliRecvCpuPartial"], "1 game deliveries ran outside")
        self.assertIsNone(collect.span_client_fields({"MsPerSec": 2.0})["CliRecvCpuMsPerSec"])

    def test_the_dataset_carries_the_receive_burn_and_calibration(self):
        dataset = report.build_dataset([str(self.src)])
        self.assertEqual(dataset["calibration"], {"CpuCalibration": {"msPerSec": 60.0, "baseline": "RemoteEvent", "recvUs": 50.0}})
        recv = dataset["runs"][0]["spanProbe"]["server"]["recv"]
        self.assertEqual((recv["complete"], recv["newestFirst"], recv["perBatchUs"], recv["perCallUs"]), (True, True, 2.04, 0.86))
        self.assertEqual(recv["readings"], [2.006, 2.005, 2.013])
        without = self.tmp / "span.txt"
        without.write_text(span_capture(), encoding="utf-8")
        self.assertNotIn("recv", report.build_dataset([str(without)])["runs"][0]["spanProbe"]["server"])


@unittest.skipUnless(NODE, "node not installed")
class RecvPageTests(unittest.TestCase):
    """Check that the page shows receive costs without ranking them."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-recv-page-"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text):
        src = self.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        page = self.tmp / (name + ".html")
        quiet_main([str(src), "--out", str(page), "--date", "2026-10-27"])
        return page

    def test_a_complete_receive_term_is_shown_and_never_ranked(self):
        # The engine decodes arguments outside the receive span and that work varies by
        # library. Rank a side's CPU only where it receives no game messages, regardless
        # of calibration.
        page = self.page_of("recv", recv_capture())
        s = standings(page)
        self.assertEqual(s["metrics"]["SrvSpanCpuMsPerSec"]["scenarios"], [sid for sid in REAL if DIRECTION[sid] == "S2C"])
        self.assertEqual(s["metrics"]["CliSpanCpuMsPerSec"]["scenarios"], [sid for sid in REAL if DIRECTION[sid] == "C2S"])
        self.assertTrue(computed(page, "C.rankWhy(M('SrvSpanCpuMsPerSec'), 'SmallEvents')").startswith("not ranked here: this realm receives game messages"))
        # Only the span summary supplies the total and its floor.
        self.assertAlmostEqual(computed(page, "RC.metricValue(C.cur.byScen.get('EntitiesMoving20').find((r) => r.lib === 'Alpha'), M('SrvSpanCpuMsPerSec'))"), 1.0)
        self.assertAlmostEqual(computed(page, "M('SrvSpanCpuMsPerSec').floor(C.cur.byScen.get('EntitiesMoving20').find((r) => r.lib === 'Alpha'))"), 0.5)
        for key in ("SrvRecvCpuMsPerSec", "CliRecvCpuMsPerSec"):
            self.assertIn("differs by library", computed(page, f"M('{key}').noRank"))
        # The same run without the receive term must rank the same.
        plain = standings(self.page_of("no-recv", span_capture()))
        for cat in ("CPU", "Bandwidth", "Latency"):
            self.assertEqual(positions(s["cats"][cat]), positions(plain["cats"][cat]), cat)
        self.assertEqual(positions(s["overall"]), positions(plain["overall"]))
        text = rendered(page)["cpu"].replace(" ", " ")
        self.assertIn("Known answer: the receive span", text)
        self.assertIn("own handlers. Here 14 of 14 readings are within the noise", text)
        self.assertIn("shown beside its total, never in it and never ranked", text)

    def test_a_pair_without_a_complete_receive_term_changes_no_standing(self):
        page = self.page_of("recv-partial", recv_capture(partial={("Beta", "SmallEvents"): ("2 game deliveries ran outside the receive span", None)}))
        s = standings(page)
        srv = s["metrics"]["SrvSpanCpuMsPerSec"]
        self.assertEqual(srv["scenarios"], [sid for sid in REAL if DIRECTION[sid] == "S2C"])
        self.assertIsNone(computed(page, "M('SrvSpanCpuMsPerSec').unranked(C.cur.byScen.get('SmallEvents').find((r) => r.lib === 'Beta'))"))
        self.assertEqual(positions(s["cats"]["CPU"]), positions(standings(self.page_of("recv-full", recv_capture()))["cats"]["CPU"]))

    def test_without_a_complete_receive_calibration_the_rule_is_the_same(self):
        page = self.page_of("recv-none", recv_capture(complete=False))
        s = standings(page)
        self.assertEqual(s["metrics"]["SrvSpanCpuMsPerSec"]["scenarios"], [sid for sid in REAL if DIRECTION[sid] == "S2C"])
        self.assertEqual(s["metrics"]["CliSpanCpuMsPerSec"]["scenarios"], [sid for sid in REAL if DIRECTION[sid] == "C2S"])
        self.assertTrue(computed(page, "C.rankWhy(M('SrvSpanCpuMsPerSec'), 'SmallEvents')").endswith("(the receive span, shown beside it, leaves out the engine’s own decode, which differs by library)"))
        plain = self.page_of("no-recv", span_capture())
        self.assertEqual(positions(s["cats"]["CPU"]), positions(standings(plain)["cats"]["CPU"]))

    def test_a_previous_run_without_the_receive_term_compares_like_with_like(self):
        # Adding the receive term alone cannot change setup or rank. Reverse server
        # totals in receiving scenarios in both runs so any difference in eligibility
        # would move the standings.
        def reversed_c2s(text):
            recs = lines_of(text)
            for rec in recs:
                if rec.get("Type") == "Result" and DIRECTION.get(rec.get("Scenario")) in ("C2S", "Both"):
                    rec["Summary"]["SrvSpanCpuMsPerSec"] = 10 - rec["Summary"]["SrvSpanCpuMsPerSec"]
            return capture_text(recs)
        prev = self.tmp / "prev-no-recv.txt"
        prev.write_text(reversed_c2s(span_capture()), encoding="utf-8")
        src = self.tmp / "recv-since.txt"
        src.write_text(reversed_c2s(recv_capture()), encoding="utf-8")
        page = self.tmp / "recv-since.html"
        quiet_main([str(src), "--previous", str(prev), "--out", str(page), "--date", "2026-10-27", "--previous-date", "2026-10-26"])
        s = standings(page)
        for cat in ("CPU", "Bandwidth", "Latency"):
            self.assertEqual(positions(s["cats"][cat]), positions(s["prevCats"][cat]), cat)
        self.assertEqual(positions(s["overall"]), positions(s["prevOverall"]))
        out = rendered(page)
        self.assertNotIn("a different setup", out["since"] + out["overall"] + out["cpu"])
        classes = rendered_classes(page)
        for sid in ("since", "overall", "cpu"):
            for k in ("span.up", "span.down", "fill:var(--good)", "fill:var(--bad)", "td.good", "td.bad"):
                self.assertNotIn(k, classes.get(sid) or {}, sid + " " + k)

    def test_a_receive_known_answer_off_by_more_than_the_noise_is_flagged(self):
        page = self.page_of("recv-off", recv_capture(excess=3.5))
        text = rendered(page)["cpu"].replace(" ", " ")
        self.assertIn("own handlers. Here 0 of 14 readings are within the noise", text)



# Network conditions -----------------------------------------------------------

NET_SCEN = ("EntitiesMoving20", "MixedStrings", "RpcRoundTrip")
# Reverse the clean latency order on 4G to reveal any pooling.
LAT_4G = {"Delta": 70.0, "Gamma": 90.0, "Beta": 110.0, "Alpha": 130.0, "Signet": 150.0}


def network_run(run_id: str, network: str | None, ping: float, lat: dict | None = None) -> list[dict]:
    """Record the network, impairment and ping on the run and the network and ping on
    each pair. Use None for a clean connection and supply latency by library.
    """
    impairment = ({"Status": "applied", "Text": f"{network}: inbound delay 45 ms", "By": "bench/tools/netsim.luau",
                   "Configured": network} if network else {"Status": "none recorded", "Text": "none recorded"})
    info = {"Impairment": impairment, "PingMs": ping, **({"Network": network} if network else {})}
    run = run_record(run_id, dict(CONFIG, Duration=30), scenarios=list(NET_SCEN))
    run["RunInfo"].update(info)
    out = [run]
    for lib, kind, version in LIBS:
        for scen in NET_SCEN:
            ms = (lat or LAT)[lib]
            summary = {"Network": network or False, "PingMs": ping, "LatP50Ms": ms, "LatP99Ms": ms + 5}
            if DIRECTION[scen] == "Both":
                summary.update(LatS2CP50Ms=ms, LatC2SP50Ms=ms)
            out.append(result(lib, kind, version, scen, run_id, summary=summary,
                              RunInfo={"RunId": run_id, "SignetMode": "Integrity", **info}))
    return out


class NetworkDataTests(unittest.TestCase):
    """Check that each network has its own dataset."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-net-"))
        cls.mixed = cls.tmp / "mixed.txt"
        cls.mixed.write_text(capture_text(network_run("clean-run", None, 0.4) + network_run("g4-run", "4G", 125.0, LAT_4G)),
                             encoding="utf-8")
        cls.only4g = cls.tmp / "only4g.txt"
        cls.only4g.write_text(capture_text(network_run("g4-only", "4G", 124.0, LAT_4G)), encoding="utf-8")

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_each_network_gets_its_own_dataset(self):
        rep = report.build_report([str(self.mixed)], date="2026-10-27")
        cur = rep["current"]
        self.assertNotIn("network", cur)
        self.assertEqual(len(cur["runs"]), 1)
        self.assertEqual(cur["runs"][0]["runId"], "clean-run")
        self.assertEqual((cur["runs"][0]["network"], cur["runs"][0]["pingMs"]), (None, 0.4))
        self.assertEqual({r["LatP50Ms"] for r in cur["rows"] if r["lib"] == "Delta"}, {LAT["Delta"]})
        self.assertEqual([g["network"] for g in rep["impaired"]], ["4G"])
        g4 = rep["impaired"][0]["dataset"]
        self.assertEqual([r["runId"] for r in g4["runs"]], ["g4-run"])
        self.assertEqual(g4["runs"][0]["index"], 1)
        self.assertEqual(len(g4["rows"]), len(LIBS) * len(NET_SCEN))
        self.assertEqual({r["LatP50Ms"] for r in g4["rows"] if r["lib"] == "Delta"}, {LAT_4G["Delta"]})
        self.assertEqual(g4["network"]["name"], "4G")
        self.assertEqual(g4["network"]["text"], "4G: inbound delay 45 ms")
        self.assertEqual(g4["network"]["pingMs"], 125.0)
        self.assertEqual(g4["rows"][0]["Network"], "4G")
        self.assertNotIn("Network", cur["rows"][0])

    def test_one_network_alone_is_the_page_and_names_it(self):
        rep = report.build_report([str(self.only4g)], date="2026-10-27")
        self.assertNotIn("impaired", rep)
        self.assertEqual(rep["current"]["network"]["name"], "4G")
        self.assertEqual(len(rep["current"]["rows"]), len(LIBS) * len(NET_SCEN))

    def test_the_previous_run_of_the_same_network_is_compared(self):
        rep = report.build_report([str(self.only4g)], [str(self.mixed)], date="2026-10-27", previous_date="2026-10-26")
        self.assertEqual(rep["previous"]["network"]["name"], "4G")
        self.assertEqual([r["runId"] for r in rep["previous"]["runs"]], ["g4-run"])
        # Compare clean pairs with the previous batch's clean pairs.
        rep = report.build_report([str(self.mixed)], [str(self.mixed)], date="2026-10-27", previous_date="2026-10-26")
        self.assertNotIn("network", rep["previous"])
        self.assertEqual([r["runId"] for r in rep["previous"]["runs"]], ["clean-run"])

    def test_captures_before_d68_build_as_before(self):
        src = self.tmp / "synthetic.txt"
        src.write_text(synthetic_capture(), encoding="utf-8")
        rep = report.build_report([str(src)], date="2026-10-27")
        self.assertNotIn("impaired", rep)
        self.assertNotIn("network", rep["current"])
        self.assertTrue(all("network" not in r and "pingMs" not in r for r in rep["current"]["runs"]))
        self.assertEqual(report.build_dataset([str(src)]), report.build_dataset([str(src)], network=report.ANY_NETWORK))

    def test_network_keys_put_clean_first_and_read_printed_rows_by_their_run(self):
        g4 = {"Type": "Run", "RunInfo": {"Network": "4G"}}
        row = {"Type": "TableRow", "Lib": "Alpha", "Scenario": "SmallEvents", "Round": 1, "Summary": {}}
        clean = {"Type": "Result", "Summary": {"Network": False}}
        self.assertEqual(report.network_keys([{"records": [g4, row]}, {"records": [{"Type": "Run"}, clean]}]), [None, "4G"])
        self.assertEqual(report.network_keys([{"records": []}]), [])

    def test_a_security_record_takes_the_runs_network(self):
        recs = network_run("g4-sec", "4G", 125.0)
        sec = attack("Alpha", "Schema", "1.0", "CraftedValues", "X1", "g4-sec")
        sec["RunInfo"] = {"RunId": "g4-sec", "Network": "4G"}
        self.assertEqual(collect.network_of(sec), "4G")
        src = self.tmp / "sec.txt"
        src.write_text(capture_text(network_run("clean-sec", None, 0.4) + recs + [sec]), encoding="utf-8")
        rep = report.build_report([str(src)], date="2026-10-27")
        self.assertEqual(rep["current"]["security"], [])
        self.assertEqual([r["lib"] for r in rep["impaired"][0]["dataset"]["security"]], ["Alpha"])


@unittest.skipUnless(NODE, "node not installed")
class NetworkPageTests(unittest.TestCase):
    """Check the page's separate standings for each network."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-net-page-"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, records, previous=None):
        src = self.tmp / (name + ".txt")
        src.write_text(capture_text(records), encoding="utf-8")
        page = self.tmp / (name + ".html")
        args = [str(src), "--out", str(page), "--date", "2026-10-27"]
        if previous is not None:
            prev = self.tmp / (name + "-prev.txt")
            prev.write_text(capture_text(previous), encoding="utf-8")
            args += ["--previous", str(prev), "--previous-date", "2026-10-26"]
        quiet_main(args)
        return page

    def test_the_degraded_network_ranks_apart(self):
        page = self.page_of("mixed", network_run("clean-run", None, 0.4) + network_run("g4-run", "4G", 125.0, LAT_4G))
        s = standings(page)
        # Only the clean run contributes to the main latency standing.
        self.assertEqual(positions(s["cats"]["Latency"]), {"Signet Integrity": 1, "Alpha": 2, "Beta": 3, "Gamma": 4, "Delta": 5})
        text = rendered(page)
        deg = text["degraded"]
        self.assertIn("Latency on a degraded network", deg)
        self.assertIn("4G: inbound delay 45 ms", deg)
        self.assertIn("ping 125 ms (the median of its pairs)", deg)
        lines = deg.splitlines()
        # Delta leads on 4G. Show S6 without ranking it and compare with clean runs.
        firsts = [lines[i + 1] for i, ln in enumerate(lines) if ln == "1st"]
        self.assertEqual(firsts, ["DeltaDynamic"])
        self.assertIn("5th", lines)
        self.assertIn("S1@20 p50 ms (ranked)", deg)
        self.assertIn("S6 p50 ms", deg)
        self.assertNotIn("S6 p50 ms (ranked)", deg)
        self.assertIn("+10.0", deg) # 70 versus 60 clean
        self.assertIn("(the same setup).", deg)
        self.assertIn("Degraded network", text["toc"])
        self.assertIn("network: clean", text["sec-header"])
        self.assertIn("ping 0.4 ms", text["sec-header"])

    def test_one_network_alone_says_so_and_compares_with_its_own(self):
        page = self.page_of("only4g", network_run("g4-only", "4G", 124.0, LAT_4G),
                            previous=network_run("clean-prev", None, 0.4) + network_run("g4-prev", "4G", 125.0, LAT_4G))
        text = rendered(page)
        self.assertIn("Measured on a degraded network: 4G (4G: inbound delay 45 ms), ping 124 ms.", text["sec-header"])
        self.assertIsNone(text["degraded"])
        self.assertEqual(positions(standings(page)["cats"]["Latency"])["Delta"], 1)
        self.assertEqual(positions(standings(page)["prevCats"]["Latency"])["Delta"], 1)
        # The network alone can distinguish the two setups.
        page = self.page_of("only4g-vs-clean", network_run("g4-only", "4G", 124.0, LAT_4G),
                            previous=network_run("clean-prev", None, 0.4))
        self.assertIn("a different setup", rendered(page)["overall"])

    def test_captures_before_d68_have_no_degraded_section(self):
        src = self.tmp / "synthetic.txt"
        src.write_text(synthetic_capture(), encoding="utf-8")
        page = self.tmp / "synthetic.html"
        quiet_main([str(src), "--out", str(page), "--date", "2026-10-27"])
        text = rendered(page)
        self.assertIsNone(text["degraded"])
        self.assertNotIn("Degraded network", text["toc"])
        self.assertNotIn("network", text["sec-header"].lower())


# Departed players -------------------------------------------------------------

def leak_record(lib: str, held, departed=3, kb=-1.0, noise=2.0, kind=None, version=None, **extra) -> dict:
    """Build one library's Leak record in the format leaks.py writes."""
    rec = {"Type": "Leak", "FormatVersion": leaks.FORMAT_VERSION, "Method": "simulator", "Lib": lib, "Version": version,
           "Kind": kind, "Scenarios": leaks.SCENARIOS, "ScenarioLabels": leaks.scenario_labels(leaks.SCENARIOS),
           "Cycles": departed, "Departed": departed,
           "Retained": held, "RetainedCycles": list(range(1, (held or 0) + 1)), "Rejoins": departed,
           "RejoinsAdmitted": departed, "KBPerDeparted": kb, "KBNoise": noise, "KBFloor": 25.0}
    rec.update(extra)
    return {k: v for k, v in rec.items() if v is not None}


LEAKS = [
    leak_record("Alpha", 0, kb=1.5),
    leak_record("Signet", 0, kb=-3.0, version="0.1.0 Integrity"),
    leak_record("Beta", 3, kb=40.25),
    leak_record("LeakTest", 3, kb=77.1, kind="LeakTest", version="RemoteEvent + 64 KB kept per player"),
    {"Type": "Leak", "FormatVersion": leaks.FORMAT_VERSION, "Lib": "Gamma", "Invalid": True,
     "Note": "the simulator kept 1 departed client world(s): its own failure, not the library's"},
]


def leaks_text(records: list[dict]) -> str:
    return "".join("@@BENCH " + json.dumps(r) + "\n" for r in records)


def leak_sim(departed: int, heap: float, spread=3.0, **extra) -> dict:
    """Build the simulator's LeakSim record for one run with --leak-check."""
    rec = {"Type": "LeakSim", "Lib": "Alpha", "Version": "1.0", "Kind": "Schema", "Cycles": departed,
           "Departed": departed, "Retained": 0, "RetainedCycles": [], "Rejoins": departed, "RejoinsAdmitted": departed,
           "WorldsGone": departed + 2, "WorldsKept": 0, "HeapKB": heap, "HeapSpreadKB": spread}
    rec.update(extra)
    return rec


class LeakDataTests(unittest.TestCase):
    """Check the leak figures and controls against the table and report data."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-leaks-"))
        cls.capture = cls.tmp / "capture.txt"
        cls.capture.write_text(synthetic_capture(), encoding="utf-8")
        cls.leaks = cls.tmp / "leaks.txt"
        cls.leaks.write_text(leaks_text(LEAKS), encoding="utf-8")

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_rows_keep_each_librarys_last_record_by_name_with_the_instrument_last(self):
        rows = collect.leak_rows(LEAKS + [leak_record("Alpha", 1, kb=9.0)])
        self.assertEqual([r["Lib"] for r in rows], ["Alpha", "Beta", "Gamma", "Signet Integrity", "LeakTest"])
        self.assertEqual(rows[0]["Retained"], 1)
        self.assertTrue(collect.is_leak_test(rows[-1]))
        self.assertFalse(collect.is_leak_test(rows[0]))
        self.assertEqual(collect.leak_rows([{"Type": "Result", "Lib": "Alpha"}]), [])

    def test_the_markdown_table_prints_only_with_leak_records(self):
        out = self.tmp / "md"
        subprocess.run([sys.executable, str(TOOLS / "collect.py"), str(self.capture), str(self.leaks), "--out", str(out)],
                       check=True, capture_output=True, text=True)
        md = (out / "results.md").read_text(encoding="utf-8")
        self.assertIn("## Departed players (simulator leak check)", md)
        self.assertIn("| Beta | 3 | 3 of 3 | no | +40.2 +/- 2.0 | 3 of 3 | - |", md)
        self.assertIn("| Alpha | 3 | 0 of 3 | yes | +1.5 +/- 2.0 (within the floor) | 3 of 3 | - |", md)
        self.assertIn("| Gamma | - | - | not measured | - | - | the simulator kept 1 departed client world(s)", md)
        self.assertIn("| LeakTest | 3 | 3 of 3 | no | +77.1 +/- 2.0 | 3 of 3 | not a library: the known answer", md)
        # Leak records leave regular results unchanged. A capture alone has no leak
        # section.
        out_alone = self.tmp / "md-alone"
        subprocess.run([sys.executable, str(TOOLS / "collect.py"), str(self.capture), "--out", str(out_alone)],
                       check=True, capture_output=True, text=True)
        alone = (out_alone / "results.md").read_text(encoding="utf-8")
        self.assertNotIn("Departed players", alone)
        self.assertEqual(md.split("\n## Departed players")[0].rstrip("\n"), alone.rstrip("\n"))

    def test_leak_records_join_no_run_and_the_dataset_carries_them(self):
        both = report.build_dataset([str(self.capture), str(self.leaks)])
        alone = report.build_dataset([str(self.capture)])
        self.assertNotIn("leaks", alone)
        for key in ("runs", "rows", "security", "variants", "calibration", "instruments", "libraries"):
            self.assertEqual(both[key], alone[key], key)
        found = both["leaks"]
        self.assertEqual([r["lib"] for r in found], ["Alpha", "Beta", "Gamma", "Signet Integrity", "LeakTest"])
        beta = found[1]
        self.assertEqual((beta["held"], beta["departed"], beta["clean"], beta["kb"], beta["kbNoise"], beta["kbFloor"]),
                         (3, 3, False, 40.25, 2.0, 25.0))
        self.assertTrue(found[0]["clean"])
        self.assertTrue(found[2]["invalid"])
        self.assertIsNone(found[2]["clean"])
        self.assertTrue(found[-1]["instrument"])
        # Leak records alone describe no benchmark run.
        self.assertEqual(report.build_dataset([str(self.leaks)])["runs"], [])

    def test_kb_per_departed_player_is_the_growth_from_one_to_all_departures(self):
        n = leaks.LEAK_CYCLES
        rec = leaks.combine("Alpha", leak_sim(n, 1000.0 + 15.0 * (n - 1), spread=6.0), leak_sim(1, 1000.0, spread=8.0))
        self.assertEqual(rec["KBPerDeparted"], 15.0)
        self.assertAlmostEqual(rec["KBNoise"], round(1.2533 * 10.0 / math.sqrt(leaks.SAMPLES) / (n - 1), 1))
        self.assertEqual(rec["KBFloor"], leaks.KB_FLOOR)
        self.assertEqual((rec["Departed"], rec["Retained"], rec["Rejoins"], rec["RejoinsAdmitted"]), (n, 0, n, n))
        self.assertNotIn("Invalid", rec)
        self.assertNotIn("Note", rec)
        # A simulator reference or an incomplete run invalidates the measurement.
        kept = leaks.combine("Alpha", leak_sim(n, 1060.0, WorldsKept=1), leak_sim(1, 1000.0))
        self.assertTrue(kept["Invalid"])
        self.assertIn("the simulator kept 1 departed client world(s)", kept["Note"])
        failed = leaks.combine("Alpha", {"Error": "the simulator run did not finish"}, leak_sim(1, 1000.0))
        self.assertTrue(failed["Invalid"])
        self.assertNotIn("KBPerDeparted", failed)
        # Report missed departures and any rejoining player the library fails to admit.
        short = leaks.combine("Alpha", leak_sim(2, 1020.0, Rejoins=2, RejoinsAdmitted=1), leak_sim(1, 1000.0))
        self.assertEqual(short["KBPerDeparted"], 20.0)
        self.assertIn(f"2 of {n} leaves happened", short["Note"])
        self.assertIn("1 of 2 rejoined players were not set up again", short["Note"])

    def test_the_known_answers(self):
        n = leaks.LEAK_CYCLES
        good = [leak_record("RemoteEvent", 0, departed=n, kb=-2.4, noise=3.1),
                leak_record("LeakTest", n, departed=n, kb=77.1, noise=6.2, kind="LeakTest",
                            version="RemoteEvent + 64 KB kept per player")]
        self.assertEqual(leaks.check_known(good), [])
        self.assertEqual(leaks.known_kb("RemoteEvent + 64 KB kept per player"), 64.0)
        held = [leak_record("RemoteEvent", 1, departed=n, kb=-2.4)] + good[1:]
        self.assertIn("RemoteEvent must hold no departed player", leaks.check_known(held)[0])
        grew = [leak_record("RemoteEvent", 0, departed=n, kb=30.0, noise=3.0)] + good[1:]
        self.assertIn("about 0 KB", leaks.check_known(grew)[0])
        missed = good[:1] + [leak_record("LeakTest", 2, departed=n, kb=77.1, kind="LeakTest",
                                         version="RemoteEvent + 64 KB kept per player")]
        self.assertIn("LeakTest must hold every departed player", leaks.check_known(missed)[0])
        small = good[:1] + [leak_record("LeakTest", n, departed=n, kb=40.0, noise=2.0, kind="LeakTest",
                                        version="RemoteEvent + 64 KB kept per player")]
        self.assertIn("at least 64 KB", leaks.check_known(small)[0])
        short = [leak_record("RemoteEvent", 0, departed=1, kb=None)] + good[1:]
        self.assertIn(f"RemoteEvent must see all {n} leaves: 1 happened", leaks.check_known(short)[0])

    def test_the_last_line_names_the_known_answers_that_ran(self):
        # Selecting libraries by name can skip the controls. Avoid reporting a pass for
        # controls that never ran.
        named = [{"Lib": "Lync"}, {"Lib": "Satset"}]
        said = leaks.controls_said(named, [], [])
        self.assertNotIn("read as expected", said)
        self.assertTrue(said.startswith("no known answer ran"), said)
        both = named + [{"Lib": "RemoteEvent"}, {"Lib": "LeakTest"}]
        harness = [(check, {}) for check in leaks.HARNESS]
        self.assertEqual(leaks.controls_said(both, harness, []),
                         "known answers (RemoteEvent, LeakTest, the harness's PolledTest, the harness's Blink) read as "
                         "expected")
        self.assertEqual(leaks.controls_said(named + [{"Lib": "LeakTest"}], [], ["x"]),
                         "known answers (LeakTest) 1 failed")
        self.assertEqual(leaks.controls_said([], harness[:1], []),
                         "known answers (the harness's PolledTest) read as expected")

    def test_every_instrument_is_held_apart_and_never_ranked(self):
        # Instruments have separate registrations outside All. Recognise them by Kind or
        # by name alone.
        text = (leaks.ADAPTERS / "init.luau").read_text(encoding="utf-8")
        apart = re.findall(r'^\s*"([A-Za-z0-9_]+)",', text.split("local APART = {", 1)[1].split("}", 1)[0], re.M)
        kinds = {"CpuCalibration": "Calibration", "StallTest": "StallTest", "LeakTest": "LeakTest",
                 "PolledTest": "PolledTest", "DisturbTest": "DisturbTest"}
        everything = leaks.all_libraries()[:-1]
        for name, kind in kinds.items():
            self.assertTrue((leaks.ADAPTERS / f"{name}.luau").exists(), name)
            self.assertIn(name, apart)
            self.assertNotIn(name, everything)
            for marks in ({"Kind": kind}, {}):
                rec = dict(marks, Type="Result", Lib=name)
                self.assertTrue(collect.is_calibration(rec) or collect.is_stall_test(rec) or collect.is_leak_test(rec)
                                or collect.is_polled_test(rec) or collect.is_disturb_test(rec), (name, marks))
        tmp = Path(tempfile.mkdtemp(prefix="bench-report-apart-"))
        try:
            for name, kind in kinds.items():
                if name == "CpuCalibration":
                    continue
                recs = lines_of(remeasure_capture())
                for rec in recs:
                    if rec.get("Lib") == "Gamma":
                        rec["Lib"] = name
                        rec.pop("Kind", None)
                src = tmp / (name + ".txt")
                src.write_text(capture_text(recs), encoding="utf-8")
                ds = report.build_dataset([str(src)])
                self.assertIn(name, ds["instruments"], name)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_the_harness_known_answers(self):
        # The orchestrator must release departed players and pass none to a library. A
        # missing departure or a different library version invalidates the check.
        order = leaks.all_libraries()
        for lib, version, scenario, what in leaks.HARNESS:
            # Include ordinary libraries and separately registered instruments such as
            # PolledTest.
            self.assertTrue(lib in order or (leaks.ADAPTERS / f"{lib}.luau").exists(), lib)
            self.assertIn(scenario, leaks.LABELS)
            self.assertTrue(version and what)
        entry = leaks.HARNESS[0]
        lib, version = entry[0], entry[1]
        self.assertEqual(leaks.check_harness([(entry, leak_sim(1, 1000.0, Lib=lib, Version=version))]), [])
        held = leaks.check_harness([(entry, leak_sim(1, 1000.0, Lib=lib, Version=version, Retained=1))])
        self.assertEqual(len(held), 1)
        self.assertIn(f"harness: {lib} through S5 must hold no departed player: 1 held", held[0])
        self.assertIn("forgetDeparted", held[0])
        self.assertIn("the leave did not happen",
                      leaks.check_harness([(entry, leak_sim(0, 1000.0, Lib=lib, Version=version))])[0])
        self.assertIn("did not finish",
                      leaks.check_harness([(entry, {"Error": "the simulator run did not finish (exit 1)"})])[0])
        self.assertIn("departed client world",
                      leaks.check_harness([(entry, leak_sim(1, 1000.0, Version=version, WorldsKept=1))])[0])
        self.assertIn(f"established with {lib} {version}, this place has 9.9.9",
                      leaks.check_harness([(entry, leak_sim(1, 1000.0, Version="9.9.9"))])[0])

    def test_the_d73_check_leaves_in_s12_and_never_in_the_last_window(self):
        # Departures exercise S1@20, S3, S5 and both S12 modes in order. The rejoined
        # player must take part in the last S6 window.
        scen = leaks.SCENARIOS.split(",")
        self.assertEqual(scen[:leaks.LEAK_CYCLES],
                         ["EntitiesMoving20", "SmallEvents", "MixedStrings", "StateCrowd", "StateKeyed"])
        self.assertEqual(len(scen), leaks.LEAK_CYCLES + 1)
        self.assertEqual(scen[-1], "RpcRoundTrip")
        self.assertEqual(leaks.scenario_labels(leaks.SCENARIOS), "S1@20, S3, S5, S12 crowd, S12 keyed and S6")
        self.assertEqual(leaks.scenario_labels("StateKeyed"), "S12 keyed")
        self.assertIn("S12 crowd", leaks.METHOD)
        self.assertIn(f"1 to {leaks.LEAK_CYCLES} departures", leaks.METHOD)
        rec = leaks.combine("Alpha", leak_sim(5, 1060.0), leak_sim(1, 1000.0))
        self.assertEqual((rec["FormatVersion"], rec["Cycles"], rec["ScenarioLabels"]),
                         (2, leaks.LEAK_CYCLES, "S1@20, S3, S5, S12 crowd, S12 keyed and S6"))
        # Record the actual scenario list even with the hidden --scenarios option.
        self.assertEqual(leaks.method("EntitiesMoving20,RpcRoundTrip").split(";")[0],
                         "simulator: S1@20 and S6 with two clients")

    def test_a_traced_holder_is_named_for_its_version_only(self):
        warp = leaks.TRACED["Warp10"]
        held = leaks.combine("Warp10", leak_sim(5, 1000.0, Version=warp[0], Retained=2, RetainedCycles=[2, 3]),
                             leak_sim(1, 1000.0, Version=warp[0]))
        self.assertIn("Util/RateLimit", held["Note"])
        self.assertIn("traced", held["Note"])
        other = leaks.combine("Warp10", leak_sim(5, 1000.0, Version="1.0.15", Retained=2),
                              leak_sim(1, 1000.0, Version="1.0.15"))
        self.assertNotIn("Note", other)
        clean = leaks.combine("Warp10", leak_sim(5, 1000.0, Version=warp[0]), leak_sim(1, 1000.0, Version=warp[0]))
        self.assertNotIn("Note", clean)

    def test_the_explanation_follows_the_records(self):
        records = [leak_record("Alpha", 0, departed=leaks.LEAK_CYCLES, kb=1.5)]
        text = " ".join(collect.leak_note(collect.leak_rows(records)))
        self.assertIn("through S1@20, S3, S5, S12 crowd, S12 keyed and S6 with two clients", text)
        self.assertIn("each of the first 5 measured windows", text)
        self.assertIn("(1 to 5 departures", text)
        self.assertTrue(all(len(line) <= 118 for line in collect.leak_note(collect.leak_rows(records))))
        meta = report.leak_meta(records)
        self.assertEqual((meta[0]["cycles"], meta[0]["scenarioLabels"]),
                         (5, "S1@20, S3, S5, S12 crowd, S12 keyed and S6"))

    def test_every_library_of_all_then_the_instrument(self):
        libs = leaks.all_libraries()
        self.assertEqual(libs[0], "RemoteEvent")
        self.assertEqual(libs[-1], "LeakTest")
        self.assertIn("Signet", libs)
        self.assertIn("ByteNet", libs)
        for apart in ("CpuCalibration", "StallTest", "SignetOff"):
            self.assertNotIn(apart, libs)


ROJO, LUNE = shutil.which("rojo"), shutil.which("lune")


# Copy the place without the orchestrator's call to forgetDeparted.
WITHOUT_SWEEP = r"""
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local game = roblox.deserializePlace(fs.readFile(process.args[1]))
local script = game:GetService("ServerScriptService"):FindFirstChild("BenchOrchestrator")
local call = "\tforgetDeparted()\n"
local at = string.find(script.Source, call, 1, true)
assert(at and not string.find(script.Source, call, at + 1, true), "the orchestrator's forgetDeparted() call")
script.Source = string.sub(script.Source, 1, at - 1) .. string.sub(script.Source, at + #call)
fs.writeFile(process.args[2], roblox.serializePlace(game))
"""


@unittest.skipUnless(ROJO and LUNE, "rojo or lune not installed (rokit)")
class HarnessLeakTests(unittest.TestCase):
    """Run the harness controls on a place built from this tree. The orchestrator must
    neither retain departed players nor pass them to a library.
    """

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-harness-leaks-"))
        cls.place = cls.tmp / "bench.rbxl"
        subprocess.run([ROJO, "build", "bench.project.json", "-o", str(cls.place)], cwd=REPO, check=True,
                       capture_output=True)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_harness_holds_no_departed_player(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            code = leaks.main([str(self.place), "--harness-only", "--out", str(self.tmp / "leaks")])
        self.assertEqual(code, 0, out.getvalue())
        self.assertEqual(out.getvalue().count("still held 0 of 1"), len(leaks.HARNESS), out.getvalue())

    def test_polledtest_holds_its_player_without_the_sweep(self):
        # Without the sweep after the drain, PolledTest must retain a departed player.
        # If delivery stopped at PlayerRemoving, a clean result would prove nothing
        # about the sweep.
        script = self.tmp / "without_sweep.luau"
        script.write_text(WITHOUT_SWEEP, encoding="utf-8")
        copy = self.tmp / "without-sweep.rbxl"
        subprocess.run([LUNE, "run", str(script), str(self.place), str(copy)], cwd=REPO, check=True,
                       capture_output=True)
        lib, _, scenario, _ = leaks.HARNESS[0]
        self.assertEqual(lib, "PolledTest")
        rec = leaks.run_sim(str(copy), lib, 1, self.tmp / "without-sweep", scenario)
        self.assertEqual((rec.get("Departed"), rec.get("Retained")), (1, 1), rec)


@unittest.skipUnless(NODE, "node not installed")
class LeakPageTests(unittest.TestCase):
    """Check that the security section shows the leak table without ranking it."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-leaks-page-"))
        cls.leaks = cls.tmp / "leaks.txt"
        cls.leaks.write_text(leaks_text(LEAKS), encoding="utf-8")

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text, leak_file=True):
        src = self.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        page = self.tmp / (name + ".html")
        quiet_main([str(src)] + ([str(self.leaks)] if leak_file else []) + ["--out", str(page), "--date", "2026-10-27"])
        return page

    def test_the_security_section_shows_the_facts_and_no_standing_moves(self):
        # Exercise both branches of the security section.
        for name, text in (("synthetic", synthetic_capture()), ("recv", recv_capture())):
            page = self.page_of(name, text)
            plain = self.page_of(name + "-plain", text, leak_file=False)
            sec = rendered(page)["security"].replace(" ", " ")
            self.assertIn("Departed players (simulator)", sec)
            self.assertIn("3 of 3", sec)
            self.assertIn("known answer", sec)
            self.assertIn("+40.3 ± 2.0", sec)
            self.assertIn("+1.5 ± 2.0 (within the floor)", sec)
            self.assertIn("not measured", sec)
            self.assertIn("within 25 KB of 0", sec)
            self.assertNotIn("Departed players", rendered(plain)["security"])
            a, b = standings(page), standings(plain)
            for cat in b["cats"]:
                self.assertEqual(positions(a["cats"][cat]), positions(b["cats"][cat]), (name, cat))

    def test_the_card_names_the_leaves_of_the_check(self):
        leaks = self.tmp / "leaks-named.txt"
        leaks.write_text(leaks_text([
            leak_record("Alpha", 0, departed=5, kb=1.5),
            leak_record("Warp10", 2, departed=5, kb=3.0, version="1.0.14", Note="held by Warp's Util/RateLimit: (traced)"),
        ]), encoding="utf-8")
        src = self.tmp / "named.txt"
        src.write_text(synthetic_capture(), encoding="utf-8")
        page = self.tmp / "named.html"
        quiet_main([str(src), str(leaks), "--out", str(page), "--date", "2026-10-27"])
        sec = rendered(page)["security"].replace("\u00a0", " ")
        self.assertIn("through S1@20, S3, S5, S12 crowd, S12 keyed and S6 with two clients", sec)
        self.assertIn("each of the first 5 measured windows", sec)
        self.assertIn("(1 to 5 departures", sec)
        self.assertIn("2 of 5", sec)
        self.assertIn("Util/RateLimit", sec)


# Native code ------------------------------------------------------------------

NATIVE_MEMORY = "Memory allocation limit reached for native code generation."


def native_fail(lib, path=None, reason=NATIVE_MEMORY, realm="Server", clients=None):
    f = {"Lib": lib, "Path": path or f"ReplicatedStorage.Bench.Vendor.{lib}.{lib}", "Reason": reason, "Realm": realm,
         "MemoryFull": "Memory allocation limit" in reason, "Source": f"Vendor.{lib}", "During": lib}
    if clients:
        f["Clients"] = clients
    return f


def native_capture(failures, done=None, base=None, drop=()) -> str:
    """Add the native watch to a span capture or another base. Record failures on the
    run and results, load order on Setup and final failures on Done. Omit all records
    for dropped libraries.
    """
    order, out = [], []
    for ln in (base or span_capture()).splitlines():
        if collect.PREFIX not in ln:
            out.append(ln)
            continue
        rec = json.loads(ln[ln.index(collect.PREFIX) + len(collect.PREFIX):ln.rindex("  -  ")])
        if rec.get("Lib") in drop:
            continue
        t = rec.get("Type")
        if t == "Run":
            rec["RunInfo"] = dict(rec.get("RunInfo") or {}, Native={"Watch": "LogService", "Failures": []})
        elif t == "Setup":
            order.append(rec["Lib"])
            rec["LoadOrder"] = len(order)
        elif t == "Result":
            rec["RunInfo"] = dict(rec.get("RunInfo") or {}, Native={"Watch": "LogService", "Failures": list(failures)})
        elif t == "Done":
            rec["Native"] = {"LoadOrder": order, "Failures": list(failures if done is None else done)}
        out.append(line(rec))
    return "\n".join(out) + "\n"


class NativeDataTests(unittest.TestCase):
    """Check interpreted rows, load order and native failures by run."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-native-"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def dataset(self, name, text, *more):
        paths = []
        for i, t in enumerate((text,) + more):
            path = self.tmp / f"{name}-{i}.txt"
            path.write_text(t, encoding="utf-8")
            paths.append(str(path))
        return report.build_dataset(paths)

    def test_interpreted_rows_and_the_runs_native_code(self):
        ds = self.dataset("one", native_capture([native_fail("Alpha"), native_fail("Alpha", realm="Client", clients=2)]))
        alpha = [r for r in ds["rows"] if r["lib"] == "Alpha"]
        self.assertEqual(len(alpha), len(REAL))
        self.assertTrue(all(r["interpreted"] == "interpreted: native code generation failed" and r["interpretedRuns"] == [1] for r in alpha))
        self.assertTrue(all("interpreted: native code generation failed" in r["note"] for r in alpha))
        self.assertFalse(any("interpreted" in r for r in ds["rows"] if r["lib"] != "Alpha"))
        self.assertFalse(any("Interpreted" in r or "_interpreted" in r for r in ds["rows"]))
        native = ds["runs"][0]["native"]
        self.assertEqual(native["loadOrder"], ["Alpha", "Beta", "Gamma", "Signet Integrity", "RemoteEvent", "CpuCalibration"])
        self.assertEqual(native["interpreted"], [{"lib": "Alpha", "where": "the server and 2 clients: ReplicatedStorage.Bench.Vendor.Alpha.Alpha",
                                                  "position": "loaded 1st of 6", "reason": NATIVE_MEMORY, "entry": True}])
        self.assertEqual(native["own"], [])

    def test_a_merged_pair_is_interpreted_where_any_of_its_runs_was(self):
        first = native_capture([])
        second = native_capture([native_fail("Beta")]).replace("span-run", "span-run-2")
        ds = self.dataset("two", first, second)
        beta = [r for r in ds["rows"] if r["lib"] == "Beta"]
        self.assertTrue(beta and all(r["rounds"] == 2 and r["interpretedRuns"] == [2] for r in beta))
        self.assertEqual([("native" in r, len((r.get("native") or {}).get("interpreted", []))) for r in ds["runs"]], [(True, 0), (True, 1)])

    def test_a_capture_without_the_watch_carries_no_native_fields(self):
        ds = self.dataset("plain", span_capture())
        self.assertFalse(any("native" in r for r in ds["runs"]))
        self.assertFalse(any("interpreted" in r or "interpretedRuns" in r for r in ds["rows"]))


@unittest.skipUnless(NODE, "node not installed")
class NativePageTests(unittest.TestCase):
    """Show interpreted libraries without a CPU rank when native memory runs out."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-native-page-"))
        cls.base = cls.page_of("base", span_capture())

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    @classmethod
    def page_of(cls, name, text, *extra):
        src = cls.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        page = cls.tmp / (name + ".html")
        quiet_main([str(src), "--out", str(page), "--date", "2026-10-27", *extra])
        return page

    def test_an_interpreted_library_leaves_the_cpu_standing_and_nothing_else(self):
        page = self.page_of("alpha", native_capture([native_fail("Alpha")]))
        st, base = standings(page), standings(self.base)
        alone = standings(self.page_of("no-alpha", native_capture([], drop=("Alpha",))))
        # Alpha runs interpreted. CPU positions must match a field of native entries
        # without Alpha.
        self.assertEqual(positions(st["cats"]["CPU"]), positions(alone["cats"]["CPU"]))
        self.assertNotIn("Alpha", positions(st["cats"]["CPU"]))
        for key in ("SrvSpanCpuMsPerSec", "CliSpanCpuMsPerSec"):
            self.assertEqual(positions(st["metrics"][key]), positions(alone["metrics"][key]), key)
            self.assertIn({"lib": "Alpha", "why": ["interpreted: native code generation failed in run 1"]}, st["metrics"][key]["excluded"])
        self.assertIn({"lib": "Alpha", "why": ["interpreted: native code generation failed in run 1"]}, st["cats"]["CPU"]["excluded"])
        # No CPU position also means no overall position.
        self.assertNotIn("Alpha", positions(st["overall"]))
        self.assertIn({"lib": "Alpha", "why": ["not ranked on CPU (interpreted: native code generation failed in run 1)"]}, st["overall"]["excluded"])
        # Bandwidth and latency keep their measured ranks.
        for cat in ("Bandwidth", "Latency"):
            self.assertEqual(positions(st["cats"][cat]), positions(base["cats"][cat]), cat)
        # Apply the same distinction within each scenario.
        ranks = computed(page, "C.sceneRanks(M('SrvSpanCpuMsPerSec'), 'EntitiesMoving20').ranks")
        self.assertNotIn("Alpha", ranks)
        self.assertEqual(sorted(ranks), ["Beta", "Gamma", "RemoteEvent", "Signet Integrity"])
        self.assertIn("Alpha", computed(page, "C.sceneRanks(M('SenderBytesPerMsg'), 'EntitiesMoving20').ranks"))
        self.assertEqual(computed(page, "[...C.interpreted]"), ["Alpha"])
        # Explain the omission in the header, CPU section and notes.
        text = rendered(page)
        head = text["sec-header"].replace("\u2019", "'")
        self.assertIn("Native code generation failed. Some code ran interpreted: Alpha (the server: "
                      "ReplicatedStorage.Bench.Vendor.Alpha.Alpha; loaded 1st of 6)", head)
        self.assertIn("The CPU figures and send cost of Alpha are shown and never ranked: it has no CPU or overall position", head)
        self.assertLess(head.index("Native code generation failed."), head.index("This run"))
        self.assertIn("Not ranked: Alpha (interpreted: native code generation failed in run 1)", text["cpu"])
        self.assertIn("interpreted", text["cpu"].split("The span CPU summary in")[1])
        self.assertIn("Native code. Load order on the server: Alpha, Beta, Gamma, Signet Integrity, RemoteEvent, CpuCalibration. "
                      "Native code generation failed (interpreted; CPU figures and send cost shown, never ranked): Alpha", text["notes"])
        self.assertIn("Not ranked overall: Alpha (not ranked on CPU (interpreted: native code generation failed in run 1))", text["overall"])

    def test_signet_is_held_to_the_same_rule(self):
        page = self.page_of("signet", native_capture([native_fail("Signet", "ReplicatedStorage.Packages.Signet.Codec.Delta")]))
        st = standings(page)
        alone = standings(self.page_of("no-signet", native_capture([], drop=("Signet",))))
        self.assertEqual(positions(st["cats"]["CPU"]), positions(alone["cats"]["CPU"]))
        self.assertNotIn("Signet Integrity", positions(st["overall"]))
        self.assertIn("Signet Integrity", rendered(page)["sec-header"].split("This run")[0])

    def test_a_watched_run_without_failures_ranks_as_before(self):
        page = self.page_of("clean", native_capture([]))
        st, base = standings(page), standings(self.base)
        for cat in st["cats"]:
            self.assertEqual(positions(st["cats"][cat]), positions(base["cats"][cat]), cat)
        self.assertEqual(positions(st["overall"]), positions(base["overall"]))
        text = rendered(page)
        self.assertNotIn("Native code generation failed", text["sec-header"])
        self.assertIn("No “Memory allocation limit reached”", text["notes"])
        # A failure specific to the script leaves its readings eligible.
        own = self.page_of("own", native_capture([native_fail("Alpha", reason="Function is too large.")]))
        st = standings(own)
        self.assertEqual(positions(st["cats"]["CPU"]), positions(base["cats"]["CPU"]))
        notes = rendered(own)["notes"]
        self.assertIn("Another reason (ranked as measured): Alpha (Function is too large.;", notes)
        # Without a watch there is nothing to describe.
        plain = rendered(self.base)
        self.assertFalse(any("Native code" in (v or "") or "native code generation" in (v or "") for v in plain.values()))

    def test_the_previous_run_leaves_its_own_interpreted_library_out_of_its_cpu_rings(self):
        prev = self.tmp / "prev.txt"
        prev.write_text(native_capture([native_fail("Beta")]), encoding="utf-8")
        page = self.page_of("rings", native_capture([]), "--previous", str(prev), "--previous-date", "2026-10-26")
        st = standings(page)
        self.assertNotIn("Beta", positions(st["prevCats"]["CPU"]))
        self.assertIn("Beta", positions(st["cats"]["CPU"]))
        self.assertIn("Beta", positions(st["prevCats"]["Bandwidth"]))


# Library brackets -------------------------------------------------------------

BRACKET_WHY = "connections fire oldest first: a marker connected before a library cannot run after it"


def bracket_capture(widened=None, off=(), span_gap=(), burn=60.0) -> str:
    """Add the library brackets to the span capture. The calibration entry's whole frame
    costs 7 ms/s more than its bracket so choosing the wrong term is visible. Set
    widened by library for server readings below idle and their wider floors. Sides in
    off have no markers and use the span. For sides in span_gap the frame span misses a
    position but any bracket stays complete.
    """
    widened = widened or {}
    out = []
    for rec in lines_of(span_capture(burn=burn)):
        if rec["Type"] == "SpanProbe":
            for name, realm in [("Server", rec["Server"]), *rec["Clients"].items()]:
                if name in span_gap:
                    realm.update(Complete=False, Missing="DeferredTwice")
                    realm["Positions"]["DeferredTwice"]["Covered"] = False
                if name in off:
                    realm.update(BracketComplete=False, BracketWhy=BRACKET_WHY)
                    continue
                realm.update(BracketComplete=True, BracketDepth=3)
                for pos, entry in realm["Positions"].items():
                    held = pos not in ("Wait", "Remote")
                    entry.update(BracketCovered=held, BracketReadingsMs=[2.001, 2.003, 1.999] if held else [0.0, 0.001, 0.0])
        elif rec["Type"] == "Result":
            summary = rec["Summary"]
            for prefix, on in (("Srv", "Server" not in off), ("Cli", not {"Player1", "Player2"} & set(off))):
                summary[prefix + "SpanCpuMethod"] = "bracket" if on else "span"
                if on:
                    summary[prefix + "SpanCpuBracketMsPerSec"] = summary[prefix + "SpanCpuSpanMsPerSec"]
                    summary[prefix + "SpanCpuSpanNoiseMsPerSec"] = 4.0
                    summary[prefix + "SpanCpuSpanMsPerSec"] += 7.0 if rec.get("Calibration") else 0.0
            if rec["Lib"] in widened:
                summary.update(SrvSpanCpuWidened="Bracket", SrvSpanCpuNoiseMsPerSec=widened[rec["Lib"]])
        out.append(rec)
    return capture_text(out)


class BracketDataTests(unittest.TestCase):
    """Check bracket readings and calibration verdicts on rows and probes."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-bracket-"))
        cls.src = cls.tmp / "bracket.txt"
        cls.src.write_text(bracket_capture(widened={"Gamma": 2.5}, off=("Player2",)), encoding="utf-8")
        cls.dataset = report.build_dataset([str(cls.src)])

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_rows_carry_the_method_the_term_and_the_widened_floor(self):
        self.assertGreater(ReportDataTests.assert_same_as_collect_cli(self, self.src), 500)
        rows = {(r["lib"], r["scen"]): r for r in self.dataset["rows"]}
        alpha, gamma = rows[("Alpha", "EntitiesMoving20")], rows[("Gamma", "EntitiesMoving20")]
        self.assertEqual((alpha["SrvSpanCpuMethod"], alpha["SrvSpanCpuBracketMsPerSec"], alpha["SrvSpanCpuSpanNoiseMsPerSec"]),
                         ("bracket", 0.5, 4.0))
        self.assertEqual(alpha["SrvSpanCpuNoiseMsPerSec"], 0.5) # total noise floor
        self.assertEqual(alpha["CliSpanCpuMethod"], "span") # missing markers
        self.assertNotIn("CliSpanCpuBracketMsPerSec", alpha)
        self.assertNotIn("SrvSpanCpuWidened", alpha)
        self.assertEqual((gamma["SrvSpanCpuWidened"], gamma["SrvSpanCpuNoiseMsPerSec"]), ("Bracket", 2.5))

    def test_the_span_probe_carries_the_brackets_readings_and_verdict(self):
        probe = self.dataset["runs"][0]["spanProbe"]
        server = probe["server"]
        self.assertEqual(server["bracket"], {"complete": True})
        self.assertEqual(server["positions"]["Deferred"],
                         {"covered": True, "readings": [2.004, 2.011, 1.998], "bracketReadings": [2.001, 2.003, 1.999],
                          "bracketCovered": True})
        self.assertFalse(server["positions"]["Wait"]["bracketCovered"])
        self.assertEqual(probe["clients"]["2"]["bracket"], {"complete": False, "why": BRACKET_WHY})
        self.assertNotIn("bracketReadings", probe["clients"]["2"]["positions"]["Deferred"])
        # Without brackets the page data has no bracket fields.
        spans = self.tmp / "span.txt"
        spans.write_text(span_capture(), encoding="utf-8")
        without = report.build_dataset([str(spans)])
        self.assertNotIn("bracket", without["runs"][0]["spanProbe"]["server"])
        self.assertFalse(any("SrvSpanCpuMethod" in r or "CliSpanCpuMethod" in r for r in without["rows"]))


def idle_capture(extra: dict) -> str:
    """Give each side 10 µs per idle frame, plus 0.1 µs per pair through the round and
    extra work by library in ms per frame.
    """
    out, place = [], 0
    for rec in lines_of(bracket_capture()):
        if rec["Type"] == "Result" and rec.get("Direction") != "Attack":
            level = round(0.010 + 0.0001 * place + extra.get(rec["Lib"], 0.0), 6)
            rec.setdefault("Server", {})["SpanCpu"] = {"Method": "bracket", "BracketIdleMs": level,
                                                      "SpanFramesPerSec": 60.0}
            rec["Clients"] = [dict(c, SpanCpu={"Method": "bracket", "BracketIdleMs": level, "SpanFramesPerSec": 240.0})
                              for c in rec.get("Clients") or [{"Name": "Player1"}]]
            place += 1
        out.append(rec)
    return capture_text(out)


@unittest.skipUnless(NODE, "node not installed")
class BracketPageTests(unittest.TestCase):
    """Check how the page ranks bracket totals and explains their calibration."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-bracket-page-"))
        cls.page = cls.page_of(cls, "bracket", bracket_capture())

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text):
        src = self.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        page = self.tmp / (name + ".html")
        quiet_main([str(src), "--out", str(page), "--date", "2026-11-17"])
        return page

    def test_the_idle_cells_charge_a_librarys_idle_frame_work(self):
        # Alpha spends an extra 50 µs per idle frame. That costs 3 ms/s at 60 FPS and 12
        # at 240. RemoteEvent runs only at positions 28 to 34. Holding the reference at
        # position 28 trims 2.5 µs per frame from Alpha and 1.8 from Beta.
        self.assertEqual(report.idle_rows([]), [])
        src = self.tmp / "idle.txt"
        src.write_text(idle_capture({"Alpha": 0.050}), encoding="utf-8")
        rows = {r["lib"]: r for r in report.build_dataset([str(src)])["rows"] if r["scen"] == "Idle"}
        self.assertEqual((rows["Alpha"]["SrvSpanCpuMsPerSec"], rows["Alpha"]["CliSpanCpuMsPerSec"]), (2.85, 11.4))
        self.assertEqual((rows["Beta"]["SrvSpanCpuMsPerSec"], rows["RemoteEvent"]["CliSpanCpuMsPerSec"]), (-0.108, 0.0))
        # The reference line fits every reference pair exactly.
        self.assertEqual(rows["Alpha"]["SrvSpanCpuNoiseMsPerSec"], 0.0)
        self.assertIn("estimated", rows["Alpha"]["IdleFloor"])
        page = self.page_of("idle", idle_capture({"Alpha": 0.050}))
        s = standings(page)
        self.assertIn("Idle", s["metrics"]["SrvSpanCpuMsPerSec"]["scenarios"])
        self.assertIn("Idle", s["metrics"]["CliSpanCpuMsPerSec"]["scenarios"])
        idle = {r["lib"]: r["ranks"]["Idle"] for r in s["metrics"]["SrvSpanCpuMsPerSec"]["rows"]}
        self.assertEqual((idle["Alpha"], idle["Beta"]), (5, 1))
        self.assertGreater(positions(s["cats"]["CPU"])["Alpha"], 1)
        self.assertIn("Idle CPU. The CPU standing has two Idle cells", rendered(page)["notes"])

    def test_rbxnet_sets_the_idle_line_only_on_clients(self):
        # Add 10 µs to the server tick. The client can still supply its own reference.
        pts = [{"run": 1, "round": 1, "pos": i, "lib": "RemoteEvent", "Srv": (0.050, 60, 0)} for i in (0, 1)]
        pts += [{"run": 1, "round": 1, "pos": i, "lib": "RbxNet", "Srv": (0.060, 60, 0),
                 "Cli": (0.020, 240, 0)} for i in (2, 3)]
        rows = {r["lib"]: r for r in report.idle_rows(pts)}
        self.assertEqual(rows["RemoteEvent"]["SrvSpanCpuMsPerSec"], 0.0)
        self.assertEqual(rows["RbxNet"]["SrvSpanCpuMsPerSec"], 0.6)
        self.assertEqual(rows["RbxNet"]["CliSpanCpuMsPerSec"], 0.0)
        self.assertNotIn("SrvSpanCpuMsPerSec", report.idle_rows(pts[2:])[0])

    def test_the_idle_line_is_held_level_outside_its_reference_pairs(self):
        # Extending a short reference line can erase a later entry's idle work. Hold the
        # nearest endpoint outside the reference range.
        pts = [{"run": 1, "round": 1, "pos": i, "lib": "RemoteEvent", "Srv": (0.010 + 0.001 * (i - 10), 60.0, 0.0)}
               for i in range(10, 14)]
        pts += [{"run": 1, "round": 1, "pos": pos, "lib": lib, "Srv": (0.015, 60.0, 0.0)}
                for lib, pos in (("Alpha", 40), ("Beta", 12), ("Gamma", 0))]
        rows = {r["lib"]: r for r in report.idle_rows(pts)}
        # Hold the line at positions 13 and 10 for Alpha and Gamma. Beta lies inside the
        # range.
        self.assertAlmostEqual(rows["Alpha"]["SrvSpanCpuMsPerSec"], 0.12)
        self.assertAlmostEqual(rows["Beta"]["SrvSpanCpuMsPerSec"], 0.18)
        self.assertAlmostEqual(rows["Gamma"]["SrvSpanCpuMsPerSec"], 0.30)
        self.assertIn("held level", rows["Alpha"]["IdleFloor"])

    def test_the_cpu_standing_ranks_as_the_totals_read(self):
        s = standings(self.page)
        cpu = s["cats"]["CPU"]
        self.assertTrue(cpu["measured"])
        self.assertEqual(positions(cpu), {"Alpha": 1, "Beta": 2, "Gamma": 3, "Signet Integrity": 4, "RemoteEvent": 5})
        self.assertEqual(s["metrics"]["SrvSpanCpuMsPerSec"]["scenarios"], [sid for sid in REAL if DIRECTION[sid] == "S2C"])
        self.assertEqual(s["metrics"]["CliSpanCpuMsPerSec"]["scenarios"], [sid for sid in REAL if DIRECTION[sid] == "C2S"])

    def test_a_widened_total_ranks_and_ties_within_its_floor(self):
        page = self.page_of("widened", bracket_capture(widened={"Gamma": 2.5}))
        s = standings(page)
        srv = s["metrics"]["SrvSpanCpuMsPerSec"]
        self.assertTrue(srv["measured"])
        self.assertEqual(srv["scenarios"], [sid for sid in REAL if DIRECTION[sid] == "S2C"])
        self.assertFalse(srv.get("reasons"))
        # Gamma's floor of 2.5 gives a combined margin of 2.55 against gaps of at most
        # 2. Only Gamma ties the entire field.
        ranks = computed(page, "C.sceneRanks(M('SrvSpanCpuMsPerSec'), 'EntitiesMoving20').ranks")
        self.assertEqual(ranks, {"Alpha": 1, "Beta": 2, "Gamma": 1, "Signet Integrity": 3, "RemoteEvent": 4})
        text = rendered(page)
        notes = text["notes"].replace("’", "'")
        self.assertIn("Widened CPU floors (7 pairs). A term of a CPU total read below its idle level by more than its noise "
                      "floor in Gamma in S1@20,", notes)
        self.assertIn("Such a term counts 0 and the total's floor is at least as wide as that reading, so no entry within "
                      "the floor ranks ahead of the pair for certain and the pair stays in the standing. That is a statement "
                      "of how little the pair's figure is known, not of a low cost.", notes)
        self.assertNotIn("Noisy CPU baselines", notes)
        # Explain widening on the card and mark the affected cell only when present.
        self.assertEqual(text["cpu"].count("floor widened"), 2)
        self.assertEqual(rendered(self.page)["cpu"].count("floor widened"), 1)

    def test_the_notes_and_the_card_name_the_method(self):
        text = rendered(self.page)
        notes, cpu = text["notes"].replace("’", "'"), text["cpu"].replace("’", "'")
        self.assertIn("CPU from the library bracket. On the server, client 1 and client 2 the frame's work in a CPU total is "
                      "the library's frame callbacks and the threads they and its sends defer (three deep)", notes)
        self.assertIn("A callback a library registers after a window began, and its work in threads the scheduler resumes, are "
                      "outside it too.", notes)
        self.assertNotIn("Library bracket not used.", notes)
        self.assertNotIn("Widened CPU floors", notes)
        self.assertIn("In this run the frame's work in a total is the library bracket", cpu)
        self.assertIn("Library bracket", cpu)
        self.assertIn("yes (2.00 / 2.01 / 2.00); bracket yes (2.00 / 2.00 / 2.00)", cpu)
        self.assertIn("no (0.00 / -0.00 / 0.00); bracket no (0.00 / 0.00 / 0.00)", cpu)
        self.assertIn("where every frame position reads 0.75–1.25× through it", cpu)
        # List the bracket separately in the explorer.
        self.assertIn("Server CPU: the library's frame callbacks over their idle level", text["explorer"].replace("’", "'"))
        # Without a bracket there is nothing to describe.
        plain = rendered(self.page_of("span", span_capture()))
        self.assertNotIn("library bracket", plain["notes"].lower())
        for words in ("Library bracket", "In this run the frame", "; bracket "):
            self.assertNotIn(words, plain["cpu"], words)

    def test_a_realm_without_the_bracket_is_named_with_its_reason(self):
        text = rendered(self.page_of("off", bracket_capture(off=("Server",))))
        notes, cpu = text["notes"].replace("’", "'"), text["cpu"].replace("’", "'")
        self.assertIn("Library bracket not used. On the server (" + BRACKET_WHY + ") the CPU totals hold the whole frame's "
                      "span, under that summary's rules", notes)
        self.assertIn("CPU from the library bracket. On client 1 and client 2 the frame's work", notes)
        self.assertIn("not used: " + BRACKET_WHY, cpu)

    def test_a_complete_bracket_ranks_whatever_the_frame_span_missed(self):
        page = self.page_of("gap", bracket_capture(span_gap=("Server",)))
        self.assertNotIn("Span CPU summaries not ranked.", rendered(page)["notes"])
        self.assertTrue(standings(page)["metrics"]["SrvSpanCpuMsPerSec"]["measured"])
        # A gap still matters where the total uses the span.
        notes = rendered(self.page_of("gap-off", bracket_capture(span_gap=("Server",), off=("Server",))))["notes"]
        self.assertIn("Span CPU summaries not ranked. The span calibration did not confirm that the frame span holds a burn "
                      "in every frame position on the server (not covered: DeferredTwice).", notes)

    def test_the_known_answer_is_read_on_the_term_the_totals_hold(self):
        cpu = rendered(self.page)["cpu"]
        self.assertIn("Here 14 of 14 readings are within the noise.", cpu)
        self.assertIn("+60.0", cpu)
        self.assertNotIn("+67.0", cpu) # unused frame span
        # A bracket that measures 50 of 60 ms/s misses by more than the noise.
        cpu = rendered(self.page_of("short", bracket_capture(burn=50.0)))["cpu"]
        self.assertIn("Here 0 of 14 readings are within the noise.", cpu)



# Baseline.Tick.AvgUs measures idle work per call. Gamma's tick includes a manual flush,
# making it tens of times longer.
IDLE_TICK = {"Alpha": (1.0, 0.80), "Beta": (1.25, 0.82), "Gamma": (52.0, 15.0), "Signet": (2.4, 0.88),
             "RemoteEvent": (1.1, 0.79), "CpuCalibration": (1.3, 0.81)}


def load_capture(mode="first", ticks=True, run_id="span-run", late=None, engine=False, labels=None, label_probe=False,
                 cold_start=False, copies=None, packed=None) -> str:
    """Build a capture with setup at the start or at each turn. The first mode loads
    CpuCalibration as ballast. Use late to delay one library and record why. Include
    the call probe and Signet's clock, fresh in S1@20 and mixed elsewhere.

    Enable ticks for idle times and engine for Sign2048, Defer and a client without
    EncodingService. Set profiler labels and the final label probe separately. Use
    cold_start to load the empty entry last. Copies loaded after Signet run ahead of
    it each frame. Supply packed texts by entry and scenario.
    """
    signet = {None: ["Signet"], "ahead": ["Signet", "SignetSigned", "SignetOff"],
              "behind": ["SignetSigned", "SignetOff", "Signet"]}[copies]
    out = []
    for rec in lines_of(bracket_capture()):
        rec["RunId"] = run_id
        if rec["Type"] == "Run":
            if labels is not None:
                rec.setdefault("Config", {})["ProfilerLabels"] = labels
            rec["RunInfo"]["Loading"] = mode
            rec["Loading"] = {"Mode": mode}
            if mode == "first":
                rec["Loading"].update(Order=["Alpha", "Beta", "Gamma", *signet, "RemoteEvent", "CpuCalibration"]
                                      + (["ColdStart"] if cold_start else []), Ballast=["CpuCalibration"])
        elif rec["Type"] == "Setup" and mode == "first":
            rec["Loaded"] = "turn" if rec["Lib"] == late else "first"
            if rec["Lib"] == late:
                rec["LoadedAtTurn"] = "it stalls the server from its setup on"
        elif rec["Type"] == "Result":
            words = (packed or {}).get((rec["Lib"], rec["Scenario"]))
            if words:
                rec["Summary"]["Note"] = "; ".join(filter(None, [rec["Summary"].get("Note"), "Packed texts: " + words]))
            srv, cli = IDLE_TICK[rec["Lib"]]
            if ticks:
                flush = {"Calls": 120, "AvgUs": srv - 1.0} if rec["Lib"] == "Gamma" else None
                rec["Server"]["Baseline"] = {"Tick": {"AvgUs": srv, "Calls": 121}, **({"Flush": flush} if flush else {})}
                for c in rec["Clients"]:
                    c["Baseline"] = {"Tick": {"AvgUs": cli, "Calls": 480}}
            if rec["Lib"] == "Signet":
                fresh = rec["Scenario"] == "EntitiesMoving20" and mode == "turn"
                rec["Summary"].update(SrvLibClockWindow=REAL.index(rec["Scenario"]) + 1, CliLibClockWindow=1)
                if fresh:
                    rec["Summary"].update(SrvLibFlushP50Us=84.5, CliLibFlushP50Us=24.4)
        elif rec["Type"] == "Done":
            if label_probe:
                series = lambda p50: {"N": 200, "MeanUs": p50, "P50Us": p50, "P90Us": p50 + 0.3}
                realm = lambda fixed, after: {"Made": 1000, "Block": 100, "Clock": series(0.1), "Fixed": series(fixed),
                                              "FixedAfter": series(after), "New": dict(series(after), N=1000),
                                              "NewBlocks": [fixed, after]}
                out.append({"Type": "LabelProbe", "RunId": run_id, "ProfilerLabels": bool(labels),
                            "Server": realm(1.2, 2.5), "Clients": {"Player2": realm(0.5, 0.62), "Player1": False}})
            out.append({"Type": "CallProbe", "RunId": run_id, "Players": 2, "Server": {
                "FireClient150": {"Bytes": 150, "Rate": 20, "Call": {"N": 40, "MeanUs": 6.5, "P50Us": 6.2, "P90Us": 8.0},
                                  "Make": {"N": 40, "MeanUs": 1.1, "P50Us": 1.0, "P90Us": 1.4}}},
                "Clients": {"Player2": {"FireServer150": {"Bytes": 150, "Rate": 60,
                                                          "Call": {"N": 120, "MeanUs": 3.4, "P50Us": 3.3, "P90Us": 4.0},
                                                          "Make": {"N": 120, "MeanUs": 0.6, "P50Us": 0.6, "P90Us": 0.7}}},
                            "Player1": False}})
            if engine:
                probe = out[-1]
                probe["Server"]["Sign2048"] = {"Bytes": 2048, "Rate": 20,
                                               "Call": {"N": 40, "MeanUs": 18.5, "P50Us": 17.25, "P90Us": 22.0},
                                               "Make": {"N": 40, "MeanUs": 1.6, "P50Us": 1.5, "P90Us": 1.9}}
                probe["Server"]["Defer"] = {"Rate": 20, "Call": {"N": 40, "MeanUs": 9.0, "P50Us": 8.75, "P90Us": 12.0},
                                            "Xpcall": {"N": 40, "MeanUs": 0.9, "P50Us": 0.85, "P90Us": 1.1}}
                probe["Clients"]["Player2"]["Hash73"] = {"Bytes": 73, "Rate": 20,
                                                         "Absent": "EncodingService is missing on this engine"}
        out.append(rec)
    return capture_text(out)


class LabelDataTests(unittest.TestCase):
    """Check the profiler label setting and the probe after the last pair."""

    def test_the_run_carries_its_profiler_labels_and_label_probe(self):
        tmp = Path(tempfile.mkdtemp(prefix="bench-report-labels-"))
        try:
            src = tmp / "labels.txt"
            src.write_text(load_capture(labels=True, label_probe=True), encoding="utf-8")
            run = report.build_dataset([str(src)])["runs"][0]
            self.assertIs(run["profilerLabels"], True)
            self.assertEqual([(c["realm"], c["fixedUs"], c["afterUs"], c["made"]) for c in run["labelProbe"]],
                             [("server", 1.2, 2.5, 1000), ("client 2", 0.5, 0.62, 1000)])
            src.write_text(load_capture(), encoding="utf-8")
            plain = report.build_dataset([str(src)])["runs"][0]
            self.assertNotIn("labelProbe", plain, "no probe: nothing")
            self.assertNotIn("profilerLabels", plain, "a Run record without the key: nothing")
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


class LoadingDataTests(unittest.TestCase):
    """Check load order, delayed setup, idle ticks and the call probe."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-loading-"))
        cls.src = cls.tmp / "loading.txt"
        cls.src.write_text(load_capture(late="Beta"), encoding="utf-8")
        cls.dataset = report.build_dataset([str(cls.src)])

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_rows_carry_the_idle_tick_but_where_it_held_a_manual_flush(self):
        rows = {(r["lib"], r["scen"]): r for r in self.dataset["rows"]}
        alpha, gamma = rows[("Alpha", "EntitiesMoving20")], rows[("Gamma", "EntitiesMoving20")]
        self.assertEqual((alpha["SrvIdleTickUs"], alpha["CliIdleTickUs"]), (1.0, 0.8))
        self.assertNotIn("SrvIdleTickUs", gamma, "its tick held its manual flush")
        self.assertEqual(gamma["CliIdleTickUs"], 15.0, "the clients' did not")
        self.assertEqual(report.idle_tick_us({"Server": {"Baseline": {"Tick": {"AvgUs": 2.0}, "Flush": {"Calls": 0}}},
                                              "Clients": [{"Baseline": {"Tick": {"AvgUs": 1.0}}},
                                                          {"Baseline": {"Tick": {"AvgUs": 2.0}}}, {}]}),
                         {"SrvIdleTickUs": 2.0, "CliIdleTickUs": 1.5})
        self.assertEqual(report.idle_tick_us({"Server": {}}), {}, "a capture without the idle tick: nothing")

    def test_the_run_says_how_it_loaded_and_carries_its_call_probe(self):
        run = self.dataset["runs"][0]
        self.assertEqual((run["loading"], run["ballast"]), ("first", 1))
        self.assertEqual([(c["realm"], c["variant"], c["p50Us"], c["makeP50Us"]) for c in run["callProbe"]],
                         [("server", "FireClient150", 6.2, 1.0), ("client 2", "FireServer150", 3.3, 0.6)])
        self.assertEqual([(s["lib"], s.get("loadedAtTurn")) for s in self.dataset["setups"] if s.get("loadedAtTurn")],
                         [("Beta", "it stalls the server from its setup on")])
        silent = self.tmp / "silent.txt"
        silent.write_text(bracket_capture(), encoding="utf-8")
        run = report.build_dataset([str(silent)])["runs"][0]
        self.assertEqual(run["loading"], "turn", "a run that does not say loaded at its turns")
        self.assertNotIn("callProbe", run)
        self.assertNotIn("ballast", run)


@unittest.skipUnless(NODE, "node not installed")
class LoadingPageTests(unittest.TestCase):
    """Check setup and drift notes, call costs and clocks. CPU comparisons require
    matching load policies.
    """

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-loading-page-"))
        cls.page = cls.page_of(cls, "first", load_capture(late="Beta"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text, previous=None):
        src = self.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        page = self.tmp / (name + ".html")
        args = [str(src), "--out", str(page), "--date", "2026-11-19"]
        if previous is not None:
            prev = self.tmp / (name + "-prev.txt")
            prev.write_text(previous, encoding="utf-8")
            args += ["--previous", str(prev), "--previous-date", "2026-11-18"]
        quiet_main(args)
        return page

    def test_the_notes_say_how_the_run_loaded(self):
        notes = rendered(self.page)["notes"].replace("’", "'")
        self.assertIn("Loading. Every library was set up before the first pair, in run order, each inside a bracket zone "
                      "of its own (Config.LoadAll), so every pair ran with the same libraries loaded, 1 library of them as "
                      "ballast, set up and never measured. Set up at its turn instead: Beta (it stalls the server from its "
                      "setup on).", notes)
        self.assertNotIn("ColdStart", notes)
        sink = rendered(self.page_of("sink", load_capture(cold_start=True)))["notes"].replace("’", "'")
        self.assertIn("ballast, set up and never measured. After them a do-nothing entry (ColdStart: never run, never "
                      "ranked) was set up last, so its frame callbacks run ahead of those the libraries connected at "
                      "set-up and take the frame's cold start, which would otherwise fall on the last library loaded.", sink)
        turn = rendered(self.page_of("turn", load_capture(mode="turn")))["notes"].replace("’", "'")
        self.assertIn("Loading. Each library was set up at its first turn and stayed loaded", turn)

    def test_the_notes_say_where_signets_copies_ran(self):
        self.assertNotIn("Signet’s unranked entries were set up", rendered(self.page)["notes"])
        ahead = "its idle CPU reads lower than that of a library without copies."
        behind = "their idle CPU reads a little low, the ranked entry's does not."
        for copies, said, not_said in (("ahead", ahead, behind), ("behind", behind, ahead)):
            notes = rendered(self.page_of("copies-" + copies, load_capture(copies=copies)))["notes"].replace("’", "'")
            self.assertIn(said, notes)
            self.assertNotIn(not_said, notes)
        self.assertEqual(report.copies_of(["Signet", "Alpha", "SignetOff", "ColdStart"]), {"ahead": 1, "behind": 0})
        self.assertIsNone(report.copies_of(["SignetOff", "Alpha"]), "no ranked entry to compare with")

    def test_the_comparison_says_when_the_copies_changed_sides(self):
        def since(name, now, before):
            page = self.page_of(name, load_capture(copies=now), load_capture(copies=before, run_id="before"))
            return rendered(page)["since"].replace("’", "'")
        moved = " Signet's unranked entries ran ahead of its ranked one in each frame and left the processor's caches warm for it"
        self.assertIn("Signet's copies. In the previous run" + moved, since("since-moved", "behind", "ahead"))
        self.assertIn("Signet's copies. In this run" + moved, since("since-back", "ahead", None))
        self.assertNotIn("Signet's copies.", since("since-same", "behind", "behind"))

    PACKED = {("Signet", "MixedStrings"): "name and title as six bits", ("Alpha", "MixedStrings"): "name as ascii"}

    def test_the_notes_name_the_entries_that_pack_texts(self):
        self.assertNotIn("Packed texts.", rendered(self.page)["notes"], "a run without them")
        said = lambda name, packed: re.search(r"Packed texts\. .*? fewer bytes\. (.*?) The other entries",
                                              rendered(self.page_of(name, load_capture(packed=packed)))["notes"])[1]
        self.assertEqual(set(said("packed", self.PACKED).removeprefix("S5: ").rstrip(".").split("; ")),
                         {"Signet Integrity (name and title as six bits)", "Alpha (name as ascii)"})
        self.assertEqual(said("packed-two", {("Alpha", s): "name as ascii" for s in ("MixedStrings", "SmallEvents")}),
                         "S5 and S3: Alpha (name as ascii)." if REAL.index("MixedStrings") < REAL.index("SmallEvents")
                         else "S3 and S5: Alpha (name as ascii).")

    def test_the_comparison_names_the_texts_an_entry_declares_otherwise(self):
        def since(name, now, before, edit=lambda rec: rec):
            previous = capture_text([edit(r) for r in lines_of(load_capture(packed=before, run_id="before"))])
            text = rendered(self.page_of(name, load_capture(packed=now), previous))["since"]
            found = re.search(r"Packed texts\. .*? an entry’s traffic\. (.*?\)\.)(?! S\d)", text)
            return found and set(found[1].rstrip(".").replace("). S", "); S").split("; "))
        signet, alpha = "Signet Integrity (plain → name and title as six bits)", "Alpha (name as ascii → plain)"
        self.assertEqual(since("packed-now", self.PACKED, {("Alpha", "MixedStrings"): "name as ascii"}), {"S5: " + signet})
        self.assertEqual(since("packed-before", {}, {("Alpha", "MixedStrings"): "name as ascii"}), {"S5: " + alpha})
        self.assertIsNone(since("packed-both", self.PACKED, self.PACKED))
        self.assertEqual(since("packed-apart", {("Signet", "MixedStrings"): "name and title as six bits"},
                               {("Alpha", "SmallEvents"): "name as ascii"}), {"S5: " + signet, "S3: " + alpha})

        # Only a full previous result can describe its packed texts.
        def excluded(rec):
            if rec["Type"] == "Result" and (rec["Lib"], rec["Scenario"]) == ("Signet", "MixedStrings"):
                rec.update(Supported=False, Excluded=True, Summary={"Note": "excluded by Config.Exclude", "Unsupported": True})
            return rec
        self.assertIsNone(since("packed-excluded", self.PACKED, {("Alpha", "MixedStrings"): "name as ascii"}, excluded))

    def test_the_drift_check_reads_each_librarys_median_without_manual_flushes(self):
        notes = rendered(self.page)["notes"].replace("’", "'")
        self.assertIn("Run-order drift, server. The harness's own tick (a fixed workload) per call in the idle window before "
                      "each pair, each library's median over its pairs (5 libraries; libraries whose tick holds their manual "
                      "flush left out): lowest 1.00 µs (Alpha), median 1.25, highest 2.40 (Signet Integrity): 2.40×. The same "
                      "work cost 2.4 times as much at one point of this run as at another, over the 1.25× this check allows: "
                      "CPU positions on the server depend on run order in this run.", notes)
        self.assertIn("Run-order drift, client. The harness's own tick (a fixed workload) per call in the idle window before "
                      "each pair, each library's median over its pairs (6 libraries;", notes)
        self.assertIn("lowest 0.79 µs (RemoteEvent), median", notes)
        self.assertIn("highest 15.00 (Gamma): 18.99×", notes, "a client's tick held no flush: Gamma counts there")
        drift = evaluate(self.page, "RC.idleTickDrift([{lib: 'A', x: 1}, {lib: 'A', x: 3}, {lib: 'B', x: 1.2}, {lib: 'C', x: 2.4}, {lib: 'C', x: 2.6}], 'x')")
        self.assertEqual((drift["low"], drift["high"], drift["median"], drift["warn"]),
                         ({"lib": "B", "us": 1.2}, {"lib": "C", "us": 2.5}, 2, True))
        self.assertIsNone(evaluate(self.page, "RC.idleTickDrift([{lib: 'A', x: 1}], 'x')"), "one library: no check")
        # Leave idle ticks unmentioned when absent.
        self.assertNotIn("Run-order drift", rendered(self.page_of("noticks", load_capture(ticks=False)))["notes"])

    def test_the_notes_say_when_profiler_labels_were_on_and_what_the_probe_read(self):
        on = rendered(self.page_of("labels-on", load_capture(labels=True, label_probe=True)))["notes"].replace("’", "'")
        self.assertIn("Profiler labels. This run had MicroProfiler labels on (Config.ProfilerLabels): the idle tick and "
                      "every timed send call hold a debug.profilebegin / profileend pair, with a new label per pair and "
                      "phase, and on live servers that pair cost more the more labels a run had made.", on)
        self.assertIn("Label probe. After the last pair (bench/src/Shared/LabelProbe.luau), one profiler label made before "
                      "cost server 1.20 µs, then 2.50 after 1000 new labels (os.clock around an empty call 0.10); client 2 "
                      "0.50 µs, then 0.62 after 1000 new labels (os.clock around an empty call 0.10).", on)
        off = rendered(self.page_of("labels-off", load_capture(labels=False)))["notes"]
        self.assertNotIn("Profiler labels.", off)
        self.assertNotIn("Label probe.", off)
        self.assertNotIn("Profiler labels.", rendered(self.page)["notes"], "not recorded: nothing said")

    def test_within_the_limit_the_note_says_so(self):
        notes = rendered(self.page)["notes"].replace("’", "'")
        client = notes.split("Run-order drift, client.")[1]
        self.assertIn("over the 1.25× this check allows", client, "15.00 against 0.79")
        calm = load_capture(ticks=True).replace('"AvgUs": 52.0', '"AvgUs": 1.2').replace('"AvgUs": 15.0', '"AvgUs": 0.85')
        calm_notes = rendered(self.page_of("calm", calm))["notes"].replace("’", "'")
        self.assertIn("Within the 1.25× this check allows: run order does not show in the client's CPU figures here.",
                      calm_notes)

    def test_the_cpu_section_shows_the_call_probe(self):
        cpu = rendered(self.page)["cpu"].replace("’", "'")
        self.assertIn("What one remote call costs here", cpu)
        self.assertIn("os.clock around the engine's call alone", cpu)
        self.assertIn("FireClient", cpu)
        self.assertIn("6.20", cpu)
        self.assertIn("client 2", cpu)
        self.assertNotIn("What one remote call costs here", rendered(self.page_of("noprobe", bracket_capture()))["cpu"])
        self.assertNotIn("Hash, Sign and Defer", cpu, "without the engine variants the card says nothing of them")
        self.assertNotIn("xpcall alone", cpu)

    def test_the_call_probe_card_shows_the_engine_variants(self):
        # Signed frames need two hashes. An empty deferred flush measures only xpcall.
        # Give a reason in place of a number for an unavailable variant.
        cpu = rendered(self.page_of("engine", load_capture(late="Beta", engine=True)))["cpu"].replace("’", "'")
        self.assertIn("Hash, Sign and Defer split Signet's per-frame figure", cpu)
        self.assertIn("17.25", cpu)
        self.assertIn("8.75", cpu)
        self.assertIn("xpcall alone, median", cpu)
        self.assertIn("0.85", cpu)
        self.assertIn("absent: EncodingService is missing on this engine", cpu)

    def test_a_librarys_own_clock_is_shown_never_ranked(self):
        page = self.page_of("clock", load_capture(mode="turn"))
        self.assertEqual(computed(page, "C.rankWhy(M('SrvLibFlushP50Us'), 'EntitiesMoving20')"),
                         "shown, never ranked: the library’s own clock, read through its public API: not every library "
                         "has one, and each times its own work its own way")
        text = rendered(page)
        self.assertIn("A library's own flush clock. Where a library reports one", text["notes"].replace("’", "'"))
        self.assertIn("Server: the library's own flush clock, median", text["explorer"].replace("’", "'"))
        positions_before = positions(standings(self.page)["cats"]["CPU"])
        self.assertEqual(positions(standings(page)["cats"]["CPU"]), positions_before, "it moves no position")

    def test_cpu_is_not_compared_with_a_run_that_loaded_differently(self):
        page = self.page_of("vs-turn", load_capture(), previous=load_capture(mode="turn", run_id="prev-run"))
        self.assertEqual(computed(page, "C.loadDiffers"), {"now": "first", "before": "turn"})
        self.assertTrue(computed(page, "C.prevCats.CPU.notComparable"))
        self.assertEqual(computed(page, "C.prevCats.CPU.rows.length"), 0)
        self.assertIsNone(computed(page, "C.prevOverall"), "the overall standing holds CPU")
        self.assertTrue(computed(page, "C.prevCats.Bandwidth.measured && C.prevCats.Bandwidth.rows.length > 0"),
                        "bytes compare as before")
        self.assertTrue(computed(page, "C.prevCats.Latency.measured && C.prevCats.Latency.rows.length > 0"),
                        "latency compares as before")
        self.assertIsNone(computed(page, "C.prevMetrics.SrvSpanCpuMsPerSec"))
        text = rendered(page)
        since = text["since"].replace("’", "'")
        self.assertIn("Loading. CPU positions and times are not comparable with 2026-11-18, Roblox server: that run had "
                      "each library set up at its first turn, this one every library set up before the first pair", since)
        self.assertIn("Standing BandwidthLatency\n", since, "the CPU and overall standings leave the position changes")
        self.assertIn("CPU positions and times are not comparable with 2026-11-18", text["cpu"].replace("’", "'"))
        same = self.page_of("vs-first", load_capture(), previous=load_capture(run_id="prev-run"))
        self.assertIsNone(computed(same, "C.loadDiffers"))
        self.assertTrue(computed(same, "C.prevCats.CPU.measured"))
        # Two runs that both set each library up at its turn compare too.
        turns = self.page_of("turn-vs-turn", load_capture(mode="turn"), previous=load_capture(mode="turn", run_id="prev-run"))
        self.assertIsNone(computed(turns, "C.loadDiffers"))
        self.assertNotIn("not comparable", rendered(turns)["since"])


# Repeated measurements --------------------------------------------------------

REMEASURE_CELLS = {"Server": ["EntitiesMoving20", "EntitiesMoving60", "Booleans", "StateCrowd", "StateKeyed"],
                   "Client": ["SmallEvents", "SmallEventsStress", "Burst"]}
# Give idle work in µs per call for the server then the client. Each side runs first
# without allocations and then with them.
DRIFT = {"Alpha": (2.0, 9.0, 1.0, 4.0), "Beta": (2.1, 9.5, 1.1, 4.5), "Gamma": (2.2, 12.0, 1.0, 4.2),
         "Signet": (2.0, 10.0, 1.2, 5.0), "RemoteEvent": (2.4, 11.0, 1.1, 4.1), "CpuCalibration": (2.3, 9.9, 1.0, 4.0)}


def disturbed_why(realm, floor, total):
    limit = max(1.0, 0.5 * max(total, 0.0))
    return f"{'server' if realm == 'Server' else 'client'} floor {floor:.3f} > {limit:.3f} ms/s (total {total:.3f})"


def remeasure_capture(tries=None, rounds=None, drift=True) -> str:
    """Build a capture with absolute and relative limits of 1 and 0.5. Supply floors by
    library and scenario in tries. Keep the first passing attempt or mark the
    narrowest as disturbed. Record each disturbed attempt. Further rounds give a total
    and floors per pair. Enable drift to include idle work on each side.
    """
    tries, rounds = tries or {}, rounds or {}
    out = []

    def attempt_records(rec, realm, total, floors):
        prefix = "Srv" if realm == "Server" else "Cli"
        summary = rec["Summary"]
        limit = max(1.0, 0.5 * max(total, 0.0))
        passed = [i for i, f in enumerate(floors) if f <= limit]
        kept = passed[0] if passed else min(range(len(floors)), key=lambda i: floors[i])
        used = floors[: kept + 1] if passed else floors
        recs = []
        for i, f in enumerate(used):
            if f > limit:
                recs.append({"Type": "Attempt", "RunId": rec["RunId"], "Round": rec["Round"], "Lib": rec["Lib"],
                             "Version": rec["Version"], "Kind": rec["Kind"], "Scenario": rec["Scenario"],
                             "Key": f"{rec['Round']}/{rec['Lib']}/{rec['Scenario']}" + (f"#{i + 1}" if i else ""),
                             "Attempt": i + 1, "Realm": realm, "Disturbed": disturbed_why(realm, f, total),
                             "Again": i + 1 < 3, "MsPerSec": total, "NoiseMsPerSec": f, "SpanNoiseMsPerSec": 4.0})
        summary.update(Attempts=len(used), Attempt=kept + 1)
        summary[prefix + "SpanCpuMsPerSec"] = total
        summary[prefix + "SpanCpuNoiseMsPerSec"] = floors[kept]
        if not passed:
            summary[prefix + "SpanCpuDisturbed"] = disturbed_why(realm, floors[kept], total)
        return recs

    for rec in lines_of(load_capture()):
        if rec["Type"] == "Run":
            rec["Config"]["Remeasure"] = {"Max": 2, "Abs": 1, "Rel": 0.5, "Cells": REMEASURE_CELLS}
            rec["Config"]["DriftWork"] = drift
        elif rec["Type"] == "Result":
            if drift:
                ss, sa, cs, ca = DRIFT[rec["Lib"]]
                rec["Server"]["Baseline"]["Drift"] = {"HeapStartKB": 900.0, "HeapEndKB": 900.0 + sa, "Still": {"AvgUs": ss, "Calls": 60},
                                                      "Alloc": {"AvgUs": sa, "Calls": 60}}
                for c in rec["Clients"]:
                    c["Baseline"]["Drift"] = {"HeapStartKB": 400.0, "HeapEndKB": 400.0 + ca, "Still": {"AvgUs": cs, "Calls": 60},
                                              "Alloc": {"AvgUs": ca, "Calls": 60}}
            realm = next((r for r, scens in REMEASURE_CELLS.items() if rec["Scenario"] in scens), None)
            if realm:
                prefix = "Srv" if realm == "Server" else "Cli"
                pair = (rec["Lib"], rec["Scenario"])
                base = json.loads(json.dumps(rec))
                total = rec["Summary"][prefix + "SpanCpuMsPerSec"]
                out += attempt_records(rec, realm, total, tries.get(pair, [rec["Summary"][prefix + "SpanCpuNoiseMsPerSec"]]))
                for n, (total_n, floors_n) in enumerate(rounds.get(pair, []), start=2):
                    again = json.loads(json.dumps(base))
                    again["Round"] = again["Summary"]["Round"] = n
                    out += attempt_records(again, realm, total_n, floors_n)
                    out.append(again)
        out.append(rec)
    # Put all results before Done even when adding rounds.
    done = [r for r in out if r["Type"] == "Done"]
    return capture_text([r for r in out if r["Type"] != "Done"] + done)


def config_cells() -> dict:
    """Read the scenarios the harness measures again on each side from
    Config.Remeasure.Cells.
    """
    text = (REPO / "bench" / "src" / "Config.luau").read_text(encoding="utf-8")
    block = re.search(r"local REMEASURE: RemeasureConfig = \{(.*?)\n\}", text, re.S).group(1)
    return {realm: re.findall(r'"(\w+)"', ids) for realm, ids in re.findall(r"(\w+) = \{ ([^}]*) \}", block)}


class RemeasureDataTests(unittest.TestCase):
    """Check attempts, unsettled readings and drift work when merging rounds."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-remeasure-"))
        cls.src = cls.tmp / "remeasure.txt"
        cls.src.write_text(remeasure_capture(tries={("Signet", "EntitiesMoving20"): [3.0, 0.5],
                                                    ("Signet", "SmallEventsStress"): [2.0, 1.5, 3.0]}), encoding="utf-8")
        cls.dataset = report.build_dataset([str(cls.src)])
        cls.rows = {(r["lib"], r["scen"]): r for r in cls.dataset["rows"]}

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_the_harness_ranks_the_pages_cells(self):
        # The harness must measure again in the same scenarios and directions the page
        # ranks.
        page = (TOOLS / "report_template.html").read_text(encoding="utf-8")
        real = json.loads(re.search(r"const REALISTIC = (\[.*?\]);", page).group(1).replace("'", '"'))
        want = {}
        for realm, key in (("Server", "SrvSpanCpuMsPerSec"), ("Client", "CliSpanCpuMsPerSec")):
            dirs = re.findall(r"'(\w+)'", re.search(r"key: '" + key + r"'.*?directions: \[([^\]]*)\]", page).group(1))
            want[realm] = [sid for sid in real if DIRECTION[sid] in dirs]
        # Include server CPU in both State sync scenarios.
        want["Server"] += re.findall(r"'(\w+)'", re.search(r"key: 'StateSrvCpuMsPerSec'.*?scenarios: \[([^\]]*)\]", page).group(1))
        self.assertEqual(config_cells(), want)
        self.assertEqual(config_cells(), REMEASURE_CELLS)
        # The page also needs the same default thresholds.
        text = (REPO / "bench" / "src" / "Config.luau").read_text(encoding="utf-8")
        block = re.search(r"local REMEASURE: RemeasureConfig = \{(.*?)\n\}", text, re.S).group(1)
        self.assertEqual((float(re.search(r"Abs = ([\d.]+)", block).group(1)), float(re.search(r"Rel = ([\d.]+)", block).group(1))),
                         tuple(json.loads(re.sub(r"(\w+):", r'"\1":', re.search(r"const UNCERTAIN = (\{[^}]*\});", page).group(1))).values()))

    def test_attempt_records_are_not_results_and_reach_the_pair(self):
        records = collect.parse_lines([self.src.read_text(encoding="utf-8")])
        results = collect.build(records)[0]
        plain = collect.build([r for r in records if r.get("Type") != "Attempt"])[0]
        self.assertEqual(len(results), len(plain), "an Attempt record is never a result")
        tries = {k: [a["Attempt"] for a in v["Attempts"]] for k, v in results.items() if v.get("Attempts")}
        self.assertEqual(sorted((k[2], k[3], v) for k, v in tries.items()),
                         [("Signet Integrity", "EntitiesMoving20", [1]), ("Signet Integrity", "SmallEventsStress", [1, 2, 3])])
        md = collect.render_md(*collect.build(records)).replace("’", "'")
        self.assertIn("## Pairs measured again", md)
        self.assertIn("| EntitiesMoving20 | Signet Integrity | 1 | Server | 1: 4.000 +/- 3.000 | 2 of 2 |", md)
        self.assertIn("| SmallEventsStress | Signet Integrity | 1 | Client | 1: 0.200 +/- 2.000; 2: 0.200 +/- 1.500; 3: 0.200 +/- 3.000 | 2 of 3 (still disturbed) |", md)
        self.assertNotIn("Pairs measured again", collect.render_md(*collect.build(collect.parse_lines([bracket_capture()]))))

    def test_the_rows_carry_the_attempts_and_the_mark(self):
        again, still, clean = (self.rows[("Signet Integrity", s)] for s in ("EntitiesMoving20", "SmallEventsStress", "SmallEvents"))
        self.assertEqual(again["attempts"], [{"round": 1, "of": 2, "kept": 2, "still": None, "tries": [
            {"attempt": 1, "realm": "Server", "msPerSec": 4.0, "noise": 3.0, "why": "server floor 3.000 > 2.000 ms/s (total 4.000)"}]}])
        self.assertEqual(again["SrvSpanCpuNoiseMsPerSec"], 0.5, "the kept attempt's floor")
        self.assertNotIn("SrvSpanCpuDisturbed", again)
        self.assertEqual(still["CliSpanCpuDisturbed"], "client floor 1.500 > 1.000 ms/s (total 0.200) in every attempt")
        self.assertEqual((still["attempts"][0]["of"], still["attempts"][0]["kept"], still["CliSpanCpuNoiseMsPerSec"]), (3, 2, 1.5))
        self.assertTrue(again["remeasured"] and still["remeasured"] and clean["remeasured"])
        self.assertNotIn("attempts", clean, "measured once")
        for key in ("Attempts", "Attempt", "_attempts"):
            self.assertFalse(any(key in r for r in self.dataset["rows"]), key)
        mixed = self.rows[("Signet Integrity", "MixedStrings")]
        self.assertNotIn("remeasured", mixed, "no cell of the standing: no attempt field")
        once = self.tmp / "once.txt"
        once.write_text(load_capture(), encoding="utf-8")
        self.assertFalse(any("remeasured" in r or "attempts" in r for r in report.build_dataset([str(once)])["rows"]))

    def test_the_rows_carry_the_drift_work(self):
        alpha = self.rows[("Alpha", "EntitiesMoving20")]
        self.assertEqual((alpha["SrvIdleStillUs"], alpha["SrvIdleAllocUs"], alpha["SrvIdleHeapKB"], alpha["SrvIdleHeapGrowKB"]),
                         (2.0, 9.0, 900.0, 9.0))
        self.assertEqual((alpha["CliIdleStillUs"], alpha["CliIdleAllocUs"], alpha["CliIdleHeapKB"], alpha["CliIdleHeapGrowKB"]),
                         (1.0, 4.0, 400.0, 4.0))
        self.assertEqual(report.idle_drift({"Server": {"Baseline": {"Drift": {"HeapStartKB": 10, "Still": {"AvgUs": 1.5}}}},
                                            "Clients": [{"Baseline": {"Drift": {"Alloc": {"AvgUs": 2.0}, "HeapStartKB": 5, "HeapEndKB": 4}}},
                                                        {"Baseline": {"Drift": {"Alloc": {"AvgUs": 3.0}}}}, {}]}),
                         {"SrvIdleStillUs": 1.5, "SrvIdleHeapKB": 10, "CliIdleAllocUs": 2.5, "CliIdleHeapKB": 5.0, "CliIdleHeapGrowKB": -1.0})
        self.assertEqual(report.idle_drift({"Server": {"Baseline": {"Tick": {"AvgUs": 1}}}}), {}, "no drift work recorded: nothing")
        off = self.tmp / "nodrift.txt"
        off.write_text(remeasure_capture(drift=False), encoding="utf-8")
        self.assertFalse(any(k.endswith(("IdleStillUs", "IdleAllocUs")) for r in report.build_dataset([str(off)])["rows"] for k in r))

    def test_a_round_still_disturbed_leaves_the_median_to_the_rounds_that_passed(self):
        src = self.tmp / "rounds.txt"
        src.write_text(remeasure_capture(tries={("Signet", "EntitiesMoving20"): [3.0, 3.5, 2.5], ("Beta", "EntitiesMoving20"): [1.3, 1.1, 1.2]},
                                         rounds={("Signet", "EntitiesMoving20"): [(4.6, [0.5]), (4.8, [3.0, 0.4])],
                                                 ("Beta", "EntitiesMoving20"): [(2.2, [1.2, 1.5, 1.4])]}), encoding="utf-8")
        rows = {(r["lib"], r["scen"]): r for r in report.build_dataset([str(src)])["rows"]}
        signet, beta = rows[("Signet Integrity", "EntitiesMoving20")], rows[("Beta", "EntitiesMoving20")]
        # Round one stays disturbed. Merge only the 4.6 and 4.8 readings and their
        # floors.
        self.assertEqual((signet["rounds"], round(signet["SrvSpanCpuMsPerSec"], 9), signet["SrvSpanCpuNoiseMsPerSec"]), (3, 4.7, 0.45))
        self.assertNotIn("SrvSpanCpuDisturbed", signet)
        self.assertEqual([(a["round"], a["of"], a["kept"], bool(a["still"])) for a in signet["attempts"]], [(1, 3, 3, True), (3, 2, 2, False)])
        self.assertEqual(signet["CliSpanCpuMsPerSec"], 0.2, "the other realm keeps every round")
        # If no round settles, keep every reading and the warning.
        self.assertEqual((round(beta["SrvSpanCpuMsPerSec"], 9), round(beta["SrvSpanCpuNoiseMsPerSec"], 9)), (2.1, 1.15))
        self.assertIn("server floor", beta["SrvSpanCpuDisturbed"])
        self.assertEqual(report.undisturbed([{"SrvSpanCpuMsPerSec": 1}, {"SrvSpanCpuMsPerSec": 2}]),
                         [{"SrvSpanCpuMsPerSec": 1}, {"SrvSpanCpuMsPerSec": 2}])


@unittest.skipUnless(NODE, "node not installed")
class RemeasurePageTests(unittest.TestCase):
    """Check how the page treats disturbed pairs and marks uncertain cells."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-remeasure-page-"))
        cls.base = cls.page_of(cls, "base", remeasure_capture())

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text):
        src = self.tmp / (name + ".txt")
        src.write_text(text, encoding="utf-8")
        page = self.tmp / (name + ".html")
        quiet_main([str(src), "--out", str(page), "--date", "2026-12-03"])
        return page

    def test_a_pair_measured_again_and_kept_ranks_as_measured(self):
        page = self.page_of("once", remeasure_capture(tries={("Signet", "SmallEventsStress"): [2.0, 0.05]}))
        self.assertEqual(standings(page)["cats"], standings(self.base)["cats"])
        notes = rendered(page)["notes"].replace("’", "'")
        self.assertIn("Measured again (1 pair). The realm a pair's CPU ranks in for its scenario was disturbed", notes)
        self.assertIn(": Signet Integrity in S3s (client, attempt 2 of 2 kept).", notes)
        self.assertNotIn("Still disturbed", notes)
        self.assertNotIn("Ranked by uncertainty", notes, "the run measured again where needed")
        self.assertNotIn("Measured again", rendered(self.base)["notes"])

    def test_a_still_disturbed_pair_takes_no_rank_in_its_cell(self):
        page = self.page_of("still", remeasure_capture(tries={("Signet", "SmallEventsStress"): [2.0, 1.5, 3.0]}))
        s = standings(page)
        cli = s["metrics"]["CliSpanCpuMsPerSec"]
        self.assertEqual(cli["scenarios"], ["SmallEvents", "SmallEventsStress", "Burst"], "the scenario stays for every library")
        ranks = computed(page, "C.sceneRanks(M('CliSpanCpuMsPerSec'), 'SmallEventsStress')")
        # Removing Signet's leading 0.2 leaves four entries, each one place higher.
        self.assertEqual((ranks["ranks"], ranks["n"]), ({"Gamma": 1, "Beta": 2, "Alpha": 3, "RemoteEvent": 4}, 4))
        self.assertEqual(computed(page, "C.sceneRanks(M('CliSpanCpuMsPerSec'), 'SmallEvents').ranks"),
                         computed(self.base, "C.sceneRanks(M('CliSpanCpuMsPerSec'), 'SmallEvents').ranks"))
        signet = next(r for r in cli["rows"] if r["lib"] == "Signet Integrity")
        self.assertEqual((signet["ranks"], signet["score"]), ({"SmallEvents": 1, "Burst": 1}, 1), "its other cells rank as before")
        self.assertEqual(computed(page, "C.metrics.CliSpanCpuMsPerSec.rows.find((r) => r.lib === 'Signet Integrity').voids"), ["SmallEventsStress"])
        self.assertEqual(s["metrics"]["SrvSpanCpuMsPerSec"], standings(self.base)["metrics"]["SrvSpanCpuMsPerSec"])
        self.assertEqual(positions(s["cats"]["CPU"]), positions(standings(self.base)["cats"]["CPU"]))
        text = rendered(page)
        notes = text["notes"].replace("’", "'")
        self.assertIn(": Signet Integrity in S3s (client, attempt 2 of 3 kept, did not settle).", notes)
        self.assertIn("Did not settle (1 pair). Signet Integrity in S3s: every attempt was disturbed. Such a reading keeps its "
                      "floor (an attempt's narrowest; over several rounds, the rounds' merged floor), is shown with \"did not settle\" and takes part in no other entry's rank. For its own "
                      "entry the cell counts as the worse of two numbers", notes.replace("“", '"').replace("”", '"'))
        self.assertEqual(computed(page, "M('CliSpanCpuMsPerSec').unranked(C.cur.byScen.get('SmallEventsStress').find((r) => r.lib === 'Signet Integrity'))"),
                         "did not settle: client floor 1.500 > 1.000 ms/s (total 0.200) in every attempt")

    def test_a_reading_that_fails_only_at_one_cpu_speed_counts_as_one_that_did_not_settle(self):
        # Results of format 22 can mark a reading this way that passed in the game. It
        # earns no place. Describe the swing without claiming another attempt.
        records = lines_of(remeasure_capture())
        for rec in records:
            if rec["Type"] == "Result" and rec["Lib"] == "Signet" and rec["Scenario"] == "SmallEventsStress":
                rec["Summary"]["CliSpanCpuDisturbed"] = "at one CPU speed: client floor 3.1 ms/s, over 1 ms/s and 0.5 x its total"
        page = self.page_of("speed", capture_text(records))
        cli = standings(page)["metrics"]["CliSpanCpuMsPerSec"]
        self.assertEqual(next(r for r in cli["rows"] if r["lib"] == "Signet Integrity")["ranks"], {"SmallEvents": 1, "Burst": 1})
        self.assertEqual(computed(page, "C.metrics.CliSpanCpuMsPerSec.rows.find((r) => r.lib === 'Signet Integrity').voids"), ["SmallEventsStress"])
        notes = rendered(page)["notes"].replace("’", "'")
        self.assertIn("Did not settle (1 pair). Signet Integrity in S3s: its floor is too wide once the idle level is taken at "
                      "the measured window's CPU speed (the attempt the run kept passed as it was read).", notes)
        self.assertNotIn("every attempt was disturbed", notes)

    def test_the_notes_say_how_far_the_cpu_speed_moved_the_readings(self):
        records = lines_of(remeasure_capture())
        for rec in records:
            if rec["Type"] == "Result" and rec["Lib"] == "Signet" and rec["Scenario"] == "SmallEventsStress":
                idle = {"ResN": 120, "LibMs": 7.68, "ResMs": 127.68}
                span = {"Method": "bracket", "BracketMsPerSec": 3.0, "BracketAsReadMsPerSec": 3.81,
                        "BracketIdleFactors": [collect.SPEED_CAP, 1.0]}
                rec["Clients"] = [dict(c, Baseline={"Sums": idle}, Quiet={"Sums": dict(idle)}, SpanCpu=span) for c in rec["Clients"]]
        notes = rendered(self.page_of("speed-note", capture_text(records)))["notes"].replace("’", "'")
        self.assertIn("One CPU speed. The PC's speed moves while a pair runs", notes)
        self.assertIn("In this run, on the clients an idle frame took 1.00 to 1.00 × its round's median (the middle 90%), and "
                      "2 readings moved by 0.81 ms/s (median), 0.81 at most (held at the limit: Signet Integrity 2).", notes)
        self.assertNotIn("One CPU speed", rendered(self.base)["notes"], "a run without the windows' sums")

    def test_an_entry_disturbed_in_every_cell_leaves_that_metric_alone(self):
        tries = {("Signet", s): [2.0, 1.5, 3.0] for s in REMEASURE_CELLS["Client"]}
        page = self.page_of("all", remeasure_capture(tries=tries))
        s = standings(page)
        cli = s["metrics"]["CliSpanCpuMsPerSec"]
        self.assertEqual(cli["scenarios"], ["SmallEvents", "SmallEventsStress", "Burst"])
        self.assertNotIn("Signet Integrity", positions(cli))
        why = next(e["why"] for e in cli["excluded"] if e["lib"] == "Signet Integrity")
        self.assertEqual(why, ["no client CPU reading of it settled (S3, S3s, S7: every attempt was disturbed), so it has no standing here"])
        self.assertEqual(s["metrics"]["SrvSpanCpuMsPerSec"], standings(self.base)["metrics"]["SrvSpanCpuMsPerSec"], "its server cells rank as before")

    def test_a_partial_total_still_takes_the_scenario_out(self):
        # Partial coverage takes precedence over disturbance and removes the scenario.
        text = remeasure_capture(tries={("Signet", "SmallEventsStress"): [2.0, 1.5, 3.0]})
        recs = lines_of(text)
        for rec in recs:
            if rec["Type"] == "Result" and rec["Lib"] == "Signet" and rec["Scenario"] == "SmallEventsStress":
                rec["Summary"]["CliSpanCpuPartial"] = "a client's markers were not placed"
        page = self.page_of("partial", capture_text(recs))
        self.assertNotIn("SmallEventsStress", standings(page)["metrics"]["CliSpanCpuMsPerSec"]["scenarios"])

    def test_the_drift_work_is_shown_beside_the_drift_check(self):
        notes = rendered(self.base)["notes"].replace("’", "'")
        self.assertIn("Drift work. In the settling wait before each pair's idle window, where no measured window is open "
                      "(Config.DriftWork), the harness times two fixed workloads", notes)
        self.assertIn("on the server, the workload that allocates nothing 2.00 / 2.15 / 2.40 µs a call, the allocating one 9.00 / 9.95 / 12.00 µs a call, "
                      "the heap at the work's start 900.00 / 900.00 / 900.00 KB, its growth while the work ran 9.00 / 9.95 / 12.00 KB", notes)
        self.assertIn("on the clients, the workload that allocates nothing 1.00 / 1.05 / 1.20 µs a call", notes)
        self.assertLess(notes.index("Run-order drift, client."), notes.index("Drift work."))
        self.assertIn("Never ranked.", notes.split("Drift work.")[1])
        # Warn when the allocating workload varies by more than a factor of two.
        self.assertIn("Allocation drift, server. The drift work's allocating workload (below) per call, each library's "
                      "median over its pairs: lowest 9.00 µs", notes)
        self.assertIn("Within the 2× this check allows.", notes.split("Allocation drift, server.")[1].split("Allocation drift")[0])
        self.assertLess(notes.index("Run-order drift, server."), notes.index("Allocation drift, server."))
        moved = evaluate(self.base, "RC.allocDrift([{lib: 'A', x: 4}, {lib: 'B', x: 36}, {lib: 'C', x: 35}], 'x')")
        self.assertEqual((moved["ratio"], moved["warn"]), (9, True))
        self.assertFalse(evaluate(self.base, "RC.allocDrift([{lib: 'A', x: 4}, {lib: 'B', x: 7.9}], 'x')")["warn"])
        self.assertNotIn("Allocation drift", rendered(self.page_of("nodrift3", remeasure_capture(drift=False)))["notes"])
        self.assertNotIn("Drift work", rendered(self.page_of("nodrift", remeasure_capture(drift=False)))["notes"])
        self.assertEqual(standings(self.page_of("nodrift2", remeasure_capture(drift=False)))["cats"], standings(self.base)["cats"])

    def test_uncertain_cells_rank_as_measured_and_are_marked(self):
        recs = lines_of(load_capture())
        for rec in recs:
            if rec["Type"] == "Result" and rec["Lib"] == "Signet" and rec["Scenario"] in ("EntitiesMoving20", "SmallEventsStress"):
                prefix = "Srv" if rec["Scenario"] == "EntitiesMoving20" else "Cli"
                rec["Summary"][prefix + "SpanCpuNoiseMsPerSec"] = 2.5 if prefix == "Srv" else 1.05
        page = self.page_of("unsure", capture_text(recs))
        self.assertEqual(computed(page, "RC.uncertainCells(C.cur).map((c) => [c.lib, c.sid, c.key])"),
                         [["Signet Integrity", "EntitiesMoving20", "SrvSpanCpuMsPerSec"], ["Signet Integrity", "SmallEventsStress", "CliSpanCpuMsPerSec"]])
        # Uncertainty labels alone must leave the standings unchanged.
        same = subprocess.run([NODE, "-e", WITHOUT_REMEASURE, str(page)], capture_output=True, text=True, encoding="utf-8", check=True)
        self.assertEqual(same.stdout.strip(), "same")
        text = rendered(page)
        notes = text["notes"].replace("’", "'")
        self.assertIn("Ranked by uncertainty (2 cells). This run did not measure a disturbed pair again "
                      "(Config.Remeasure off). In Signet Integrity S1@20 (server 4.000 "
                      "± 2.500), Signet Integrity S3s (client 0.200 ± 1.050) the CPU total's noise floor is wider than both "
                      "1 ms/s and 0.25 × the total", notes)
        self.assertIn("Such a cell ranks by its uncertainty, not by a low cost", notes)
        self.assertEqual(text["cpu"].count("uncertain"), 1, "Signet's cell in the scenario shown")
        # A floor of 2 is exactly 25% of 8. Leave it unmarked, along with span readings
        # and pairs already measured again.
        self.assertEqual(evaluate(page, "((M) => [RC.uncertain(M, {status: 'ok', SrvSpanCpuMethod: 'bracket', SrvSpanCpuMsPerSec: 8, SrvSpanCpuNoiseMsPerSec: 2}),"
                                        " RC.uncertain(M, {status: 'ok', SrvSpanCpuMethod: 'span', SrvSpanCpuMsPerSec: 0.2, SrvSpanCpuNoiseMsPerSec: 2}),"
                                        " RC.uncertain(M, {status: 'ok', SrvSpanCpuMethod: 'bracket', SrvSpanCpuMsPerSec: 0.2, SrvSpanCpuNoiseMsPerSec: 0.9}),"
                                        " RC.uncertain(M, {status: 'ok', SrvSpanCpuMethod: 'bracket', SrvSpanCpuMsPerSec: 8, SrvSpanCpuNoiseMsPerSec: 2.01}),"
                                        " RC.uncertain(M, {status: 'ok', remeasured: true, SrvSpanCpuMethod: 'bracket', SrvSpanCpuMsPerSec: 4, SrvSpanCpuNoiseMsPerSec: 3})])(RC.METRICS.find((m) => m.key === 'SrvSpanCpuMsPerSec'))"),
                         [False, False, False, True, False])
        self.assertNotIn("Ranked by uncertainty", rendered(self.base)["notes"])

    def test_the_off_switch_marks_its_cells(self):
        recs = lines_of(remeasure_capture())
        for rec in recs:
            if rec["Type"] == "Run":
                rec["Config"]["Remeasure"] = False
            elif rec["Type"] == "Result":
                rec["Summary"].pop("Attempts", None)
                rec["Summary"].pop("Attempt", None)
                if rec["Lib"] == "Signet" and rec["Scenario"] == "Burst":
                    rec["Summary"]["CliSpanCpuNoiseMsPerSec"] = 1.2
        notes = rendered(self.page_of("off", capture_text(recs)))["notes"]
        self.assertIn("Ranked by uncertainty (1 cell).", notes)
        self.assertIn("Signet Integrity S7 (client 0.200 ± 1.200)", notes)


# Attempt records and merged rounds --------------------------------------------

def merge_row(**kw) -> dict:
    """Build a single round for merge_pair with the ranked cells."""
    row = {"_clientOnly": False, "_fromTable": False, "_unsupported": False, "_invalid": False, "_note": "", "_missing": [],
           "_run": 1, "_remeasure": {"Max": 2, "Abs": 1, "Rel": 0.5, "Cells": REMEASURE_CELLS}}
    row.update(kw)
    return row


def client_line(key, client, total, floor) -> dict:
    return {"Type": "ClientResult", "Client": client, "Lib": "Alpha", "Scenario": "SmallEvents", "Key": key,
            "Data": {"SpanCpu": {"Method": "bracket", "MsPerSec": total, "NoiseMsPerSec": floor}}}


class SettleDataTests(unittest.TestCase):
    """Check attempt evidence, client-only captures and instruments across rounds."""

    def test_a_round_with_no_reading_is_missing_not_passed(self):
        rounds = [{"CliSpanCpuMsPerSec": 3.0, "CliSpanCpuNoiseMsPerSec": 4.0, "CliSpanCpuDisturbed": "client floor"}, {"SendUs": 1}]
        self.assertEqual(report.undisturbed(rounds), rounds, "no round passed: the disturbed one stays whole")
        out = report.merge_pair("Alpha", "SmallEvents", [merge_row(**rounds[0]), merge_row(SendUs=1)])
        self.assertEqual((out["CliSpanCpuMsPerSec"], out["CliSpanCpuDisturbed"]), (3.0, "client floor"))
        passed = [rounds[0], {"CliSpanCpuMsPerSec": 2.0}]
        self.assertEqual(report.undisturbed(passed), [{}, {"CliSpanCpuMsPerSec": 2.0}])

    def test_two_settled_rounds_widen_the_floor_to_half_their_distance(self):
        out = report.merge_pair("Alpha", "SmallEvents", [
            merge_row(CliSpanCpuMsPerSec=2.0, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="bracket", _round=1),
            merge_row(CliSpanCpuMsPerSec=2.6, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="bracket", _round=2)])
        self.assertEqual((round(out["CliSpanCpuMsPerSec"], 9), round(out["CliSpanCpuNoiseMsPerSec"], 9)), (2.3, 0.3))
        self.assertNotIn("CliSpanCpuDisturbed", out, "0.3 is within 0.5 x 2.3")
        self.assertEqual(out["roundCpu"], {"realm": "Client", "numbers": [1, 2], "rounds": [[2.0, 0.2, False], [2.6, 0.2, False]]})
        # The merged reading must also pass the run's own settling check.
        far = report.merge_pair("Alpha", "SmallEvents", [
            merge_row(CliSpanCpuMsPerSec=0.5, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="bracket"),
            merge_row(CliSpanCpuMsPerSec=3.5, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="bracket")])
        self.assertEqual((far["CliSpanCpuNoiseMsPerSec"], far["CliSpanCpuDisturbed"]),
                         (1.5, "the rounds' median: client floor 1.500 > 1.000 ms/s (total 2.000)"))
        # Use at least the median absolute deviation across three rounds. Here 1.5
        # exceeds 1.0. One outlier alone leaves the floor unchanged. Skip the check
        # outside ranked scenarios.
        three = report.merge_pair("Alpha", "SmallEvents", [
            merge_row(CliSpanCpuMsPerSec=v, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="bracket") for v in (0.5, 3.5, 2.0)])
        self.assertEqual((three["CliSpanCpuNoiseMsPerSec"], three.get("CliSpanCpuDisturbed")),
                         (1.5, "the rounds' median: client floor 1.500 > 1.000 ms/s (total 2.000)"))
        outlier = report.merge_pair("Alpha", "SmallEvents", [
            merge_row(CliSpanCpuMsPerSec=v, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="bracket") for v in (2.0, 2.1, 20.0)])
        self.assertEqual((outlier["CliSpanCpuNoiseMsPerSec"], outlier.get("CliSpanCpuDisturbed")), (0.2, None))
        other = report.merge_pair("Alpha", "EntitiesMoving20", [
            merge_row(CliSpanCpuMsPerSec=0.5, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="bracket"),
            merge_row(CliSpanCpuMsPerSec=3.5, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="bracket")])
        self.assertEqual((other["CliSpanCpuNoiseMsPerSec"], other.get("CliSpanCpuDisturbed")), (1.5, None))
        # Span totals skip this check.
        span = report.merge_pair("Alpha", "SmallEvents", [
            merge_row(CliSpanCpuMsPerSec=0.5, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="span"),
            merge_row(CliSpanCpuMsPerSec=3.5, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="span")])
        self.assertEqual((span["CliSpanCpuNoiseMsPerSec"], span.get("CliSpanCpuDisturbed")), (1.5, None))

    def test_a_client_round_still_disturbed_leaves_the_median_to_the_rounds_that_passed(self):
        tmp = Path(tempfile.mkdtemp(prefix="bench-report-settle-"))
        try:
            src = tmp / "rounds.txt"
            src.write_text(remeasure_capture(tries={("Alpha", "SmallEvents"): [3.0, 3.5, 2.5]},
                                             rounds={("Alpha", "SmallEvents"): [(0.7, [0.3])]}), encoding="utf-8")
            alpha = next(r for r in report.build_dataset([str(src)])["rows"] if (r["lib"], r["scen"]) == ("Alpha", "SmallEvents"))
            self.assertEqual((alpha["rounds"], alpha["CliSpanCpuMsPerSec"], alpha["CliSpanCpuNoiseMsPerSec"]), (2, 0.7, 0.3))
            self.assertNotIn("CliSpanCpuDisturbed", alpha)
            self.assertEqual(alpha["roundCpu"]["rounds"][0], None, "round 1 did not settle")
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_a_merged_flush_clock_is_the_pairs_only_where_every_round_was(self):
        both = report.merge_pair("Signet", "SmallEvents", [merge_row(SrvLibClockWindow=1, SrvLibFlushP50Us=40.0),
                                                           merge_row(SrvLibClockWindow=2)])
        self.assertNotIn("SrvLibFlushP50Us", both, "round 2's reading was mixed")
        self.assertEqual(both["SrvLibClockWindow"], 1.5)
        one = report.merge_pair("Signet", "SmallEvents", [merge_row(SrvLibClockWindow=1, SrvLibFlushP50Us=40.0)])
        self.assertEqual(one["SrvLibFlushP50Us"], 40.0)

    def test_an_attempt_keeps_its_counters(self):
        self.assertEqual(report.attempt_faults({"LossPct": 2.5, "Server": {"SendErrors": 1, "Corrupt": 0},
                                                "Clients": [{"SendErrors": 2, "Corrupt": 3}, {"Corrupt": 1}]}),
                         {"lost": 2.5, "sendErrors": 3, "corrupt": 4})
        self.assertEqual(report.attempt_faults({"LossPct": 0, "Server": {}, "Clients": []}), {})
        self.assertEqual(report.attempt_faults({"MsPerSec": 1}), {}, "no counters recorded: nothing")

    def test_a_client_only_capture_keeps_the_attempt_the_run_kept(self):
        lines = [client_line("1/Alpha/SmallEvents", "p1", 9.0, 8.0), client_line("1/Alpha/SmallEvents#2", "p1", 2.0, 0.2),
                 client_line("1/Alpha/SmallEvents#3", "p1", 3.0, 0.3)]
        kept = {"Type": "ClientKept", "Client": "p1", "Lib": "Alpha", "Scenario": "SmallEvents", "Key": "1/Alpha/SmallEvents#2",
                "Pair": "1/Alpha/SmallEvents", "Attempt": 2, "Attempts": 3, "Realm": "Client"}
        res = list(collect.build(lines + [kept])[0].values())
        self.assertEqual(len(res), 1)
        self.assertEqual((res[0]["Clients"][0]["SpanCpu"]["MsPerSec"], res[0]["Summary"]["Attempt"], res[0]["Summary"]["Attempts"]), (2.0, 2, 3))
        self.assertNotIn("CliSpanCpuDisturbed", res[0]["Summary"])
        still = dict(kept, Disturbed="client floor 0.300 > 0.100 ms/s (total 3.000)", Attempt=3, Key="1/Alpha/SmallEvents#3")
        res = list(collect.build(lines + [still])[0].values())
        self.assertEqual((res[0]["Clients"][0]["SpanCpu"]["MsPerSec"], res[0]["Summary"]["CliSpanCpuDisturbed"]), (3.0, still["Disturbed"]))
        # Without ClientKept, show the first attempt but leave the pair unranked.
        res = list(collect.build(lines)[0].values())
        self.assertEqual((res[0]["Clients"][0]["SpanCpu"]["MsPerSec"], res[0]["Summary"]["Unranked"]),
                         (9.0, "the capture does not say which of its 3 attempts was kept"))
        self.assertNotIn("CliSpanCpuDisturbed", res[0]["Summary"])
        # A lone first attempt needs no choice.
        res = list(collect.build(lines[:1])[0].values())
        self.assertNotIn("Attempts", res[0]["Summary"])
        # Apply the same choice to client lines beside a printed row.
        row = {"Type": "TableRow", "Lib": "Alpha", "Scenario": "SmallEvents", "Round": 1, "Summary": {"Lib": "Alpha", "Note": ""}}
        res = list(collect.build(lines + [kept, row])[0].values())
        self.assertEqual((len(res), [c["SpanCpu"]["MsPerSec"] for c in res[0]["Clients"]], res[0]["Summary"]["Attempt"]), (1, [2.0], 2))
        res = list(collect.build(lines + [row])[0].values())
        self.assertEqual(([c["SpanCpu"]["MsPerSec"] for c in res[0]["Clients"]], res[0]["Summary"]["Unranked"]),
                         ([9.0], "the capture does not say which of its 3 attempts was kept"))
        self.assertEqual(collect.attempt_of({"Key": "2/A/B#3"}), 3)
        self.assertEqual(collect.attempt_of({"Key": "2/A/B"}), 1)

    def test_the_instruments_are_never_ranked(self):
        tmp = Path(tempfile.mkdtemp(prefix="bench-report-instruments-"))
        try:
            for kind in ("DisturbTest", "PolledTest"):
                recs = lines_of(remeasure_capture())
                for rec in recs:
                    if rec.get("Lib") == "Gamma":
                        rec["Kind"] = kind
                src = tmp / (kind + ".txt")
                src.write_text(capture_text(recs), encoding="utf-8")
                ds = report.build_dataset([str(src)])
                self.assertIn("Gamma", ds["instruments"], kind)
                self.assertTrue(collect.is_disturb_test({"Kind": kind}) or collect.is_polled_test({"Kind": kind}))
                self.assertFalse({"Gamma", "DisturbTest", "PolledTest"} & set(report.PLAIN_REMOTE), "never in the plain-remote set")
                if NODE:
                    page = tmp / (kind + ".html")
                    quiet_main([str(src), "--out", str(page), "--date", "2026-12-03"])
                    st = standings(page)
                    self.assertNotIn("Gamma", st["ranked"], kind)
                    for group in ("cats", "metrics"):
                        for k, v in st[group].items():
                            self.assertNotIn("Gamma", [r["lib"] for r in (v or {}).get("rows") or []], f"{kind}: {group} {k}")
                    self.assertNotIn("Gamma", [r["lib"] for r in st["overall"]["rows"]])
                    self.assertFalse({"Gamma", "DisturbTest", "PolledTest"} & set(computed(page, "RC.PLAIN_REMOTE")))
            self.assertFalse(collect.is_disturb_test({"Kind": "Library"}) or collect.is_polled_test({"Kind": "Library"}))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


@unittest.skipUnless(NODE, "node not installed")
class SettlePageTests(unittest.TestCase):
    """Check that an unsettled reading cannot improve its entry's rank."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-settle-page-"))
        cls.base = RemeasurePageTests.page_of(cls, "base", remeasure_capture())

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text):
        return RemeasurePageTests.page_of(self, name, text)

    def test_the_harness_measures_again_in_the_pages_cpu_cells(self):
        # Apply the page's scenario and direction filters on each side, including server
        # CPU for State sync.
        got = evaluate(self.base, "RC.METRICS.filter((m) => (m.category === 'CPU' || m.key === 'StateSrvCpuMsPerSec') && m.void).map((m) => [m.key, m.scenarios, m.directions])")
        want = {"Server": [], "Client": []}
        for key, scens, dirs in got:
            realm = "Client" if key.startswith("Cli") else "Server"
            # Keep unknown scenarios so a stray registry entry fails the check. Idle
            # draws from every pair's windows and has no separate pair to measure again.
            want[realm] += [s for s in scens if (not dirs or DIRECTION.get(s, dirs[0]) in dirs) and s not in want[realm]
                            and s != "Idle"]
        self.assertEqual(config_cells(), want)

    def test_a_server_reading_that_did_not_settle_takes_no_rank_for_others(self):
        page = self.page_of("srv", remeasure_capture(tries={("Signet", "EntitiesMoving20"): [3.0, 3.5, 2.5]}))
        ranks = computed(page, "C.sceneRanks(M('SrvSpanCpuMsPerSec'), 'EntitiesMoving20').ranks")
        self.assertNotIn("Signet Integrity", ranks)
        self.assertEqual(computed(page, "C.metrics.SrvSpanCpuMsPerSec.rows.find((r) => r.lib === 'Signet Integrity').voids"), ["EntitiesMoving20"])

    def test_a_reading_that_ties_with_everything_counts_without_its_floor(self):
        recs = lines_of(remeasure_capture(tries={("Alpha", "SmallEventsStress"): [50.0, 60.0, 70.0]}))
        for rec in recs:
            if rec["Type"] == "Result" and rec["Lib"] == "Alpha" and rec["Scenario"] == "SmallEventsStress":
                # The worst reading ties everyone with its own floor and comes last
                # without it.
                rec["Summary"]["CliSpanCpuMsPerSec"] = 40.0
        page = self.page_of("tie", capture_text(recs))
        alpha = computed(page, "C.metrics.CliSpanCpuMsPerSec.rows.find((r) => r.lib === 'Alpha')")
        settled = [alpha["ranks"][s] for s in ("SmallEvents", "Burst")]
        n = computed(page, "C.sceneRanks(M('CliSpanCpuMsPerSec'), 'SmallEventsStress').n")
        self.assertLess(sum(settled) / 2, n + 1)
        # Take the worse rank. A wide floor must not let the worst reading win by tying
        # every other entry.
        self.assertEqual(computed(page, "RC.competition(C.sceneRanks(M('CliSpanCpuMsPerSec'), 'SmallEventsStress').entries.concat([{ lib: 'Alpha', v: C.cur.byScen.get('SmallEventsStress').find((r) => r.lib === 'Alpha').CliSpanCpuMsPerSec, f: 50 }]), true).get('Alpha')"), 1)
        self.assertEqual(alpha["counted"], {"SmallEventsStress": n + 1})
        self.assertAlmostEqual(alpha["score"], (sum(settled) + n + 1) / 3)
        base = computed(self.base, "C.metrics.CliSpanCpuMsPerSec.rows.find((r) => r.lib === 'Alpha')")
        self.assertGreaterEqual(alpha["score"], base["score"], "no better than the same reading settled")

    def test_a_cell_where_no_reading_settled_leaves_the_standing_and_says_why(self):
        libs = ("Alpha", "Beta", "Gamma", "Signet", "RemoteEvent")
        page = self.page_of("none", remeasure_capture(tries={(lib, "SmallEventsStress"): [5.0, 6.0, 7.0] for lib in libs}))
        cli = computed(page, "C.metrics.CliSpanCpuMsPerSec")
        self.assertEqual(cli["scenarios"], ["SmallEvents", "Burst"])
        self.assertEqual([(d["sid"], d["why"]) for d in cli["dropped"]],
                         [("SmallEventsStress", "no library’s reading settled there")])
        self.assertFalse(any(r.get("voids") for r in cli["rows"]))

    def test_the_cells_counted_and_the_rank_a_cell_counts_with(self):
        page = self.page_of("cells", remeasure_capture(tries={("Alpha", "SmallEventsStress"): [5.0, 6.0, 7.0]}))
        self.assertEqual(computed(page, "C.cats.CPU.metrics.filter((s) => s.measured).map((s) => s.rows.find((r) => r.lib === 'Alpha')).map((r) => [Object.keys(r.ranks).length, (r.voids || []).length])"),
                         [[3, 0], [2, 1], [6, 0]])
        alpha = "C.metrics.CliSpanCpuMsPerSec.rows.find((r) => r.lib === 'Alpha')"
        counted = computed(page, alpha + ".counted.SmallEventsStress")
        self.assertEqual(computed(page, f"RC.cellRank({alpha}, 'SmallEventsStress')"), f"did not settle, counts as #{counted:.2f}")
        self.assertEqual(computed(page, f"RC.cellRank({alpha}, 'Burst', 5)"), "#%d of 5" % computed(page, alpha + ".ranks.Burst"))
        text = rendered(page)["cpu"]
        self.assertNotIn("still disturbed", text)

    def test_the_notes_count_the_readings_compare_the_rounds_and_list_lossy_attempts(self):
        # A later attempt settles Signet in the same round. Do not count it as a
        # recovery in another round.
        recs = lines_of(remeasure_capture(tries={("Alpha", "SmallEvents"): [3.0, 0.5], ("Beta", "SmallEvents"): [3.0, 3.5, 2.5],
                                                 ("Signet", "SmallEvents"): [3.0, 0.5]},
                                          rounds={("Alpha", "SmallEvents"): [(0.7, [0.3])], ("Beta", "SmallEvents"): [(0.7, [0.3])],
                                                  ("Gamma", "SmallEvents"): [(9.0, [0.3])]}))
        for rec in recs:
            if rec["Type"] == "Attempt" and rec["Lib"] == "Alpha":
                rec.update(LossPct=1.5, Server={"SendErrors": 2, "Corrupt": 0}, Clients=[{"SendErrors": 0, "Corrupt": 1}])
        notes = rendered(self.page_of("notes", capture_text(recs)))["notes"].replace("’", "'")
        self.assertIn("Every figure the page shows for such a pair, its bytes, latency and loss as well as its CPU, is the kept attempt's.", notes)
        self.assertIn("Its payloads hold the same values with another stale-message marker", notes)
        self.assertIn("How the ranked readings settled. Of the ", notes)
        self.assertIn("1 pair settled by another round after one round did not", notes)
        self.assertIn("Between rounds. Over the pairs whose reading settled in both of two rounds of one run: on the clients, ", notes)
        self.assertIn("on the clients, 1 of 2 pairs agree within their two floors combined, round 2 over round 1 15.70 (median); "
                      "of those where a round kept a later attempt, 1 of 1 pair agree within their two floors combined, round 2 over round 1 1.40 (median)", notes)
        self.assertIn("Did not settle (1 pair). Gamma in S3: its rounds lay too far apart (their merged reading failed the test an attempt meets).", notes)
        self.assertIn("Discarded attempts that lost messages (1 attempt). Alpha in S3 (round 1, attempt 1: 1.50% lost, 2 send errors, 1 corrupt payload)", notes)


# Unsettled readings -----------------------------------------------------------

def capture_rounds(edit, rounds=None) -> list[dict]:
    """Add rounds for Alpha in S3. Pass each result and round number to edit."""
    recs = lines_of(remeasure_capture(rounds=rounds or {("Alpha", "SmallEvents"): [(4.0, [0.1])]}))
    for rec in recs:
        if rec["Type"] == "Result" and (rec["Lib"], rec["Scenario"]) == ("Alpha", "SmallEvents"):
            edit(rec, rec["Round"])
    return recs


def mixed_clients(rec: dict) -> None:
    """Measure one client by bracket and the other by span in the same result."""
    for client, method in zip(rec["Clients"], ("bracket", "span")):
        client["SpanCpu"] = {"Method": method, "MsPerSec": 1.0}


def alpha_s3(ds: dict) -> dict:
    return next(r for r in ds["rows"] if (r["lib"], r["scen"]) == ("Alpha", "SmallEvents"))


class UnsettledDataTests(unittest.TestCase):
    """Check attempt selection and the strictest applicable settings across rounds."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="bench-report-unsettled-"))

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def dataset(self, name, recs):
        src = self.tmp / (name + ".txt")
        src.write_text(capture_text(recs), encoding="utf-8")
        return report.build_dataset([str(src)])

    def test_the_kept_attempt_must_be_known_for_any_figure_to_rank(self):
        def line(key, client="p1", total=1.0):
            rec = client_line(key, client, total, 0.01)
            rec["Data"]["Net"] = {"SendKBps": total * 10, "RecvKBps": total}
            return rec
        # Attempt two alone gives no evidence that the run kept it.
        res = list(collect.build([line("1/Alpha/SmallEvents#2")])[0].values())
        self.assertEqual(res[0]["Summary"]["Unranked"], "the capture does not say whether its attempt 2, the only one it holds, was kept")
        # Ambiguous attempts prevent the entire pair from ranking, including bandwidth.
        recs = [line("1/Alpha/SmallEvents"), line("1/Alpha/SmallEvents#2", total=3.0), dict(line("1/Beta/SmallEvents", total=2.0), Lib="Beta")]
        row = alpha_s3(self.dataset("unknown", recs))
        self.assertEqual((row["status"], row["unranked"], row["CliOutKBps"]), ("failed", "the capture does not say which of its 2 attempts was kept", 10))
        self.assertNotIn("CliSpanCpuDisturbed", row)
        if NODE:
            page = self.tmp / "unknown.html"
            quiet_main([str(self.tmp / "unknown.txt"), "--out", str(page), "--date", "2026-12-03"])
            st = standings(page)
            for group in ("cats", "metrics"):
                for k, v in st[group].items():
                    self.assertNotIn("Alpha", [r["lib"] for r in (v or {}).get("rows") or []], f"{group} {k}")
            notes = rendered(page)["notes"].replace("’", "'")
            self.assertIn("Not ranked anywhere (1 pair). Alpha in S3 (the capture does not say which of its 2 attempts was kept).", notes)
            self.assertNotIn("Failed payload checks", notes)

    def test_two_clients_lines_of_one_round_are_not_two_rounds(self):
        recs = [client_line("1/Alpha/SmallEvents", c, t, 0.01) for c, t in (("p1", 1.0), ("p2", 3.0))]
        row = alpha_s3(self.dataset("clients", recs))
        self.assertEqual((row["rounds"], row["status"]), (1, "failed"))
        self.assertEqual(row["unranked"], "the capture holds several clients' lines of a round and not the server's Result, which merges them")
        # Separate rounds with one client each can both rank.
        recs = [client_line(f"{n}/Alpha/SmallEvents", "p1", 1.0, 0.01) for n in (1, 2)]
        row = alpha_s3(self.dataset("rounds", recs))
        self.assertEqual((row["rounds"], row["status"]), (2, "ok"))

    def test_an_instrument_without_its_kind_is_known_by_its_name(self):
        recs = [dict(client_line("1/Alpha/SmallEvents", "p1", n + 1.0, 0.01), Lib=lib)
                for n, lib in enumerate(("DisturbTest", "PolledTest", "StallTest", "LeakTest", "RemoteEvent"))]
        ds = self.dataset("instruments", recs)
        self.assertEqual(sorted(ds["instruments"]), ["DisturbTest", "LeakTest", "PolledTest", "StallTest"])
        self.assertTrue(collect.is_calibration({"Lib": "CpuCalibration"}))
        self.assertFalse(collect.is_disturb_test({"Lib": "DisturbTest", "Kind": "Library"}), "a Kind of its own decides")

    def test_an_attempt_without_a_result_is_kept_on_its_run(self):
        recs = [r for r in lines_of(remeasure_capture(tries={("Alpha", "SmallEvents"): [3.0, 0.5]}))
                if not (r["Type"] == "Result" and (r["Lib"], r["Scenario"]) == ("Alpha", "SmallEvents"))]
        for rec in recs:
            if rec["Type"] == "Attempt":
                rec.update(LossPct=2.0)
        ds = self.dataset("orphan", recs)
        self.assertEqual(ds["runs"][0]["orphanAttempts"], [{"lib": "Alpha", "scen": "SmallEvents", "round": 1, "attempt": 1, "lost": 2.0}])

    def test_the_half_distance_is_unrounded(self):
        out = report.merge_pair("Alpha", "SmallEvents", [
            merge_row(CliSpanCpuMsPerSec=0.0, CliSpanCpuNoiseMsPerSec=0.01, CliSpanCpuMethod="bracket"),
            merge_row(CliSpanCpuMsPerSec=2.001, CliSpanCpuNoiseMsPerSec=0.01, CliSpanCpuMethod="bracket")])
        self.assertGreater(out["CliSpanCpuNoiseMsPerSec"], 1)
        self.assertEqual(out["CliSpanCpuDisturbed"], "the rounds' median: client floor 1.0005 > 1.0000 ms/s (total 1.000)")
        # Equality at the limit still passes.
        at = report.merge_pair("Alpha", "SmallEvents", [
            merge_row(CliSpanCpuMsPerSec=0.0, CliSpanCpuNoiseMsPerSec=0.01, CliSpanCpuMethod="bracket"),
            merge_row(CliSpanCpuMsPerSec=2.0, CliSpanCpuNoiseMsPerSec=0.01, CliSpanCpuMethod="bracket")])
        self.assertNotIn("CliSpanCpuDisturbed", at)

    def test_the_strictest_setting_decides_in_any_order(self):
        def row(value, run, settings):
            return merge_row(CliSpanCpuMsPerSec=value, CliSpanCpuNoiseMsPerSec=0.01, CliSpanCpuMethod="bracket", _run=run,
                             _remeasure=dict({"Max": 2, "Abs": 1, "Rel": 0, "Cells": REMEASURE_CELLS}, **settings))
        a, b = row(2.0, 1, {"Abs": 1}), row(6.0, 2, {"Abs": 10})
        for rounds in ([a, b], [b, a]):
            out = report.merge_pair("Alpha", "SmallEvents", rounds)
            self.assertEqual(out["CliSpanCpuDisturbed"], "the rounds' median: client floor 2.000 > 1.000 ms/s (total 4.000)")
        rel = report.strictest([row(1, 1, {"Abs": 3, "Rel": 0.2}), row(1, 2, {"Abs": 2, "Rel": 0.5})])
        self.assertEqual((rel["Abs"], rel["Rel"]), (2, 0.2))
        # A run with remeasurement disabled contributes no limits. Without any limits
        # there is no merged check.
        off = [row(2.0, 1, {"Max": 0}), merge_row(CliSpanCpuMsPerSec=6.0, CliSpanCpuNoiseMsPerSec=0.01, CliSpanCpuMethod="bracket", _run=2, _remeasure=False)]
        out = report.merge_pair("Alpha", "SmallEvents", off)
        self.assertEqual((out["CliSpanCpuNoiseMsPerSec"], out.get("CliSpanCpuDisturbed")), (2.0, None))
        self.assertIsNone(report.strictest(off))
        out = report.merge_pair("Alpha", "SmallEvents", [row(2.0, 1, {"Max": 0, "Abs": 0.1}), b])
        self.assertIsNone(out.get("CliSpanCpuDisturbed"), "Abs 10 alone: 2.0 is within it")

    def test_one_method_per_cell(self):
        bracket = merge_row(CliSpanCpuMsPerSec=1.0, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="bracket", _round=1)
        span = merge_row(CliSpanCpuMsPerSec=4.0, CliSpanCpuNoiseMsPerSec=0.2, CliSpanCpuMethod="span", _round=2)
        out = report.merge_pair("Alpha", "SmallEvents", [bracket, span])
        self.assertEqual((out["CliSpanCpuMsPerSec"], out["CliSpanCpuMethod"], out["otherMethod"]), (1.0, "bracket", {"Client": 1}))
        self.assertEqual(out["roundCpu"]["rounds"], [[1.0, 0.2, False], None])
        both = report.merge_pair("Alpha", "SmallEvents", [span, dict(span, _round=1, CliSpanCpuMsPerSec=2.0)])
        self.assertEqual((both["CliSpanCpuMethod"], both.get("otherMethod")), ("span", None))
        # Mixed methods leave the round's client reading unsettled.
        def mixed(rec, rnd):
            if rnd == 2:
                mixed_clients(rec)
        row = alpha_s3(self.dataset("mixed", capture_rounds(mixed)))
        self.assertEqual(row["roundCpu"]["rounds"][1], None)
        self.assertEqual(row["rounds"], 2)
        alone = alpha_s3(self.dataset("mixed-alone", [r for r in capture_rounds(mixed) if r.get("Round") != 1 or r["Type"] != "Result"
                                                      or (r["Lib"], r["Scenario"]) != ("Alpha", "SmallEvents")]))
        self.assertEqual(alone["CliSpanCpuDisturbed"], "its clients were read by different methods (bracket, span)")

    def test_a_round_without_the_clock_leaves_no_median(self):
        out = report.merge_pair("Signet", "SmallEvents", [merge_row(SrvLibClockWindow=1, SrvLibFlushP50Us=5.0), merge_row()])
        self.assertNotIn("SrvLibFlushP50Us", out)

    def test_the_rounds_counted_and_compared(self):
        # Use round records with attempts when the second round fails a payload check or
        # lacks a reading.
        def failed(rec, rnd):
            if rnd == 2:
                rec["Summary"].pop("Attempts", None)
                rec["Summary"].pop("Attempt", None)
                rec["Summary"]["Invalid"] = True
        def missing(rec, rnd):
            if rnd == 2:
                for k in [k for k in rec["Summary"] if k.startswith("CliSpanCpu")] + ["Attempts", "Attempt"]:
                    rec["Summary"].pop(k, None)
        for name, edit in (("failed", failed), ("missing", missing)):
            recs = capture_rounds(edit)
            row = alpha_s3(self.dataset(name, recs))
            self.assertEqual(row["roundsTried"], 1, name)
        # Round one on two servers gives no within-run comparison.
        runs = []
        for name in ("first", "second"):
            for rec in lines_of(remeasure_capture()):
                rec["RunId"] = name
                runs.append(rec)
        row = alpha_s3(self.dataset("two-runs", runs))
        self.assertEqual((row["rounds"], row["runs"]), (2, [1, 2]))
        self.assertNotIn("roundCpu", row)


@unittest.skipUnless(NODE, "node not installed")
class UnsettledPageTests(unittest.TestCase):
    """Check how unsettled readings affect the page's scores and notes."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-unsettled-page-"))
        cls.base = RemeasurePageTests.page_of(cls, "base", remeasure_capture())

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text):
        return RemeasurePageTests.page_of(self, name, text)

    def test_making_a_settled_reading_unsettled_does_not_help_its_entry(self):
        # Give the weakest cell a floor wide enough to tie the field. Check 300 random
        # cases too.
        out = subprocess.run([NODE, "-e", UNSETTLED_PROPERTY, str(self.base), "300"], capture_output=True, text=True,
                             encoding="utf-8", check=True)
        got = json.loads(out.stdout)
        self.assertEqual(got["failures"], [])
        self.assertGreaterEqual(got["checked"], 300)

    def test_the_cell_counts_the_mean_of_every_other_scenario(self):
        recs = lines_of(remeasure_capture(tries={("Signet", "SmallEvents"): [3.0, 3.5, 2.5]}))
        for rec in recs:
            if rec["Type"] == "Result" and rec["Lib"] == "Signet" and rec["Scenario"] in REMEASURE_CELLS["Client"]:
                # The lowest reading stays unsettled. The entry leads S3s but comes last
                # in S7.
                rec["Summary"]["CliSpanCpuMsPerSec"] = {"SmallEvents": 0.001, "SmallEventsStress": 0.001, "Burst": 99.0}[rec["Scenario"]]
                rec["Summary"]["CliSpanCpuNoiseMsPerSec"] = 3.0 if rec["Scenario"] == "SmallEvents" else 0.001
        page = self.page_of("mean", capture_text(recs))
        row = computed(page, "C.metrics.CliSpanCpuMsPerSec.rows.find((r) => r.lib === 'Signet Integrity')")
        n = computed(page, "C.sceneRanks(M('CliSpanCpuMsPerSec'), 'Burst').n")
        self.assertEqual(row["ranks"], {"SmallEventsStress": 1, "Burst": n})
        self.assertEqual(row["counted"], {"SmallEvents": (1 + n) / 2}, "the mean of S3s and S7, not one of them")

    def test_a_cpu_realm_with_no_scenario_says_so_above_both_tables(self):
        recs = lines_of(remeasure_capture())
        for rec in recs:
            if rec["Type"] == "Result" and rec["Scenario"] in REMEASURE_CELLS["Client"]:
                rec["Summary"]["CliSpanCpuDisturbed"] = "client floor 9.000 > 1.000 ms/s (total 2.000) in every attempt"
        page = self.page_of("no-client", capture_text(recs))
        self.assertEqual(computed(page, "C.cpuMissing"), ["Client CPU"])
        st = standings(page)
        self.assertTrue(st["cats"]["CPU"]["rows"] and st["overall"]["rows"], "drawn from what was measured")
        text = rendered(page)
        sentence = "No client CPU reading of a ranked entry settled in this run (the notes list them under “Did not settle”), so "
        cpu, overall = text["cpu"], text["overall"]
        self.assertIn(sentence + "the CPU standing rests on the server CPU and client frame cost alone.", cpu)
        self.assertIn(sentence + "the CPU position in the overall standing rests on the server CPU and client frame cost alone.", overall)
        self.assertLess(cpu.index(sentence), cpu.index("1  Alpha"), "above the chart and table")
        self.assertLess(overall.index(sentence), overall.index("Table:"))
        self.assertEqual(computed(self.base, "C.cpuMissing"), [])

    def test_the_notes_give_the_reason_that_applies_and_count_the_round_records(self):
        def edit(rec, rnd):
            if rnd == 2:
                rec["Summary"].pop("Attempts", None)
                rec["Summary"].pop("Attempt", None)
                for k in [k for k in rec["Summary"] if k.startswith("CliSpanCpu")]:
                    rec["Summary"].pop(k)
        recs = capture_rounds(edit, rounds={("Alpha", "SmallEvents"): [(4.0, [0.1])], ("Gamma", "SmallEvents"): [(9.0, [0.3])]})
        for rec in recs:
            if rec["Type"] == "Result" and (rec["Lib"], rec["Scenario"]) == ("Beta", "SmallEventsStress"):
                rec["Summary"]["CliSpanCpuDisturbed"] = "client floor 9.000 > 1.000 ms/s (total 2.000)"
            if rec["Type"] == "Result" and (rec["Lib"], rec["Scenario"]) == ("Beta", "Burst"):
                mixed_clients(rec)
        tried = sum(1 for r in recs if r["Type"] == "Result" and "Attempts" in r["Summary"])
        notes = rendered(self.page_of("reasons", capture_text(recs)))["notes"].replace("’", "'")
        self.assertIn(f"How the ranked readings settled. Of the {tried} readings in the cells", notes)
        self.assertIn("Did not settle (3 pairs). Gamma in S3: its rounds lay too far apart (their merged reading failed the test "
                      "an attempt meets); Beta in S3s: every attempt was disturbed; Beta in S7: its clients were read by "
                      "different methods.", notes)
        self.assertIn("unless it was the last reading of its scenario that could have settled", notes)

    def test_between_rounds_counts_the_ratios_it_left_out(self):
        recs = lines_of(remeasure_capture(rounds={("Alpha", "SmallEvents"): [(0.0, [0.1])], ("Beta", "SmallEvents"): [(0.5, [0.1])]}))
        for rec in recs:
            if rec["Type"] == "Result" and (rec["Lib"], rec["Scenario"]) == ("Alpha", "SmallEvents") and rec["Round"] == 1:
                rec["Summary"]["CliSpanCpuMsPerSec"] = 0.0
        notes = rendered(self.page_of("zero", capture_text(recs)))["notes"].replace("’", "'")
        self.assertIn("Between rounds. Over the pairs whose reading settled in both of two rounds of one run: on the clients, ", notes)
        self.assertIn("(median of 1: 1 pair read 0 in round 1)", notes)
        self.assertIn("a floor that covers both rounds' readings around their mean, not a confidence level", notes)

    def test_the_notes_list_attempts_without_a_result_and_one_method(self):
        recs = [r for r in lines_of(remeasure_capture(tries={("Alpha", "SmallEvents"): [3.0, 0.5]}))
                if not (r["Type"] == "Result" and (r["Lib"], r["Scenario"]) == ("Alpha", "SmallEvents"))]
        for rec in recs:
            if rec["Type"] == "Attempt":
                rec.update(LossPct=2.0)
        notes = rendered(self.page_of("orphan", capture_text(recs)))["notes"].replace("’", "'")
        self.assertIn("Attempts without a Result (1 attempt). Alpha in S3 (round 1, attempt 1: 2.00% lost).", notes)

        def span(rec, rnd):
            if rnd == 2:
                rec["Summary"]["CliSpanCpuMethod"] = "span"
        notes = rendered(self.page_of("method", capture_text(capture_rounds(span))))["notes"].replace("’", "'")
        self.assertIn("One method per cell (1 pair). Alpha in S3 (1 round of the clients read by the span left out).", notes)

    def test_the_later_rounds_note_names_the_scenarios_that_ran(self):
        recs = lines_of(remeasure_capture(rounds={("Alpha", "SmallEvents"): [(1.0, [0.1])]}))
        for rec in recs:
            if rec["Type"] == "Run":
                rec["Config"].update(Repeat=2, LaterRounds=["SmallEvents", "Booleans"])
                rec["LaterRounds"] = ["SmallEvents"]
        notes = rendered(self.page_of("later", capture_text(recs)))["notes"].replace("’", "'")
        self.assertIn("The rounds after the first measured only S3 (Config.LaterRounds), so every other scenario holds one round.", notes)


def bare_result(lib, rnd, total, run_id="r"):
    return {"Type": "Result", "RunId": run_id, "Lib": lib, "Round": rnd, "Scenario": "SmallEvents", "Clients": [],
            "Summary": {"CliSpanCpuMsPerSec": total, "CliSpanCpuNoiseMsPerSec": 0.01, "CliSpanCpuMethod": "bracket", "Attempts": 1, "Attempt": 1}}


def bare_run(run_id="r", abs_=1, rel=0):
    return {"Type": "Run", "RunId": run_id, "FormatVersion": collect.RUN_FORMAT,
            "Config": {"Repeat": 2, "Remeasure": {"Max": 2, "Abs": abs_, "Rel": rel, "Cells": {"Client": ["SmallEvents"]}}}}


class CorrectionDataTests(unittest.TestCase):
    """Check settling decisions at the limits of floating-point precision."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="bench-report-correction-"))

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def dataset(self, files):
        paths = []
        for name, recs in files:
            src = self.tmp / name
            src.parent.mkdir(parents=True, exist_ok=True)
            src.write_text(capture_text(recs), encoding="utf-8")
            paths.append(str(src))
        return report.build_dataset(paths)

    def test_the_merged_test_compares_the_numbers_as_written(self):
        def verdict(a, b, abs_, rel):
            rounds = [merge_row(CliSpanCpuMsPerSec=v, CliSpanCpuNoiseMsPerSec=0.01, CliSpanCpuMethod="bracket",
                                _remeasure={"Max": 2, "Abs": abs_, "Rel": rel, "Cells": REMEASURE_CELLS}) for v in (a, b)]
            return report.merge_pair("Alpha", "SmallEvents", rounds).get("CliSpanCpuDisturbed")
        # Half of 2.002 is 1.001. A binary difference of 1.0010000000000001 should still
        # pass at the relative limit.
        self.assertIsNone(verdict(1.001, 3.003, 1, 0.5))
        self.assertIsNone(verdict(1.001, 3.0028, 1, 0.5))
        self.assertEqual(verdict(1.001, 3.0032, 1, 0.5), "the rounds' median: client floor 1.0011 > 1.0010 ms/s (total 2.002)")
        # Check the absolute limit too.
        self.assertIsNone(verdict(0.5, 2.5, 1, 0.5))
        self.assertEqual(verdict(0.5, 2.5002, 1, 0.5), "the rounds' median: client floor 1.0001 > 1.0000 ms/s (total 1.500)")

    def test_two_anonymous_logs_of_one_name_are_two_runs(self):
        def anonymous(rnd, total):
            return [{k: v for k, v in rec.items() if k != "RunId"} for rec in (bare_run(), bare_result("Alpha", rnd, total))]
        ds = self.dataset([("day1/all.json", anonymous(1, 2.0)), ("day2/all.json", anonymous(2, 4.0))])
        row = alpha_s3(ds)
        self.assertEqual((len(ds["runs"]), row["runs"]), (2, [1, 2]))
        self.assertNotIn("roundCpu", row, "two runs' rounds are not two rounds of one run")

    def test_the_runs_kept_do_not_depend_on_the_order_of_the_logs(self):
        a = [bare_run("x"), bare_result("Alpha", 1, 0.0, "x"), bare_result("Alpha", 2, 4.0, "x"), bare_result("Beta", 1, 3.0, "x")]
        b = [bare_run("y", abs_=10), bare_result("Alpha", 1, 0.0, "y"), bare_result("Alpha", 2, 4.0, "y"), bare_result("Gamma", 1, 3.0, "y")]
        ab = alpha_s3(self.dataset([("ab/a.json", a), ("ab/b.json", b)]))
        ba = alpha_s3(self.dataset([("ba/b.json", b), ("ba/a.json", a)]))
        self.assertEqual(ab.get("CliSpanCpuDisturbed"), ba.get("CliSpanCpuDisturbed"))
        self.assertEqual(ab.get("CliSpanCpuDisturbed"), "the rounds' median: client floor 2.000 > 1.000 ms/s (total 2.000)",
                         "run x, whose id sorts first, is kept")

    def test_a_later_turn_of_a_pair_is_left_out(self):
        first = bare_result("Alpha", 1, 1.0)
        ds = self.dataset([("turns.json", [bare_run(), first, dict(first, Summary=dict(first["Summary"], CliSpanCpuMsPerSec=5.0))])])
        row = alpha_s3(ds)
        self.assertEqual((row["CliSpanCpuMsPerSec"], row["laterTurns"], row["rounds"]), (1.0, 1, 1))
        self.assertNotIn("laterTurns", alpha_s3(self.dataset([("once.json", [bare_run(), first, first])])))

    def test_a_resumed_run_says_where_it_starts(self):
        run = bare_run()
        run["Config"].update(StartAfter="Beta", Repeat=1)
        ds = self.dataset([("resumed.json", [run, bare_result("Gamma", 1, 1.0)])])
        self.assertEqual(ds["runs"][0]["resumed"], {"key": "StartAfter", "lib": "Beta"})
        self.assertNotIn("resumed", self.dataset([("main.json", [bare_run(), bare_result("Gamma", 1, 1.0)])])["runs"][0])

    def test_each_realm_counts_the_rounds_of_another_method(self):
        bracket = merge_row(SrvSpanCpuMsPerSec=1.0, SrvSpanCpuNoiseMsPerSec=0.2, SrvSpanCpuMethod="bracket", _round=1)
        span = merge_row(SrvSpanCpuMsPerSec=4.0, SrvSpanCpuNoiseMsPerSec=0.2, SrvSpanCpuMethod="span", _round=2)
        out = report.merge_pair("Alpha", "Booleans", [bracket, span])
        self.assertEqual((out["SrvSpanCpuMsPerSec"], out["otherMethod"]), (1.0, {"Server": 1}))

    def test_a_client_round_without_the_clock_leaves_no_median(self):
        out = report.merge_pair("Signet", "SmallEvents", [merge_row(CliLibClockWindow=1, CliLibFlushP50Us=5.0), merge_row()])
        self.assertNotIn("CliLibFlushP50Us", out)


CORNER_SCENS = ("SmallEvents", "SmallEventsStress", "Burst", "Booleans")


def corner_data(page: Path, cells) -> dict:
    """Build CPU data for entries A to E. Rows index CORNER_SCENS and columns index
    entries. Each value is a settled bracket total with zero floor. None means the
    pair never ran.
    """
    data = json.loads(re.search(r'id="report-data">(.*?)</script>', page.read_text(encoding="utf-8"), re.S).group(1))
    data["previous"] = None
    cur = data["current"]
    cur.update(rows=[], security=[], calibration={}, instruments={}, variants={},
               scenarios=[s for s in cur["scenarios"] if s["id"] in CORNER_SCENS[:len(cells)]])
    for i, totals in enumerate(cells):
        prefix = "Srv" if CORNER_SCENS[i] == "Booleans" else "Cli"
        for j, total in enumerate(totals):
            if total is not None:
                cur["rows"].append({"lib": "ABCDE"[j], "scen": CORNER_SCENS[i], "status": "ok", "LossPct": 0, "SenderBytesPerMsg": j + 1,
                                    prefix + "SpanCpuMsPerSec": total, prefix + "SpanCpuNoiseMsPerSec": 0, prefix + "SpanCpuMethod": "bracket"})
    return data


def corner_row(data, i, j) -> dict:
    return next(r for r in data["current"]["rows"] if (r["lib"], r["scen"]) == ("ABCDE"[j], CORNER_SCENS[i]))


def unsettle(data, i, j, floor=99):
    prefix = "Srv" if CORNER_SCENS[i] == "Booleans" else "Cli"
    corner_row(data, i, j)[prefix + "SpanCpuDisturbed"] = "client floor (fixture)"
    if floor is not None:
        corner_row(data, i, j)[prefix + "SpanCpuNoiseMsPerSec"] = floor


@unittest.skipUnless(NODE, "node not installed")
class CorrectionPageTests(unittest.TestCase):
    """Check explanations when only some CPU readings qualify or no position remains."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-correction-page-"))
        cls.base = RemeasurePageTests.page_of(cls, "base", remeasure_capture())

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, text):
        return RemeasurePageTests.page_of(self, name, text)

    def page_from(self, name, data):
        page = self.tmp / (name + ".html")
        page.write_text(report.render_html(data), encoding="utf-8")
        return page

    def cpu(self, page, opts=None):
        st = standings(page, opts)
        return positions(st["cats"]["CPU"]), st["metrics"]["CliSpanCpuMsPerSec"]

    def test_the_exclude_rule_leaves_a_lossy_pair_out_settled_or_not(self):
        for name, cells, lossy in (("one", [[1, 2, 3], [1, 2, 3]], [0]), ("two", [[1, 2, 3], [1, 2, 3], [1, 2, 3]], [0, 1])):
            data = corner_data(self.base, cells)
            for i in lossy:
                corner_row(data, i, 0)["LossPct"] = 1
            settled = self.cpu(self.page_from("exclude-settled-" + name, data), {"lossRule": "exclude"})
            for i in lossy:
                unsettle(data, i, 0)
            page = self.page_from("exclude-unsettled-" + name, data)
            unsettled = self.cpu(page, {"lossRule": "exclude"})
            self.assertNotIn("A", settled[0], name)
            self.assertEqual(settled[0], unsettled[0], name)
            self.assertEqual([r["lib"] for r in unsettled[1]["rows"]], ["B", "C"], name)
            self.assertIn("A", self.cpu(page)[0], "the behind rule ranks it: " + name)
        # The only settled reading has loss. Excluding it removes the scenario.
        data = corner_data(self.base, [[1, 2, 3], [1, 2, 3]])
        corner_row(data, 0, 0)["LossPct"] = 1
        for j in (1, 2):
            unsettle(data, 0, j)
        page = self.page_from("exclude-left", data)
        self.assertEqual(self.cpu(page, {"lossRule": "exclude"})[1]["scenarios"], ["SmallEventsStress"])
        self.assertEqual(computed(page, "C.metrics.CliSpanCpuMsPerSec.dropped", {"lossRule": "exclude"}),
                         [{"sid": "SmallEvents", "why": "no library’s reading settled there (the libraries that lost messages left out)", "unsettled": True}])
        self.assertEqual(self.cpu(page)[1]["scenarios"], ["SmallEvents", "SmallEventsStress"])

    def test_a_reading_without_a_floor_counts_as_it_would_settled(self):
        data = corner_data(self.base, [[3, 2, 1], [1, 2, 3]])
        del corner_row(data, 0, 0)["CliSpanCpuNoiseMsPerSec"]
        corner_row(data, 0, 1)["CliSpanCpuNoiseMsPerSec"] = 2
        corner_row(data, 0, 2)["CliSpanCpuNoiseMsPerSec"] = 3
        settled = self.cpu(self.page_from("floorless-settled", data))[1]
        unsettle(data, 0, 0, floor=None)
        unsettled = self.cpu(self.page_from("floorless-unsettled", data))[1]
        a = {k: next(r for r in st["rows"] if r["lib"] == "A") for k, st in (("settled", settled), ("unsettled", unsettled))}
        self.assertEqual(a["settled"]["ranks"]["SmallEvents"], 3)
        self.assertEqual(computed(self.tmp / "floorless-unsettled.html", "C.metrics.CliSpanCpuMsPerSec.rows.find((r) => r.lib === 'A').counted"),
                         {"SmallEvents": 3})
        self.assertEqual(a["unsettled"]["score"], a["settled"]["score"])

    def test_the_cpu_notices_say_what_holds(self):
        # With all client readings unsettled, explain why the overall score omits CPU.
        data = corner_data(self.base, [[1, 2, 3], [1, 2, 3]])
        for i in range(2):
            for j in range(3):
                unsettle(data, i, j)
        text = rendered(self.page_from("every-void", data))
        sentence = "No client CPU reading of a ranked entry settled in this run (the notes list them under “Did not settle”), so "
        self.assertIn(sentence + "the run has no CPU standing.", text["cpu"])
        self.assertIn(sentence + "the overall standing leaves CPU out.", text["overall"])
        # Some readings settle but none qualify. Give each scenario's reason.
        data = corner_data(self.base, [[1, 2, 3]] * 4)
        for i in range(2):
            for j in range(3):
                unsettle(data, i, j)
        corner_row(data, 2, 1)["CliSpanCpuPartial"] = "missing"
        text = rendered(self.page_from("some-settled", data))
        why = ("Client CPU ranks in no scenario of this run (S7: not every library has a rankable value (partial in 1 pair); "
               "S3 and S3s: no library’s reading settled there), so ")
        self.assertIn(why + "the CPU standing rests on the server CPU alone.", text["cpu"])
        self.assertIn(why + "the CPU position in the overall standing rests on the server CPU alone.", text["overall"])
        self.assertNotIn("No client CPU reading", text["cpu"] + text["overall"])
        # Explain an empty CPU standing in both the CPU and overall sections.
        data = corner_data(self.base, [[1, 2, None], [1, None, 3]])
        for i in range(2):
            unsettle(data, i, 0)
        text = rendered(self.page_from("no-position", data))
        self.assertIn("No library has a position in the CPU standing in this run (why each is not ranked is listed below).", text["cpu"])
        self.assertIn("Skipped (no library has a position in it in this run; see its section): CPU.", text["overall"])
        self.assertIn("CPU (no library has a position in it in this run)", text["overall"])

    def test_the_cpu_standing_says_what_ranking_as_read_would_change(self):
        data = corner_data(self.base, [[0.5, 2, 3], [3, 1, 2]])
        unsettle(data, 0, 0, floor=0.1)
        page = self.page_from("as-read", data)
        self.assertEqual(computed(page, "C.asRead"), {"cpu": {"A": 2, "B": 1, "C": 3}, "overall": {"A": 1, "B": 1, "C": 3}, "variants": {}})
        self.assertIn("Were the readings that did not settle ranked as read (the same totals and floors, the marks cleared), among the "
                      "ranked entries A would be 2nd in CPU (now 3rd) and 1st overall (now 2nd); C would be 3rd in CPU (now 2nd).", rendered(page)["cpu"])
        data = corner_data(self.base, [[1, 2, 3], [1, 2, 3]])
        unsettle(data, 0, 2, floor=0.1)
        self.assertIn("ranked as read (the same totals and floors, the marks cleared), no ranked entry’s CPU or overall position would differ.",
                      rendered(self.page_from("as-read-same", data))["cpu"])
        self.assertIsNone(computed(self.base, "C.asRead"))
        self.assertNotIn("ranked as read", rendered(self.base)["cpu"])

    def test_the_notes_tell_rounds_of_another_run_and_later_turns_and_resumed_runs(self):
        first = lines_of(remeasure_capture(tries={("Alpha", "SmallEvents"): [3.0, 3.0]}))
        second = lines_of(remeasure_capture())
        for run_id, recs in (("first", first), ("second", second)):
            for rec in recs:
                rec["RunId"] = run_id
        notes = rendered(self.page_of("by-run", capture_text(first + second)))["notes"].replace("’", "'")
        self.assertIn("0 pairs settled by another round after one round did not, 1 pair by a round of another run after one "
                      "round did not, and 0 pairs stayed unsettled.", notes)
        recs = lines_of(remeasure_capture())
        twice = next(r for r in recs if r["Type"] == "Result" and (r["Lib"], r["Scenario"]) == ("Alpha", "SmallEvents"))
        again = json.loads(json.dumps(twice))
        again["Summary"]["CliSpanCpuMsPerSec"] += 1
        recs.insert(recs.index(twice) + 1, again)
        for rec in recs:
            if rec["Type"] == "Run":
                rec["Config"]["StartAfter"] = "Beta"
        notes = rendered(self.page_of("turns", capture_text(recs)))["notes"].replace("’", "'")
        self.assertIn("Later turns left out (1 pair). Alpha in S3 (1 later turn). The capture holds more than one Result", notes)
        self.assertIn("Resumed runs. run 1 (Config.StartAfter = “Beta”). A resumed run is a fresh server", notes)


def merged_capture(fmt=collect.RUN_FORMAT, done=None, config=None, run_id=None, tries=None) -> list[dict]:
    """Build a capture with the requested Run FormatVersion and RunId. Pass attempt
    floors in tries and additional fields for Done and Config separately.
    """
    recs = lines_of(remeasure_capture(tries))
    for rec in recs:
        if rec["Type"] == "Run":
            rec["FormatVersion"] = fmt
            rec["Config"].update(config or {})
        elif rec["Type"] == "Done":
            rec.update(done or {})
        if run_id:
            rec["RunId"] = run_id
    return recs


def late_again(recs: list[dict]) -> list[dict]:
    """Late replies can trigger another attempt in MixedStrings. The scenario has no
    ranked CPU cell, so its Attempt lacks Realm and MsPerSec.
    """
    target = next(r for r in recs if r["Type"] == "Result" and r["Lib"] == "Alpha" and r["Scenario"] == "MixedStrings")
    target["Summary"].update(Attempts=2, Attempt=2)
    recs.insert(recs.index(target), {"Type": "Attempt", "RunId": target["RunId"], "Round": 1, "Lib": "Alpha",
                                     "Scenario": "MixedStrings", "Key": "1/Alpha/MixedStrings", "Pair": 1, "Attempt": 1,
                                     "Disturbed": "1 late reply of an earlier pair in the windows", "LateReplies": 1,
                                     "Again": True})
    return recs


class MergeDataTests(unittest.TestCase):
    """Check duplicate completion records, resumed runs and late replies."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="bench-report-merge-"))

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def dataset(self, files):
        return CorrectionDataTests.dataset(self, files)

    def test_a_run_carries_what_its_done_record_counted_above_0(self):
        done = {"Type": "Done", "RunId": "r", "CaptureDropped": 12, "OpenReplies": 0, "LateReplies": 3}
        ds = self.dataset([("done.json", [bare_run(), bare_result("Alpha", 1, 1.0), done])])
        self.assertEqual(ds["runs"][0]["done"], {"CaptureDropped": 12, "LateReplies": 3})
        clean = dict(done, CaptureDropped=0, LateReplies=0)
        self.assertNotIn("done", self.dataset([("clean.json", [bare_run(), bare_result("Alpha", 1, 1.0), clean])])["runs"][0])
        # Keep the larger value of each counter across copies of Done.
        ds = self.dataset([("twice.json", [bare_run(), bare_result("Alpha", 1, 1.0), done, dict(done, OpenReplies=2, LateReplies=1)])])
        self.assertEqual(ds["runs"][0]["done"], {"CaptureDropped": 12, "OpenReplies": 2, "LateReplies": 3})

    def test_a_resumed_run_names_the_run_it_continues_for_every_resume_line(self):
        resumes = {"RunId": "main-run", "Round": 2, "After": "Beta", "Loaded": "All"}
        after = bare_run()
        after["Config"].update(StartAfter="Beta", Repeat=1, Resumes=resumes)
        ds = self.dataset([("after.json", [after, bare_result("Gamma", 1, 1.0)])])
        self.assertEqual(ds["runs"][0]["resumed"], {"key": "StartAfter", "lib": "Beta", "runId": "main-run", "round": 2, "pass": None})
        # Security and shuffled library resumes can lack StartAfter. Config.Resumes
        # alone identifies these runs.
        security = bare_run()
        security["Config"].update(Libraries=["Gamma"], Resumes=dict(resumes, Round=1, Pass="Security"))
        ds = self.dataset([("security.json", [security, bare_result("Gamma", 1, 1.0)])])
        self.assertEqual(ds["runs"][0]["resumed"], {"runId": "main-run", "round": 1, "pass": "Security"})
        # A result's RunInfo can supply Resumes when the run's Config lacks it.
        bare = bare_run()
        result = dict(bare_result("Gamma", 1, 1.0), RunInfo={"Resumes": resumes})
        self.assertEqual(self.dataset([("info.json", [bare, result])])["runs"][0]["resumed"]["runId"], "main-run")


@unittest.skipUnless(NODE, "node not installed")
class MergePageTests(unittest.TestCase):
    """Check the page's notes for resumed runs, counters and repeated measurements."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-merge-page-"))

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, records, previous=None):
        return NetworkPageTests.page_of(self, name, records, previous)

    def test_a_pair_measured_again_for_late_replies_shows_no_realm(self):
        recs = late_again(merged_capture())
        md = collect.render_md(*collect.build(collect.parse_lines([capture_text(recs)])))
        self.assertIn("| MixedStrings | Alpha | 1 | - | 1: - +/- - | 2 of 2 |", md)
        text = rendered(self.page_of("late-again", recs))
        self.assertIn("Alpha in S5 (attempt 2 of 2 kept).", text["notes"])
        for word in ("None", "nil", "undefined", "NaN"):
            self.assertFalse(any(word in (v or "") for v in text.values()), word)

    def test_a_pair_measured_again_for_late_replies_has_that_reason_and_is_no_ranked_reading(self):
        # An unranked pair must leave the explanation and count of ranked readings
        # unchanged.
        tries = {("Signet", "EntitiesMoving20"): [3.0, 0.5]}
        notes = rendered(self.page_of("late-reason", late_again(merged_capture(tries=tries))))["notes"]
        base = rendered(self.page_of("late-base", merged_capture(tries=tries)))["notes"]
        self.assertIn("Measured again for late replies (1 pair). A client’s reply came after its pair’s timeout, while the "
                      "windows of a pair in a scenario the CPU standing does not rank were open, so its bytes were in that "
                      "pair’s readings (the Result’s LateReplies): a reply to an earlier pair, or the pair’s "
                      "own Result after its wait (the note then reads “of this pair”, or “of this and an earlier pair” when "
                      "both came).", notes)
        self.assertIn("and the first attempt without late replies was kept, else the last: Alpha in S5 (attempt 2 of 2 kept).", notes)
        def part(text, head, end):
            start = text.index(head)
            return text[start:text.index(end, start)]
        for head, end in (("Measured again (", "Every figure"), ("How the ranked readings settled. ", "unsettled.")):
            self.assertEqual(part(notes, head, end), part(base, head, end))

    def test_a_pair_measured_again_for_a_missing_report_has_that_reason(self):
        # Exercise both a pair without a ranked cell and Signet's pair with one.
        recs = late_again(merged_capture(tries={("Signet", "EntitiesMoving20"): [3.0, 0.5]}))
        for rec in recs:
            if rec["Type"] == "Attempt":
                rec.pop("LateReplies", None)
                rec["Disturbed"] = "no report from 1 client(s)"
        notes = rendered(self.page_of("unheard", recs))["notes"]
        self.assertIn("Measured again for a missing report (2 pairs).", notes)
        self.assertIn("Alpha in S5 (attempt 2 of 2 kept)", notes)
        self.assertNotIn("Measured again for late replies", notes)
        self.assertNotIn("Measured again (", notes)

    def test_the_notes_name_each_count_of_the_done_record_above_0(self):
        notes = rendered(self.page_of("done", merged_capture(done={"CaptureDropped": 40, "OpenReplies": 2, "LateReplies": 1})))["notes"]
        self.assertIn("Capture past its ceiling. Run 1 dropped 40 lines of the server’s Output from its capture "
                      "(Done.CaptureDropped; its records and the harness’s own lines are kept), so the capture is not the whole "
                      "Output.", notes)
        self.assertIn("Open reply buckets. Run 1 ended with 2 reply buckets still open (Done.OpenReplies;", notes)
        self.assertIn("Late replies. Run 1 dropped 1 client reply that came for a closed or unknown bucket (Done.LateReplies).", notes)
        clean = rendered(self.page_of("clean", merged_capture(done={"CaptureDropped": 0, "OpenReplies": 0, "LateReplies": 0})))["notes"]
        for word in ("Capture past its ceiling", "Open reply buckets", "Late replies"):
            self.assertNotIn(word, clean)

    def test_the_resumed_runs_note_names_the_run_and_round_a_continuation_finishes(self):
        resumes = {"RunId": "main-run", "Round": 2, "After": "Beta", "Loaded": "All"}
        alone = rendered(self.page_of("resumed", merged_capture(config={"StartAfter": "Beta", "Resumes": resumes})))["notes"]
        self.assertIn("Resumed runs. run 1 (Config.StartAfter = “Beta”; it was started to finish round 2 of run main-run). A resumed "
                      "run is a fresh server", alone)
        security = merged_capture(config={"Resumes": dict(resumes, Round=1, Pass="Security")}, run_id="next-run")
        both = rendered(self.page_of("both", merged_capture(run_id="main-run") + security))["notes"]
        self.assertRegex(both, r"Resumed runs\. run (\d) \(it was started to finish the security pass of round 1 of run (?!\1)\d\)\.")

    def test_the_bracket_note_names_the_markers_of_the_run(self):
        notes = rendered(self.page_of("bracket", lines_of(bracket_capture())))["notes"]
        self.assertIn("two markers of the bench (one connected at the start of each of the library’s turns, before its setup at "
                      "that turn and its first preflight, so a later round’s bracket holds its zones of its earlier turns and the "
                      "newest one, and one ahead of it at the start of every window), over", notes)


# Overlapping captures ---------------------------------------------------------

def two_results(first=1.0, second=5.0) -> tuple[dict, dict]:
    """Build conflicting results for Alpha in S3 in the same run and round."""
    return bare_result("Alpha", 1, first), bare_result("Alpha", 1, second)


class CheckDataTests(unittest.TestCase):
    """Check overlapping inputs, partial records and merged noise floors."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="bench-report-check-"))

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def dataset(self, files):
        return CorrectionDataTests.dataset(self, files)

    def test_an_extra_fragment_before_the_full_run_preserves_idle_order(self):
        full = [bare_run()]
        for i, lib in enumerate(("RemoteEvent", "Alpha", "Remo", "Beta", "Comm")):
            span = {"Method": "bracket", "BracketIdleMs": 0.01 * (i + 1), "SpanFramesPerSec": 60}
            full.append(dict(bare_result(lib, 1, 1.0), Server={"SpanCpu": span}))
        def idle(files):
            return [r for r in self.dataset(files)["rows"] if r["scen"] == "Idle"]
        baseline = idle([("all.json", full)])
        self.assertEqual(len(baseline), 5)
        for files in ([("part.json", full[2:4]), ("all.json", full)],
                      [("paste.json", full[2:4] + full)], [("paste.json", full[:1] + full[2:4] + full)]):
            self.assertEqual(idle(files), baseline)

        # Insert later records without repeating the header. Check both locations for
        # the key.
        for i, rec in enumerate(full[1:], 1):
            key = f"1/{rec['Lib']}/{rec['Scenario']}/{i}"
            if i % 2:
                rec["Key"] = key
            else:
                rec["Validation"] = {"Clients": [{"Client": {"Key": key}}]}
        self.assertEqual(idle([("paste.json", full[:2] + full[3:5] + full[2:])]), baseline)
        self.assertEqual(idle([("paste.json", full[:2] + full[3:] + full[2:3])]), baseline)

    def test_the_floors_median_is_read_as_written(self):
        # The median floor of 1.1 and 1.3 is 1.2, exactly half the median total of 2.4.
        # The reading settles.
        recs = [bare_run(abs_=1, rel=0.5), bare_result("Alpha", 1, 2.2), bare_result("Alpha", 2, 2.6), bare_result("Beta", 1, 4.0)]
        recs[1]["Summary"]["CliSpanCpuNoiseMsPerSec"], recs[2]["Summary"]["CliSpanCpuNoiseMsPerSec"] = 1.1, 1.3
        row = alpha_s3(self.dataset([("boundary.json", recs)]))
        self.assertNotIn("CliSpanCpuDisturbed", row)
        self.assertEqual(row["CliSpanCpuNoiseMsPerSec"], 1.2)
        for floors, bound in (((1.002, 1.004), 1.003), ((2.02, 2.04), 2.03), ((0.1, 0.2), 0.15)):
            rounds = [merge_row(CliSpanCpuMsPerSec=2 * bound, CliSpanCpuNoiseMsPerSec=f, CliSpanCpuMethod="bracket", _round=n)
                      for n, f in enumerate(floors, 1)]
            self.assertNotIn("CliSpanCpuDisturbed", report.merge_pair("Alpha", "SmallEvents", rounds), floors)

    def test_the_printed_bound_stops(self):
        import threading
        from decimal import Decimal
        out = []
        worker = threading.Thread(target=lambda: out.append(report.above(Decimal("1.2"), Decimal("1.2"))), daemon=True)
        worker.start()
        worker.join(5)
        self.assertEqual(out, [("1.200000000000000000000000000000", "1.200000000000000000000000000000")], "two equal operands")

    def test_differing_results_in_two_inputs_rank_nowhere_whatever_their_order(self):
        a, b = two_results()
        ab = alpha_s3(self.dataset([("ab/a.json", [bare_run(), a]), ("ab/b.json", [bare_run(), b])]))
        ba = alpha_s3(self.dataset([("ba/b.json", [bare_run(), b]), ("ba/a.json", [bare_run(), a])]))
        self.assertEqual({k: v for k, v in ab.items() if k != "runs"}, {k: v for k, v in ba.items() if k != "runs"})
        self.assertEqual((ab["status"], ab["unranked"]), ("failed", "the inputs hold 2 differing Results of it in this round and "
                                                          "none orders them all, so which turn came first is not known"))
        # One input orders both records. Its first record wins regardless of file order.
        for files in ([("x/a.json", [bare_run(), a]), ("x/both.json", [bare_run(), a, b])],
                      [("y/both.json", [bare_run(), a, b]), ("y/a.json", [bare_run(), a])]):
            row = alpha_s3(self.dataset(files))
            self.assertEqual((row["status"], row["CliSpanCpuMsPerSec"], row["laterTurns"]), ("ok", 1.0, 1))

    def test_each_differing_later_turn_counts_once(self):
        a, b = two_results()
        row = alpha_s3(self.dataset([("abb.json", [bare_run(), a, b, dict(b)])]))
        self.assertEqual((row["CliSpanCpuMsPerSec"], row["laterTurns"]), (1.0, 1))

    def test_an_empty_later_rounds_is_the_records_word(self):
        run = bare_run()
        run.update(LaterRounds=[])
        run["Config"].update(LaterRounds=["Burst"])
        self.assertEqual(self.dataset([("empty.json", [run, bare_result("Alpha", 1, 1.0)])])["runs"][0]["laterRounds"], [])

    def test_a_done_record_keeps_its_counts_without_a_run_record_and_without_a_run_id(self):
        ds = self.dataset([("headless.json", [bare_result("Alpha", 1, 1.0), {"Type": "Done", "RunId": "r", "LateReplies": 5}])])
        self.assertEqual(ds["runs"][0].get("done"), {"LateReplies": 5})
        ds = self.dataset([("anonymous.json", [bare_run(), bare_result("Alpha", 1, 1.0), {"Type": "Done", "LateReplies": 7}])])
        self.assertEqual((ds["runs"][0].get("done"), ds["runs"][0].get("truncated")), ({"LateReplies": 7}, None))

    def test_another_runs_span_round_leaves_beside_a_bracket_round(self):
        span = merge_row(CliSpanCpuMsPerSec=5.0, CliSpanCpuNoiseMsPerSec=0.1, CliSpanCpuMethod="span", _run=1, _remeasure=None)
        bracket = merge_row(CliSpanCpuMsPerSec=1.0, CliSpanCpuNoiseMsPerSec=0.1, CliSpanCpuMethod="bracket", _run=2)
        out = report.merge_pair("Alpha", "SmallEvents", [span, bracket])
        self.assertEqual((out["CliSpanCpuMsPerSec"], out["CliSpanCpuMethod"], out["otherMethod"]), (1.0, "bracket", {"Client": 1}))

    def test_a_client_without_the_clock_leaves_no_clients_mean(self):
        result = bare_result("Signet", 1, 1.0)
        result["Summary"].update(CliLibFlushP50Us=4.0, CliLibClockWindow=1)
        result["Clients"] = [{"Name": "a", "LibClock": {"FlushP50Us": 4.0, "Window": 1}}, {"Name": "b"}]
        row = next(r for r in self.dataset([("clock.json", [bare_run(), result])])["rows"] if r["lib"].startswith("Signet"))
        self.assertNotIn("CliLibFlushP50Us", row)
        result["Clients"][1]["LibClock"] = {"FlushP50Us": 4.0, "Window": 1}
        row = next(r for r in self.dataset([("both.json", [bare_run(), result])])["rows"] if r["lib"].startswith("Signet"))
        self.assertEqual(row["CliLibFlushP50Us"], 4.0)

    def test_a_recovery_is_credited_to_the_run_of_the_round_that_settled(self):
        still = {"round": 1, "of": 3, "kept": 3, "still": "client floor 9 > 1", "tries": []}
        def rounds(run_of_settled):
            return [merge_row(CliSpanCpuMsPerSec=1.0, CliSpanCpuNoiseMsPerSec=9, CliSpanCpuMethod="bracket", _round=1,
                              CliSpanCpuDisturbed="client floor 9 > 1", _attempts=still),
                    merge_row(CliSpanCpuMsPerSec=1.2, CliSpanCpuNoiseMsPerSec=0.1, CliSpanCpuMethod="bracket", _round=2,
                              _run=run_of_settled, _attempts=dict(still, round=2, of=1, kept=1, still=None))]
        self.assertNotIn("settledByRun", report.merge_pair("Alpha", "SmallEvents", rounds(1)))
        self.assertTrue(report.merge_pair("Alpha", "SmallEvents", rounds(2))["settledByRun"])


@unittest.skipUnless(NODE, "node not installed")
class CheckPageTests(unittest.TestCase):
    """Check how the selected readings and substitutions affect the page's notes."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-check-page-"))
        cls.base = RemeasurePageTests.page_of(cls, "base", remeasure_capture())

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, records, previous=None):
        return NetworkPageTests.page_of(self, name, records, previous)

    def page_from(self, name, data):
        return CorrectionPageTests.page_from(self, name, data)

    def notes(self, name, records):
        return rendered(self.page_of(name, records))["notes"].replace("’", "'")

    def test_a_merged_reading_at_the_bound_keeps_first_place(self):
        recs = [bare_run(abs_=1, rel=0.5), bare_result("Alpha", 1, 2.2), bare_result("Alpha", 2, 2.6), bare_result("Beta", 1, 4.0)]
        recs[1]["Summary"]["CliSpanCpuNoiseMsPerSec"], recs[2]["Summary"]["CliSpanCpuNoiseMsPerSec"] = 1.1, 1.3
        st = standings(self.page_of("boundary", recs))
        self.assertEqual(positions(st["cats"]["CPU"]), {"Alpha": 1, "Beta": 2})

    def test_attempt_records_alone_make_a_page(self):
        orphan = {"Type": "Attempt", "Round": 1, "Lib": "Alpha", "Scenario": "SmallEvents", "Attempt": 1, "Again": True, "Realm": "Client"}
        notes = self.notes("orphan-only", [orphan])
        self.assertIn("Attempts without a Result (1 attempt). Alpha in SmallEvents (round 1, attempt 1).", notes)

    def test_the_as_read_sentence_follows_the_categories_ticked(self):
        data = corner_data(self.base, [[0.5, 2, 3], [3, 1, 2]])
        unsettle(data, 0, 0, floor=0.1)
        page = self.page_from("as-read-ticks", data)
        cpu = rendered(page, [["overall", "Categories in the overall standing", "Bandwidth"]])["cpu"]
        self.assertIn("among the ranked entries A would be 2nd in CPU (now 3rd) and 2nd overall (now 3rd); C would be 3rd in CPU "
                      "(now 2nd) and 3rd overall (now 2nd).", cpu)

    def test_the_as_read_sentence_shows_wherever_it_was_computed(self):
        # All client readings are unsettled. Ranking the raw values would restore CPU.
        data = corner_data(self.base, [[1, 2], [1, 2]])
        for i in range(2):
            for j in range(2):
                unsettle(data, i, j)
        self.assertIn("Were the readings that did not settle ranked as read", rendered(self.page_from("all-void", data))["cpu"])
        # A measured CPU standing can still have no positions.
        data = corner_data(self.base, [[1, 2, None], [1, None, 3]])
        for i in range(2):
            unsettle(data, i, 0)
        self.assertIn("Were the readings that did not settle ranked as read", rendered(self.page_from("no-position", data))["cpu"])

    def test_the_as_read_sentence_names_a_substitution_apart(self):
        # Substitute D for A. Ranking B's S3 reading as recorded would put D third.
        data = corner_data(self.base, [[3, 2, 3], [3, 3, 4], [1, 4, 1]])
        data["current"]["variants"] = {"D": {"of": "A", "kind": "variant"}}
        for i, total in enumerate((4, 4, 1)):
            data["current"]["rows"].append(dict(corner_row(data, i, 0), lib="D", CliSpanCpuMsPerSec=total))
        unsettle(data, 0, 1, floor=0.1)
        cpu = rendered(self.page_from("as-read-swap", data))["cpu"].replace("’", "'")
        self.assertIn("Shown in its ranked entry's place, never ranked: D would be 3rd in CPU (now 2nd)", cpu)

    def test_a_cpu_notice_names_the_ranked_entries_and_shows_above_an_empty_overall(self):
        data = corner_data(self.base, [[1, 2], [1, 2]])
        for i in range(2):
            for j in range(2):
                unsettle(data, i, j)
        for r in data["current"]["rows"]:
            del r["SenderBytesPerMsg"]
        data["current"]["variants"] = {"D": {"of": "A", "kind": "variant"}}
        data["current"]["rows"] += [dict(corner_row(data, i, 0), lib="D", CliSpanCpuDisturbed=None) for i in range(2)]
        text = rendered(self.page_from("cpu-only", data))
        self.assertIn("No client CPU reading of a ranked entry settled in this run", text["overall"])
        self.assertIn("No category is both included and measured in this run.", text["overall"])

    def test_every_pair_lossy_says_so(self):
        data = corner_data(self.base, [[1, 2], [1, 2]])
        for r in data["current"]["rows"]:
            r["LossPct"] = 1
        dropped = computed(self.page_from("all-lossy", data), "C.metrics.CliSpanCpuMsPerSec.dropped", {"lossRule": "exclude"})
        self.assertEqual({d["why"] for d in dropped}, {"every library that passed its payload check lost messages, and the loss "
                                                       "rule leaves those out"})

    def test_a_zero_floor_stated_is_no_floor_missing(self):
        data = corner_data(self.base, [[2, 1], [1, 2]])
        unsettle(data, 0, 0, floor=0)
        corner_row(data, 0, 1)["CliSpanCpuNoiseMsPerSec"] = 5
        st = standings(self.page_from("zero-floor", data))
        self.assertEqual((positions(st["cats"]["CPU"]), st["cats"]["CPU"]["rows"][0]["score"]), ({"A": 1, "B": 2}, 1))

    def test_continuation_notes_tell_purpose_from_outcome(self):
        resumes = {"RunId": "main", "Round": 2}
        recs = merged_capture(config={"StartAfter": "Beta", "Resumes": resumes}, run_id="cont")
        for rec in recs:
            if rec["Type"] == "Done":
                rec["EndedEarly"] = "stopped after first pair"
        self.assertIn("(Config.StartAfter = “Beta”; it was started to finish round 2 of run main, and it ended early)".replace("’", "'"),
                      self.notes("ended", recs))
        recs = merged_capture(config={"Resumes": dict(resumes, Pass="security suite")}, run_id="cont")
        notes = self.notes("suite", recs)
        self.assertIn("it was started to finish the security suite of round 2 of run main", notes)
        # A continuation covering more libraries keeps its rounds in place of the
        # narrower run's.
        main = [r for r in merged_capture(run_id="z-main") if r.get("Lib") != "Gamma"]
        cont = [r for r in merged_capture(config={"StartAfter": "Beta", "Resumes": {"RunId": "z-main", "Round": 1}}, run_id="a-cont")
                if r["Type"] != "Done"]
        notes = self.notes("wider", main + cont)
        self.assertRegex(notes, r"run 2 \(Config\.StartAfter = “Beta”; it was started to finish round 1 of run 1, and its capture "
                                r"ends without its Done record; its rounds kept in \d+ pairs where another run's are left out\)")

    def test_round_comparisons_name_their_rounds(self):
        notes = self.notes("rounds-2-3", capture_rounds(lambda rec, n: rec.update(Round=n + 1)))
        self.assertIn("round 3 over round 2", notes)
        self.assertNotIn("round 2 over round 1", notes)

    def test_did_not_settle_gives_the_reason_of_the_realm_ranked(self):
        recs = lines_of(remeasure_capture())
        for rec in recs:
            if rec["Type"] == "Result" and (rec["Lib"], rec["Scenario"]) == ("Alpha", "SmallEvents"):
                rec["Summary"].update(SrvSpanCpuDisturbed="server floor 9 > 1", CliSpanCpuDisturbed="the rounds' median: client floor 5 > 1")
        self.assertIn("Alpha in S3: its rounds lay too far apart", self.notes("realms", recs))

    def test_did_not_settle_tells_the_rank_and_the_floor_as_they_are(self):
        recs = lines_of(remeasure_capture())
        for rec in recs:
            if rec["Type"] == "Result" and (rec["Lib"], rec["Scenario"]) == ("Alpha", "SmallEvents"):
                rec["Summary"].update(CliSpanCpuDisturbed="client floor 5 > 1")
        notes = self.notes("rank-floor", recs)
        self.assertIn("keeps its floor (an attempt's narrowest; over several rounds, the rounds' merged floor)", notes)
        self.assertIn("by more than their own floor, directly or through a chain of such differences", notes)

    def test_a_recovery_in_the_same_run_is_not_credited_to_another(self):
        def run(unsettled):
            return lines_of(remeasure_capture(tries={("Alpha", "SmallEvents"): [3.0, 3.0]} if unsettled else {}))
        recs = []
        for run_id, n, unsettled in (("first", 1, True), ("first", 2, False), ("other", 1, True)):
            for r in run(unsettled):
                if run_id == "first" and n == 2 and r["Type"] in ("Run", "Done"):
                    continue
                if r.get("Round") is not None:
                    r["Round"] = n
                recs.append(dict(r, RunId=run_id))
        notes = self.notes("same-run", recs)
        self.assertIn("1 pair settled by another round after one round did not, and", notes)
        self.assertNotIn("by a round of another run", notes)

    def test_an_empty_later_rounds_says_so(self):
        recs = merged_capture()
        for rec in recs:
            if rec["Type"] == "Run":
                rec["LaterRounds"] = []
                rec["Config"].update(Repeat=2, LaterRounds=["Burst"])
        recs += [dict(r, RunId="second") for r in merged_capture()]
        notes = self.notes("empty-later", recs)
        self.assertIn("The rounds after the first measured no scenario (an empty LaterRounds)", notes)
        self.assertNotIn("measured only S7", notes)

    def test_a_value_at_a_half_thousandth_rounds_as_written(self):
        # Binary arithmetic gives 500.49999999999994 for 0.5005 times 1,000. The median
        # of 0.500 and 0.501 must still share 0.501's rank.
        ranks = evaluate(self.base, "Object.fromEntries(RC.competition([{ lib: 'A', v: 0.5005 }, { lib: 'B', v: 0.501 }], true))")
        self.assertEqual(ranks, {"A": 1, "B": 1})

    def test_open_reply_buckets_show_without_a_late_reply(self):
        notes = rendered(self.page_of("open", merged_capture(done={"OpenReplies": 1, "LateReplies": 0})))["notes"]
        self.assertIn("Open reply buckets. Run 1 ended with 1 reply bucket still open", notes)


# Conflicting results and exact ties -------------------------------------------

def conflicting_security() -> tuple[list[dict], list[dict]]:
    """Give Signet zero invalid values in X1 alongside Alpha and Beta. A second input
    gives Signet ten invalid values on the same turn.
    """
    sec = attack("Signet", "runtime", "1", "CraftedValues", "X1", "r")
    other = json.loads(json.dumps(sec))
    other["Summary"].update(InvalidValues=10, NormalAfter=0)
    alpha, beta = attack("Alpha", "Schema", "1.0", "CraftedValues", "X1", "r"), attack("Beta", "Schema", "1.0", "CraftedValues", "X1", "r")
    alpha["Summary"]["InvalidValues"] = 5
    return [bare_run(), sec, alpha, beta], [other]


def three_rounds() -> list[dict]:
    """Repeat each ranked result in rounds two and three of the same run."""
    recs = merged_capture()
    for rec in recs:
        if rec["Type"] == "Run":
            rec["Config"]["Repeat"] = 3
    results = [r for r in recs if r["Type"] == "Result" and r["Lib"] == "Alpha" and r["Scenario"] == "SmallEvents"]
    later = [dict(json.loads(json.dumps(r)), Round=n) for n in (2, 3) for r in results]
    return [r for r in recs if r["Type"] != "Done"] + later + [r for r in recs if r["Type"] == "Done"]


class RecheckDataTests(unittest.TestCase):
    """Check conflicting attacks, client lines and multiple rounds in one run."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="bench-report-recheck-"))

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def dataset(self, files):
        return CorrectionDataTests.dataset(self, files)

    def test_an_ambiguous_security_result_ranks_nowhere_whatever_the_order(self):
        a, b = conflicting_security()
        rows = []
        for files in ([("ab/a.json", a), ("ab/b.json", b)], [("ba/b.json", b), ("ba/a.json", a)]):
            rows.append(next(r for r in self.dataset(files)["security"] if r["lib"].startswith("Signet")))
        self.assertEqual({k: v for k, v in rows[0].items() if k != "runs"}, {k: v for k, v in rows[1].items() if k != "runs"})
        self.assertEqual((rows[0]["status"], rows[0]["unranked"]), ("failed", "the inputs hold 2 differing Results of it in this "
                                                                    "round and none orders them all, so which turn came first is not known"))
        # A single input establishes the order. Rank its first result.
        row = next(r for r in self.dataset([("both.json", a + b)])["security"] if r["lib"].startswith("Signet"))
        self.assertEqual((row["status"], row["InvalidValues"], row["laterTurns"]), ("ok", 0, 1))

    def test_client_lines_of_one_client_read_alike_in_either_order(self):
        first = dict(client_line("1/Alpha/SmallEvents/3", "p", 1.0, 0.01), RunId="r")
        second = dict(client_line("1/Alpha/SmallEvents/7", "p", 8.0, 0.01), RunId="r")
        rows = [alpha_s3(self.dataset(files)) for files in ([("ab/a.json", [bare_run(), first]), ("ab/b.json", [second])],
                                                              [("ba/b.json", [second]), ("ba/a.json", [bare_run(), first])])]
        self.assertEqual({k: v for k, v in rows[0].items() if k != "runs"}, {k: v for k, v in rows[1].items() if k != "runs"})
        self.assertEqual(rows[0]["status"], "failed")
        self.assertIn("2 differing lines of one of its clients in this round and none orders them all", rows[0]["unranked"])
        row = alpha_s3(self.dataset([("one.json", [bare_run(), first, second])]))
        self.assertEqual((row["status"], row["CliSpanCpuMsPerSec"]), ("ok", 1.0))

    def test_three_rounds_of_one_run_are_compared(self):
        row = alpha_s3(self.dataset([("three.json", three_rounds())]))
        self.assertEqual((row["rounds"], row["roundCpu"]["numbers"], len(row["roundCpu"]["rounds"])), (3, [1, 2, 3], 3))


@unittest.skipUnless(NODE, "node not installed")
class RecheckPageTests(unittest.TestCase):
    """Check security eligibility, bandwidth ties and the notes on measuring again."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="bench-report-recheck-page-"))
        cls.base = RemeasurePageTests.page_of(cls, "base", remeasure_capture())

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def page_of(self, name, records, previous=None):
        return NetworkPageTests.page_of(self, name, records, previous)

    def test_an_ambiguous_security_result_takes_no_rank(self):
        a, b = conflicting_security()
        src_a, src_b = self.tmp / "sec-a.txt", self.tmp / "sec-b.txt"
        src_a.write_text(capture_text(a), encoding="utf-8")
        src_b.write_text(capture_text(b), encoding="utf-8")
        page = self.tmp / "sec-conflict.html"
        quiet_main([str(src_a), str(src_b), "--out", str(page), "--date", "2026-10-27"])
        test = standings(page)["cats"]["Security"]["tests"][0]
        self.assertEqual((sorted(lib for lib, _ in test["ranks"]), dict(test["unranked"]).get("Signet Integrity")), (["Alpha", "Beta"], "not ranked"))
        notes = rendered(page)["notes"]
        self.assertIn("Not ranked anywhere (1 pair). Signet Integrity in X1 (the inputs hold 2 differing Results", notes)

    def test_the_bandwidth_factor_is_decided_exactly(self):
        def ranks(a, b, rel):
            return evaluate(self.base, f"Object.fromEntries(RC.competition([{{ lib: 'A', v: {a} }}, {{ lib: 'B', v: {b} }}], true, 0, {rel}))")
        # The ratio 13,000 / 12,345.679 exceeds 1.053 by about one part in a billion. A
        # rounding allowance on the log ratio can hide that difference.
        self.assertEqual(ranks(12345.679, 13000, 0.053), {"A": 1, "B": 2})
        # Tie exactly at the factor and separate values one thousandth beyond it.
        self.assertEqual(ranks(1000, 1053, 0.053), {"A": 1, "B": 1})
        self.assertEqual(ranks(1000, 1053.001, 0.053), {"A": 1, "B": 2})
        self.assertEqual(ranks(1000, "Infinity", 0.053), {"A": 1, "B": 2})

    def test_measuring_again_says_what_the_epoch_changes(self):
        tries = {("Signet", "EntitiesMoving20"): [3.0, 0.5]}
        notes = rendered(self.page_of("epoch", late_again(merged_capture(tries=tries))))["notes"]
        self.assertEqual(notes.count("Its payloads hold the same values with another stale-message marker"), 2, "both notes of measuring again")
        for after in ("Keeping the first attempt", "The capture keeps every discarded"):
            self.assertIn("so measuring again changes no later pair’s payload. " + after, notes)

    def test_every_page_of_a_run_without_rotation_says_so(self):
        said = "Group key rotation off. Signet’s entries (Signet Integrity) rotated no group key"
        self.assertIn(said, rendered(self.page_of("rotation", merged_capture()))["notes"])
        others = [r for r in merged_capture() if r.get("Lib") != "Signet" and r.get("Kind") != "Signet"]
        self.assertNotIn("Group key rotation", rendered(self.page_of("rotation-none", others))["notes"])


# Widen one floor until the reading stops settling. Its entry must gain no score or
# place and no other score may worsen. Count separately cases that remove the scenario's
# last settled reading.
UNSETTLED_PROPERTY = r"""
const fs = require('fs'); const vm = require('vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const base = JSON.parse(html.match(/<script type="application\/json" id="report-data">([\s\S]*?)<\/script>/)[1]);
const code = html.match(/<script id="report-compute">([\s\S]*?)<\/script>/)[1];
const ctx = {}; vm.createContext(ctx); vm.runInContext(code, ctx);
const RC = ctx.ReportCompute;
const seeds = Number(process.argv[2] || 300);
const out = { checked: 0, emptied: 0, failures: [] };
const voids = RC.METRICS.filter((m) => m.void);
const cells = voids.map((m) => ({ m, scens: m.scenarios.filter((s) => base.current.scenarios.some((x) => x.id === s && m.directions.includes(x.direction))) }));
const disturbed = (m) => m.key.replace('MsPerSec', 'Disturbed');
const noise = (m) => m.key.replace('MsPerSec', 'NoiseMsPerSec');
let state = 1;
const rand = () => { state = (state + 0x6D2B79F5) | 0; let t = Math.imul(state ^ (state >>> 15), 1 | state); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const r3 = (v) => Math.round(v * 1000) / 1000;
// one fixture: every ranked entry's CPU cells random, some unsettled; the tie-prone shape of live floors
function fixture() {
  const data = JSON.parse(JSON.stringify(base)); data.previous = null;
  for (const r of data.current.rows) {
    for (const { m, scens } of cells) {
      if (!scens.includes(r.scen) || r.status !== 'ok') continue;
      r[m.key] = r3(0.1 + rand() * (rand() < 0.3 ? 2 : 8));
      r[noise(m)] = r3(0.01 + rand() * (rand() < 0.2 ? 6 : 1.5));
      r[m.key.replace('MsPerSec', 'Method')] = 'bracket';
      delete r[disturbed(m)];
      if (rand() < 0.15) r[disturbed(m)] = 'client floor (fixture)';
    }
  }
  return data;
}
function scores(data) {
  const C = RC.compute(data, {});
  const by = (st) => Object.fromEntries((st && st.rows ? st.rows : []).map((x) => [x.lib, x.score]));
  return { C, metric: Object.fromEntries(voids.map((m) => [m.key, by(C.metrics[m.key])])), cpu: by(C.cats.CPU) };
}
const worse = (a, b) => a > b + 1e-9; // a worse than b (lower is better)
function check(label, data, lib, m, sid, floor) {
  const before = scores(data);
  const row = data.current.rows.find((r) => r.lib === lib && r.scen === sid);
  const settledLeft = data.current.rows.filter((r) => r.scen === sid && r !== row && r.status === 'ok' && before.C.ranked.has(r.lib) && !r[disturbed(m)]).length;
  row[noise(m)] = floor || r3(row[noise(m)] * (1 + rand() * 4) + 0.5);
  row[disturbed(m)] = 'client floor (made unsettled)';
  const after = scores(data);
  if (!settledLeft) { out.emptied++; return; }
  out.checked++;
  const fail = (what) => out.failures.push({ label, lib, metric: m.key, sid, what });
  for (const [kind, b, a] of [['metric ' + m.key, before.metric[m.key], after.metric[m.key]], ['CPU', before.cpu, after.cpu]]) {
    if (lib in a && lib in b && worse(b[lib], a[lib])) fail(kind + ': own score improved ' + b[lib] + ' -> ' + a[lib]);
    if (lib in a && !(lib in b)) fail(kind + ': gained a standing');
    for (const o of Object.keys(b)) {
      if (o === lib) continue;
      if (o in a && worse(a[o], b[o])) fail(kind + ': ' + o + ' worsened ' + b[o] + ' -> ' + a[o]);
      if (lib in a && lib in b && o in a) {
        if (worse(b[lib], b[o]) && !worse(a[lib], a[o])) fail(kind + ': passed or tied ' + o);
        if (!worse(b[o], b[lib]) && !worse(b[lib], b[o]) && worse(a[o], a[lib])) fail(kind + ': moved ahead of ' + o);
      }
    }
  }
}
// Alpha ranks 1 and 3, and its Burst reading did not settle. First its reading at rank 3
// does not settle either. Then an entry's weakest cell stops settling, with a floor that
// ties the field.
{
  const m = RC.METRICS.find((x) => x.key === 'CliSpanCpuMsPerSec');
  const libs = ['Alpha', 'Beta', 'Gamma', 'RemoteEvent'];
  const sc = ['SmallEvents', 'SmallEventsStress', 'Burst'];
  const vals = [[1, 2, 3, 4], [100, 2, 1, 3], [1, 3, 1, 2]];
  const data = JSON.parse(JSON.stringify(base)); data.previous = null;
  data.current.rows = data.current.rows.filter((r) => libs.includes(r.lib) && sc.includes(r.scen));
  for (const r of data.current.rows) {
    const i = sc.indexOf(r.scen); const j = libs.indexOf(r.lib);
    r.LossPct = 0; r[m.key] = vals[i][j]; r[noise(m)] = i === 2 && j === 0 ? 3 : 0.01; r.CliSpanCpuMethod = 'bracket';
    delete r.CliSpanCpuDisturbed; delete r.CliSpanCpuNoisy; delete r.CliSpanCpuPartial;
    if (i === 2 && j === 0) r.CliSpanCpuDisturbed = 'client floor (fixture)';
  }
  const weakest = JSON.parse(JSON.stringify(data));
  check('a second reading of Alpha', data, 'Alpha', m, 'SmallEventsStress', 51);
  for (const r of weakest.current.rows) if (r.lib === 'Beta' && r.scen === 'SmallEvents') r[m.key] = 9;
  check('the weakest cell, tying the field', weakest, 'Beta', m, 'SmallEvents', 60);
}
for (let seed = 1; seed <= seeds; seed++) {
  state = seed * 7919;
  const data = fixture();
  const C = RC.compute(data, {});
  const settled = [];
  for (const { m, scens } of cells) for (const r of data.current.rows) {
    if (scens.includes(r.scen) && r.status === 'ok' && C.ranked.has(r.lib) && !r[disturbed(m)] && Number.isFinite(r[m.key])) settled.push([r.lib, m, r.scen]);
  }
  const [lib, m, sid] = settled[Math.floor(rand() * settled.length)];
  check('seed ' + seed, data, lib, m, sid);
}
console.log(JSON.stringify(out));
"""


# Compare standings with and without the registry's method and settling checks. A
# capture without disturbed flags must give the same result at any floor.
WITHOUT_REMEASURE = r"""
const fs = require('fs'); const vm = require('vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const data = JSON.parse(html.match(/<script type="application\/json" id="report-data">([\s\S]*?)<\/script>/)[1]);
const code = html.match(/<script id="report-compute">([\s\S]*?)<\/script>/)[1];
const run = (strip) => {
  const ctx = {}; vm.createContext(ctx); vm.runInContext(code, ctx);
  if (strip) for (const m of ctx.ReportCompute.METRICS) { delete m.void; delete m.method; }
  const C = ctx.ReportCompute.compute(data, {});
  const of = (st) => st && (st.rows || []).map((r) => [r.lib, r.position, r.score, r.ranks]);
  return JSON.stringify([Object.values(C.cats).map(of), Object.values(C.metrics).map(of), of(C.overall)]);
};
console.log(run(false) === run(true) ? 'same' : 'differs');
"""


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--write":
        for p in write_inputs(Path(sys.argv[2])):
            print(p)
        sys.exit(0)
    unittest.main()
