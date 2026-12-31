--!strict
-- Converts complete Blink and Packet examples together with the game code that uses them.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Define = require(Signet.Schema.Define)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local memberText = require(script.Parent.Parent.Parent.Helpers.MemberText)
local Cli = script.Parent.Cli
local Blink = require(Cli.Blink)
local Emit = require(Cli.Emit)
local Packet = require(Cli.Packet)
local Prepass = require(Cli.Prepass)
local Folder = script.Parent.ConvertFixtures
local Cases = require(Folder.Cases)

local describe, it, expect, afterAll = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterAll

local function read(folder: string, name: string): string
	local value = (Folder :: any)[folder]:FindFirstChild(name)
	assert(value and value:IsA("StringValue"), `missing fixture {folder}/{name}.txt`)
	return value.Value
end

local function load(source: string, environment: { [string]: any }, chunkName: string): () -> any
	-- selene: allow(incorrect_standard_library_use)
	local loader: any = loadstring
	local chunk, err = loader(source, chunkName)
	assert(chunk, err)
	-- selene: allow(deprecated)
	setfenv(chunk, environment)
	return chunk
end

-- What a Packet definition module may reach besides `require`, `game` and `script` (Packet.Environment).
local GLOBALS: { [string]: any } = {
	string = string,
	table = table,
	math = math,
	buffer = buffer,
	type = type,
	typeof = typeof,
	pairs = pairs,
	ipairs = ipairs,
	select = select,
	tostring = tostring,
	tonumber = tonumber,
	setmetatable = setmetatable,
	getmetatable = getmetatable,
	rawget = rawget,
	error = error,
	assert = assert,
}

local LIBS = { Blink = Blink, Packet = Packet, Emit = Emit, Prepass = Prepass }

-- Canonical text of every member of a define, keyed by path.
local function members(bundle: any): { [string]: string }
	local record = Define.Record(bundle)
	assert(record, "not a define")
	local out: { [string]: string } = {}
	for _, member in (record :: any).Members do
		out[member.Path] = memberText(member)
	end
	return out
end

-- "path: text" lines in path order, so a mismatch shows as one diff
local function lines(byPath: { [string]: string }): string
	local out: { string } = {}
	for path, text in byPath do
		table.insert(out, `{path}: {text}`)
	end
	table.sort(out)
	return table.concat(out, "\n")
end

local EXPECTED: { [string]: { [string]: string } } = {}

EXPECTED.Combat = {
	Fire = "ToServer Reliable rate=60/120 payload=(enum(Rifle,Shotgun,Sniper,Pistol,Melee),u32,vector3(),vector3(f16))",
	ReportHit = "ToServer Reliable rate=60/120 payload=struct{Direction:vector3(f16),Distance:float(0,2048),Origin:vector3(),Shot:u32,Target:u16,Zone:enum(Head,Torso,Limb)}",
	Look = "ToServer Unreliable hot rate=60/120 payload=(f16,f16)",
	Reload = "ToServer Reliable rate=60/120 payload=none",
	Snapshot = "ToClient Unreliable hot chunk payload=array(struct{Armor:optional(int(0,100)),Health:int(0,100),Id:u16,Position:vector3(),Status:struct{Burning:bool,Invisible:bool,Shielded:bool,Slowed:bool,Stunned:bool},Yaw:f16},64)",
	Damaged = "ToClient Reliable payload=(u16,int(0,100),enum(Head,Torso,Limb))",
	Killed = "ToClient Reliable payload=struct{Headshot:bool,Killer:optional(u16),Victim:u16,Weapon:optional(enum(Rifle,Shotgun,Sniper,Pistol,Melee))}",
	Muzzle = "ToClient Unreliable hot payload=(u16,cframe(quat,10))",
	["Abilities.Cast"] = "ToServer Reliable rate=60/120 payload=variant{Dash:struct{Direction:vector3(f16)},Grenade:struct{Fuse:int(1,5),Origin:vector3(),Velocity:vector3(f16)},Heal:struct{Amount:int(1,50)},Shield:none}",
	["Abilities.Cooldowns"] = "ToClient Reliable payload=map(string(16),float(0,120),64)",
	Respawn = "Call Reliable rate=20/40 inflight=4 request=int(1,8) response=struct{Value1:bool,Value2:optional(cframe(auto))}",
	GetLoadout = "Call Reliable rate=20/40 inflight=4 request=none response=array(enum(Rifle,Shotgun,Sniper,Pistol,Melee),4,min4)",
}

