"""Check under Node that marking a CPU reading unsettled cannot improve its counting
rank, metric score or CPU score. Keep the total and preserve or widen the floor. A
missing floor stays absent.

Enumerate small fields and sample random fields of 22 entries. Count separately cases
that remove the last settled scenario reading eligible under the loss rule or the
entry's last settled cell. Also count hypothetical gains of a floor, which the
reporting tools never add.

Run python bench/tests/test_unsettled.py with --counts for frequencies of position
changes.
"""
import json
import shutil
import subprocess
import sys
import unittest
from pathlib import Path

TEMPLATE = Path(__file__).resolve().parents[1] / "tools" / "report_template.html"
NODE = shutil.which("node")

PROPERTY = r"""
const fs = require('fs'); const vm = require('vm');
const html = fs.readFileSync(process.argv[1], 'utf8');
const code = html.slice(html.indexOf('>', html.indexOf('id="report-compute"')) + 1);
const ctx = {}; vm.createContext(ctx); vm.runInContext(code.slice(0, code.indexOf('</' + 'script>')), ctx);
const RC = ctx.ReportCompute;
const CLI = RC.METRICS.find((m) => m.key === 'CliSpanCpuMsPerSec');
const out = { cells: 0, fields: 0, conversions: 0, emptied: 0, standingLost: 0, floorGained: 0, floorGainedBetter: 0, failures: [],
  moved: { conversions: 0, metric: 0, cpu: 0, overall: 0, ownUp: { metric: 0, cpu: 0, overall: 0 }, ownDown: { metric: 0, cpu: 0, overall: 0 } } };
const fail = (what, at) => { if (out.failures.length < 20) out.failures.push({ what, at }); else out.failures.length++; };
const worse = (a, b) => a > b + 1e-9;
let state = 1;
const rand = () => { state = (state + 0x6D2B79F5) | 0; let t = Math.imul(state ^ (state >>> 15), 1 | state); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
const pick = (xs) => xs[Math.floor(rand() * xs.length)];
// a cell: { v, f (undefined: none), loss, void } or null (no row: not run)
function row(lib, scen, c) {
  const r = { lib, scen, status: 'ok', LossPct: c.loss, CliSpanCpuMsPerSec: c.v, CliSpanCpuMethod: 'bracket' };
  if (c.f !== undefined) r.CliSpanCpuNoiseMsPerSec = c.f;
  if (c.void) r.CliSpanCpuDisturbed = 'client floor (fixture)';
  return r;
}
// the converted reading: the same total, a floor as wide or wider (none where it stated none)
const unsettle = (c) => Object.assign({}, c, { void: true, f: c.f === undefined ? undefined : c.f + 1.5 });
function standing(grid, scens, lossRule) {
  const rows = [];
  grid.forEach((cells, j) => cells.forEach((c, i) => { if (c) rows.push(row('L' + j, scens[i], c)); }));
  const ix = RC.indexDataset({ rows, security: [], scenarios: scens.map((id) => ({ id })) }, lossRule);
  const m = Object.assign({}, CLI, { scenarios: scens, directions: null });
  return RC.metricStanding(ix, m, null);
}
// would the conversion leave the scenario with no settled reading the loss rule ranks
function empties(grid, i, j, lossRule) {
  return !grid.some((cells, k) => k !== j && cells[i] && !cells[i].void && !(lossRule === 'exclude' && cells[i].loss > 0));
}
// one conversion of entry j's cell i in a metric's standing (grid: entries x scenarios)
function convert(grid, scens, i, j, lossRule, at) {
  const before = standing(grid, scens, lossRule);
  const c = grid[j][i];
  const after = standing(grid.map((cells, k) => (k === j ? cells.map((x, t) => (t === i ? unsettle(x) : x)) : cells)), scens, lossRule);
  out.conversions++;
  if (empties(grid, i, j, lossRule)) { out.emptied++; return; }
  const lib = 'L' + j;
  // every other entry keeps its standing and its score does not worsen
  for (const o of before.rows || []) {
    const x = o.lib === lib ? null : (after.rows || []).find((r) => r.lib === o.lib);
    if (o.lib !== lib && !x) fail(o.lib + ' lost its standing', at);
    else if (x && worse(x.score, o.score)) fail(o.lib + ' worsened ' + o.score + ' -> ' + x.score, at);
  }
  const b = (before.rows || []).find((r) => r.lib === lib);
  const a = (after.rows || []).find((r) => r.lib === lib);
  if (a && !b) return fail('gained a standing', at);
  if (!a) { if (b) out.standingLost++; return; }
  const counted = a.ranks[scens[i]] !== undefined ? a.ranks[scens[i]] : a.counted[scens[i]];
  if (worse(b.ranks[scens[i]], counted)) fail('the cell counts ' + counted + ', settled ' + b.ranks[scens[i]], at);
  if (worse(b.score, a.score)) fail('the metric score improved ' + b.score + ' -> ' + a.score, at);
  if (a.position < b.position) fail('rose from ' + b.position + ' to ' + a.position, at);
  // a reading without a floor that gains one with the mark: counted apart (no tool marks a reading so)
  if (c.f === undefined) {
    const gained = standing(grid.map((cells, k) => (k === j ? cells.map((x, t) => (t === i ? Object.assign(unsettle(x), { f: 1.5 }) : x)) : cells)), scens, lossRule).rows.find((r) => r.lib === lib);
    out.floorGained++;
    if (gained && worse(b.score, gained.score)) out.floorGainedBetter++;
  }
}
// 1. one cell, every field: the subject and up to three other entries, each a total of 1, 2 or 3, a floor of none,
// 0, 1 or 2.5, loss-free or lossy, or (others) unsettled or not run; four other entries over a smaller domain; the
// three loss rules. A second scenario where every entry reads 0 (rank 1 for all) keeps the subject's standing, so
// the cell counts its own rank
const KIND = [];
for (const v of [1, 2, 3]) for (const f of [undefined, 0, 1, 2.5]) for (const loss of [0, 1]) KIND.push({ v, f, loss, void: false });
const OTHER = KIND.concat([{ v: 2, f: 1, loss: 0, void: true }, { v: 1, f: undefined, loss: 0, void: true }, null]);
const ANCHOR = { v: 0, f: 0, loss: 0, void: false };
const S2 = ['SmallEvents', 'SmallEventsStress'];
const SMALL = KIND.filter((k) => k.loss === 0 && (k.f === undefined || k.f === 1)).concat([{ v: 2, f: 1, loss: 0, void: true }, null]);
function multisets(kinds, size, from, acc, each) {
  if (!size) return each(acc);
  for (let k = from; k < kinds.length; k++) { acc.push(kinds[k]); multisets(kinds, size - 1, k, acc, each); acc.pop(); }
}
for (const lossRule of RC.LOSS_RULES) {
  for (const [kinds, sizes] of [[OTHER, [0, 1, 2, 3]], [SMALL, [4]]]) {
    for (const size of sizes) multisets(kinds, size, 0, [], (others) => {
      for (const me of KIND) {
        out.cells++;
        convert([[me, ANCHOR]].concat(others.map((o) => [o, ANCHOR])), S2, 0, 0, lossRule, { part: 'cell', lossRule, me, others: others.slice() });
      }
    });
  }
}
// 2. several scenarios, every field: three entries and two scenarios, each cell a total of 1, 2 or 3, settled or not
// (floors 0.4: equal totals tie, others do not); every settled cell of every entry converted
const DENSE = [];
for (const v of [1, 2, 3]) for (const unset of [false, true]) DENSE.push({ v, f: 0.4, loss: 0, void: unset });
for (let code = 0; code < DENSE.length ** 6; code++) {
  let x = code;
  const grid = [0, 1, 2].map(() => S2.map(() => { const c = DENSE[x % DENSE.length]; x = Math.floor(x / DENSE.length); return c; }));
  out.fields++;
  grid.forEach((cells, j) => cells.forEach((c, i) => { if (!c.void) convert(grid, S2, i, j, 'behind', { part: 'dense', grid, i, j }); }));
}
// 3. random fields: three to five entries, two to four scenarios, missing cells, entries with one cell, ties, zero and
// missing floors, lossy pairs, every loss rule
const S4 = ['SmallEvents', 'SmallEventsStress', 'Burst', 'Booleans'];
state = 7919;
for (let n = 0; n < 6000; n++) {
  const scens = S4.slice(0, 2 + Math.floor(rand() * 3));
  const size = 3 + Math.floor(rand() * 3);
  const grid = Array.from({ length: size }, () => scens.map(() => (rand() < 0.12 ? null : {
    v: pick([0, 1, 1, 2, 2, 3, 4.5]), f: pick([undefined, 0, 0.3, 1, 2.5]), loss: rand() < 0.15 ? 1 : 0, void: rand() < 0.25 })));
  if (rand() < 0.3) grid[0] = grid[0].map((c, i) => (i ? null : c || { v: 2, f: 1, loss: 0, void: false }));
  const lossRule = pick(RC.LOSS_RULES);
  out.fields++;
  const settled = [];
  grid.forEach((cells, j) => cells.forEach((c, i) => { if (c && !c.void) settled.push([i, j]); }));
  if (settled.length) { const [i, j] = pick(settled); convert(grid, scens, i, j, lossRule, { part: 'random', grid, scens, i, j, lossRule }); }
}
// 4. fields of 22 entries over both CPU metrics (the page's compute): the CPU score too, and how often the conversion
// moves an entry's position in the metric's table, the CPU standing and the overall standing (with a bandwidth
// category beside CPU), and the converted entry's own
const SCEN = [['SmallEvents', 'C2S'], ['SmallEventsStress', 'C2S'], ['Burst', 'C2S'], ['EntitiesMoving20', 'S2C'], ['EntitiesMoving60', 'S2C'], ['Booleans', 'S2C']];
function field() {
  const rows = [];
  for (let j = 0; j < 22; j++) for (const [scen, dir] of SCEN) {
    const p = dir === 'C2S' ? 'Cli' : 'Srv';
    const r = { lib: 'L' + String(j).padStart(2, '0'), scen, status: 'ok', LossPct: rand() < 0.05 ? 1 : 0, SenderBytesPerMsg: 1 + Math.floor(rand() * 40) };
    r[p + 'SpanCpuMsPerSec'] = Math.round((0.05 + rand() * (rand() < 0.3 ? 1 : 6)) * 1000) / 1000;
    r[p + 'SpanCpuNoiseMsPerSec'] = Math.round((0.01 + rand() * (rand() < 0.2 ? 4 : 0.8)) * 1000) / 1000;
    r[p + 'SpanCpuMethod'] = 'bracket';
    if (rand() < 0.12) r[p + 'SpanCpuDisturbed'] = 'client floor (fixture)';
    rows.push(r);
  }
  return { current: { rows, security: [], scenarios: SCEN.map(([id, direction]) => ({ id, direction, group: 'Core', label: id })) }, previous: null };
}
function places(data) {
  const C = RC.compute(data, { include: ['Bandwidth', 'CPU'] });
  const of = (st) => Object.fromEntries((st && st.rows ? st.rows : []).map((r) => [r.lib, [r.position, r.score]]));
  return { C, metric: { CliSpanCpuMsPerSec: of(C.metrics.CliSpanCpuMsPerSec), SrvSpanCpuMsPerSec: of(C.metrics.SrvSpanCpuMsPerSec) }, cpu: of(C.cats.CPU), overall: of(C.overall) };
}
state = 104729;
for (let n = 0; n < 150; n++) {
  const data = field();
  const b = places(data);
  out.fields++;
  const settled = data.current.rows.filter((r) => { const p = SCEN.find((s) => s[0] === r.scen)[1] === 'C2S' ? 'Cli' : 'Srv'; return !r[p + 'SpanCpuDisturbed']; });
  const r = pick(settled);
  const p = SCEN.find((s) => s[0] === r.scen)[1] === 'C2S' ? 'Cli' : 'Srv';
  const key = p + 'SpanCpuMsPerSec';
  const emptied = !data.current.rows.some((x) => x !== r && x.scen === r.scen && !x[p + 'SpanCpuDisturbed']);
  r[p + 'SpanCpuNoiseMsPerSec'] += 1.5; r[p + 'SpanCpuDisturbed'] = 'client floor (made unsettled)';
  const a = places(data);
  out.conversions++;
  if (emptied) { out.emptied++; continue; }
  const lib = r.lib;
  if (!a.metric[key][lib]) { out.standingLost++; continue; }
  const row = a.C.metrics[key].rows.find((x) => x.lib === lib);
  const was = b.C.metrics[key].rows.find((x) => x.lib === lib);
  if (worse(was.ranks[r.scen], row.counted[r.scen])) fail('the cell counts ' + row.counted[r.scen] + ', settled ' + was.ranks[r.scen], { part: '22', n, lib, scen: r.scen });
  if (worse(b.metric[key][lib][1], a.metric[key][lib][1])) fail('the metric score improved', { part: '22', n, lib });
  if (b.cpu[lib] && a.cpu[lib] && worse(b.cpu[lib][1], a.cpu[lib][1])) fail('the CPU score improved', { part: '22', n, lib });
  for (const [k, x, y] of [['metric', b.metric[key], a.metric[key]], ['cpu', b.cpu, a.cpu]]) {
    if (x[lib] && y[lib] && y[lib][0] < x[lib][0]) fail('rose in ' + k, { part: '22', n, lib });
    for (const o of Object.keys(x)) if (o !== lib && (!y[o] || worse(y[o][1], x[o][1]))) fail(o + ' worsened in ' + k, { part: '22', n, lib });
  }
  const moved = (x, y) => Object.keys(x).some((l) => !y[l] || y[l][0] !== x[l][0]);
  const m = out.moved;
  m.conversions++;
  for (const [k, x, y] of [['metric', b.metric[key], a.metric[key]], ['cpu', b.cpu, a.cpu], ['overall', b.overall, a.overall]]) {
    if (moved(x, y)) m[k]++;
    if (x[lib] && y[lib] && y[lib][0] < x[lib][0]) m.ownUp[k]++;
    if (x[lib] && y[lib] && y[lib][0] > x[lib][0]) m.ownDown[k]++;
  }
}
console.log(JSON.stringify(out));
"""


def run_property(template=TEMPLATE) -> dict:
    out = subprocess.run([NODE, "-e", PROPERTY, str(template)], capture_output=True, text=True, encoding="utf-8")
    if out.returncode:
        raise AssertionError("the property script failed under node:\n" + out.stderr[-2000:])
    return json.loads(out.stdout)


@unittest.skipUnless(NODE, "node not installed")
class UnsettledPropertyTests(unittest.TestCase):
    def test_an_unsettled_reading_does_not_improve_its_entry(self):
        got = run_property()
        self.assertEqual(got["failures"], [])
        # Check every field in the first two domains.
        self.assertGreater(got["cells"], 200000)
        self.assertGreater(got["fields"], 52000)
        self.assertGreater(got["conversions"] - got["emptied"] - got["standingLost"], 200000)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--counts"]:
        print(json.dumps(run_property(Path(sys.argv[2]) if len(sys.argv) > 2 else TEMPLATE), indent=1))
        sys.exit(0)
    unittest.main()
