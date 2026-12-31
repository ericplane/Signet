--!strict
-- Allocates wire IDs and reconciles per-session manifests.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)
local Log = require(script.Parent.Parent.Features.Log)
local Armed = require(script.Parent.Parent.Sched.Armed)

-- Only signed manifests load the key schedule.
local KeySchedule: typeof(require(script.Parent.Parent.Security.KeySchedule)) = nil :: any
local function keySchedule(): typeof(require(script.Parent.Parent.Security.KeySchedule))
	local loaded = KeySchedule
	if loaded == nil then
		loaded = (require :: any)(script.Parent.Parent.Core.CryptoLink).Load().KeySchedule
		KeySchedule = loaded
	end
	return loaded
end

type Runtime = Shapes.Runtime
type DefineState = Shapes.DefineState
type MemberState = Shapes.MemberState

export type ManifestEntry = {
	Define: Shapes.DefineState?, -- server define or client match when known
	NameTag: number,
	Tag0: number,
	Tag1: number,
	C2SHotBase: number,
	C2SColdBase: number,
	S2CHotBase: number,
	S2CColdBase: number,
	Slot: number?, -- set by AddToManifest (server) and MatchManifest (client)
}

-- Queued broadcasts must stay valid across compatible hot reloads, so keep ID blocks by
-- define name.
type Blocks = {
	HotC2S: number,
	CountC2S: number,
	HotS2C: number,
	CountS2C: number,
	C2SHotBase: number,
	C2SColdBase: number,
	S2CHotBase: number,
	S2CColdBase: number,
}

type RegistryState = {
	NextC2SHot: number,
	NextC2SCold: number,
	NextS2CHot: number,
	NextS2CCold: number,
	Blocks: { [string]: Blocks },
	C2S: { [number]: MemberState },
	S2C: { [number]: MemberState },
	Grants: { [Shapes.PlayerRef]: { [string]: boolean } },
	-- The client indexes manifest entries by slot and keeps the key that produced the
	-- tags.
	Manifest: { [number]: ManifestEntry },
	KManifest: buffer?,
	-- Later DEFINES messages reuse name tags computed with this manifest key.
	Names: { [DefineState]: number },
}

local HOT_MIN = Const.Ids.HotMin
local HOT_MAX = Const.Ids.HotMax
local AUTO_HOT_MAX = HOT_MAX - Const.Ids.HotReserve -- last automatic hot ID
local COLD_MIN = Const.Ids.ColdMin
local COLD_MAX = Const.Ids.ColdMax
local MAX_CTR = 255
local ZERO_KEY_BYTES = 32

local Registry = {}

local function varUIntSize(n: number): number
	if n < 0x80 then
		return 1
	elseif n < 0x4000 then
		return 2
	elseif n < 0x200000 then
		return 3
	end
	return 4
end

local function writeVarUInt(b: buffer, c: number, n: number): number
	while n >= 0x80 do
		buffer.writeu8(b, c, bit32.bor(bit32.band(n, 0x7F), 0x80))
		n = bit32.rshift(n, 7)
		c += 1
	end
	buffer.writeu8(b, c, n)
	return c + 1
end

-- Reads at most groups bytes of LEB128. Returns nil for a truncated or overlong value.
local function readVarUInt(b: buffer, c: number, limit: number, groups: number): (number?, number)
	local value = 0
	local shift = 0
	for _ = 1, groups do
		if c >= limit then
			return nil, c
		end
		local byte = buffer.readu8(b, c)
		c += 1
		value += bit32.band(byte, 0x7F) * 2 ^ shift
		if byte < 0x80 then
			return value, c
		end
		shift += 7
	end
	return nil, c
end

local function state(rt: Runtime): RegistryState
	return rt.Registry
end

function Registry.Init(rt: Runtime): ()
	local reg: RegistryState = {
		NextC2SHot = HOT_MIN,
		NextC2SCold = COLD_MIN,
		NextS2CHot = HOT_MIN,
		NextS2CCold = COLD_MIN,
		Blocks = {},
		C2S = {},
		S2C = {},
		Grants = setmetatable({}, { __mode = "k" }) :: any,
		Manifest = {},
		KManifest = nil,
		Names = {},
	}
	rt.Registry = reg
