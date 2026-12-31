--!strict
-- These cases convert the benchmark definitions from Zap, ByteNet and QuickNet.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Const = require(Signet.Core.Const)
local Define = require(Signet.Schema.Define)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local memberText = require(script.Parent.Parent.Parent.Helpers.MemberText)
local Cli = script.Parent.Cli
local ByteNet = require(Cli.ByteNet)
local Emit = require(Cli.Emit)
local Fit = require(Cli.Fit)
local Packet = require(Cli.Packet)
local Prepass = require(Cli.Prepass)
local QuickNet = require(Cli.QuickNet)
local Zap = require(Cli.Zap)
local Folder = script.Parent.ConvertFixtures

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local function read(folder: string, name: string): string
	local value = (Folder :: any)[folder]:FindFirstChild(name)
	assert(value and value:IsA("StringValue"), `missing fixture {folder}/{name}.txt`)
	return value.Value
end

local function compile(source: string, environment: { [string]: any }): () -> any
	-- selene: allow(incorrect_standard_library_use)
	local loader: any = loadstring
	local chunk, err = loader(source, "BenchByteNet.luau")
	assert(chunk, err)
	-- selene: allow(deprecated)
	setfenv(chunk, environment)
	return chunk
end

-- Load the emitted module with this spec's require so
-- Define.Record recognises the bundle.
local function loadModule(source: string, name: string): any
	-- selene: allow(incorrect_standard_library_use)
	local loader: any = loadstring
	local chunk, err = loader(source, name)
	assert(chunk, err)
	-- selene: allow(deprecated)
	setfenv(chunk, setmetatable({ require = require, game = game }, { __index = getfenv(1) }))
	return chunk()
end

-- ByteNet.Environment supplies these globals to ByteNet and QuickNet modules alongside
-- require, game, script and Enum.
local GLOBALS: { [string]: any } = {
	string = string,
	table = table,
	math = math,
	type = type,
	typeof = typeof,
	pairs = pairs,
	ipairs = ipairs,
	select = select,
	tostring = tostring,
	tonumber = tonumber,
	setmetatable = setmetatable,
	error = error,
	assert = assert,
}

type Case = { Name: string, Convert: () -> any }

local CASES: { Case } = {}
for _, file in { "Bench", "BenchMany1", "BenchMany2", "BenchState", "BenchWork" } do
	table.insert(CASES, {
		Name = "Zap" .. file,
		Convert = function(): any
			return Zap.Parse(read("Zap", file .. ".zap"), { File = `bench/idl/{file}.zap`, Name = "Zap" .. file })
		end,
	})
end
table.insert(CASES, {
	Name = "ZapKitchen",
	Convert = function(): any
		return Zap.Parse(read("Zap", "Kitchen.zap"), {
			File = "test/Specs/Tooling/ConvertFixtures/Zap/Kitchen.zap.txt",
			Name = "ZapKitchen",
			Sources = { read("Zap", "Kitchen.game") },
		})
	end,
})
table.insert(CASES, {
	Name = "ByteNetBench",
	Convert = function(): any
		return ByteNet.Convert(Prepass.Apply(read("ByteNet", "BenchByteNet.luau")), compile, GLOBALS, {
			Name = "ByteNetBench",
			Source = "test/Specs/Tooling/ConvertFixtures/ByteNet/BenchByteNet.luau.txt",
			Sources = { read("ByteNet", "BenchByteNet.game") },
		})
	end,
})
table.insert(CASES, {
	Name = "QuickNetBench",
	Convert = function(): any
		return QuickNet.Convert(Prepass.Apply(read("QuickNet", "BenchQuickNet.luau")), compile, GLOBALS, {
			Name = "QuickNetBench",
			Source = "test/Specs/Tooling/ConvertFixtures/QuickNet/BenchQuickNet.luau.txt",
			Sources = { read("QuickNet", "BenchQuickNet.game") },
		})
	end,
})

-- Each path gives the source and Signet byte counts in that order. Calls have two such
-- pairs, one for the request and one for the response.
local function byteLines(report: string): { [string]: { number } }
	local out: { [string]: { number } } = {}
	for line in string.gmatch(report, "[^\n]+") do
		local path, rest =
			string.match(line, "^%- %[ %] %*%*([^*]+)%*%*: bytes per %a+ %(%a+ %-> Signet, worst case%): (.*)$")
		if path and rest then
			local numbers: { number } = {}
			for source, signet in string.gmatch(rest, "([%d,]+) B %-> ([%d,]+) B") do
				table.insert(numbers, tonumber((string.gsub(source, ",", ""))) :: number)
				table.insert(numbers, tonumber((string.gsub(signet, ",", ""))) :: number)
			end
			out[path] = numbers
		end
	end
	return out
end

local function maxSize(codecs: any, direction: string?): number
	if direction then
		return codecs[direction].Size.MaxSize
	end
	local max = 0
	for _, key in { "C2S", "S2C" } do
		local codec = codecs[key]
		if codec then
			max = math.max(max, codec.Size.MaxSize)
		end
	end
	return max
