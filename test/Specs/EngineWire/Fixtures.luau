--!nonstrict
-- These fakes supply the subset of define records and runtime state the registry reads.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signet = ReplicatedStorage.Packages.Signet

local Fixtures = {}

Fixtures.Signet = Signet

local SENDS = {
	ToServer = { C2S = true },
	Call = { C2S = true },
	ToClient = { S2C = true },
	CallClient = { S2C = true },
	Value = { S2C = true },
	Duplex = { C2S = true, S2C = true },
}

--- Only equality matters to the registry here, so use 32-bit FNV-1a in place of
--- Schema/Canon's hashes.
function Fixtures.Hash(text: string): number
	local h = 2166136261
	for i = 1, #text do
		h = bit32.bxor(h, string.byte(text, i))
		h = (h * 16777619) % 4294967296
	end
	return h
end

local serial = 0

--- Builds a define record from members with a Path, Kind and optional Hot and Priority
--- settings.
function Fixtures.Record(name: string, members: { any }, options: { Audience: string?, Salt: string? }?)
	options = options or {}
	serial += 1
	local record = {
		Name = name,
		Serial = serial,
		Members = {},
		ByPath = {},
		C2S = {},
		S2C = {},
		HotC2S = 0,
		HotS2C = 0,
		Tree = {},
		Hash0 = Fixtures.Hash(name .. "/h0/" .. (options.Salt or "")),
		Hash1 = Fixtures.Hash(name .. "/h1/" .. (options.Salt or "")),
		HashHex = "0000000000000000",
		NameHash0 = Fixtures.Hash(name .. "/n0"),
		NameHash1 = Fixtures.Hash(name .. "/n1"),
		Audience = options.Audience or "Everyone",

		Lazy = false,
		ModuleName = nil,
		Units = 0,
	}
	for _, spec in members do
		local sends = SENDS[spec.Kind]
		local member = {
			Define = record,
			Name = spec.Path,
			Path = spec.Path,
			FullName = name .. "." .. spec.Path,
			Kind = spec.Kind,
			Tuple = false,
			Arity = 1,
			C2S = sends.C2S == true,
			S2C = sends.S2C == true,
			Options = {
				Hot = spec.Hot == true,
				Priority = spec.Priority or "Normal",
				Delivery = "Reliable",
				Cost = 1,
				RateLimit = spec.RateLimit,
				RatePreset = spec.RatePreset,
			},
			Payload = {},
			Request = {},
			Response = {},
			Hash0 = 0,
			Hash1 = 0,
			Label = "Signet:on:" .. name .. "." .. spec.Path,
		}
		table.insert(record.Members, member)
		record.ByPath[spec.Path] = member
	end
	table.sort(record.Members, function(a, b)
		return a.Path < b.Path
	end)
	local function order(dir: string)
		local list = {}
		for _, member in record.Members do
			if member[dir] then
				table.insert(list, member)
			end
		end
		table.sort(list, function(a, b)
			local ra = if a.Options.Hot then 0 else 1
			local rb = if b.Options.Hot then 0 else 1
			if ra ~= rb then
				return ra < rb
			end
			return a.Path < b.Path
		end)
		local hot = 0
		for i, member in list do
			member[dir .. "Index"] = i
			if member.Options.Hot then
				hot += 1
			end
		end
		return list, hot
	end
	record.C2S, record.HotC2S = order("C2S")
	record.S2C, record.HotS2C = order("S2C")
	return record
end

--- Supplies the fields Schema/Registry reads and leaves Registry.Init to populate
--- rt.Registry.
function Fixtures.Runtime(realm: string?)
	return {
		Realm = realm or "Server",
		Studio = false,
		Frame = 0,
		Heartbeats = 0,
		Profile = { Mode = 1, TagBytes = 4, SaltIds = true, Blake3 = false, Byte = 0 },
		Crypto = {},
		DefineList = {},
		DefinesByName = {},
		Defines = {},
		Members = {},
		Sessions = {},
		PlayerStates = {},
		Client = nil,
	}