end

-- ID allocation ---------------------------------------------------------------
-- Hot members come first. If the define needs a cold block, other members can still use
-- the remaining automatic hot IDs.
local function hotCount(hot: number, count: number, hotBase: number, coldBase: number): number
	if hotBase == 0 then
		return 0
	elseif coldBase == 0 then
		return count
	end
	return math.max(hot, math.min(count - 1, AUTO_HOT_MAX + 1 - hotBase))
end

local function idOf(i: number, k: number, hotBase: number, coldBase: number): number
	if i <= k then
		return hotBase + i - 1
	end
	return coldBase + i - k - 1
end

-- Returns the hot and cold block starts. Zero means no block.
local function allocateDirection(
	rt: Runtime,
	reg: RegistryState,
	dir: Shapes.Direction,
	name: string,
	hot: number,
	count: number
): (number, number)
	local hotBase, coldBase = 0, 0
	local nextHot = if dir == "C2S" then reg.NextC2SHot else reg.NextS2CHot
	local nextCold = if dir == "C2S" then reg.NextC2SCold else reg.NextS2CCold
	local auto = AUTO_HOT_MAX + 1 - nextHot -- automatic hot IDs left
	if count > hot and count <= auto then
		-- Give the entire define one-byte IDs when they fit outside the reserve. A
		-- define with only Hot members can use the reserve below.
		if dir == "C2S" then
			reg.NextC2SHot = nextHot + count
		else
			reg.NextS2CHot = nextHot + count
		end
		return nextHot, 0
	end
	local k = if count > hot and auto > hot then auto else hot
	local cold = count - k
	if k > 0 then
		if nextHot + k - 1 <= HOT_MAX then
			hotBase = nextHot
			nextHot += k
		else
			-- Keep Hot members first so both peers compute IDs identically, regardless
			-- of pool capacity.
			cold = count
			if rt.Studio then
				Log.Once(
					rt,
					"HOT_POOL_EXHAUSTED:" .. name,
					"HOT_POOL_EXHAUSTED",
					"Warn",
					`{Const.Prefix}hot pool exhausted: {name} costs 2 B ids ({dir}); 127 hot ids are shared by every define`
				)
			end
		end
	end
	if cold > 0 then
		if nextCold + cold - 1 > COLD_MAX then
			error(
				`{Const.Prefix}{name}: out of {dir} wire ids: {cold} more ids would exceed the {Const.Ids.ColdCount} ids `
					.. "of the cold pool (too many definitions on this server)",
				0
			)
		end
		coldBase = nextCold
		nextCold += cold
	end
	if dir == "C2S" then
		reg.NextC2SHot, reg.NextC2SCold = nextHot, nextCold
	else
		reg.NextS2CHot, reg.NextS2CCold = nextHot, nextCold
	end
	return hotBase, coldBase
end

local function unbind(reg: RegistryState, blocks: Blocks)
	local k = hotCount(blocks.HotC2S, blocks.CountC2S, blocks.C2SHotBase, blocks.C2SColdBase)
	for i = 1, blocks.CountC2S do
		reg.C2S[idOf(i, k, blocks.C2SHotBase, blocks.C2SColdBase)] = nil
	end
	k = hotCount(blocks.HotS2C, blocks.CountS2C, blocks.S2CHotBase, blocks.S2CColdBase)
	for i = 1, blocks.CountS2C do
		reg.S2C[idOf(i, k, blocks.S2CHotBase, blocks.S2CColdBase)] = nil
	end
end