local CATALOG =
	"Id:u16,Name:string(48,min1),OnSaleUntil:optional(datetime),Price:u32,Rarity:enum(Common,Uncommon,Rare,Epic,Legendary)"
local STACK = "struct{Count:int(1,999),Durability:optional(int(0,100)),Id:u16}"
local OFFER = `struct\{Gold:u32,Items:array({STACK},12),To:player\}`
EXPECTED.Shop = {
	InventorySync = `ToClient Reliable payload=map(u16,{STACK},64)`,
	GoldChanged = "ToClient Reliable payload=u32",
	EquipmentSync = "ToClient Reliable payload=map(enum(Head,Chest,Legs,MainHand,OffHand),u16,64)",
	Equip = "ToServer Reliable rate=60/120 payload=(enum(Head,Chest,Legs,MainHand,OffHand),optional(u16))",
	Drop = "ToServer Reliable rate=60/120 payload=(u16,int(1,999))",
	["Shop.Buy"] = `Call Reliable rate=20/40 inflight=4 request=(u16,int(1,99)) response=variant\{Bought:struct\{Gold:u32,Stack:{STACK}\},Cooldown:struct\{Seconds:u8\},NotEnoughGold:struct\{Missing:u32\},SoldOut:none\}`,
	["Shop.Sell"] = "Call Reliable rate=20/40 inflight=4 request=(u16,int(1,999)) response=struct{Value1:bool,Value2:u32}",
	["Shop.Browse"] = `Call Reliable rate=20/40 inflight=4 request=(optional(enum(Common,Uncommon,Rare,Epic,Legendary)),u16) response=struct\{Items:array(struct\{{CATALOG},Tint:optional(color3)\},50),NextCursor:optional(u16)\}`,
	["Shop.Details"] = `Call Reliable rate=20/40 inflight=4 request=u16 response=optional(struct\{Description:string(512),{CATALOG},Tags:array(string(16),8),Tint:optional(color3)\})`,
	["Shop.Trade.Propose"] = `Call Reliable rate=20/40 inflight=4 request={OFFER} response=bool`,
	["Shop.Trade.Incoming"] = `ToClient Reliable payload=(player,{OFFER})`,
	["Shop.Trade.Respond"] = "ToServer Reliable rate=60/120 payload=(player,bool)",
}

local MESSAGE =
	"struct{Author:optional(player),Channel:enum(All,Team,Whisper,System),Color:optional(color3),SentAt:datetime,Text:string(200,min1)}"
local MAPS = "enum(Harbor,Foundry,Canyon,Station,Glacier)"
EXPECTED.Lobby = {
	SendChat = "ToServer Reliable rate=60/120 payload=(enum(All,Team,Whisper,System),string(200,min1))",
	Whisper = "ToServer Reliable rate=60/120 payload=(player,string(200,min1))",
	ChatReceived = `ToClient Reliable payload={MESSAGE}`,
	ChatHistory = `ToClient Reliable payload=array({MESSAGE},50)`,
	Typing = "ToServer Unreliable hot rate=60/120 payload=bool",
	TypingState = "ToClient Unreliable hot payload=(player,bool)",
	SaveSettings = "ToServer Reliable rate=60/120 allowunknown payload=map(string(24),unknown(125),64)",
	["Vote.Started"] = `ToClient Reliable payload=struct\{EndsAt:datetime,Options:array(struct\{Map:{MAPS},Thumbnail:string(64),Votes:u8\},4,min2),Round:u16\}`,
	["Vote.Cast"] = `ToServer Reliable rate=60/120 payload={MAPS}`,
	["Vote.Tally"] = `ToClient Unreliable hot payload=map({MAPS},u8,64)`,
	["Vote.Ended"] = `ToClient Reliable payload=({MAPS},u8)`,
	GetPlayerCard = "Call Reliable rate=20/40 inflight=4 request=player response=struct{Accent:color3,Badges:struct{Champion:bool,Founder:bool,Tester:bool,Veteran:bool},Level:int(1,500),TeamColor:brickcolor,Title:optional(string(32))}",
}

