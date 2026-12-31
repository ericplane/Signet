-- Checks lockstep sample pairing, ordering and summary statistics.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local makeHost = require("../../lune/test-host")
local Tools = require("../../lune/lib/Tools")
local host = makeHost({ RequireJest = false })

-- selene: allow(global_usage) -- a standalone module loader, as test_statesync's
local env = setmetatable({ Random = host.Globals.Random }, { __index = _G })
local Lockstep = luau.load(fs.readFile(process.args[1] or "bench/src/Shared/Lockstep.luau"), { environment = env })()

local tests = 0
local function is(a: any, b: any, what: string)
	assert(a == b, `{what}: {a} ~= {b}`)
	tests += 1
end
local function near(a: number?, b: number, what: string)
	assert(a ~= nil and math.abs(a - b) < 1e-6, `{what}: {a} ~= {b}`)
	tests += 1
end

do
	local s, why = Lockstep.Settings(nil)
	is(s, nil, "nil runs the regular bench")
	is(why, nil, "nil is no issue")
	is(Lockstep.Settings(false), nil, "false runs the regular bench")
	s = Lockstep.Settings(true)
	assert(s, "true takes the defaults")
	is(#s.Cases, 4, "four default cases")
	is(s.Cases[1], "EntitiesMoving20", "S1@20 first")
	is(s.Cases[3], "ManyEvents", "S11 the last send-call case")
	is(s.Cases[4], Lockstep.FRAME, "the Frame class last")
	is(Lockstep.FRAME, "Frame", "the Frame class's case id")
	is(Lockstep.FRAME_SCENARIO, "EntitiesMoving20", "the Frame class runs S1@20")
	is(s.Control, "RemoteEvent", "the bench's baseline is the control")
	is(s.Order, "AllPerFrame", "every side every due frame by default")
	near(s.Trim, 0.1, "10-90 % trimmed means")
	is(s.Seconds, 20, "20 s per send-call case")
	is(s.FrameSeconds, 180, "180 s for the Frame class (a whole frame is far noisier than a call)")
	is((Lockstep.Settings({ FrameSeconds = 0 })), nil, "the Frame class needs time")
	is((Lockstep.Settings({ FrameSeconds = "long" })), nil, "FrameSeconds is a number")
	is(Lockstep.Settings({ FrameSeconds = 30 }).FrameSeconds, 30, "FrameSeconds over the default")
	s = Lockstep.Settings({ Cases = "EntitiesMoving60", Seconds = 5, Control = "Blink" })
	assert(s, "a table over the defaults")
	is(s.Cases[1], "EntitiesMoving60", "a case id alone is a list of one")
	is(s.Seconds, 5, "Seconds")
	is(s.Control, "Blink", "Control")
	is(s.Warmup, 2, "the default warm-up stays")
	local bad, issue = Lockstep.Settings({ Secs = 5 })
	is(bad, nil, "an unknown key does not run")
	assert(issue and string.find(issue, "Secs", 1, true), "the issue names the key")
	is((Lockstep.Settings({ Order = "Random" })), nil, "an unknown order does not run")
	is((Lockstep.Settings({ Trim = 0.5 })), nil, "a trim of half leaves nothing")
	is((Lockstep.Settings({ Cases = {} })), nil, "no case")
	is((Lockstep.Settings({ Seconds = 0 })), nil, "no time")
	is((Lockstep.Settings("yes")), nil, "a string is not a setting")
	local none = Lockstep.Settings({ Control = false })
	assert(none, "Control = false runs")
	is(none.Control, nil, "Control = false: no control, no paired ratios")
	is((Lockstep.Settings({ Control = 5 })), nil, "a control is a library name")
	is(Lockstep.KINDS.Entities and Lockstep.KINDS.Many and true, true, "S1 and S11 are lockstep kinds")
	is(Lockstep.KINDS.Inventory, nil, "S9 is not")
end

-- Order -----------------------------------------------------------------------
do
	local families = { "RemoteEvent", "Blink", "Zap", "ByteNet", "Signet", "Signet", "Signet", "Calib", "Chase" }
	local n = #families
	local rng = host.Globals.Random.new(7)
	local first = table.create(n, 0)
	local draws = 6000
	for _ = 1, draws do
		local order = Lockstep.Order(rng, families)
		is(#order, n, "every side once")
		local seen = {}
		for _, i in order do
			assert(not seen[i], "no side twice")
			seen[i] = true
		end
		assert(Lockstep.Valid(order, families), "no two of one family in a row")
		first[order[1]] += 1
	end
	for i = 1, n do
		local share = first[i] / draws
		local want = if families[i] == "Signet" then 15 / 35 / 3 else 20 / 35 / 6
		assert(math.abs(share - want) < 0.02, `side {i} ({families[i]}) first in {share} of frames, want about {want}`)
		tests += 1
	end
	-- A OnePerFrame cycle must start with a different family from the last cycle's end.
	for _ = 1, 500 do
		local order = Lockstep.Order(rng, families, "Signet")
		assert(families[order[1]] ~= "Signet", "the next cycle starts with another family")
		tests += 1
	end
	is(Lockstep.Valid({ 1, 2 }, { "A", "A" }), false, "two of one family")
	is(Lockstep.Valid({ 2, 1 }, { "A", "B" }, "B"), false, "after the same family")
	is(Lockstep.Valid({ 1, 2 }, { "A", "B" }, "B"), true, "after another family")
	-- An impossible order must return the last draw without hanging.
	local order = Lockstep.Order(rng, { "S", "S", "S" })
	is(#order, 3, "an impossible rule still gives an order")
end

do
	near(Lockstep.TrimMean({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }, 0.1), 5.5, "10-90 % of 1..10")
	near(Lockstep.TrimMean({ 1000, 1, 1, 1, 1, 1, 1, 1, 1, 1 }, 0.1), 1, "an outlier is trimmed")
	near(Lockstep.TrimMean({ 4 }, 0.1), 4, "one sample")
	near(Lockstep.TrimMean({ 1, 2, 3 }, 0), 2, "no trim is the mean")
	is(Lockstep.TrimMean({}, 0.1), nil, "no sample")
	near(Lockstep.Median({ 3, 1, 2 }), 2, "odd median")
	near(Lockstep.Median({ 4, 1, 3, 2 }), 2.5, "even median")
	is(Lockstep.Median({}), nil, "no median")

	local side = Lockstep.NewSide("Signet", "Signet", false, function() end, "Bench/Signet/Lockstep")
	side.First = { 10, 10 }
	side.Rest = { 20, 20, 20 }
	side.Ratios = { 0.5, 0.25, 1 }
	local row = Lockstep.Row(side, 0.1, 4, 35, "AllPerFrame")
	near(row.FirstUs, 10, "first-in-frame mean")
	near(row.RestUs, 20, "later mean")
	near(row.Us, (10 + 3 * 20) / 4, "Us evened over the four positions")
	near(row.PairedRatio, 0.5, "the median per-frame ratio")
	near(row.Ratio, 17.5 / 35, "Us over the control's Us")
	is(row.N, 5, "every sample counted")
	is(row.FirstN, 2, "first-in-frame samples")
	near(row.MedianUs, 20, "the median of every sample")
	is(row.Family, nil, "a family equal to the name is left out")
	is(row.Probe, nil, "a library is not a probe")
	local one = Lockstep.Row(side, 0.1, 4, nil, "OnePerFrame")
	near(one.Us, 10, "OnePerFrame: every send is first in its frame")
	is(one.Ratio, nil, "no control, no ratio")
	local copy = Lockstep.NewSide("SignetOff", "Signet", false, function() end, "x")
	copy.Rest = { 7 }
	local onlyRest = Lockstep.Row(copy, 0.1, 9, nil, "AllPerFrame")
	near(onlyRest.Us, 7, "a side never first: its later mean")
	is(onlyRest.Family, "Signet", "a copy names its family")
	copy.Errors, copy.LastError = 2, "boom"
	is(Lockstep.Row(copy, 0.1, 9, nil, "AllPerFrame").Errors, 2, "send errors are reported")
	is(row.Kernel, nil, "no kernel read: none in the row")
	side.Kernel = "Blake3"
	is(Lockstep.Row(side, 0.1, 4, 35, "AllPerFrame").Kernel, "Blake3", "the kernel passes through")
end

do
	local configSource = fs.readFile("bench/src/Config.luau")
	local source, n = string.gsub(configSource, "\n\tPreset = nil,", '\n\tPreset = "Lockstep",')
	assert(n == 1, "Config's Preset line")
	-- selene: allow(global_usage) -- Config's own globals, with warn captured
	local configEnv = setmetatable({ warn = function() end }, { __index = _G })
	local config = luau.load(source, { environment = configEnv })()
	local s = Lockstep.Settings(config.Lockstep)
	assert(s, "the preset's Lockstep value runs")
	is(table.concat(s.Cases, ","), table.concat(Lockstep.DEFAULTS.Cases, ","), "the preset runs the default cases")
	is(table.find(s.Cases, Lockstep.FRAME) ~= nil, true, "the preset runs the Frame class")
	is(s.FrameSeconds, Lockstep.DEFAULTS.FrameSeconds, "the preset's Frame class runs the default 180 s")
	is(
		table.concat(config.Libraries, ","),
		"RemoteEvent,Blink,Zap,ByteNet,Lync,Signet,SignetOff",
		"the preset times Signet's two entries, SignetOff included, after the others"
	)
end

do
	local function side(name: string, probe: boolean?): any
		return Lockstep.NewSide(name, name, probe == true, function() end, "x")
	end
	local idle, lib, calib = side("Idle", true), side("Signet"), side("Calib", true)
	lib.Kernel = "Blake3"
	-- Keep only the due frame and the next two frames of each period.
	is(Lockstep.FrameSample(lib, 0, 1), true, "the due frame")
	is(Lockstep.FrameSample(lib, 1, 2), true, "the first frame after")
	is(Lockstep.FrameSample(lib, 2, 3), true, "the second frame after")
	is(Lockstep.FrameSample(lib, 3, 4), false, "a fourth frame is not filed")
	is(#lib.Snap + #lib.After1 + #lib.After2, 3, "one sample per position")
	lib.Snap, lib.After1, lib.After2 = {}, {}, {}
	for k = 1, 10 do
		local outlier = if k == 10 then 1000 else 0
		Lockstep.FrameSample(idle, 0, 100 + outlier)
		Lockstep.FrameSample(idle, 1, 50)
		Lockstep.FrameSample(idle, 2, 50)
		Lockstep.FrameSample(lib, 0, 160 + outlier)
		Lockstep.FrameSample(lib, 1, 60 + outlier)
		Lockstep.FrameSample(lib, 2, 50)
		table.insert(lib.Send, 20)
		Lockstep.FrameSample(calib, 0, 177)
		Lockstep.FrameSample(calib, 1, 50)
		Lockstep.FrameSample(calib, 2, 50)
		table.insert(calib.Send, 77)
	end
	local idleRow = Lockstep.FrameRow(idle, 0.1, nil)
	near(idleRow.SnapUs, 100, "Idle's due frame")
	near(idleRow.PeriodUs, 200, "Idle's period")
	is(idleRow.NetUs, nil, "Idle's own row before netting has no net")
	local row = Lockstep.FrameRow(lib, 0.1, idleRow)
	near(row.PeriodUs, 270, "the library's period: due frame and the two after")
	near(row.NetUs, 70, "net of Idle's period")
	near(row.Us, 70, "lockstep.py ranks the net period cost")
	near(row.NetSnapUs, 60, "the due frame over Idle's")
	near(row.NetAfterUs, 10, "the two frames after over Idle's")
	near(row.SendUs, 20, "the send call")
	near(row.OutsideUs, 50, "the frame work outside the send call: flush, deferred, next frames")
	is(row.N, 10, "periods")
	is(row.Kernel, "Blake3", "the kernel")
	near(Lockstep.FrameRow(idle, 0.1, idleRow).NetUs, 0, "Idle nets to zero")
	local calibRow = Lockstep.FrameRow(calib, 0.1, idleRow)
	near(calibRow.NetSnapUs, calibRow.SendUs, "a probe's burn is all inside its due frame's span")
	is(calibRow.Probe, true, "a probe")
	local partial = side("Lync")
	Lockstep.FrameSample(partial, 0, 120)
	local p = Lockstep.FrameRow(partial, 0.1, idleRow)
	is(p.PeriodUs, nil, "no period without both frames after")
	is(p.NetUs, nil, "no net without a period")
	near(p.NetSnapUs, 20, "the due frame still nets")
	local lines = Lockstep.FrameLines({ calibRow, Lockstep.FrameRow(idle, 0.1, idleRow), row, p })
	is(#lines, 4, "one line per side")
	assert(string.find(lines[1], "Signet", 1, true), "the cheapest library first")
	assert(string.find(lines[1], "kernel Blake3", 1, true), "the kernel shown")
	assert(string.find(lines[2], "Lync", 1, true) and string.find(lines[2], "net        - us", 1, true), "no net: '-'")
	assert(string.find(lines[4], "[probe]", 1, true), "probes last")
	tests += 5
end

do
	local xs = {}
	for i = 1, 10 do
		xs[i] = i
	end
	local ss = 0
	for i = 1, 10 do
		ss += (math.clamp(i, 2, 9) - 5.5) ^ 2
	end
	near(Lockstep.TrimSE(xs, 0.1) :: number, math.sqrt(ss / 9) / (0.8 * math.sqrt(10)), "TrimSE: Tukey-McLaughlin")
	is(Lockstep.TrimSE({ 1, 2 }, 0.1), nil, "no standard error below 3 samples")
	near(Lockstep.TrimSE({ 5, 5, 5, 5 }, 0.1) :: number, 0, "no spread, no error")
	local function side(name: string, probe: boolean?): any
		return Lockstep.NewSide(name, name, probe == true, function() end, "x")
	end
	-- A new due frame can cut a period short. Neither incomplete nor out-of-order
	-- periods count.
	local s = side("Blink")
	Lockstep.FrameSample(s, 0, 100)
	Lockstep.FrameSample(s, 1, 50)
	Lockstep.FrameSample(s, 2, 50)
	Lockstep.FrameSample(s, 0, 110)
	Lockstep.FrameSample(s, 1, 50) -- next due frame
	Lockstep.FrameSample(s, 0, 120)
	Lockstep.FrameSample(s, 2, 50) -- out of order
	Lockstep.FrameSample(s, 0, 90)
	Lockstep.FrameSample(s, 1, 40)
	Lockstep.FrameSample(s, 2, 40)
	is(#s.Period, 2, "two whole periods")
	near(s.Period[1], 200, "the first period's span")
	near(s.Period[2], 170, "the last period's span")
	local idle, lib = side("Idle", true), side("Signet")
	local rng = host.Globals.Random.new(7)
	for k = 1, 200 do
		local spike = if k % 50 == 0 then 5000 else 0
		Lockstep.FrameSample(idle, 0, 3600 + rng:NextNumber(-300, 300))
		Lockstep.FrameSample(idle, 1, 3600 + rng:NextNumber(-300, 300))
		Lockstep.FrameSample(idle, 2, 3600 + rng:NextNumber(-300, 300))
		Lockstep.FrameSample(lib, 0, 3676 + rng:NextNumber(-300, 300) + spike)
		Lockstep.FrameSample(lib, 1, 3600 + rng:NextNumber(-300, 300))
		Lockstep.FrameSample(lib, 2, 3600 + rng:NextNumber(-300, 300))
	end
	local idleRow = Lockstep.FrameRow(idle, 0.1, nil)
	local row = Lockstep.FrameRow(lib, 0.1, idleRow)
	is(row.PeriodN, 200, "every period whole")
	is(row.SnapN, 200, "per-position counts: due frames")
	is(row.After1N, 200, "per-position counts: first frames after")
	is(row.After2N, 200, "per-position counts: second frames after")
	assert(row.NetSE and idleRow.PeriodSE, "a standard error from whole periods")
	assert(
		math.abs(row.NetSE - math.sqrt(row.PeriodSE ^ 2 + idleRow.PeriodSE ^ 2)) < 0.01,
		"the net's error: the side's and Idle's, independent"
	)
	assert(
		row.NetSE > 15 and row.NetSE < 40,
		`the net's error for 3 x 300 us uniform noise over 200 periods: {row.NetSE}`
	)
	assert(math.abs(row.NetUs - 76) < 3 * row.NetSE, `the net within 3 SE of the true 76 us: {row.NetUs}`)
	assert(row.NetMeanUs - row.NetUs > 80, `the untrimmed net keeps the spikes the trim cuts: {row.NetMeanUs}`)
	is(Lockstep.FrameRow(idle, 0.1, idleRow).NetSE, nil, "Idle's own net has no error (it is zero by construction)")
	assert(
		string.find(Lockstep.FrameLines({ row })[1], `+- {string.format("%.2f", row.NetSE)}`, 1, true),
		"the line gives the error"
	)
	tests += 6
end

do
	local probes = Lockstep.Probes("Entities")
	is(#probes, 2, "two probes")
	is(probes[1].Name, "Calib", "a compute burn")
	is(probes[2].Name, "Chase", "a pointer chase")
	probes[1].Fn()
	local burnt = Lockstep.Sink()
	probes[2].Fn()
	assert(Lockstep.Sink() ~= burnt or Lockstep.Sink() > 0, "the probes leave a result, so no work is skipped")
	tests += 1
	local small = Lockstep.Probes("Many")
	small[2].Fn()
	is(type(Lockstep.Sink()), "number", "the S11 probes run")
	local function lcg(n: number): number
		local x = 1
		for _ = 1, n do
			x = (x * 1103515245 + 12345) % 2147483648
		end
		return x
	end
	probes[1].Fn()
	is(Lockstep.Sink(), lcg(6000), "Calib burns 6,000 steps on S1")
	small[1].Fn()
	is(Lockstep.Sink(), lcg(2500), "Calib burns 2,500 steps on S11")
	local cycleSum = 4096 * 4097 / 2
	for _, case in { { probes[2], 375 }, { small[2], 125 } } do
		-- Every 4,096 consecutive hops visit each table once from any starting table.
		local sum = 0
		for _ = 1, 1024 do
			case[1].Fn()
			sum += Lockstep.Sink()
		end
		is(sum, case[2] * cycleSum, `Chase walks its fixed hops ({case[2]} cycles in 1,024 walks)`)
	end
	local lines = Lockstep.Lines("EntitiesMoving60", {
		{ Name = "Chase", Probe = true, Us = 1, N = 3 },
		{ Name = "Blink", Us = 30, FirstUs = 31, RestUs = 29, N = 9, PairedRatio = 0.2 },
		{ Name = "Signet", Us = 20, N = 9, Errors = 1, LastError = "x" },
	}, "RemoteEvent")
	is(#lines, 3, "one line per side")
	assert(string.find(lines[1], "Signet", 1, true), "the cheapest library first")
	assert(string.find(lines[2], "x0.200 RemoteEvent", 1, true), "the paired ratio and its control")
	assert(string.find(lines[3], "[probe]", 1, true), "probes last, marked")
	assert(string.find(lines[1], "errors 1: x", 1, true), "errors shown")
	tests += 4
end

do
	local Instance = roblox.Instance
	local function module(name: string, source: string, parent: any): any
		local m = Instance.new("ModuleScript")
		m.Name = name
		m.Source = source
		m.Parent = parent
		return m
	end
	local function folder(name: string, parent: any): any
		local f = Instance.new("Folder")
		f.Name = name
		f.Parent = parent
		return f
	end
	local rootFolder = Instance.new("Folder")
	rootFolder.Name = "BenchTestCopyModel"
	local bench = folder("Bench", rootFolder)
	module("Config", "local Config = {}\nreturn Config\n", bench)
	local shared = folder("Shared", bench)
	module("Payloads", "return {}\n", shared)
	local adapters = folder("Adapters", bench)
	module("LibA", "return 'adapter'\n", adapters)
	module("LibB", "return 'adapter'\n", adapters)
	local vendor = folder("Vendor", bench)
	local a = folder("LibA", vendor)
	module("Promise", "return 'promise'", a) -- no final newline
	local b = folder("LibB", vendor)
	module("Promise", "return 'promise'", b)
	local nested = folder("Packages", b)
	module("Signal", "return 'signal'\n", nested)
	module("Signal2", "return 'signal'\n", nested)
	local packages = folder("Packages", rootFolder)
	for _, copy in { "Signet", "SignetOff", "SignetSigned" } do
		local p = folder(copy, packages)
		module("Api", "--!strict\nreturn 'api'\n", p)
	end

	local dir = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-lockstep-{os.time()}-{math.random(1e6)}`
	fs.writeDir(dir)
	local file = `{dir}/model.rbxm`
	local plain = `{dir}/plain.rbxm`
	fs.writeFile(file, roblox.serializeModel({ rootFolder }))
	fs.writeFile(plain, roblox.serializeModel({ rootFolder }))
	local lune = Tools.Path("lune")
	local function run(args: { string }): (number, string)
		local argv = { "run", "bench/tools/coldcopies.luau" }
		for _, x in args do
			table.insert(argv, x)
		end
		local result = process.exec(lune, argv)
		return result.code, result.stdout .. result.stderr
	end
	local code, out = run({ file })
	is(code, 0, `the step runs: {out}`)
	local function read(path: string): { [string]: string }
		local roots = roblox.deserializeModel(fs.readFile(path))
		local sources = {}
		for _, d in roots[1]:GetDescendants() do
			if d.ClassName == "ModuleScript" then
				sources[string.sub(d:GetFullName(), #"BenchTestCopyModel." + 1)] = d.Source
			end
		end
		sources["@ColdCompile"] = tostring(roots[1]:FindFirstChild("Bench"):GetAttribute("ColdCompile"))
		return sources
	end
	local s = read(file)
	is(s["Bench.Config"], "local Config = {}\nreturn Config\n", "the harness is left as built")
	is(s["Bench.Shared.Payloads"], "return {}\n", "Shared too")
	assert(s["Packages.Signet.Api"] ~= s["Packages.SignetOff.Api"], "two package copies differ")
	assert(s["Packages.SignetOff.Api"] ~= s["Packages.SignetSigned.Api"], "all three")
	assert(s["Bench.Vendor.LibA.Promise"] ~= s["Bench.Vendor.LibB.Promise"], "two libraries' vendored module")
	assert(s["Bench.Adapters.LibA"] ~= s["Bench.Adapters.LibB"], "two adapters")
	tests += 4
	is(s["Bench.Vendor.LibB.Packages.Signal"], s["Bench.Vendor.LibB.Packages.Signal2"], "one owner's twins stay twins")
	assert(
		string.find(s["Bench.Vendor.LibB.Packages.Signal"], "bench copy of LibB", 1, true),
		"a nested folder is its library's"
	)
	tests += 1
	is(string.sub(s["Packages.Signet.Api"], 1, 23), "--!strict\nreturn 'api'\n", "the code is unchanged in front")
	is(
		s["Bench.Vendor.LibA.Promise"],
		"return 'promise'\n-- bench copy of LibA (bench/tools/coldcopies.luau)\n",
		"one comment line at the end"
	)
	is(s["@ColdCompile"], "9", "the Bench folder counts the scripts made distinct")
	code = run({ file })
	is(code, 0, "a second run")
	local again = read(file)
	for k, v in s do
		is(again[k], v, `idempotent: {k}`)
	end
	is((run({ file, "--check" })), 0, "--check passes a cold build")
	is((run({ plain, "--check" })), 1, "--check fails a plain build")
	pcall(fs.removeDir, dir)
end

print(`test_lockstep: {tests} checks passed`)
