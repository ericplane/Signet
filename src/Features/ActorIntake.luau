--!strict
-- The main VM validates batches from Actors and sends their encoded records through the
-- usual send path.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Stream = require(script.Parent.Parent.Sched.Stream)
local Fanout = require(script.Parent.Parent.Sched.Fanout)
local Tab = require(script.Parent.Parent.Sched.Tab)
local Refs = require(script.Parent.Parent.Codec.Refs)
local Writer = require(script.Parent.Parent.Codec.Writer)
local Log = require(script.Parent.Log)

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState

local BRIDGE = Const.ActorBridge -- layout shared with ActorOutbox
local VERBS = { "Fire", "FireAll", "FireList", "FireExcept", "FireGroup" }
local PRIO = Const.Prio
local FAKES = Refs.FakePlayers -- SignetTest's players

local Intake = {}

local function refuse(rt: Runtime, kind: string, why: string)
	Log.OncePer(
		rt,
		"ACTOR_BRIDGE_REFUSED:" .. kind,
		"ACTOR_BRIDGE_REFUSED",
		"Error",
		"Signet: sends from an Actor were refused: " .. why
	)
end

local function var(b: buffer, c: number, n: number): (number?, number)
	local v, scale = 0, 1
	for _ = 1, 4 do
		if c >= n then
			return nil, c
		end
		local byte = buffer.readu8(b, c)
		if byte < 0x80 then
			return v + byte * scale, c + 1
		end
		v, scale, c = v + (byte - 0x80) * scale, scale * 0x80, c + 1
	end
	return nil, c
end

local function resolve(rt: Runtime, slots: { any }, i: number): MemberState | false
	local name, path = slots[i * 4 - 3], slots[i * 4]
	local ds = if type(name) == "string" then rt.DefinesByName[name] else nil
	if ds == nil then
		-- The main VM may never have required a define used by an Actor.
		refuse(rt, "unloaded", `define {tostring(name)} was never required on the main VM: require it there as well`)
		return false
	elseif ds.Record.Hash0 ~= slots[i * 4 - 2] or ds.Record.Hash1 ~= slots[i * 4 - 1] then
		refuse(rt, "define", `define {tostring(name)} differs on the main VM (a stale copy?)`)
		return false
	end
	local ms: MemberState? = rt.Members[ds.Record.ByPath[path] :: any]
	if
		ms == nil
		or (ms.Record.Payload :: any)[if rt.Realm == "Server" then "S2C" else "C2S"] == nil
		or ms.Record.Kind == "Value"
		or ms.Record.Options.Chunk
	then
		refuse(rt, "member", `{name}.{tostring(path)} is not an event this realm sends`)
		return false
	end
	return ms
end

local function commit(
	rt: Runtime,
	ms: MemberState,
	code: number,
	target: any,
	key: any,
	b: buffer,
	off: number,
	len: number,
	gen: number,
	refs: { any },
	refAt: number,
	refN: number
)
	local opts = ms.Record.Options
	if code == 5 then
		local group = (rt.Groups :: any).ByName[target]
		if group == nil then
			return refuse(rt, "group", `FireGroup named a group the main VM has not made ("{target}")`)
		end
		target = group
	end
	local scratch = Stream.Acquire()
	local prio = (PRIO :: any)[opts.Priority] or PRIO.Normal
	local id = if rt.Realm == "Server" then ms.GlobalS2C or 0 else 0
	Stream.AppendBody(scratch, id, b, off, len, refs, refN, prio, ms, Stream.BornOf(rt, prio), gen, nil, refAt)
	local field: any = opts.LatestKey
	local keyed = if key ~= nil and field ~= nil then { [field] = key } else nil
	local err = Fanout.Encoded(rt, ms, VERBS[code], target, scratch, keyed)
	if err ~= nil then
		Log.Throttled(rt, "SEND_INVALID:" .. ms.FullName, "SEND_INVALID", "Warn", err, ms.FullName)
	end
end

-- Check the entire batch before sending anything. The second pass sends records for
-- known members.
local function walk(
	rt: Runtime,
	b: buffer,
	slots: { any },
	targets: { any },
	refs: { any },
	members: { MemberState | false }?
): boolean
	local n, slotCount, server = buffer.len(b), #slots // 4, rt.Realm == "Server"
	local c, refAt, targetAt, count = 0, 0, 0, 0
	while c < n do
		local slot, gen, len, refN
		slot, c = var(b, c, n)
		local verb = if c < n then buffer.readu8(b, c) else 0
		gen, c = var(b, c + 1, n)
		len, c = var(b, c, n)
		local off = c
		if slot == nil or gen == nil or len == nil or slot < 1 or slot > slotCount then
			return false
		end
		-- If the body extends past the buffer, var returns nil for the reference count.
		refN, c = var(b, off + len, n)
		-- Targets and Latest keys follow record order. The verb's high bit marks a
		-- Latest key.
		local code = verb % 0x80
		local targeted = server and code ~= 2
		local target: any = nil
		if targeted then
			targetAt += 1
			target = targets[targetAt]
		end
		local key: any = nil
		if verb >= 0x80 then
			targetAt += 1
			key = targets[targetAt]
		end
		count += 1
		if
			refN == nil
			or code < 1
			or code > (if server then 5 else 1)
			or gen > Writer.GenericCeiling -- above any encoder's charge
			or (targeted and target == nil)
			or (verb >= 0x80 and not BRIDGE.Keys[typeof(key)])
			or count > BRIDGE.MaxRecords
		then
			return false
		end
		for i = refAt + 1, refAt + refN do
			if typeof(refs[i]) ~= "Instance" and not FAKES[refs[i]] then
				return false -- missing or invalid reference
			end
		end
		local ms: any = if members ~= nil then members[slot] else false
		if ms then
			-- Release record leases even if a send throws so later records can proceed.
			local ok, why = pcall(commit, rt, ms, code, target, key, b, off, len, gen, refs, refAt, refN)
			if not ok then
				Stream.ReleaseOwned(coroutine.running())
				Fanout.ReleaseOwned(coroutine.running())
				refuse(rt, "error", `a record of {ms.FullName} could not be sent: {tostring(why)}`)
			end
		end
		refAt += refN
	end
	return targetAt == #targets and refAt == #refs -- no unused targets or references
end

function Intake.Accept(rt: Runtime, version: any, b: any, slots: any, targets: any, refs: any): ()
	if rt.State ~= "Started" then
		return -- batch received during shutdown
	elseif version ~= BRIDGE.Version then
		return refuse(rt, "version", `they come from another Signet version (bridge protocol {tostring(version)})`)
	elseif
		type(b) ~= "buffer"
		or type(slots) ~= "table"
		or type(targets) ~= "table"
		or type(refs) ~= "table"
		or #slots % 4 ~= 0
		or not walk(rt, b, slots, targets, refs, nil)
	then
		return refuse(rt, "framing", "a malformed batch (nothing of it was sent)")
	end
	if (rt :: any)._UseOutbound ~= false then
		Log.OncePer(
			rt,
			"ACTOR_BRIDGE_HOOKS",
			"ACTOR_BRIDGE_HOOKS",
			"Warn",
			"Signet: this VM's outbound Net.Use hooks do not see the sends an Actor makes (its values stay there); "
				.. "register them in the Actor too (docs: Actors)"
		)
	end
	local members: { MemberState | false } = table.create(#slots // 4) :: any
	for i = 1, #slots // 4 do
		members[i] = resolve(rt, slots, i)
	end
	-- Sends use the last Heartbeat's time.
	Tab.CatchUp(rt)
	walk(rt, b, slots, targets, refs, members)
end

return Intake