-- Packet encodes Boolean1 as eight booleans. Its CFrame uses a byte per rotation axis and f24 position
-- components.
EXPECTED.CombatPackets = {
	Shoot = "ToServer Reliable rate=60/120 payload=(u8,vector3(),vector3(f24),u32)",
	Hit = "ToServer Reliable rate=60/120 payload=(anyinstance,u32,bool)",
	Look = "ToServer Reliable rate=60/120 payload=(f16,f16)",
	Reload = "ToServer Reliable rate=60/120 payload=none",
	Snapshot = "ToClient Reliable payload=array(struct{Flags:array(bool,8),Health:u8,Id:u16,Position:vector3(f24),Yaw:f16},256)",
	Damaged = "ToClient Reliable payload=(u16,u8)",
	Effect = "ToClient Reliable payload=(u8,cframe(quat,10,f24),color3)",
	Killfeed = "ToClient Reliable payload=struct{Headshot:bool,Killer:string(255),Victim:string(255),Weapon:u8}",
	Respawn = "Call Reliable rate=20/40 inflight=4 request=u8 response=struct{Value1:bool,Value2:cframe(quat,15)}",
	ConfirmKick = "CallClient Reliable inflight=4 request=string(255) response=bool",
}

-- BooleanNumber packs a Boolean with a seven-bit number. ResponseTimeout sets the call deadline.
local STACK2 = "struct{Count:u16,Id:u16}"
EXPECTED.ShopPackets = {
	Inventory = `ToClient Reliable payload=array({STACK2},256)`,
	Gold = "ToClient Reliable payload=u32",
	Equip = "ToServer Reliable rate=60/120 payload=(u8,u16)",
	Buy = "Call Reliable rate=20/40 inflight=4 request=(u16,u8) response=struct{Value1:bool,Value2:string(255)}",
	Sell = "Call Reliable rate=20/40 inflight=4 request=(u16,u16) response=u32",
	Catalog = "Call Reliable rate=20/40 inflight=4 request=u8 response=array(struct{Icon:string(255),Id:u16,Name:string(255),Price:u32,Rarity:u8,Tint:color3},256)",
	Gift = `ToServer Reliable rate=60/120 payload=(anyinstance,{STACK2},string(16358))`,
	Restock = "ToClient Reliable payload=(u16,struct{Boolean:bool,Number:int(0,127)})",
	ConfirmPurchase = "CallClient Reliable inflight=4 request=struct{item:u16,price:u32} response=bool",
}

EXPECTED.LobbyPackets = {
	Chat = "ToServer Reliable rate=60/120 payload=(u8,string(255))",
	ChatMessage = "ToClient Reliable payload=(anyinstance,u8,string(255),color3)",
	Typing = "Duplex Reliable rate=60/120 payload=bool",
	VoteStarted = "ToClient Reliable payload=struct{EndsAt:f64,Maps:array(string(255,compact),256),Round:u16}",
	Vote = "ToServer Reliable rate=60/120 payload=u8",
	Tally = "ToClient Reliable payload=array(u8,256)",
	Settings = "ToServer Reliable rate=60/120 payload=struct{Crosshair:array(int(0,15),2),Keybind:enumitem(KeyCode),Sensitivity:f32,Toggles:array(bool,8),Volume:u8}",
	Analytics = "ToServer Reliable rate=60/120 allowunknown payload=(string(255),unknown(1024))",
}

