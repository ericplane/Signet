-- Checks sustained-stall detection, attribution and recovery with synthetic frame
-- times.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local Stall = luau.load(fs.readFile(process.args[1] or "bench/src/Shared/Stall.luau"))()

local tests = 0
local function is(a: any, b: any, what: string)
	assert(a == b, `{what}: {a} ~= {b}`)
	tests += 1
end

-- Feed frame lengths in seconds with a new turn at each call. Return the triggering
-- streak and call number or nil.
local function feed(rule: any, frames: { number }, turns: { any }?): (any, number?)
	local g = Stall.New(rule)
	local t, tripped, at = 100, nil, nil
	assert(Stall.Frame(g, t, if turns then turns[1] else 1, "Phase1") == nil, "the first call only starts the clock")
	for i, dt in frames do
		t += dt
		local s = Stall.Frame(g, t, if turns then turns[i + 1] else i + 1, `Phase{i + 1}`)
		if s then
			assert(tripped == nil, "trips once")
			tripped, at = s, i
		end
	end
	return tripped, at
end

local function frames(n: number, dt: number): { number }
	local out = table.create(n)
	for i = 1, n do
		out[i] = dt
	end
	return out
end

local function join(...: { number }): { number }
	local out = {}
	for _, list in { ... } do
		table.move(list, 1, #list, #out + 1, out)
	end
	return out
end

local RULE = Stall.Rule(nil)
is(RULE.Frame, 2, "default Frame")
is(RULE.Hold, 60, "default Hold")
is(RULE.Frames, 3, "default Frames")
local partial = Stall.Rule({ Frame = 0.25, Hold = -1, Frames = 2.7 })
is(partial.Frame, 0.25, "a given Frame")
is(partial.Hold, 60, "a bad Hold takes the default")
is(partial.Frames, 2, "Frames is whole")
is(RULE.Continue, true, "default Continue")
is(RULE.Settle, 10, "default Settle")
is(RULE.Recover, 60, "default Recover")
local off = Stall.Rule({ Continue = false, Settle = 0, Recover = 30 })
is(off.Continue, false, "a given Continue")
is(off.Settle, 10, "a bad Settle takes the default")
is(off.Recover, 30, "a given Recover")
is(Stall.Rule({ Continue = "no" }).Continue, true, "a Continue that is no boolean takes the default")

local normal = frames(600, 1 / 60)
is(feed(RULE, join(normal, { 20.076 }, normal)), nil, "one 20 s frame (NetRay X5)")
is(feed(RULE, join(normal, { 10.105 }, normal)), nil, "one 10 s frame (Warp10 X5)")
is(feed(RULE, join(normal, frames(4, 5.07), normal)), nil, "four 5 s frames in a row (Warp10 S9)")
is(feed(RULE, join(normal, frames(11, 5.07), normal)), nil, "eleven 5 s frames: 55.8 s, below Hold")
is(feed(RULE, join(frames(5, 10.0), { 1 / 60 }, frames(5, 10.0))), nil, "a normal frame ends a streak")
is(feed(RULE, frames(100, 2.0)), nil, "a frame of exactly Frame seconds is not long")
is(feed(RULE, join({ 31, 31 }, normal)), nil, "two frames past Hold are fewer than Frames")

local turns = { "A", "B", "C", "C", "C", "C", "C", "C", "C", "C", "C" }
local s, at = feed(RULE, join({ 1 / 60, 1 / 60 }, frames(8, 10.008)), turns)
assert(s, "every frame 10 s is a stall")
is(at, 8, "it trips at the sixth long frame (60 s)")
is(s.Frames, 6, "six long frames")
is(math.floor(s.Seconds * 1000 + 0.5), 60048, "60.048 s in all")
is(math.floor(s.Longest * 1000 + 0.5), 10008, "the longest (ms)")
is(s.Onset, "C", "charged to the turn the first long frame began in")
is(s.OnsetPhase, "Phase4", "and the phase it was in when that frame ended (the same turn)")
-- Turn C begins inside B's first long frame. Charge B and its phase at frame start.
local sb = feed(RULE, join({ 1 / 60 }, frames(8, 10.008)), { "A", "B", "C", "C", "C", "C", "C", "C", "C", "C" })
assert(sb, "a stall")
is(sb.Onset, "B", "the turn the first long frame began in, though the next turn began during it")
is(sb.OnsetPhase, "Phase2", "and the phase that frame began in")
local s3 = feed(RULE, join({ 31, 31, 31 }))
assert(s3 and s3.Frames == 3, "three frames past Hold: a stall at the third")

local sim = Stall.Rule({ Frame = 0.25, Hold = 1, Frames = 3 })
local ss, sat = feed(sim, join(normal, frames(5, 0.35)))
assert(ss, "the simulator's stall trips")
is(sat, 603, "after three 0.35 s frames (1.05 s)")
is(feed(sim, join(normal, frames(2, 0.35), normal, frames(2, 0.35))), nil, "two at a time never trip")

-- A tripped guard must stay quiet.
local g = Stall.New(sim)
local t = 0
Stall.Frame(g, t, "T", "P")
local trips = 0
for _ = 1, 20 do
	t += 0.5
	if Stall.Frame(g, t, "T", "P") then
		trips += 1
	end
end
is(trips, 1, "one trip, then nil")
is(g.Tripped, true, "Tripped")
-- After reset a fresh streak must trip the guard on the turn where it starts.
Stall.Reset(g)
is(g.Tripped, false, "Reset: not tripped")
is(g.Streak, nil, "Reset: no streak")
is(Stall.Frame(g, t + 100, "U", "P"), nil, "Reset: the first call only starts the clock")
local again = nil
for i = 1, 5 do
	again = again or Stall.Frame(g, t + 100 + i * 0.5, "U", "P")
end
assert(again, "a reset guard trips again")
is(again.Onset, "U", "charged to the later turn")

-- Feed frames after the stall and return the recovery outcome, frame and wait state.
local function recover(rule: any, lengths: { number }): (boolean?, number?, any)
	local r = Stall.Recovering(rule, 100)
	local clock = 100
	for i, dt in lengths do
		clock += dt
		local outcome = Stall.Recover(r, clock)
		if outcome ~= nil then
			return outcome, i, r
		end
	end
	return nil, nil, r
end
local quick = frames(400, 0.0625) -- 16 a second, exact in binary
local ok1, at1, r1 = recover(RULE, quick)
is(ok1, true, "normal frames from the stall on: recovered")
is(at1, 160, "once they lasted Settle (10 s)")
is(r1.Last - r1.Since, 10, "10 s after the stall")
is(r1.Long, 0, "no long frame in the wait")
local ok2, at2, r2 = recover(RULE, frames(8, 10.008))
is(ok2, false, "every frame still 10 s: not recovered")
is(at2, 6, "once Recover (60 s) passed")
is(r2.Long, 6, "six long frames in the wait")
local ok3, at3, r3 = recover(RULE, join({ 10 }, quick))
is(ok3, true, "one more long frame, then normal: recovered")
is(at3, 161, "Settle counts from the end of the long frame")
is(r3.Last - r3.Since, 20, "20 s after the stall")
local ok4, at4, r4 = recover(RULE, join(frames(144, 0.0625), { 5 }, quick))
is(ok4, true, "a long frame 9 s into the wait starts Settle again")
is(at4, 305, "10 s after it")
is(r4.Long, 1, "one long frame in the wait")
local cycle = join({ 5 }, frames(64, 0.0625)) -- a 5 s frame, then 4 s of normal ones
local ok5, _, r5 = recover(RULE, join(cycle, cycle, cycle, cycle, cycle, cycle, cycle, cycle))
is(ok5, false, "long frames that keep coming back never settle")
is(r5.Long, 7, "seven of them within Recover")
is(recover(RULE, frames(5, 2.0)), true, "a frame of exactly Frame seconds is normal")
is(recover(RULE, join(frames(5, 10), quick)), true, "Settle ending at the Recover mark still counts")
is(recover(RULE, frames(100, 0.0625)), nil, "undecided while it goes on")
local simWait = Stall.Rule({ Frame = 0.25, Hold = 1, Frames = 3, Settle = 0.5, Recover = 3 })
is(recover(simWait, frames(8, 0.0625)), true, "the simulator's stall-test entry that stops when asked")
local ok6, at6 = recover(simWait, frames(12, 0.35))
is(ok6, false, "and the one that never stops")
is(at6, 9, "after nine 0.35 s frames (3.15 s)")

is(Stall.Note(10.008, "InstanceRefs"), "stalled the server (frame 10.0 s) in InstanceRefs", "the stalled pair's note")
is(Stall.NotRunNote("its setup"), "not run: stalled the server in its setup", "a pair the stall left unrun")

local orchestrator = fs.readFile(process.args[2] or "bench/src/Server/Orchestrator.server.luau")
local first = string.find(orchestrator, "\nfunction Guard.Plan(", 1, true)
local last = first and string.find(orchestrator, "\nend\n", first, true)
assert(first and last, "Guard.Plan in the orchestrator")
local backFirst = string.find(orchestrator, "\nlocal function backwardsRound(", 1, true)
local backLast = backFirst and string.find(orchestrator, "\nend\n", backFirst, true)
local backwards = if backFirst then string.sub(orchestrator, backFirst + 1, backLast + 4) else ""
local function plan(
	config: { [string]: any },
	turn: any,
	attacks: { string }?,
	later: { string }?,
	run: { [string]: any }?
): { [string]: any }
	local names = { "A", "B", "C" }
	local adapters = {}
	for _, n in names do
		table.insert(adapters, { Name = n })
	end
	local ids = {}
	for _, id in attacks or {} do
		table.insert(ids, { Id = id })
	end
	-- selene: allow(global_usage) -- the script's own globals (string, table) under the made-up run
	local env = setmetatable({
		-- Disable Alternate for fixed order until the reversal cases below.
		Config = setmetatable(
			config,
			{ __index = { Repeat = 1, Shuffle = false, Alternate = false, MinPlayers = 1, Skip = {} } }
		),
		RunState = {
			Adapters = adapters,
			Attacks = ids,
			Regular = { "S1" },
			Later = later,
			Loaded = run and run.Loaded,
			Turns = run and run.Turns or {},
		},
		RunInfo = { RunId = "R", Resumes = run and run.Resumes },
		Registry = { List = adapters },
		Scenarios = {
			ById = { X1 = { Id = "X1" }, X2 = { Id = "X2" } },
			GroupOf = function(scenario)
				return if string.sub(scenario.Id, 1, 1) == "X" then "Security" else "Core"
			end,
		},
	}, { __index = _G })
	local chunk = "local Guard = {}\n"
		.. backwards
		.. string.sub(orchestrator, first + 1, last + 4)
		.. "return Guard.Plan\n"
	local fn = luau.load(chunk, { environment = env })()
	turn.Order = turn.Order or adapters
	turn.Adapter = turn.Order[turn.LibIndex]
	local p = fn(turn)
	for _, field in { "ResumeWith", "ResumeSecurity" } do
		if p[field] then
			local line, resumes = string.match(p[field], "^(.-)(, Config%.Resumes = %b{})$")
			assert(line, `{field} ends with Config.Resumes: {p[field]}`)
			p[field] = line
			p[if field == "ResumeWith" then "Resumes" else "SecurityResumes"] = resumes
		end
	end
	return p
end
local p1 = plan({}, { LibIndex = 2, Round = 1 })
is(p1.ResumeWith, 'Config.StartAfter = "B"', "one round: StartAfter alone")
is(p1.NotRunRounds, nil, "one round: no later rounds")
local p2 = plan({ Repeat = 3, Preset = "LiveCpu" }, { LibIndex = 2, Round = 2 })
is(p2.ResumeWith, 'Config.StartAfter = "B", Config.Rounds = 1', "three rounds: StartAfter finishes round 2 once")
is(p2.ResumeNote, "the same Preset", "with the same preset")
is(p2.NotRunRounds and `{p2.NotRunRounds[1]}-{p2.NotRunRounds[2]}`, "3-3", "and names the round after it")
local shuffled = { { Name = "C" }, { Name = "A" }, { Name = "B" } }
local p3 = plan({ Repeat = 2, Shuffle = true, Preset = "LiveShort" }, { LibIndex = 2, Round = 1, Order = shuffled })
is(p3.ResumeWith, 'Config.Libraries = { "B" }, Config.Rounds = 1', "Shuffle: the round's rest, once")
local p4 = plan({ Repeat = 3 }, { LibIndex = 3, Round = 1 })
is(p4.ResumeWith, nil, "the last library of its round: no line")
local p5 = plan({ Repeat = 3 }, { LibIndex = 1, Round = 1, Pass = "security suite" }, { "X1", "X2" })
is(p5.ResumeWith, 'Config.StartAfter = "A", Config.Scenarios = "Security"', "the security pass runs once: no Rounds")
local quotedAll = '{ "A", "B", "C" }'
local p6 = plan(
	{ Repeat = 2, LaterRounds = { "S3", "S12", "S7" } },
	{ LibIndex = 2, Round = 2 },
	{ "X1", "X2" },
	{ "S3", "S7" }
)
is(
	p6.ResumeWith,
	'Config.StartAfter = "B", Config.Rounds = 1, Config.Scenarios = { "S3", "S7" }',
	"round 2: its scenarios"
)
is(
	p6.ResumeSecurity,
	`Config.Libraries = {quotedAll}, Config.Scenarios = "Security"`,
	"round 2: every library's security"
)
is(table.concat(p6.NotRunSecurity, ","), "A,B,C", "round 2: no library had its security suite")
local p7 = plan({ Repeat = 2, Preset = "LiveAll" }, { LibIndex = 2, Round = 2 }, nil, { "S3" })
is(
	p7.ResumeNote,
	"with Preset = nil and the preset's other keys written out: a preset sets Libraries and Scenarios",
	"a preset"
)
local p8 = plan({ Repeat = 2 }, { LibIndex = 2, Round = 1 }, { "X1", "X2" }, { "S3" })
is(p8.ResumeWith, 'Config.StartAfter = "B", Config.Rounds = 1', "round 1 runs every scenario")
is(table.concat(p8.NotRunSecurity, ","), "A,B", "round 1: the libraries after B run their security suite")
local p9 = plan({ Repeat = 2 }, { LibIndex = 3, Round = 2 }, { "X1", "X2" }, { "S3" })
is(p9.ResumeWith, nil, "the last library of round 2: no line")
is(p9.ResumeSecurity, `Config.Libraries = {quotedAll}, Config.Scenarios = "Security"`, "and every library's security")
local p10 = plan({ Repeat = 2, Shuffle = true }, { LibIndex = 2, Round = 2, Order = shuffled }, nil, { "S3" })
is(p10.ResumeWith, 'Config.Libraries = { "B" }, Config.Rounds = 1, Config.Scenarios = { "S3" }', "Shuffle in round 2")
is(p1.Resumes, ', Config.Resumes = { RunId = "R", Round = 1, After = "B" }', "Resumes: this run's round 1, after B")
is(p6.Resumes, ', Config.Resumes = { RunId = "R", Round = 2, After = "B" }', "Resumes: round 2")
is(p6.SecurityResumes, ', Config.Resumes = { RunId = "R", Round = 1, Pass = "security suite" }', "Resumes: security")
is(p5.Resumes, ', Config.Resumes = { RunId = "R", Round = 1, After = "A", Pass = "security suite" }', "Resumes: pass")
is(p10.Resumes, ', Config.Resumes = { RunId = "R", Round = 2 }', "Resumes: Shuffle names no library")
local main = { RunId = "M", Round = 2, After = "A", Loaded = "All" }
local p11 = plan({}, { LibIndex = 2, Round = 1 }, nil, nil, { Resumes = main })
is(p11.Resumes, ', Config.Resumes = { RunId = "M", Round = 2, After = "B" }', "a continuation: the main run's round")
local p12 = plan({ Repeat = 2 }, { LibIndex = 2, Round = 2 }, nil, nil, { Resumes = main })
is(p12.Resumes, ', Config.Resumes = { RunId = "M", Round = 3, After = "B" }', "its round 2 is the main run's 3")
local all = { { Name = "A" }, { Name = "B" }, { Name = "C" } }
local p13 = plan({}, { LibIndex = 2, Round = 1 }, nil, nil, { Loaded = all })
is(
	p13.Resumes,
	', Config.Resumes = { RunId = "R", Round = 1, After = "B", Loaded = "All" }',
	"every entry loaded first: All"
)
local p14 = plan({}, { LibIndex = 2, Round = 1 }, nil, nil, { Loaded = { all[2], all[1] } })
is(
	p14.Resumes,
	', Config.Resumes = { RunId = "R", Round = 1, After = "B", Loaded = { "B", "A" } }',
	"some loaded first: their order"
)

-- A resumed even round reverses the remaining list again.
local backOrder = { { Name = "C" }, { Name = "B" }, { Name = "A" } }
local p15 = plan({ Repeat = 2, Alternate = true }, { LibIndex = 1, Round = 2, Order = backOrder })
is(p15.ResumeWith, 'Config.Libraries = { "A", "B" }, Config.Rounds = 1', "a backwards round: its rest, listed forwards")
is(p15.Resumes, ', Config.Resumes = { RunId = "R", Round = 2 }', "a backwards round: Resumes names no library")
local p16 = plan({ Repeat = 2, Alternate = true }, { LibIndex = 2, Round = 1 })
is(p16.ResumeWith, 'Config.StartAfter = "B", Config.Rounds = 1', "round 1 runs forwards: StartAfter")
local p17 = plan({ Alternate = true }, { LibIndex = 1, Round = 1, Order = backOrder }, nil, nil, { Resumes = main })
is(p17.ResumeWith, 'Config.Libraries = { "A", "B" }', "a continuation of round 2 runs backwards")

-- Resume the unfinished part before scheduling later parts one round at a time.
local function part(round: number, name: string, ids: { string }, slots: { any })
	for _ = 1, 3 do
		local list = {}
		for _, id in ids do
			table.insert(list, { Id = id })
		end
		table.insert(slots, { Round = round, Part = name, List = list, Slot = #slots + 1 })
	end
end
local slots = {}
part(1, "measured once", { "S5", "S6" }, slots)
part(1, "S3", { "S3" }, slots)
part(1, "S4", { "S4" }, slots)
part(2, "S3", { "S3" }, slots)
part(2, "S4", { "S4" }, slots)
part(1, "S9", { "S9" }, slots)
local function partPlan(slot: number, libIndex: number): any
	local turn = table.clone(slots[slot])
	turn.LibIndex = libIndex
	return plan({ Repeat = 2 }, turn, nil, { "S3", "S4" }, { Turns = slots })
end
local function parts(p: any): string
	local out = {}
	for _, rest in p.NotRunParts do
		table.insert(out, `{rest.Round}:{table.concat(rest.Scenarios, ",")}`)
	end
	return table.concat(out, " ")
end
local q1 = partPlan(2, 2)
is(
	q1.ResumeWith,
	'Config.StartAfter = "B", Config.Rounds = 1, Config.Scenarios = { "S5", "S6" }',
	"by scenario: the part's own scenarios"
)
is(parts(q1), "1:S3,S4 2:S3,S4 1:S9", "by scenario: the parts after the first")
is(
	q1.ResumeParts[2],
	'Config.Rounds = 1, Config.Scenarios = { "S3", "S4" }, Config.Resumes = { RunId = "R", Round = 2 }',
	"by scenario: a line for each"
)
is(q1.NotRunRounds, nil, "by scenario: no whole rounds")
is(parts(partPlan(6, 3)), "1:S4 2:S3,S4 1:S9", "by scenario: from the middle of a round")
is(partPlan(6, 3).ResumeWith, nil, "by scenario: the last library of its part")
is(parts(partPlan(17, 2)), "", "by scenario: nothing after the last part")

local unrunFirst = string.find(orchestrator, "\nfunction Guard.Unrun(", 1, true)
local unrunLast = unrunFirst and string.find(orchestrator, "\nend\n", unrunFirst, true)
assert(unrunFirst and unrunLast, "Guard.Unrun in the orchestrator")
local function unrun(info: { [string]: any }, later: { string }?): string
	-- selene: allow(global_usage) -- the script's own globals (string, table) under the made-up run
	local env = setmetatable({ RunState = { Regular = { "S1" }, Later = later } }, { __index = _G })
	local chunk = "local Guard = {}\n"
		.. string.sub(orchestrator, unrunFirst + 1, unrunLast + 4)
		.. "return Guard.Unrun\n"
	return table.concat(luau.load(chunk, { environment = env })()(info), "; ")
end
is(
	unrun(p8, { "S3" }),
	"C; round 2 of every library (S3); the security suite of A, B",
	"the log: round 2 with its scenarios"
)
is(unrun(p2), "C; round 3 of every library", "the log: a later round of every scenario")
p5.Pass = "security suite"
is(unrun(p5), "the security suite of B, C (they ran the other scenarios)", "the log: the security pass")

print(`stall guard: {tests} checks passed`)