local function bind(reg: RegistryState, ds: DefineState)
	local record = ds.Record
	local byRecord = ds.Runtime.Members -- populated before announce, also on hot reload
	local k = hotCount(record.HotC2S, #record.C2S, ds.C2SHotBase, ds.C2SColdBase)
	for i, member in record.C2S do
		local ms = byRecord[member]
		if ms ~= nil then
			local id = idOf(i, k, ds.C2SHotBase, ds.C2SColdBase)
			ms.GlobalC2S = id
			reg.C2S[id] = ms
		end
	end
	k = hotCount(record.HotS2C, #record.S2C, ds.S2CHotBase, ds.S2CColdBase)
	for i, member in record.S2C do
		local ms = byRecord[member]
		if ms ~= nil then
			local id = idOf(i, k, ds.S2CHotBase, ds.S2CColdBase)
			ms.GlobalS2C = id
			reg.S2C[id] = ms
		end
	end
end

function Registry.Allocate(rt: Runtime, ds: DefineState): ()
	local reg = state(rt)
	local record = ds.Record
	local name = record.Name
	local hotC2S, countC2S = record.HotC2S, #record.C2S
	local hotS2C, countS2C = record.HotS2C, #record.S2C
	local blocks = reg.Blocks[name]
	if
		blocks == nil
		or blocks.HotC2S ~= hotC2S
		or blocks.CountC2S ~= countC2S
		or blocks.HotS2C ~= hotS2C
		or blocks.CountS2C ~= countS2C
	then
		if blocks ~= nil then
			-- Queued broadcasts may still carry the old IDs. Retire them permanently
			-- when the shape changes.
			unbind(reg, blocks)
		end
		local c2sHot, c2sCold = allocateDirection(rt, reg, "C2S", name, hotC2S, countC2S)
		local s2cHot, s2cCold = allocateDirection(rt, reg, "S2C", name, hotS2C, countS2C)
		blocks = {
			HotC2S = hotC2S,
			CountC2S = countC2S,
			HotS2C = hotS2C,
			CountS2C = countS2C,
			C2SHotBase = c2sHot,
			C2SColdBase = c2sCold,
			S2CHotBase = s2cHot,
			S2CColdBase = s2cCold,
		}
		reg.Blocks[name] = blocks
	end
	local b = blocks :: Blocks
	ds.C2SHotBase, ds.C2SColdBase = b.C2SHotBase, b.C2SColdBase
	ds.S2CHotBase, ds.S2CColdBase = b.S2CHotBase, b.S2CColdBase
	bind(reg, ds)
end

--- Session decoders retain this table, so clear and refill it in place.
function Registry.IdMap(rt: Runtime, dir: Shapes.Direction): { [number]: MemberState }
	local reg = state(rt)
	return if dir == "C2S" then reg.C2S else reg.S2C
end

-- Visibility and grants -------------------------------------------------------
function Registry.Visible(rt: Runtime, player: Shapes.PlayerRef, ds: DefineState): boolean
	if ds.Record.Audience == "Everyone" then
		return true
	end
	local granted = state(rt).Grants[player]
	return granted ~= nil and granted[ds.Record.Name] == true
end

function Registry.Grant(rt: Runtime, player: Shapes.PlayerRef, defineName: string): (DefineState?, boolean)
	local grants = state(rt).Grants
	local granted = grants[player]
	if granted == nil then
		granted = {}
		grants[player] = granted
	end
	local g = granted :: { [string]: boolean }
	local already = g[defineName] == true
	g[defineName] = true
	local ds = rt.DefinesByName[defineName]
	if ds == nil then
		return nil, false
	end
	return ds, not already and ds.Record.Audience ~= "Everyone"
end

function Registry.Revoke(rt: Runtime, player: Shapes.PlayerRef, defineName: string): (DefineState?, boolean)
	local grants = state(rt).Grants
	local granted = grants[player]
	local had = granted ~= nil and granted[defineName] == true
	if granted ~= nil then
		granted[defineName] = nil
		if next(granted) == nil then
			grants[player] = nil
		end
	end
	local ds = rt.DefinesByName[defineName]
	if ds == nil then
		return nil, false
	end
	-- An "Everyone" define stays visible whatever the grants say, so a revoke never
	-- hides it.
	return ds, had and ds.Record.Audience ~= "Everyone"
end

function Registry.PlayerRemoving(rt: Runtime, player: Shapes.PlayerRef): ()
	state(rt).Grants[player] = nil
end

function Registry.EntrySize(entry: ManifestEntry): number
	return 4 + 8 + 1 + varUIntSize(entry.C2SColdBase) + 1 + varUIntSize(entry.S2CColdBase)
end

function Registry.EncodeEntry(b: buffer, c: number, entry: ManifestEntry): number
	buffer.writeu32(b, c, entry.NameTag)
	buffer.writeu32(b, c + 4, entry.Tag0)
	buffer.writeu32(b, c + 8, entry.Tag1)
	buffer.writeu8(b, c + 12, entry.C2SHotBase)
	c = writeVarUInt(b, c + 13, entry.C2SColdBase)
	buffer.writeu8(b, c, entry.S2CHotBase)
	return writeVarUInt(b, c + 1, entry.S2CColdBase)
end

local function validHotBase(base: number): boolean
	return base == 0 or (base >= HOT_MIN and base <= HOT_MAX)
end

local function validColdBase(base: number): boolean
	return base == 0 or (base >= COLD_MIN and base <= COLD_MAX)
end

function Registry.ReadEntry(b: buffer, c: number, limit: number): (ManifestEntry?, number)
	if c < 0 or limit > buffer.len(b) or c + 16 > limit then
		return nil, c
	end
	local nameTag = buffer.readu32(b, c)
	local tag0 = buffer.readu32(b, c + 4)
	local tag1 = buffer.readu32(b, c + 8)
	local c2sHot = buffer.readu8(b, c + 12)
	local c2sCold, c1 = readVarUInt(b, c + 13, limit, 3)
	if c2sCold == nil or c1 >= limit then
		return nil, c
	end
	local s2cHot = buffer.readu8(b, c1)
	local s2cCold, c2 = readVarUInt(b, c1 + 1, limit, 3)
	if s2cCold == nil then
		return nil, c
	end
	if
		not validHotBase(c2sHot)
		or not validHotBase(s2cHot)
		or not validColdBase(c2sCold)
		or not validColdBase(s2cCold)
	then
		return nil, c
	end
	return {
		Define = nil,
		NameTag = nameTag,
		Tag0 = tag0,
		Tag1 = tag1,
		C2SHotBase = c2sHot,
		C2SColdBase = c2sCold,
		S2CHotBase = s2cHot,
		S2CColdBase = s2cCold,
	},
		c2
end

-- Manifest tags ---------------------------------------------------------------
function Registry.ManifestKey(rt: Runtime, master: buffer?, ctr: number): buffer
	if master == nil then
		return buffer.create(ZERO_KEY_BYTES)
	end
	return keySchedule().Manifest(rt.Crypto, master, ctr)
end

-- Signing profiles use keyed manifest tags. Mode Off uses name and schema hashes. Reuse
-- the keyed hash prefix only within this pass for the same manifest key and digest
-- size.
local function manifestPrefix(rt: Runtime, key: buffer): buffer?
	if rt.Profile.Mode == Const.Mode.Off then
		return nil
	end
	local hash = rt.Crypto.Blake2s
	return if hash ~= nil then hash.Prefix(key, 32, 32) else nil
end

local function nameTagOf(rt: Runtime, kManifest: buffer, record: Shapes.DefineRecord, prefix: buffer?): number
	if rt.Profile.Mode == Const.Mode.Off then
		return record.NameHash0
	end
	return keySchedule().NameTag(rt.Crypto, kManifest, record.NameHash0, record.NameHash1, prefix)
end

local function defineTagOf(
	rt: Runtime,
	kManifest: buffer,
	record: Shapes.DefineRecord,
	prefix: buffer?
): (number, number)
	if rt.Profile.Mode == Const.Mode.Off then
		return record.Hash0, record.Hash1
	end
	return keySchedule().DefineTag(rt.Crypto, kManifest, record.Hash0, record.Hash1, prefix)
end

local function makeEntry(rt: Runtime, kManifest: buffer, ds: DefineState, prefix: buffer?): ManifestEntry
	local nameTag = nameTagOf(rt, kManifest, ds.Record, prefix)
	local tag0, tag1 = defineTagOf(rt, kManifest, ds.Record, prefix)
	return {
		Define = ds,
		NameTag = nameTag,
		Tag0 = tag0,
		Tag1 = tag1,
		C2SHotBase = ds.C2SHotBase,
		C2SColdBase = ds.C2SColdBase,
		S2CHotBase = ds.S2CHotBase,
		S2CColdBase = ds.S2CColdBase,
	}
end

local function sessionMaster(rt: Runtime, session: Shapes.ServerSession): buffer?
	if rt.Profile.Mode == Const.Mode.Off then
		return nil
	end
	local keys = session.Keys
	return if keys ~= nil then keys.Master else nil
end

--- A new manifest lists visible definitions in registration order. Later grants and
--- registrations append entries.
function Registry.ManifestEntries(rt: Runtime, session: Shapes.ServerSession): { ManifestEntry }
	local visible: { DefineState } = {}
	for _, ds in rt.DefineList do
		if Registry.Visible(rt, session.Player, ds) then
			table.insert(visible, ds)
		end
	end
	local master = sessionMaster(rt, session)
	local ctr = 0
	local kManifest: buffer
	local entries: { ManifestEntry }
	while true do
		kManifest = Registry.ManifestKey(rt, master, ctr)
		local prefix = if #visible > 0 then manifestPrefix(rt, kManifest) else nil
		entries = {}
		local seen: { [number]: boolean } = {}
		local collided = false
		for slot, ds in visible do
			local entry = makeEntry(rt, kManifest, ds, prefix)
			entry.Slot = slot
			if seen[entry.NameTag] then
				collided = true
			end
			seen[entry.NameTag] = true
			entries[slot] = entry
		end
		-- Retry a name-tag collision with a fresh counter. After 256 attempts the
		-- define tags still distinguish the entries.
		if not collided or master == nil or ctr >= MAX_CTR then
			break
		end
		ctr += 1
	end
	local slotOf = {}
	for slot, ds in visible do
		slotOf[ds] = slot
	end
	session.Manifest = visible
	session.SlotOf = slotOf
	session.ManifestCtr = ctr
	session.KManifest = kManifest
	return entries
end

function Registry.AddToManifest(rt: Runtime, session: Shapes.ServerSession, ds: DefineState): ManifestEntry?
	if session.SlotOf[ds] ~= nil then
		return nil
	end
	local kManifest = session.KManifest
	if kManifest == nil then
		kManifest = Registry.ManifestKey(rt, sessionMaster(rt, session), session.ManifestCtr)
		session.KManifest = kManifest
	end
	local slot = #session.Manifest + 1
	session.Manifest[slot] = ds
	session.SlotOf[ds] = slot
	local entry = makeEntry(rt, kManifest :: buffer, ds, nil)
	entry.Slot = slot
	return entry
end

-- Matching defines ------------------------------------------------------------
local function clearIds(reg: RegistryState, ds: DefineState)
	for _, ms in ds.Members do
		local c2s, s2c = ms.GlobalC2S, ms.GlobalS2C
		if c2s ~= nil and reg.C2S[c2s] == ms then
			reg.C2S[c2s] = nil
		end
		if s2c ~= nil and reg.S2C[s2c] == ms then
			reg.S2C[s2c] = nil
		end
		ms.GlobalC2S = nil
		ms.GlobalS2C = nil
	end
end

-- Fail closed if server blocks cannot hold this define or overlap another define's IDs.
local function blocksFit(reg: RegistryState, ds: DefineState, entry: ManifestEntry): boolean
	local record = ds.Record
	local function check(
		members: { Shapes.MemberRecord },
		hot: number,
		hotBase: number,
		coldBase: number,
		lookup: { [number]: MemberState }
	): boolean
		local count = #members
		if count == 0 then
			return true
		end
		local k = hotCount(hot, count, hotBase, coldBase)
		if hotBase ~= 0 and (k == 0 or hotBase + k - 1 > HOT_MAX) then
			return false
		end
		local coldCount = count - k
		if coldCount > 0 and (coldBase == 0 or coldBase + coldCount - 1 > COLD_MAX) then
			return false
		end
		for i = 1, count do
			local owner = lookup[idOf(i, k, hotBase, coldBase)]
			if owner ~= nil and owner.Define ~= ds then
				return false
			end
		end
		return true
	end
	return check(record.C2S, record.HotC2S, entry.C2SHotBase, entry.C2SColdBase, reg.C2S)
		and check(record.S2C, record.HotS2C, entry.S2CHotBase, entry.S2CColdBase, reg.S2C)
end

local function matchOne(rt: Runtime, reg: RegistryState, ds: DefineState, prefix: buffer?, first: number): boolean
	local kManifest = reg.KManifest
	if kManifest == nil or ds.Slot ~= nil then
		return false
	end
	local record = ds.Record
	local nameTag = reg.Names[ds]
	if nameTag == nil then
		nameTag = nameTagOf(rt, kManifest, record, prefix)
		if prefix == nil then
			-- Each grant searches all unmatched defines, so save their name tags.
			reg.Names[ds] = nameTag
		end
	end
	-- Match both tags so a name-tag collision cannot select another define.
	local found: ManifestEntry? = nil
	local tag0, tag1 = 0, 0
	for i = first, #reg.Manifest do
		local entry = reg.Manifest[i]
		if entry.NameTag == nameTag and (entry.Define == nil or entry.Define == ds) then
			if found == nil then
				tag0, tag1 = defineTagOf(rt, kManifest, record, prefix)
			end
			if entry.Tag0 == tag0 and entry.Tag1 == tag1 then
				found = entry
				break
			elseif found == nil then
				found = entry
			end
		end
	end
	if found == nil then
		return false
	end
	local entry = found :: ManifestEntry
	entry.Define = ds
	ds.Slot = entry.Slot
	-- A Studio hot reload can change the member set. Clear the IDs before matching
	-- again.
	clearIds(reg, ds)
	Armed.Bump(rt)
	ds.Fits = entry.Tag0 == tag0 and entry.Tag1 == tag1 and blocksFit(reg, ds, entry)
	ds.Mismatch = not (ds.Fits or ds.Ahead)
	if ds.Fits then
		if ds.Ahead then
			ds.Ahead = nil
		end
		ds.C2SHotBase, ds.C2SColdBase = entry.C2SHotBase, entry.C2SColdBase
		ds.S2CHotBase, ds.S2CColdBase = entry.S2CHotBase, entry.S2CColdBase
		bind(reg, ds)
	end
	return true
end

function Registry.MatchManifest(rt: Runtime, entries: { ManifestEntry }, kManifest: buffer, firstSlot: number): ()
	local reg = state(rt)
	if firstSlot <= 1 then
		-- WELCOME starts a new manifest for a new session or key. Slots and IDs start
		-- over.
		reg.Manifest = {}
		reg.Names = {}
		table.clear(reg.C2S)
		table.clear(reg.S2C)
		for _, ds in rt.DefineList do
			ds.Slot = nil
			ds.Mismatch = false
			ds.C2SHotBase, ds.C2SColdBase, ds.S2CHotBase, ds.S2CColdBase = 0, 0, 0, 0
			clearIds(reg, ds)
		end
		firstSlot = 1
	end
	reg.KManifest = kManifest
	for i, entry in entries do
		local slot = firstSlot + i - 1
		entry.Slot = slot
		entry.Define = nil
		reg.Manifest[slot] = entry
	end
	local client = rt.Client
	if client ~= nil then
		client.Manifest = reg.Manifest
	end
	local prefix = if firstSlot == 1 and #rt.DefineList > 0 then manifestPrefix(rt, kManifest) else nil
	-- Earlier messages have already been checked against every define. A matched entry
	-- keeps its owner throughout this pass, so skip the matched prefix too.
	local first, last = firstSlot, firstSlot + #entries
	for _, ds in rt.DefineList do
		if ds.Slot == nil then
			matchOne(rt, reg, ds, prefix, first)
			while first < last and reg.Manifest[first].Define ~= nil do
				first += 1
			end
		end
	end
end

function Registry.MatchDefine(rt: Runtime, ds: DefineState): boolean
	return matchOne(rt, state(rt), ds, nil, 1)
end

return Registry
