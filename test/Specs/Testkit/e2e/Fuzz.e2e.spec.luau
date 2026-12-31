--!nonstrict
-- Planted handler bugs give the fuzzer a known failure kind
-- and a minimal input to find.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Gate = require(script.Parent.Gate)
local FuzzBugs = require(script.Parent.FuzzBugs)

local it, expect, afterEach = JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach

Gate.Describe("SignetTest.Fuzz end to end", function()
	local Net, SignetTest = Gate.Modules()
	local t = Net.T

	local Point = t.Custom({
		Id = "TestkitFuzzPoint",
		MinSize = 2,
		MaxSize = 2,
		Write = function(b, o, v)
			buffer.writeu8(b, o, v.x)
			buffer.writeu8(b, o + 1, v.y)
			return 2
		end,
		Read = function(b, o)
			return { x = buffer.readu8(b, o), y = buffer.readu8(b, o + 1) }, 2
		end,
	})
	local Celsius = t.Wrap(t.Int(-50, 50), function(v)
		return v.c
	end, function(w)
		return { c = w }
	end)
	local shelf = Instance.new("Folder")
	local Kit = Net.Define("TestkitFuzzKit", {
		Ints = Net.ToServer({
			u8 = t.U8,
			u16 = t.U16,
			u24 = t.U24,
			u32 = t.U32,
			i8 = t.I8,
			i16 = t.I16,
			i24 = t.I24,
			i32 = t.I32,
			vu = t.VarUInt,
			vi = t.VarInt,
			r = t.Int(-5, 1000),
			big = t.Int(0, 2 ^ 40),
		}),
		Floats = Net.ToServer({
			f16 = t.F16,
			f24 = t.F24,
			f32 = t.F32,
			f64 = t.F64,
			raw32 = t.Raw.F32,
			raw64 = t.Raw.F64,
			q = t.Float(-1, 1, 1 / 1024),
			p = t.Float(0, 10),
			c = t.Clamp(t.F16),
			cf = t.Float(0, 1, 0.1, { Clamp = true }),
			a = t.Angle,
			ts = t.Timestamp,
		}),
		Text = Net.ToServer({
			s = t.String(40),
			n = t.String(12, { NoRichText = true }),
			c = t.String(8, { AllowControl = true }),
			one = t.String(1),
			k = t.String(200, { Compact = true, Min = 2 }),
			b = t.Buffer(64),
			e = t.Enum("a", "b", "c"),
			l = t.Literal(1, "two", true),
			m = t.EnumItem.Material,
			bo = t.Bool,
		}),
		Data = Net.ToServer({
			v3 = t.Vector3(),
			v3q = t.Vector3(t.Float(-100, 100, 0.5)),
			v2 = t.Vector2(t.F16),
			cf = t.CFrame(),
			cfa = t.CFrame({ Rotation = "Aligned" }),
			cfq = t.CFrame({ Rotation = "Quat", Bits = 12 }),
			cfe = t.CFrame({ Rotation = "Exact" }),
			col = t.Color3,
			hdr = t.Color3Hdr,
			ud = t.UDim,
			ud2 = t.UDim2,
			bc = t.BrickColor,
			nr = t.NumberRange,
			ns = t.NumberSequence(6),
			cs = t.ColorSequence(4),
			dt = t.DateTime,
		}),
		Refs = Net.ToServer({
			p = t.Player,
			any = t.AnyInstance,
			part = t.Instance.BasePart,
			tool = t.Optional(t.Instance.Tool),
			own = t.Ref(t.Instance.Tool, { Owner = "Self" }),
			near = t.Ref(t.Instance.Folder, { Within = shelf }),
		}),
		Shapes = Net.ToServer({
			arr = t.Array(t.U8, 40),
			nested = t.Array(t.Array(t.Int(0, 3), 6), 5),
			opt = t.Optional({ x = t.U8, flag = t.Bool }),
			map = t.Map(t.Int(1, 4), t.String(8), 10),
			set = t.Set(t.Enum("x", "y"), 4),
			smap = t.Map(t.String(4), t.F32, 8),
			kset = t.Set(t.String(6, { Compact = true }), 5),
			var = t.Variant({ Move = { to = t.Vector3() }, Stop = t.None, Say = t.String(10) }),
			either = t.Either(t.U8, t.String(4)),
			res = t.Result(t.U8, t.Enum("bad")),
			bools = t.Array(t.Bool, 9),
			opts = t.Array(t.Optional(t.U8), 6),
		}, { RateLimit = { PerSecond = 600, Burst = 600 } }),
		Odd = Net.ToServer(
			{ custom = Point, wrap = Celsius, unknown = t.Unknown(200), ticket = t.Ticket("TestkitFuzz") },
			{ AllowUnknown = true, AllowCustom = true }
		),
		-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
		Args = Net.ToServerArgs(function(a: number, b: string?, c: boolean) end)(t.U8, t.Optional(t.String(4)), t.Bool),
		Ask = Net.Call({ q = t.Int(0, 9), tag = t.Optional(t.String(4)) }, t.U8, { Idempotent = true }),
		-- selene: allow(unused_variable)
		AskArgs = Net.CallArgs(function(a: number, b: number) end)(t.U8, t.U8, t.U8),
		Sweep = Net.ToServer({ n = t.U16, s = t.String(8), list = t.Array(t.U8, 4), opt = t.Optional(t.Int(-3, 3)) }),
		Counter = Net.ToServer({ n = t.U8 }),
		Hang = Net.Call({ n = t.U8 }, t.U8, { Timeout = 1 }),
		Odds = Net.ToServer(t.U8),
		Lenient = Net.ToServer({ items = t.Array(t.U8, 256) }, { HandlerCpu = { PerSecond = 0.1, Burst = 0.2 } }),
		Note = Net.ToClient(t.U8),
		Ready = Net.ToServer(t.None),
		Grab = Net.ToServer({ tool = t.Instance.Tool }),
		Mark = Net.ToServer({ at = Point }, { AllowCustom = true }),
		Orphan = Net.Call(t.U8, t.U8, { Timeout = 1 }),
		Twin = Net.ToServer({ a = t.U8, b = t.U8 }),
	})
	local Extra = Net.Define("TestkitFuzzExtra", { Ping = Net.ToServer(t.Int(0, 10)) })

	local sims, folders = {}, {}
	local function loopback(bundle, options)
		local sim = SignetTest.Loopback(bundle, options)
		table.insert(sims, sim)
		return sim
	end
	afterEach(function()
		for _, sim in sims do
			sim.Destroy()
		end
		table.clear(sims)
		for _, folder in folders do
			folder:Destroy()
		end
		table.clear(folders)
	end)

	local function planted()
		local sim = loopback(FuzzBugs.Define(Net), { Players = 3 })
		local installed = FuzzBugs.Install(sim)
		table.insert(folders, installed.Folder)
		return sim, installed
	end

	local function options(installed, name, extra)
		local o = table.clone(installed.Options[name])
		o.Raise = false
		for key, value in extra or {} do
			o[key] = value
		end
		return o
	end

	it("finds each planted bug with its kind and shrinks it to its smallest input; clean members pass", function()
		local sim, installed = planted()
		local found = {}
		for _, name in FuzzBugs.Bugs do
			local report = SignetTest.Fuzz(sim, name, options(installed, name, { Seed = 1 }))
			local failure = report.Failure
			expect(failure).never.toBeNil()
			expect(failure.Kind).toBe(FuzzBugs.Kinds[name])
			expect(failure.Reproduced).toBe(true)
			-- The first 8 cases cover the edges. Attack needs generated cases to reach
			-- the middle enum value, so allow up to 200.
			expect(failure.Case <= (if name == "Attack" then 200 else 8)).toBe(true)
			found[name] = failure
		end
		expect(found.Split.Shrunk).toEqual({ gold = 0, ways = 0 })
		expect(found.Refund.Shrunk).toEqual({ qty = -1 })
		expect(found.Stack.Shrunk.items).toEqual(table.create(256, 0))
		expect(found.Rename.Shrunk).toEqual({ name = "" })
		expect(found.Pet.Shrunk).toEqual({})
		expect(found.Plot.Shrunk).toEqual({ h = 64, w = 64 })
		expect(found.Equip.Shrunk.tool:IsDescendantOf(sim.Players[1].Character)).toBe(false)
		expect(found.Sell.Shrunk).toEqual({ ids = { 1, 1 } })
		expect(found.Attack.Shrunk).toEqual({ power = 0, weapon = "staff" })
		expect(found.Shoot.Spec).toContain("local now = sim.ClientNet(player).Now()")
		expect(found.Shoot.Spec).toContain("Cases = { { at = now - 1 } },")
		expect(found.Equip.Spec).toContain("Cases = { { tool = instances[2] } },")
		expect(found.Equip.Spec).toContain("Instances = instances,")
		for _, name in FuzzBugs.Clean do
			local report = SignetTest.Fuzz(sim, name, options(installed, name, { Seed = 1 }))
			expect(report.Failure).toBeNil()
			expect(report.Cases).toBe(200)
			expect(report.Accepted).toBe(200)
		end
		-- Valid values must earn no strikes. Only the slow Stack handler should produce
		-- HandlerCpu reports at Info level.
		for _, violation in sim.Violations(sim.Players[1]) do
			expect(violation.Kind).toBe("HandlerCpu")
			expect(violation.Severity).toBe("Info")
		end
		expect(sim.ServerNet.Server.IsQuarantined(sim.Players[1])).toBe(false)
	end)

	it("sends the same values for the same seed and other values for another", function()
		local sim = loopback(Kit, { Players = 1 })
		local seen = {}
		sim.Server.Sweep.On(function(_, data)
			table.insert(seen, `{data.n}|{data.s}|{#data.list}|{tostring(data.opt)}`)
		end)
		local function values(seed)
			table.clear(seen)
			SignetTest.Fuzz(sim, "Sweep", { Cases = 40, Seed = seed })
			return table.clone(seen)
		end
		local first = values(7)
		expect(#first).toBe(40)
		expect(values(7)).toEqual(first)
		expect(values(8)).never.toEqual(first)
	end)

	it("sweeps the edge profiles first: simplest, largest, smallest", function()
		local sim = loopback(Kit, { Players = 1 })
		local seen = {}
		sim.Server.Sweep.On(function(_, data)
			table.insert(seen, data)
		end)
		SignetTest.Fuzz(sim, "Sweep", { Cases = 3 })
		expect(seen[1]).toEqual({ n = 0, s = "", list = {} })
		expect(seen[2]).toEqual({ n = 65535, s = "aaaaaaaa", list = { 255, 255, 255, 255 }, opt = 3 })
		expect(seen[3]).toEqual({ n = 1, s = "€€aa", list = { 1 }, opt = -3 })
		table.clear(seen)
		SignetTest.Fuzz(sim, "Sweep", { Cases = 1, Edge = 0 })
		expect(seen[1]).never.toEqual({ n = 0, s = "", list = {} })
		-- With Edge = 1, every field must stay at an edge even after the sweep. For
		-- t.U16 the choices are 0, 65535, 1 and 65534.
		table.clear(seen)
		SignetTest.Fuzz(sim, "Sweep", { Cases = 40, Edge = 1 })
		local edges = { [0] = true, [65535] = true, [1] = true, [65534] = true }
		for _, data in seen do
			expect(edges[data.n]).toBe(true)
		end
	end)

	it("generates values of every t.* kind that the real client sends and the server delivers", function()
		local sim = loopback(Kit, { Players = 3 })
		local alice, bob = sim.Players[1], sim.Players[2]
		local folder = Instance.new("Folder")
		folder.Parent = Workspace
		table.insert(folders, folder)
		local part = Instance.new("Part")
		part.Parent = folder
		local mine = Instance.new("Model")
		mine.Parent = folder
		local myTool = Instance.new("Tool")
		myTool.Parent = mine
		local theirs = Instance.new("Model")
		theirs.Parent = folder
		local theirTool = Instance.new("Tool")
		theirTool.Parent = theirs
		alice.Character, bob.Character = mine, theirs
		shelf.Parent = folder
		local box = Instance.new("Folder")
		box.Parent = shelf
		local received = {}
		for _, name in { "Ints", "Floats", "Text", "Data", "Refs", "Shapes", "Odd", "Args" } do
			sim.Server[name].On(function()
				received[name] = (received[name] or 0) + 1
			end)
		end
		sim.Server.Ask.Handle(function(_, request)
			return request.q
		end)
		sim.Server.AskArgs.Handle(function(_, a, b)
			return (a + b) % 256
		end)
		for _, name in { "Ints", "Floats", "Text", "Data", "Refs", "Shapes", "Odd", "Args", "Ask", "AskArgs" } do
			local report = SignetTest.Fuzz(sim, name, {
				Cases = 60,
				Seed = 3,
				Instances = { part, myTool, theirTool, shelf, box },
				Custom = { TestkitFuzzPoint = { { x = 0, y = 0 }, { x = 255, y = 255 }, { x = 7, y = 9 } } },
			})
			expect(report.Accepted).toBe(60)
			if received[name] ~= nil then
				expect(received[name]).toBe(60)
			end
		end
		expect(#sim.Violations(alice)).toBe(0)
	end)

	it("prints a spec whose Cases list replays the failure, and raises with it by default", function()
		local sim, installed = planted()
		local report = SignetTest.Fuzz(sim, "Plot", options(installed, "Plot"))
		local spec = report.Failure.Spec
		expect(spec).toContain(
			"-- SignetTest.Fuzz: TestkitFuzzBugs.Plot failed (HandlerError) on case 2 of 200, seed 1"
		)
		expect(spec).toContain('it("TestkitFuzzBugs.Plot: fuzz case 2, seed 1", function()')
		expect(spec).toContain("local player = sim.Players[1]")
		expect(spec).toContain('SignetTest.Fuzz(sim, "Plot", {')
		expect(spec).toContain("Cases = { { h = 64, w = 64 } },")
		expect(spec).toContain("From = player,")
		expect(spec).toContain("Reset = reset,")
		local replay = SignetTest.Fuzz(sim, "Plot", { Cases = { { h = 64, w = 64 } }, Raise = false })
		expect(replay.Failure.Kind).toBe("HandlerError")
		expect(replay.Failure.Case).toBe(1)
		expect(replay.Failure.Replays).toBe(0)
		expect(replay.Failure.Spec).toBeNil()
		expect(SignetTest.Fuzz(sim, "Plot", { Cases = { { h = 63, w = 64 } } }).Failure).toBeNil()
		local ok, err = pcall(SignetTest.Fuzz, sim, "Rename", { Raise = nil })
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("TestkitFuzzBugs.Rename failed (HandlerError) on case 1 of 200, seed 1")
		expect(tostring(err)).toContain("ready to paste")
		expect(tostring(err)).toContain('Cases = { { name = "" } },')
	end)

	it("shrinks only toward the bug it found: a simpler input that trips another bug is not kept", function()
		local sim = loopback(Kit, { Players = 1 })
		sim.Server.Twin.On(function(_, data)
			if data.a > 0 and data.b == 0 then
				-- The simpler value b = 0 triggers a different bug during shrinking.
				error("b divides")
			end
			if data.a >= 200 then
				-- Case 2 supplies the largest values and triggers the original failure.
				error("a overflows")
			end
		end)
		local report = SignetTest.Fuzz(sim, "Twin", { Raise = false })
		expect(report.Failure.Kind).toBe("HandlerError")
		expect(report.Failure.Case).toBe(2)
		expect(report.Failure.Reproduced).toBe(true)
		expect(report.Failure.Shrunk).toEqual({ a = 200, b = 1 })
		expect(report.Failure.Message).toContain("a overflows")
		expect(report.Failure.Spec).toContain("Cases = { { a = 200, b = 1 } },")
	end)

	it("replays a failure alone (Reproduced), or says it depends on earlier cases; Reset clears that state", function()
		local sim = loopback(Kit, { Players = 1 })
		local count = 0
		sim.Server.Counter.On(function()
			count += 1
			if count == 5 then
				error("the fifth fire")
			end
		end)
		local report = SignetTest.Fuzz(sim, "Counter", { Raise = false })
		expect(report.Failure.Case).toBe(5)
		expect(report.Failure.Reproduced).toBe(false)
		expect(report.Failure.Replays).toBe(1)
		expect(report.Failure.Spec).toContain("it did not fail again when replayed alone")
		local clean = SignetTest.Fuzz(sim, "Counter", {
			Reset = function()
				count = 0
			end,
		})
		expect(clean.Failure).toBeNil()
		local none = SignetTest.Fuzz(sim, "Counter", {
			Cases = 3,
			Check = function()
				return false
			end,
			Shrinks = 0,
			Raise = false,
		})
		expect(none.Failure.Kind).toBe("Invariant")
		expect(none.Failure.Replays).toBe(0)
		expect(none.Failure.Spec).toContain("not replayed (Shrinks = 0)")
	end)

	it("reports a call that never answers as Unanswered and counts guard refusals as refused", function()
		local sim = loopback(Kit, { Players = 1 })
		sim.Server.Hang.Handle(function(_, request)
			if request.n == 255 then
				coroutine.yield()
			end
			return request.n
		end)
		local report = SignetTest.Fuzz(sim, "Hang", { Raise = false })
		expect(report.Failure.Kind).toBe("Unanswered")
		expect(report.Failure.Shrunk).toEqual({ n = 255 })
		sim.Server.Odds.Guard(function(_, n)
			return n % 2 == 0
		end)
		sim.Server.Odds.On(function() end)
		local odds = SignetTest.Fuzz(sim, "Odds", { Cases = 100 })
		expect(odds.Failure).toBeNil()
		expect(odds.Refused > 0).toBe(true)
		expect(odds.Accepted + odds.Refused).toBe(100)
	end)

	it("takes a member's own HandlerCpu Burst as the default MaxCpu, and MaxCpu overrides it", function()
		local sim = loopback(Kit, { Players = 1 })
		sim.Server.Lenient.On(function(_, data)
			if #data.items == 256 then
				local started = os.clock()
				while os.clock() - started < 0.08 do
					table.sort(table.clone(data.items))
				end
			end
		end)
		-- The 80 ms handler fits the 200 ms burst.
		expect(SignetTest.Fuzz(sim, "Lenient", { Cases = 3 }).Failure).toBeNil()
		local strict = SignetTest.Fuzz(sim, "Lenient", { Cases = 3, MaxCpu = 0.04, Shrinks = 0, Raise = false })
		expect(strict.Failure.Kind).toBe("HandlerCpu")
		expect(strict.Failure.Case).toBe(2)
		expect(strict.Failure.Message).toContain("(MaxCpu 40.0 ms)")
	end)

	it("sends from From, and reaches a member of another define by its define's name", function()
		local sim = loopback(Kit, { Players = 2, Defines = { Extra } })
		local senders = {}
		sim.ServerOf(Extra).Ping.On(function(player)
			senders[player] = (senders[player] or 0) + 1
		end)
		local report = SignetTest.Fuzz(sim, "TestkitFuzzExtra.Ping", { Cases = 20, From = sim.Players[2] })
		expect(report.Path).toBe("TestkitFuzzExtra.Ping")
		expect(senders).toEqual({ [sim.Players[2]] = 20 })
	end)

	it("refuses misuse with a clear message", function()
		local sim = loopback(Kit, { Players = 1 })
		local function fails(path, o, text)
			local ok, err = pcall(SignetTest.Fuzz, sim, path, o)
			expect(ok).toBe(false)
			expect(tostring(err)).toContain(text)
		end
		fails("Sweep", { Case = 3 }, "unknown option 'Case'")
		fails("Sweep", { Cases = 0 }, "Cases must be a whole number >= 1")
		fails("Sweep", { Edge = 2 }, "Edge must be a number in 0..1")
		fails("Sweep", { From = "Player1" }, "From must be one of sim.Players")
		fails("Sweep", { MaxCpu = 0 }, "MaxCpu must be a positive number")
		fails("Nope", nil, "no member 'Nope'")
		fails("Note", nil, "TestkitFuzzKit.Note is a ToClient")
		fails("Ready", nil, "carries t.None")
		fails("Grab", nil, "no candidate for t.Instance Tool: pass Instances")
		fails("Mark", nil, 't.Custom "TestkitFuzzPoint" needs sample values')
		fails("Orphan", { Cases = 1 }, "has no handler on the sim's server")
		fails("Sweep", { Cases = { { n = -1, s = "", list = {} } } }, "the client refused case 1's value")
	end)
end)