for _, case in Cases.List do
	describe(`convert --from {case.From}: {case.Name}`, function()
		local output = Cases.Convert(case, LIBS, read, load, GLOBALS)
		local golden = Folder.generated:FindFirstChild(case.Name) :: ModuleScript

		it("matches the checked-in golden", function()
			local report = read("generated", case.Name .. ".migration.md")
			expect(output.Report).toBe(report)
			if TestHost.IsLune then
				expect(output.Source).toBe((golden :: any).Source)
			end
		end)

		it("loads under Net.Define with the source's wire types", function()
			local bundle = (require :: any)(golden)
			expect(lines(members(bundle))).toBe(lines(EXPECTED[case.Name]))
		end)
	end)
end

-- The vendored Packet 1.7 encoder provides the reference wire sizes.

local CodecHelper = require(script.Parent.Parent.Codec.CodecHelper)

-- Choose values representable in both codecs so rounding cannot mask a conversion error.
local probePart: Instance? = nil
local sample: (node: any) -> any

local VECTOR_SAMPLE: { [string]: { number } } = {
	I16 = { -3, 7, 120 },
	F16 = { 1.5, -2.25, 3.5 },
	F24 = { 1.5, -2.25, 3.5 },
	F32 = { 1.25, -2.5, 3.75 },
}

local SCALAR_SAMPLE: { [string]: any } = {
	U8 = 200,
	U16 = 54321,
	U24 = 1234567,
	U32 = 3000000000,
	I8 = -100,
	I16 = -12345,
	I24 = -1234567,
	I32 = -2000000000,
	F16 = 1.5,
	F24 = -12.25,
	F32 = 3.25,
	F64 = 123456.78125,
	Bool = true,
	Unknown = "payload",
}

function sample(node: any): any
	local kind = node.Kind
	if SCALAR_SAMPLE[kind] ~= nil then
		return SCALAR_SAMPLE[kind]
	elseif kind == "None" then
		return nil
	elseif kind == "Int" then
		return node.Max
	elseif kind == "Float" then
		return node.Min + (node.Max - node.Min) / 2
	elseif kind == "String" then
		return string.sub("Signet converts Packet", 1, math.min(node.MaxLength, 22))
	elseif kind == "Buffer" then
		return buffer.fromstring("bytes")
	elseif kind == "Vector3" or kind == "Vector2" then
		local xyz = VECTOR_SAMPLE[if node.Component then node.Component.Kind else "F32"]
		return if kind == "Vector3" then Vector3.new(xyz[1], xyz[2], xyz[3]) else Vector2.new(xyz[1], xyz[2])
	elseif kind == "CFrame" then
		return CFrame.new(10.5, 2.25, -3) * CFrame.fromEulerAnglesXYZ(0.5, -0.25, 1)
	elseif kind == "Color3" then
		return Color3.fromRGB(10, 128, 250)
	elseif kind == "EnumItem" then
		return (Enum :: any)[node.EnumName]:GetEnumItems()[2]
	elseif kind == "AnyInstance" or kind == "Instance" then
		if probePart == nil then
			local part = Instance.new("Part")
			part.Name = "ConvertProbe"
			part.Parent = workspace
			probePart = part
		end
		return probePart
	elseif kind == "Optional" then
		return sample(node.Inner)
	elseif kind == "Array" then
		local out = {}
		for i = 1, if node.MaxLength <= 8 then node.MaxLength else 3 do
			out[i] = sample(node.Item)
		end
		return out
	elseif kind == "Struct" then
		local out = {}
		for name, field in node.Fields do
			out[name] = sample(field)
		end
		return out
	end
	error(`no sample for {kind}`)
end