end

--- Builds the DefineState and MemberStates that Runtime.Register creates for a record.
function Fixtures.Define(rt, record)
	local ds = {
		Record = record,
		Runtime = rt,
		Members = {},
		C2SHotBase = 0,
		C2SColdBase = 0,
		S2CHotBase = 0,
		S2CColdBase = 0,
		Slot = nil,
		Acked = false,
		Mismatch = false,
		Live = false,
		LiveEpoch = 0,
		LiveBSeq = 0,
		LiveVSeq = 0,
	}
	for _, member in record.Members do
		local ms = { Record = member, Define = ds, Runtime = rt, FullName = member.FullName }
		table.insert(ds.Members, ms)
		rt.Members[member] = ms
	end
	rt.Defines[record] = ds
	table.insert(rt.DefineList, ds)
	rt.DefinesByName[record.Name] = ds
	return ds
end

function Fixtures.MemberState(ds, path: string)
	for _, ms in ds.Members do
		if ms.Record.Path == path then
			return ms
		end
	end
	error("no member " .. path)
end

--- Creates a server session with the manifest fields the registry writes.
function Fixtures.Session(player, master: buffer?)
	return {
		Player = player,
		State = "Est",
		Generation = 1,
		Keys = if master then { Master = master } else nil,
		Manifest = {},
		SlotOf = {},
		ManifestCtr = 0,
		KManifest = nil,
	}
end

--- Initialises every field of Shapes.Stream as Codec/Writer.NewStream does.
function Fixtures.Stream(cap: number?)
	cap = cap or 64
	return {
		Buf = buffer.create(cap),
		Cap = cap,
		N = 0,
		Refs = {},
		RefN = 0,
		RefCommitted = 0,
		Count = 0,
		Ends = {},
		RefEnds = {},
		Prio = {},
		Born = {},
		Member = {},
		Head = 1,
		HeadOff = 0,
		HeadRef = 0,
		Gen = {},
		GenericLeft = 0,
		Heap = 0,
		Hwm = 0,
		HwmAt = 0,
	}
end

--- Commits one record of raw bytes and optional refs to a fixture stream.
function Fixtures.Append(s, bytes: buffer, refs: { any }?)
	local len = buffer.len(bytes)
	if s.N + len > s.Cap then
		local cap = s.Cap
		while cap < s.N + len do
			cap *= 2
		end
		local grown = buffer.create(cap)
		buffer.copy(grown, 0, s.Buf, 0, s.N)
		s.Buf, s.Cap = grown, cap
	end
	buffer.copy(s.Buf, s.N, bytes, 0, len)
	s.N += len
	for _, ref in refs or {} do
		s.RefCommitted += 1
		s.Refs[s.RefCommitted] = ref
	end
	s.RefN = s.RefCommitted
	s.Count += 1
	s.Ends[s.Count] = s.N
	s.RefEnds[s.Count] = s.RefCommitted
	s.Prio[s.Count] = 2
	s.Born[s.Count] = 0
end

function Fixtures.Patch(module, key: string, value)
	local old = module[key]
	local ok = pcall(function()
		module[key] = value
	end)
	if not ok then
		error("Fixtures.Patch: " .. key .. " cannot be replaced (frozen module)")
	end
	return function()
		module[key] = old
	end
end

function Fixtures.Bytes(list: { number }): buffer
	local b = buffer.create(#list)
	for i, v in list do
		buffer.writeu8(b, i - 1, v)
	end
	return b
end

function Fixtures.Hex(b: buffer, off: number?, len: number?): string
	off = off or 0
	len = len or (buffer.len(b) - off)
	local parts = table.create(len)
	for i = 0, len - 1 do
		parts[i + 1] = string.format("%02x", buffer.readu8(b, off + i))
	end
	return table.concat(parts)
end

return Fixtures