end

-- Check each reported byte count against the compiled codec's worst
-- case and return the lines.
local function checkBytes(record: any, report: string): { [string]: { number } }
	local lines = byteLines(report)
	local checked = 0
	for _, member in record.Members do
		local numbers = lines[member.Path]
		assert(numbers, `no byte line for {member.Path}`)
		if member.Kind == "Call" or member.Kind == "CallClient" then
			local request = if member.Kind == "Call" then "C2S" else "S2C"
			local response = if member.Kind == "Call" then "S2C" else "C2S"
			expect({ member.Path, numbers[2], numbers[4] }).toEqual({
				member.Path,
				maxSize(member.Request, request),
				maxSize(member.Response, response),
			})
		else
			expect({ member.Path, numbers[2] }).toEqual({ member.Path, maxSize(member.Payload) })
		end
		checked += 1
	end
	expect(checked).toBe(#record.Members)
	return lines
end

local function checkCanon(record: any, texts: { [string]: string })
	for path, text in texts do
		local found = nil
		for _, member in record.Members do
			if member.Path == path then
				found = memberText(member)
			end
		end
		expect({ path, found }).toEqual({ path, text })
	end
end

local function checkLines(report: string, texts: { string })
	for _, text in texts do
		local found = string.find(report, text, 1, true) ~= nil
		expect({ text, found }).toEqual({ text, true })
	end
end

-- Luau can give up on large defines. Each struct member costs 1 unit and each curried
-- tuple costs 4. Above Const.Wire.BudgetUnits the report must
-- suggest splitting the module.
local function withinBudget(record: any, report: string): boolean
	return record.Units <= Const.Wire.BudgetUnits or string.find(report, "split this module", 1, true) ~= nil
end

-- Expected sizes are computed from the source formats at their declared bounds,
-- excluding IDs and frame headers.
local SOURCE_BYTES: { [string]: { [string]: { number } } } = {
	ZapBench = {
		Entities = { 3585 },
		Bools = { 1026 },
		MixedDown = { 1233 },
		MixedUp = { 1233 },
		Small = { 5 },
		Echo = { 4, 4 },
	},
	ZapBenchState = { Crowd = { 801 }, Records = { 2 + 256 * 6 } },
	ZapBenchWork = { Hit = { 25 }, Targets = { 1 + 32 * 13 } },
	ZapBenchMany1 = { Event001Up = { 6 }, Event050Down = { 6 } },
	ZapKitchen = { Act = { 13 }, Look = { 9 }, Spawned = { 57 } },
	ByteNetBench = {
		["Bench.Small"] = { 5 },
		["Work.Hit"] = { 26 },
		["Many.Event001"] = { 6 },
		["Bench.Bools"] = { 258 },
	},
	QuickNetBench = {
		Entities = { 6402 },
		Bools = { 34 },
		Upload = { 16252 },
		Small = { 5 },
		Echo = { 4, 4 },
		Hit = { 25 },
		Targets = { 3317 },
		Event001 = { 6 },
	},
}

-- Check representative excerpts from each report.
local LINES: { [string]: { string } } = {
	ZapBench = {
		"**Mixed**: string.utf8(..32) counts characters and Zap checks at most 128 bytes, so it became t.String(128)",
		'opt casing = "PascalCase": Signet\'s API is PascalCase',
		"opt server_output, client_output, types_output: Signet generates no network code",
		"SingleSync / SingleAsync events (Entities, Bools, MixedDown, MixedUp, Small)",
		'**MixedUp**: client-reachable: confirm RateLimit "Default"',
		'**Echo**: client-reachable: confirm RateLimit "Rpc"',
	},
	ZapBenchWork = {
		"**Upload**: the source's own bounds make this record larger than Net.Define accepts",
		"**TargetState**: Instance became t.AnyInstance",
		"**Upload**: the array bound 1024 became",
	},
	ZapBenchMany1 = { "SingleSync / SingleAsync events (Event001Down, Event001Up, Event002Down, Event002Up," },
	ZapKitchen = {
		'**Action**: tagged enum (tag field "Kind") became t.Variant',
		"**Loadout**: map has no size bound in Zap; Signet's default 64 entries is written out",
		"**Loadout**: set has no size bound in Zap; Signet's default 64 entries is written out",
		"**Aim**: call: Polling: drain it with Net.Iter(face)",
		"**Spawned**: CFrame: Signet's default t.CFrame() quantizes rotation",
		"**Spawned**: f64 range check dropped",
		"**Chat**: string.utf8 has no max in Zap (a u16 length, up to 65,535 B); Signet's default 256 B is written out",
		"**Chat**: unknown became t.Unknown(1024)",
		"**Chat**: array has no max in Zap (a u16 count); Signet's default 256 elements is written out",
		"**Chat**: carries t.Unknown from the client, so it sets AllowUnknown = true",
		"**Equip**: rets was a tuple; Signet responses are one value",
		"opt write_checks = true: Signet checks every value",
	},
	ByteNetBench = {
		"**Bench.Entities**: array: ByteNet counts with a u16 (up to 65,535 elements); t.Array(T, 256) (Signet's default) is written out",
		"**Bench.MixedUp**: string: ByteNet allows up to 65,535 B (a u16 length); t.String(256) (Signet's default) is written out",
		"**Work.Upload**: the string bound 256 became",
		"**Work.Hit**: inst became t.AnyInstance",
		"**Many.Event001**: no .send( / .sendTo...( call was found in the scanned sources; it became a Duplex",
		"ByteNet packets go both ways; each definition's direction comes from the scanned game sources",
		"call sites: send(v) -> Fire(v); sendTo(v, player) -> Fire(player, v)",
	},
	QuickNetBench = {
		"**Entities**: { T }: QuickNet counts with a u16 (up to 65,535 elements); t.Array(T, 256) (Signet's default) is written out",
		"**Upload**: the array bound 256 became 62 so the record fits Signet's 16 KB client-to-server record.",
		"**Hit**: Instance became t.AnyInstance",
		"**Event001**: no OnServerEvent / OnClientEvent / Fire...( use was found in the scanned sources; it became a Duplex",
		"the module does not return 100 registered event(s) under a string key (Event001, Event002, Event003, Event004, Event005, and 95 more)",
		"QuickNet events go both ways; each definition's direction comes from the scanned game sources",
		"QuickNet limits each event and function to 60 sends per second per player unless SetRateLimit says otherwise",
		"call sites: FireServer(...) -> Fire(...); FireClient(player, ...) -> Fire(player, ...)",
		'**Echo**: client-reachable: confirm RateLimit "Rpc"',
	},
}

-- The canonical text preserves each member's kind, delivery, options and wire schema.
local CANON: { [string]: { [string]: string } } = {
	ZapBench = {
		Small = "ToServer Reliable rate=60/120 payload=(u8,f32)",
		Bools = "ToClient Reliable payload=array(bool,1024)",
		Echo = "Call Reliable rate=20/40 inflight=4 request=u32 response=u32",
	},
	ZapBenchWork = {
		Hit = "ToServer Reliable rate=60/120 payload=(anyinstance,vector3(),vector3(),u8)",
	},
	ZapKitchen = {
		Look = "ToServer Unreliable hot rate=60/120 payload=(f32,f32,u8)",
		Act = "ToServer Reliable rate=60/120 payload=variant{Emote:struct{id:u8},Idle:none,Move:struct{to:vector3()}}",
		-- The range on f32(-90..90) must survive as t.Float(-90, 90).
		Aim = "ToServer Unreliable hot rate=60/120 payload=(float(-90,90),f32)",
		-- Instance.Player becomes t.Player and Instance.BasePart? becomes
		-- t.Optional(t.Instance.BasePart).
		Spawned = "ToClient Reliable payload=struct{at:cframe(auto),grid:cframe(aligned),mass:f64,part:optional(inst(BasePart)),since:datetime,tint:color3,who:player}",
		-- The array u8(0..9)[4] keeps both bounds as t.Array(t.Int(0, 9), 4).
		Equip = "Call Reliable rate=20/40 inflight=4 request=struct{badges:set(u8,64),primary:enum(Rifle,Shotgun,Sniper),secondary:optional(enum(Rifle,Shotgun,Sniper)),skins:map(string(64),u16,64),slots:array(int(0,9),4,min4)} response=struct{Value1:bool,Value2:optional(string(80))}",
	},
	ByteNetBench = {
		["Bench.Small"] = "ToServer Reliable rate=60/120 payload=struct{code:u8,value:f32}",
		["Many.Event001"] = "Duplex Reliable rate=60/120 payload=struct{a:u16,b:f32}",
	},
	QuickNetBench = {
		Small = "ToServer Reliable rate=60/120 payload=(u8,f32)",
		Bools = "ToClient Reliable payload=array(bool,256)",
		Echo = "Call Reliable rate=20/40 inflight=4 request=u32 response=u32",
		-- A Vector3F16 rotation keeps its f16 components.
		Entities = "ToClient Reliable payload=array(struct{alive:bool,crouching:bool,grounded:bool,hp:u8,id:u16,pos:vector3(),rot:vector3(f16),sprinting:bool},256)",
		Event001 = "Duplex Reliable rate=60/120 payload=struct{arg1:u16,arg2:f32}",
	},
}

for _, case in CASES do
	describe(`convert: {case.Name}`, function()
		local output = Emit.Module(case.Convert())
		local golden = Folder.generated:FindFirstChild(case.Name) :: ModuleScript

		it("matches the checked-in golden", function()
			expect(output.Report).toBe(read("generated", case.Name .. ".migration.md"))
			if TestHost.IsLune then
				expect(output.Source).toBe((golden :: any).Source)
			end
		end)

		it("loads under Net.Define, and each byte line states the compiled codec's worst case", function()
			local record = Define.Record((require :: any)(golden)) :: any
			assert(record, "not a define")
			local lines = checkBytes(record, output.Report)
			for path, expected in SOURCE_BYTES[case.Name] or {} do
				local numbers = lines[path]
				assert(numbers, `no byte line for {path}`)
				expect({ path, numbers[1], numbers[3] }).toEqual({ path, expected[1], expected[2] })
			end
			checkCanon(record, CANON[case.Name] or {})
			expect({ case.Name, record.Units, withinBudget(record, output.Report) }).toEqual({
				case.Name,
				record.Units,
				true,
			})
		end)

		it("names the invented bounds and lossy mappings", function()
			checkLines(output.Report, LINES[case.Name] or {})
		end)
	end)
end

-- Each source constraint must survive conversion or produce a diagnostic.
local ZAP_INLINE = [[
event Pos = {
    from: Client,
    type: Unreliable,
    call: ManyAsync,
    data: struct {
        hp: u8(0..100),
        dmg: i16(-50..50),
        frac: f32(0..1),
        mass: f64(0..1000),
        part: Instance.Part,
        model: Instance(Model),
        who: Instance.Player,
        thing: Instance,
        label: string(..10),
        blob: buffer(..8),
        list: u8(1..6)[..5],
    },
}

event Shot = {
    from: Server,
    type: Reliable,
    call: ManyAsync,
    data: (target: Instance.BasePart, power: f32(0..2)),
}
]]

local BYTENET_INLINE = [[
local ByteNet = require(game:GetService("ReplicatedStorage").Packages.ByteNet)
return ByteNet.defineNamespace("Inline", function()
	return {
		Move = ByteNet.definePacket({ value = ByteNet.struct({ x = ByteNet.float32 }), reliabilityType = "unreliable" }),
		Chat = ByteNet.definePacket({ value = ByteNet.uint8, reliabilityType = "reliable" }),
		Odd = ByteNet.definePacket({ value = ByteNet.uint8, reliabilityType = "sometimes" }),
		Plain = ByteNet.definePacket({ value = ByteNet.uint8 }),
	}
end)
]]
local BYTENET_INLINE_GAME = [[
Net.Move.send({ x = 1 })
Net.Chat.sendToAll(3)
]]

-- Fixed-point vectors retain their range and width. A nullable
-- union becomes an Optional.
local QUICKNET_INLINE = [[
local QuickNet = require(game:GetService("ReplicatedStorage").Packages.QuickNet)
local D = QuickNet.Data
QuickNet:addEnumItems(Enum.Material:GetEnumItems())
return {
	Combat = {
		Aim = QuickNet:register("Aim", D.CFrameFX16):Unreliable(),
		Shoot = QuickNet:register("Shoot", D.Vector3FX8, D.NumberU4):SetRateLimit(5, 1),
	},
	Spawn = QuickNet:register("Spawn", {
		exact = D.CFrameF32,
		aligned = D.CFrameF32Aligned,
		quat = D.CFrameF32FX16,
		half = D.CFrameF16,
		fixed = D.CFrameFX16,
		whole = D.CFrameI16FX16,
		tiny = D.CFrameFX8,
		grid = D.Vector3I16,
		ui = D.Vector2FX16,
		who = D.Player,
	}),
	Mixed = QuickNet:register("Mixed", {
		mode = D.literal("Solo", "Duo", 3),
		either = D.union(D.NumberU8, D.String),
		many = D.unionMany(D.NumberU8, D.String, D.Boolean),
		maybe = D.union(D.Nil, D.String),
		pair = { D.NumberF32, D.NumberF32 },
		mixed = { D.String, D.NumberU8 },
		nibbles = { D.NumberU4 },
		tags = { [D.String] = D.NumberU16 },
		any = D.Any,
		list = { D.Any },
		long = D.StringLong,
		blob = D.Buffer,
		when = D.DateTime32,
		tween = D.TweenInfo,
		area = D.Rect,
		beam = D.Ray,
		item = D.EnumItem,
	}),
	Buy = QuickNet:register("Buy", D.NumberU16, D.NumberU8)
		:Response(D.Boolean, D.optional(D.String))
		:SetResponseTimeout(120),
}
]]
local QUICKNET_INLINE_GAME = [[
Net.Combat.Aim:FireServer(cf)
Net.Combat.Shoot.OnServerEvent:Connect(function(player, at, power) end)
Net.Spawn:FireAllClients(spawn)
Net.Mixed:FireClient(player, mixed)
Net.Buy.OnServerInvoke = function(player, item, count)
	return true, nil
end
]]

-- Zap encodes vector components individually and uses one-hot enum flags.
local ZAP_VECTORS = [[
event V3 = { from: Server, type: Reliable, call: ManyAsync, data: vector(i16, i16, i16) }
event V2 = { from: Server, type: Reliable, call: ManyAsync, data: vector(f32(0..1), u8) }
event VR = { from: Server, type: Reliable, call: ManyAsync, data: vector(u8(0..9), u8(0..9), u8(0..9)) }
event VM = { from: Server, type: Reliable, call: ManyAsync, data: vector(u16, i16, i16) }
event E9 = { from: Server, type: Reliable, call: ManyAsync, data: enum { A, B, C, D, E, F, G, H, I } }
event E17 = {
    from: Server,
    type: Reliable,
    call: ManyAsync,
    data: enum { A, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q },
}
event T9 = {
    from: Server,
    type: Reliable,
    call: ManyAsync,
    data: enum "Tag" { A { v: u8 }, B {}, C {}, D {}, E {}, F {}, G {}, H {}, I {} },
}
]]

-- An f32 can exceed the t.Float bound of 2^53. Whole covers every finite f32
-- as it does in bench/idl.
local ZAP_FLOATS = [[
type Whole = f32(-340282346638528859811704183484516925440..340282346638528859811704183484516925440)
type Far = f32(0..1000000000000000000000000000000)
type Wide = f32(-9007199254740992..9007199254740992)
event Whole = { from: Client, type: Reliable, call: ManyAsync, data: struct { at: Whole } }
event Far = { from: Client, type: Reliable, call: ManyAsync, data: struct { at: Far } }
event Wide = { from: Client, type: Reliable, call: ManyAsync, data: struct { at: Wide } }
event V3 = {
    from: Server,
    type: Reliable,
    call: ManyAsync,
    data: vector(f32(0..1000000000000000000000000000000), f32(0..1000000000000000000000000000000), f32(0..1000000000000000000000000000000)),
}
]]

type Inline = {
	Name: string,
	Convert: () -> any,
	Canon: { [string]: string },
	Lines: { string },
	-- Check the emitted source for options that Canon omits.
	Source: { string }?,
}

local INLINE: { Inline } = {
	{
		Name = "ZapInline",
		Convert = function(): any
			return Zap.Parse(ZAP_INLINE, { File = "inline.zap", Name = "ZapInline" })
		end,
		Canon = {
			Pos = "ToServer Unreliable hot rate=60/120 payload=struct{blob:buffer(8),dmg:int(-50,50),frac:float(0,1),hp:int(0,100),label:string(10),list:array(int(1,6),5),mass:f64,model:inst(Model),part:inst(Part),thing:anyinstance,who:player}",
			Shot = "ToClient Reliable payload=(inst(BasePart),float(0,2))",
		},
		Lines = {
			"**Pos**: f64 range check dropped (Signet ranges are f32",
			"**Pos**: Instance became t.AnyInstance",
		},
	},
	{
		Name = "ByteNetInline",
		Convert = function(): any
			return ByteNet.Convert(Prepass.Apply(BYTENET_INLINE), compile, GLOBALS, {
				Name = "ByteNetInline",
				Source = "inline.luau",
				Sources = { BYTENET_INLINE_GAME },
			})
		end,
		Canon = {
			Move = "ToServer Unreliable hot rate=60/120 payload=struct{x:f32}",
			Chat = "ToClient Reliable payload=u8",
			Odd = "Duplex Reliable rate=60/120 payload=u8",
			Plain = "Duplex Reliable rate=60/120 payload=u8",
		},
		Lines = { '**Odd**: reliabilityType sometimes is not "reliable" or "unreliable"; it became Reliable.' },
		-- The namespace returned by the module supplies the define name.
		Source = { 'Net.Define("Inline", {' },
	},
	{
		Name = "QuickNetInline",
		Convert = function(): any
			return QuickNet.Convert(Prepass.Apply(QUICKNET_INLINE), compile, GLOBALS, {
				Name = "QuickNetInline",
				Source = "inline.luau",
				Sources = { QUICKNET_INLINE_GAME },
			})
		end,
		Canon = {
			-- The i16 position uses 2 bytes per component in hundredths. Signet's
			-- 15-bit quaternion takes 6 bytes, the same as QuickNet's.
			["Combat.Aim"] = "ToServer Unreliable hot rate=60/120 payload=cframe(quat,15,float(-327.68000000000001,327.67000000000002,1/100))",
			-- Preserve the limit from SetRateLimit(5, 1), the i8 tenths in 1 byte per
			-- component and the NumberU4 range.
			["Combat.Shoot"] = "ToServer Reliable rate=5/5 payload=(vector3(float(-12.800000000000001,12.699999999999999,1/10)),int(0,15))",
			Spawn = "ToClient Reliable payload=struct{aligned:cframe(aligned),exact:cframe(auto),fixed:cframe(quat,15,float(-327.68000000000001,327.67000000000002,1/100)),grid:vector3(i16),half:cframe(quat,12,f16),quat:cframe(quat,15),tiny:cframe(quat,8,float(-12.800000000000001,12.699999999999999,1/10)),ui:vector2(float(-327.68000000000001,327.67000000000002,1/100)),who:player,whole:cframe(quat,15,i16)}",
			Mixed = 'ToClient Reliable payload=struct{any:unknown(1024),area:rect,beam:ray,blob:buffer(1024),either:either(u8,string(255)),item:unknown(1024),list:unknown(1024),long:string(16384),many:either(u8,either(string(255),bool)),maybe:optional(string(255)),mixed:struct{Value1:string(255),Value2:u8},mode:literal("Solo","Duo",3),nibbles:array(int(0,15),256),pair:array(f32,2,min2),tags:map(string(255),u16,64),tween:tweeninfo,when:datetime}',
			Buy = "Call Reliable rate=20/40 inflight=4 request=(u16,u8) response=struct{Value1:bool,Value2:optional(string(255))}",
		},
		Lines = {
			"**Combat.Shoot**: SetRateLimit(5, 1) became RateLimit = { PerSecond = 5, Burst = 5 }: the same limit, refilled steadily instead of once per window.",
			"**Combat.Shoot**: bytes per event (QuickNet -> Signet, worst case): 4 B -> 4 B (same).",
			"**Combat.Aim**: bytes per event (QuickNet -> Signet, worst case): 12 B -> 12 B (same).",
			-- QuickNet uses 24 + 13 + 18 + 12 + 12 + 12 + 6 + 6 + 4 + 8 = 115 bytes.
			-- The last 8 hold a Player's f64 UserId. Signet sends the Player as a
			-- reference with no payload bytes.
			"**Spawn**: bytes per event (QuickNet -> Signet, worst case): 115 B -> 102 B (-13 B).",
			"**Spawn**: CFrameF32Aligned snapped every rotation to the nearest axis-aligned one",
			"**Spawn**: Vector3I16: Signet's t.I16 refuses a fractional or out-of-range component",
			"**Mixed**: bytes per event (QuickNet -> Signet, worst case): 37,202 B ->",
			"**Mixed**: EnumItem has no codec in Signet's t (Signet's EnumItem codecs are per enum",
			"**Mixed**: { T1, T2, ... } (a fixed list of different types) became a struct { Value1, ... }",
			"**Mixed**: union(Nil, T) became t.Optional(T).",
			"**Buy**: SetResponseTimeout(120) waited 120 s for the response; Signet's Timeout is at most 60 s, so it became 60.",
			"**Buy**: bytes per call (QuickNet -> Signet, worst case): request 3 B -> 3 B (same), response 258 B -> 258 B (same).",
		},
		Source = {
			'Aim = Net.ToServer(t.CFrame({ Rotation = "Quat", Position = t.Float(-327.68, 327.67, 0.01) }), { Delivery = "Unreliable", RateLimit = "Default" }),',
			"Shoot = Net.ToServerArgs(function(at: Vector3, power: number) end, { RateLimit = { PerSecond = 5, Burst = 5 } })",
			'{ RateLimit = "Rpc", Timeout = 60 }',
		},
	},
	{
		Name = "ZapVectors",
		Convert = function(): any
			return Zap.Parse(ZAP_VECTORS, { File = "vectors.zap", Name = "ZapVectors" })
		end,
		Canon = {
			V3 = "ToClient Reliable payload=vector3(i16)",
			V2 = "ToClient Reliable payload=vector3()",
			VR = "ToClient Reliable payload=vector3(int(0,9))",
			VM = "ToClient Reliable payload=vector3(int(-32768,65535))",
		},
		Lines = {
			"**V3**: bytes per event (Zap -> Signet, worst case): 6 B -> 6 B",
			"**V2**: vector(f32, u8): Signet's t.Vector3 has one component codec for x, y and z, so it became t.Vector3(t.F32) (Zap sends x and y and reads z as 0; Signet sends z too); each component's own type and range is not checked",
			"**V2**: bytes per event (Zap -> Signet, worst case): 5 B -> 12 B",
			"**VR**: bytes per event (Zap -> Signet, worst case): 3 B -> 3 B",
			"**VM**: vector(u16, i16, i16): Signet's t.Vector3 has one component codec for x, y and z, so it became t.Vector3(t.Int(-32768, 65535))",
			"**VM**: bytes per event (Zap -> Signet, worst case): 6 B ->",
			"**E9**: bytes per event (Zap -> Signet, worst case): 2 B -> 1 B",
			"**E17**: bytes per event (Zap -> Signet, worst case): 1 B -> 1 B",
			"**T9**: bytes per event (Zap -> Signet, worst case): 3 B ->",
		},
	},
	{
		Name = "ZapFloats",
		Convert = function(): any
			return Zap.Parse(ZAP_FLOATS, { File = "floats.zap", Name = "ZapFloats" })
		end,
		Canon = {
			Whole = "ToServer Reliable rate=60/120 payload=struct{at:f32}",
			Far = "ToServer Reliable rate=60/120 payload=struct{at:f32}",
			Wide = "ToServer Reliable rate=60/120 payload=struct{at:float(-9007199254740992,9007199254740992)}",
			V3 = "ToClient Reliable payload=vector3()",
		},
		Lines = {
			"**Far**: f32(0..1e+30) range check dropped (t.Float's bounds end at 2^53): check it in a Guard.",
			"**V3**: f32(0..1e+30) range check dropped",
		},
	},
}

-- Each generated Zap event has two positional arguments, u16 and f32.
local function positional(count: number): string
	local events = {}
	for i = 1, count do
		table.insert(
			events,
			string.format(
				"event E%03d = {\n from: Client,\n type: Reliable,\n call: ManyAsync,\n data: (a: u16, b: f32),\n}",
				i
			)
		)
	end
	return table.concat(events, "\n")
end

describe("convert: every source constraint carries over or is a report line", function()
	for _, case in INLINE do
		it(case.Name, function()
			local output = Emit.Module(case.Convert())
			local record = Define.Record(loadModule(output.Source, case.Name)) :: any
			assert(record, "not a define")
			checkCanon(record, case.Canon)
			checkLines(output.Report, case.Lines)
			checkLines(output.Source, case.Source or {})
			checkBytes(record, output.Report)
			expect(withinBudget(record, output.Report)).toBe(true)
		end)
	end

	it("an f32 range that refuses no finite value is no report line", function()
		local report = Emit.Module(Zap.Parse(ZAP_FLOATS, { File = "floats.zap", Name = "ZapFloats" })).Report
		expect(string.find(report, "**Whole**: f32", 1, true)).toBeNil()
		expect(string.find(report, "**Wide**: f32", 1, true)).toBeNil()
	end)

	it("keeps tuple forms up to the type-solver budget and turns every tuple into a struct past it", function()
		-- Each curried tuple takes 4 units of the define budget.
		local most = Const.Wire.BudgetUnits // 4
		local under = Emit.Module(Zap.Parse(positional(most), { File = "under.zap", Name = "ZapUnder" }))
		local underRecord = Define.Record(loadModule(under.Source, "ZapUnder")) :: any
		expect(underRecord.Units).toBe(4 * most)
		checkCanon(underRecord, { E001 = "ToServer Reliable rate=60/120 payload=(u16,f32)" })
		local over = Emit.Module(Zap.Parse(positional(most + 1), { File = "over.zap", Name = "ZapOver" }))
		local overRecord = Define.Record(loadModule(over.Source, "ZapOver")) :: any
		expect(overRecord.Units).toBe(most + 1)
		checkCanon(overRecord, { E001 = "ToServer Reliable rate=60/120 payload=struct{a:u16,b:f32}" })
		checkLines(over.Report, { `{most + 1} positional definitions would take {4 * (most + 1)} type-solver units` })
		checkBytes(overRecord, over.Report)
	end)
end)

-- The converter cannot resolve a sibling require. It must report the missing type
-- instead of emitting an untyped payload.
local BYTENET_SIBLING = [[
local ByteNet = require(game:GetService("ReplicatedStorage").Packages.ByteNet)
local Types = require(script.Parent.Types)
return ByteNet.defineNamespace("Sibling", function()
	return {
		Move = ByteNet.definePacket({ value = Types.Position, reliabilityType = "unreliable" }),
		Hit = ByteNet.definePacket({ value = ByteNet.struct({ target = ByteNet.uint16, damage = Types.Damage }) }),
		Any = ByteNet.definePacket({ value = ByteNet.unknown }),
	}
end)
]]

describe("convert: a type the converter could not read never becomes AllowUnknown", function()
	it("ByteNet: types from a sibling module", function()
		local output = Emit.Module(ByteNet.Convert(Prepass.Apply(BYTENET_SIBLING), compile, GLOBALS, {
			Name = "ByteNetSibling",
			Source = "sibling.luau",
			Sources = { "Net.Move.send(p)\nNet.Hit.send(h)\nNet.Any.send(x)\n" },
		}))
		local lines: { [string]: string } = {}
		for line in string.gmatch(output.Source, "[^\n]+") do
			local path = string.match(line, "^\t(%a+) = Net%.")
			if path then
				lines[path] = line
			end
		end
		expect(string.find(lines.Move, "AllowUnknown", 1, true)).toBeNil()
		expect(string.find(lines.Move, 'Delivery = "Unreliable"', 1, true) ~= nil).toBe(true)
		expect(string.find(lines.Hit, "AllowUnknown", 1, true)).toBeNil()
		expect(string.find(lines.Any, "AllowUnknown = true", 1, true) ~= nil).toBe(true)
		checkLines(output.Report, {
			"**Move**: require(script.Parent.Types).Position comes from a module the converter does not follow; it became t.Unknown(1024) without AllowUnknown",
			"**Hit**: require(script.Parent.Types).Damage comes from a module the converter does not follow",
			"**Move**: holds a type the converter could not read, written as t.Unknown without AllowUnknown",
		})
		expect(string.find(output.Report, "**Move**: can encode to", 1, true)).toBeNil()
		local ok, err = pcall(loadModule, output.Source, "ByteNetSibling")
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("AllowUnknown")
	end)

	it("QuickNet: a limit per window keeps its exact rate", function()
		local source = [[
local QuickNet = require(game:GetService("ReplicatedStorage").Packages.QuickNet)
return { Ping = QuickNet:register("Ping", QuickNet.Data.NumberU8):SetRateLimit(5, 3) }
]]
		local output = Emit.Module(QuickNet.Convert(Prepass.Apply(source), compile, GLOBALS, {
			Name = "QuickNetRate",
			Source = "rate.luau",
			Sources = { "Net.Ping:FireServer(1)\n" },
		}))
		local record = Define.Record(loadModule(output.Source, "QuickNetRate")) :: any
		expect(record.ByPath.Ping.Options.RateLimit).toEqual({ PerSecond = 5 / 3, Burst = 5 })
	end)

	it("QuickNet: a type Signet's t has no codec for, and a type from a sibling module", function()
		local source = [[
local QuickNet = require(game:GetService("ReplicatedStorage").Packages.QuickNet)
local Types = require(script.Parent.Types)
local D = QuickNet.Data
return {
	Zone = QuickNet:register("Zone", D.Region3),
	Moved = QuickNet:register("Moved", Types.Position),
	Any = QuickNet:register("Any", D.Any),
}
]]
		local output = Emit.Module(QuickNet.Convert(Prepass.Apply(source), compile, GLOBALS, {
			Name = "QuickNetSibling",
			Source = "sibling.luau",
			Sources = { "Net.Zone:FireServer(x)\nNet.Moved:FireServer(p)\nNet.Any:FireServer(v)\n" },
		}))
		local lines: { [string]: string } = {}
		for line in string.gmatch(output.Source, "[^\n]+") do
			local path = string.match(line, "^\t(%a+) = Net%.")
			if path then
				lines[path] = line
			end
		end
		expect(string.find(lines.Zone, "AllowUnknown", 1, true)).toBeNil()
		expect(string.find(lines.Moved, "AllowUnknown", 1, true)).toBeNil()
		expect(string.find(lines.Any, "AllowUnknown = true", 1, true) ~= nil).toBe(true)
		checkLines(output.Report, {
			"**Zone**: Region3 has no codec in Signet's t (send its CFrame and Size); it became t.Unknown(1024) without AllowUnknown",
			"**Moved**: require(script.Parent.Types).Position comes from a module the converter does not follow",
			"**Zone**: bytes per event (QuickNet -> Signet, worst case): 24 B ->",
		})
		local ok, err = pcall(loadModule, output.Source, "QuickNetSibling")
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("AllowUnknown")
	end)

	it("Packet: a value from a module it does not follow, and a value that is not a Packet type", function()
		local notes: { string } = {}
		local fromModule = setmetatable({ __Path = "require(script.Parent.Types).Position" }, {})
		for _, node in { Packet.Convert(fromModule, notes), Packet.Convert(42, notes) } do
			expect((node :: any).Unresolved).toBe(true)
			local plan = Fit.Member({ Kind = "ToServer", Delivery = "Reliable", Tuple = false, Payload = node }, {})
			expect({ plan.AllowUnknown, plan.Unresolved }).toEqual({ false, true })
		end
		expect(string.find(notes[1], "require(script.Parent.Types).Position comes from a module", 1, true) ~= nil).toBe(
			true
		)
		-- A source that explicitly allows any value still opts in to Unknown.
		local plan = Fit.Member(
			{ Kind = "ToServer", Delivery = "Reliable", Tuple = false, Payload = { Kind = "Unknown" } },
			{}
		)
		expect({ plan.AllowUnknown, plan.Unresolved }).toEqual({ true, false })
	end)
end)

describe("convert --from zap: parse errors", function()
	it("rejects vector(T), which Zap 0.6 rejects too (it takes vector(x, y[, z]))", function()
		local source = "event V = { from: Server, type: Reliable, call: ManyAsync, data: vector(i16) }"
		local ok, err = pcall(Zap.Parse, source, { File = "vec.zap" })
		expect(ok).toBe(false)
		expect(tostring(err)).toContain("vec.zap:1: vector takes 2 or 3 number types")
	end)

	it("names the file and line", function()
		local ok, err = pcall(Zap.Parse, "event A = {\n  from: Sideways,\n}", { File = "bad.zap" })
		expect(ok).toBe(false)
		expect(string.find(tostring(err), "bad.zap:3", 1, true) ~= nil).toBe(true)
		local ok2, err2 = pcall(Zap.Parse, "type A = Missing", { File = "bad.zap" })
		expect(ok2).toBe(false)
		expect(string.find(tostring(err2), "unknown type 'Missing'", 1, true) ~= nil).toBe(true)
	end)
end)