local function dot(a: Vector3, b: Vector3): number
	return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end

-- Equality up to the codecs' quantization: CFrame axes to within about 5 degrees, everything else exact.
local function same(a: any, b: any): boolean
	if typeof(a) ~= typeof(b) then
		return false
	elseif typeof(a) == "CFrame" then
		local d = a.Position - b.Position
		return dot(d, d) < 1e-6 and dot(a.LookVector, b.LookVector) > 0.995 and dot(a.UpVector, b.UpVector) > 0.995
	elseif typeof(a) == "buffer" then
		return buffer.tostring(a) == buffer.tostring(b)
	elseif typeof(a) == "table" then
		for key, value in a do
			if not same(value, b[key]) then
				return false
			end
		end
		for key in b do
			if a[key] == nil then
				return false
			end
		end
		return true
	end
	return a == b
end

local function describeValue(value: any): string
	if typeof(value) == "table" then
		local parts = {}
		for key, child in value do
			table.insert(parts, `{tostring(key)}={describeValue(child)}`)
		end
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	elseif typeof(value) == "buffer" then
		return `buffer({buffer.tostring(value)})`
	end
	return tostring(value)
end

-- Packet's own write and read of a list of values (a request, or a response through its Response functions).
local function packetRoundTrip(types: any, writes: { (any) -> () }, reads: { () -> any }, values: { any }): { any }
	types.Import({
		Buffer = buffer.create(128),
		BufferLength = 128,
		BufferOffset = 0,
		Instances = {},
		InstancesOffset = 0,
	})
	for i, write in writes do
		write(values[i])
	end
	local bytes, instances = types.Truncate()
	types.Import({
		Buffer = bytes,
		BufferLength = buffer.len(bytes),
		BufferOffset = 0,
		Instances = instances or {},
		InstancesOffset = 0,
	})
	local out = {}
	for i, readValue in reads do
		out[i] = readValue()
	end
	return out
end

-- Signet's encode and decode of the same values (S2C codecs: the comparison is about value shapes).
local function signetRoundTrip(single: any?, args: { any }?, values: { any }): { any }
	local codec = if args then CodecHelper.Args(args, "S2C") else CodecHelper.Codec(single, "S2C")
	local bytes, refs, status = CodecHelper.Encode(codec, table.unpack(values, 1, if args then #args else 1))
	assert(status == nil, `Signet refused {describeValue(values)}: {tostring(status)}`)
	local decoded, _, out = CodecHelper.Decode(codec, bytes :: buffer, refs)
	assert(decoded == 0, `Signet decode status {decoded}`)
	return out
end

-- Map the struct fields into the positional order expected by Packet.
local function positional(value: any, names: { string }?, count: number): { any }
	if names then
		local out = {}
		for i, name in names do
			out[i] = value[name]
		end
		return out
	elseif count > 1 then
		local out = {}
		for i = 1, count do
			out[i] = value[`Value{i}`]
		end
		return out
	end
	return { value }
end

local function compare(path: string, packetValues: { any }, signetValues: { any }, count: number)
	for i = 1, count do
		local ok = same(packetValues[i], signetValues[i])
		expect(
			if ok
				then path
				else `{path} [{i}]: Packet {describeValue(packetValues[i])}, Signet {describeValue(signetValues[i])}`
		).toBe(path)
	end
end

-- Connections on the engine signals Packet's server half connects for good (Lune host only: its signals list them).
local function engineConnections(): { [any]: boolean }
	local out: { [any]: boolean } = {}
	if TestHost.IsLune then
		for _, signal in { RunService.Heartbeat, Players.PlayerRemoving } :: { any } do
			for _, connection in signal._connections do
				out[connection] = true
			end
		end
	end
	return out
end

-- What requiring the vendored Packet added: its private copy and its engine connections (dropped after the block).
local packetCopy: Instance? = nil
local packetConnections: { any } = {}

describe("Packet fixtures against the vendored Packet 1.7", function()
	-- Packet caches names and connects engine events. Load a private copy for each fixture.
	local Vendor = ReplicatedStorage.SignetDev.Vendor.Packet:Clone()
	packetCopy = Vendor
	local before = engineConnections()
	local RealPacket = (require :: any)(Vendor)
	local PacketTypes = (require :: any)(Vendor.Types)
	for connection in engineConnections() do
		if not before[connection] then
			table.insert(packetConnections, connection)
		end
	end

	afterAll(function()
		if probePart then
			probePart:Destroy()
		end
		for _, connection in packetConnections do
			connection:Disconnect()
		end
		Vendor:Destroy()
	end)

	it("runs Packet from a private copy", function()
		-- Heartbeat and PlayerRemoving under the Lune host; Studio cannot list connections
		expect(#packetConnections).toBe(if TestHost.IsLune then 2 else 0)
		expect(Vendor:FindFirstChildOfClass("RemoteEvent")).never.toBeNil()
		expect(ReplicatedStorage.SignetDev.Vendor.Packet:FindFirstChildOfClass("RemoteEvent")).toBeNil()
	end)

	for _, case in Cases.List do
		if case.From ~= "packet" then
			continue
		end
		it(`{case.Name}: every packet carries the same values through Packet and Signet`, function()
			local file = case.Name .. ".luau"
			local chunk = load(Prepass.Apply(read("Packet", file)), Packet.Environment(RealPacket, GLOBALS), file)
			local packets = chunk()
			local ir = Cases.Module(case, LIBS, read, load, GLOBALS)
			local irByName: { [string]: any } = {}
			for _, member in ir.Members do
				irByName[member.Name] = member
			end
			local record: any = Define.Record((require :: any)(Folder.generated:FindFirstChild(case.Name)))
			local checked = 0
			for _, member in record.Members do
				local real = packets[member.Path]
				local source = irByName[member.Path]
				assert(real and source, `no packet {member.Path}`)
				local isCall = member.Kind == "Call" or member.Kind == "CallClient"
				local single = if isCall then member.RequestSchema else member.Schema
				local args = if member.Tuple then member.Args else nil
				local values: { any } = {}
				if args then
					for i, arg in args do
						values[i] = sample(arg)
					end
				else
					values[1] = sample(single)
				end
				-- what the game passes to Packet: positional arguments in the source's order
				local packetArgs = if args
					then values
					elseif source.Tuple then positional(values[1], source.ArgNames, 0)
					else values
				local count = #real.Writes
				local viaPacket = packetRoundTrip(PacketTypes, real.Writes, real.Reads, packetArgs)
				compare(member.Path, packetArgs, viaPacket, count)
				local viaSignet = signetRoundTrip(single, args, values)
				local signetArgs = if args
					then viaSignet
					elseif source.Tuple then positional(viaSignet[1], source.ArgNames, 0)
					else viaSignet
				compare(member.Path, viaPacket, signetArgs, count)
				if isCall then
					local response = sample(member.ResponseSchema)
					local responses = #real.ResponseWrites
					local packetValues = positional(response, nil, responses)
					local packetBack =
						packetRoundTrip(PacketTypes, real.ResponseWrites, real.ResponseReads, packetValues)
					local signetBack = signetRoundTrip(member.ResponseSchema, nil, { response })
					compare(`{member.Path} response`, packetBack, positional(signetBack[1], nil, responses), responses)
				end
				checked += 1
			end
			expect(checked).toBe(#ir.Members)
		end)
	end
end)

describe("after the vendored Packet block", function()
	it("has dropped Packet's copy and its engine connections", function()
		for _, connection in packetConnections do
			expect(connection.Connected).toBe(false)
		end
		expect(engineConnections()[packetConnections[1] or false]).toBeNil()
		expect(packetCopy and packetCopy:FindFirstChildOfClass("RemoteEvent")).toBeNil()
	end)
end)
