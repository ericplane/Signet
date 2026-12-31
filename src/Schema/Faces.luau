--!optimize 2
--!strict
-- Each runtime caches faces by realm and builds namespaces on first access.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Const = require(script.Parent.Parent.Core.Const)
local Raise = require(script.Parent.Parent.Core.Raise)
local Runtime = require(script.Parent.Parent.Runtime)
local Signal = require(script.Parent.Parent.Core.Signal)
local function callFailure(callError: any, fullName: string, detail: any): any
	return (require(script.Parent.Parent.Rpc.Rpc) :: any).Failure(callError, fullName, detail)
end
local Values = require(script.Parent.Parent.Features.Values)
local Groups = require(script.Parent.Parent.Features.Groups)
local Stats = require(script.Parent.Parent.Features.Stats)
local Env = require(script.Parent.Parent.Core.Env)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Tab = require(script.Parent.Parent.Sched.Tab)
local Wake = require(script.Parent.Parent.Sched.Wake)
local Options = require(script.Parent.Options)

local ACTOR = Env.ActorState
local writeu8, writeu16, writef32 = buffer.writeu8, buffer.writeu16, buffer.writef32
local readu8, readu16, bcopy, band = buffer.readu8, buffer.readu16, buffer.copy, bit32.band
-- Keep the direct Fire opcodes from Sched/Armed as constants so the compiler can fold
-- them.
local U8, U16 = 1, 2 -- otherwise F32
-- Stream.PackHeader reserves this many bytes before the first body in a packed run.
local PACK_HDR = 8
local F32_MAX = 3.4028234663852886e38
-- These indices must match Tab.Slots.
local OWNER, AT, END, ASK, BUF, OP1, KEY1, BODY, OP2, KEY2, WRITE, REL = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12
local NEW, LASTMS = 14, 77
-- The Stream.Air slots tell FireAll whether this member can be the frame's only
-- broadcast.
local STATE, GATE, SEND, PLAN, OPEN, LONE, RESTING = 1, 2, 3, 4, 1, 2, 6
local SHUT = table.freeze({ false })
local mayTab, closeTab, markDirty = Tab.May, Tab.Close, Wake.MarkDirty
local CEILING = math.max(Const.Wire.GenericCeilingMin, 16 * Const.Wire.MaxRelFrame)
-- An Actor uses the same face checks, then queues the send for the main VM.
local Send: typeof(Runtime) = if Env.InActor()
	then require(script.Parent.Parent.Features.ActorOutbox) :: any
	else Runtime
local WATCHDOG_EVERY = Defaults.Caps.WatchdogEveryFires
local PRIO_LOW = Const.Prio.Low
-- Faces can exist before the engine starts, so resolve the engine on the first armed
-- FireAll.
local Stream: any = nil
local Cold: any = { Stats = Stats, Env = Env, Wake = Wake, PreHandshake = Const.Drop.PreHandshake }
function Cold.Link()
	local root = script.Parent.Parent
	Cold.Fanout, Cold.Ids = require(root.Sched.Fanout) :: any, require(root.Wire.Ids) :: any
	Stream = require(root.Sched.Stream) :: any
end
-- Reopen a full tab so the same member's burst can continue.
function Cold.Reopen(rt: any, ms: any, T: Tab.Tab)
	Tab.Open(rt, ms)
	if not T[OWNER] then
		T[LASTMS] = false -- not again before the next flush
	end
end

type Runtime = Shapes.Runtime
type MemberState = Shapes.MemberState
type MemberRecord = Shapes.MemberRecord
type Side = Shapes.Realm

local Faces = {}

local FIRE = { "Fire", "FireAll", "FireAllEach", "FireList", "FireExcept", "FireFilter", "FireGroup" }
local SERVER_LISTEN = { "On", "Once", "Wait", "Guard" }
local VERBS: { [string]: { [string]: { string } } } = {
	ToServer = { Server = SERVER_LISTEN, Client = { "Fire" } },
	ToClient = { Server = FIRE, Client = { "On", "Once", "Wait" } },
	Duplex = {
		Server = {
			"Fire",
			"FireAll",
			"FireAllEach",
			"FireList",
			"FireExcept",
			"FireFilter",
			"FireGroup",
			"On",
			"Once",
			"Wait",
			"Guard",
		},
		Client = { "Fire", "On", "Once", "Wait" },
	},
	Call = { Server = { "Handle", "Guard" }, Client = { "Invoke", "Try" } },
	CallClient = { Server = { "Invoke", "Try" }, Client = { "Handle" } },
	Value = {
		Server = {
			"Set",
			"Patch",
			"SetFor",
			"PatchFor",
			"SetForGroup",
			"PatchForGroup",
			"ClearFor",
			"ClearForGroup",
			"Get",
			"GetFor",
		},
		Client = { "Get", "Observe" },
	},
}
local DESCRIPTION: { [string]: string } = {
	ToServer = "client->server",
	ToClient = "server->client",
	Duplex = "two-way",
	Call = "a client->server call",
	CallClient = "a server->client call",
	Value = "a replicated value",
}
local MISUSE_HINT: { [string]: { [string]: string } } = {
	ToServer = {
		Server = " Declare it with Net.ToClient or Net.Duplex to send.",
		Client = " Declare it with Net.ToClient or Net.Duplex to listen.",
	},
	ToClient = {
		Server = " Declare it with Net.ToServer or Net.Duplex to listen.",
		Client = " Declare it with Net.ToServer or Net.Duplex to send.",
	},
	Duplex = {
		Client = " (FireAll, FireAllEach, FireList, FireExcept, FireFilter, FireGroup and Guard are server-only).",
		Server = "",
	},
	Call = {
		Server = " Use Net.CallClient to invoke clients.",
		Client = " Use Net.CallClient for calls the client handles.",
	},
	CallClient = {
		Server = " Use Net.Call for calls the server handles.",
		Client = " Use Net.Call to invoke the server.",
	},
	Value = { Server = " (Observe is client-only).", Client = " (only the server sets it)." },
}
local INVOKE_OPTION_KEYS = { "Timeout", "Cancel", "Key" }

-- Both sides of the lookup are weak. Each face's verbs already retain its member and
-- runtime.
local faceMembers: { [any]: MemberState } = setmetatable({}, { __mode = "kv" }) :: any
local faceSides: { [any]: Side } = setmetatable({}, { __mode = "k" }) :: any

local describe = Raise.Describe

local function missMessage(member: MemberRecord, side: Side, key: any): string
	local verbs = VERBS[member.Kind]
	local mine = verbs[side]
	local otherSide = if side == "Server" then "Client" else "Server"
	if type(key) == "string" and table.find(verbs[otherSide], key) ~= nil and table.find(mine, key) == nil then
		local who = if side == "Server" then "the server" else "clients"
		local hint = MISUSE_HINT[member.Kind][side]
		local close = if string.sub(hint, 1, 2) == " (" then "" else "."
		return `Signet: {member.FullName} is {DESCRIPTION[member.Kind]}; {who} can {table.concat(mine, "/")} it{close}{hint}`
	end
	local suggestion = if type(key) == "string" then Options.DidYouMean(key, mine) else nil
	local hint = if suggestion ~= nil then `did you mean '{suggestion}'? ` else ""
	return `Signet: {member.FullName} has no member '{tostring(key)}' ({hint}the {string.lower(side)} face has {table.concat(
		mine,
		", "
	)})`
end

-- Rarely used verbs acquire their closure on first access.
local LAZY: { [string]: (rt: Runtime, ms: MemberState, face: any) -> any } = {}

local FACE_META = table.freeze({
	__index = function(face: any, key: any)
		local ms, side = faceMembers[face], faceSides[face]
		local build = LAZY[key]
		if build ~= nil and side == "Server" and table.find(VERBS[ms.Record.Kind].Server, key) ~= nil then
			local verbs: { [string]: any } = ms.Lazy or {}
			ms.Lazy = verbs
			local verb = verbs[key]
			if verb == nil then
				verb = build(ms.Runtime, ms, face)
				verbs[key] = verb
			end
			return verb
		end
		error(missMessage(ms.Record, side, key), 2)
	end,
	__newindex = function(face: any)
		error(`Signet: {faceMembers[face].FullName} is read-only`, 2)
	end,
	__tostring = function(face: any): string
		return `Signet.Face({faceMembers[face].FullName}, {faceSides[face]})`
	end,
})

-- Argument checks -------------------------------------------------------------
-- At -O2 the compiler can copy a small local function into every caller. Keeping these
-- helpers on a table preserves the calls.
local Text = {}
Text.Describe = describe

function Text.Colon(fullName: string, verb: string, isData: boolean): string
	if isData then
		return `Signet: {fullName}.{verb}: data is the event object itself; call it with '.' not ':'`
	end
	return `Signet: {fullName}.{verb}: called with ':'; call it with '.' not ':'`
end

function Text.Mismatch(ds: Shapes.DefineState): string
	local record = ds.Record
	return `Signet: {record.Name} schema differs from the server's (this client's is {record.HashHex}). Client and server must run the same definitions.`
end

function Text.Stopped(rt: Runtime, fullName: string, verb: string): string
	return `Signet: {fullName}.{verb}: this face belongs to a stopped runtime (Net.Stop or sim.Destroy); index the bundle again (require(...).{rt.Realm})`
end

local TICKET_CHILDREN = { "Inner", "Item", "Key", "Value", "A", "B", "Ok", "Err" }

local function hasTicket(node: any, seen: { [any]: boolean }): boolean
	if type(node) ~= "table" or seen[node] then
		return false
	end
	seen[node] = true
	if node.Kind == "Ticket" then
		return true
	end
	for _, key in TICKET_CHILDREN do
		if hasTicket(node[key], seen) then
			return true
		end
	end
	local map = if node.Kind == "Struct" then node.Fields elseif node.Kind == "Variant" then node.Cases else nil
	if type(map) == "table" then
		for _, child in map do
			if hasTicket(child, seen) then
				return true
			end
		end
	end
	return false
end

-- Each ticket belongs to the player it was issued to.
local function carriesTicket(record: MemberRecord): boolean
	local seen = {}
	if hasTicket(record.Schema, seen) then
		return true
	end
	for _, node in record.Args or {} do
		if hasTicket(node, seen) then
			return true
		end
	end
	return false
end

function Text.Ticket(fullName: string, verb: string): string
	return `Signet: {fullName}.{verb}: this member carries t.Ticket, and a ticket redeems only for the player it was issued to (every other player who sends it back is struck); send each player its own with Fire(player, ...)`
end

-- Roblox may inline these checks, so Raise.User finds the caller without counting stack
-- levels.
function Text.ExpectFunction(fullName: string, verb: string, value: any)
	if type(value) ~= "function" then
		Raise.User(`Signet: {fullName}.{verb}: expected a function, got {Text.Describe(value)}`)
	end
end

local function checkInvokeOptions(fullName: string, verb: string, options: any)
	if options == nil then
		return
	elseif type(options) ~= "table" then
		Raise.User(
			`Signet: {fullName}.{verb}: options must be a table (\{ Timeout, Cancel, Key }), got {Text.Describe(options)}`
		)
	end
	for key in options do
		if type(key) ~= "string" or table.find(INVOKE_OPTION_KEYS, key) == nil then
			local suggestion = if type(key) == "string" then Options.DidYouMean(key, INVOKE_OPTION_KEYS) else nil
			local hint = if suggestion ~= nil then `did you mean '{suggestion}'? ` else ""
			Raise.User(
				`Signet: {fullName}.{verb}: unknown option {Text.Describe(key)} ({hint}valid: Timeout, Cancel, Key)`
			)
		end
	end
	local timeout = options.Timeout
	if timeout ~= nil and (type(timeout) ~= "number" or timeout ~= timeout or timeout <= 0 or timeout == math.huge) then
		Raise.User(
			`Signet: {fullName}.{verb}: Timeout must be a finite number of seconds > 0, got {Text.Describe(timeout)}`
		)
	end
	if options.Cancel ~= nil and type(options.Cancel) ~= "table" then
		Raise.User(`Signet: {fullName}.{verb}: Cancel must be a Net.CancelToken(), got {Text.Describe(options.Cancel)}`)
	end
	if options.Key ~= nil and type(options.Key) ~= "string" then
		Raise.User(`Signet: {fullName}.{verb}: Key must be a string, got {Text.Describe(options.Key)}`)
	end
end

type Face = { [string]: any }

-- Value verbs bypass Runtime ports and need these checks here.
local function preamble(rt: Runtime, ms: MemberState, fullName: string, verb: string): string?
	if rt.State == "Stopped" then
		return Text.Stopped(rt, fullName, verb)
	end
	local ds = ms.Define
	if ds.Mismatch then
		return Text.Mismatch(ds)
	end
	return if ACTOR.Value ~= false or (rt :: any)._OwnerFailed then Runtime.NoNetwork(rt, fullName, verb) else nil
end

-- Sending events --------------------------------------------------------------
local function addFire(rt: Runtime, ms: MemberState, face: Face, record: MemberRecord, side: Side)
	local fullName = record.FullName
	local ds = ms.Define
	if side == "Client" then
		local p = rt :: any
		local T = rt.Tab or Tab.New(false) -- inert tab for a server's edit-mode client face
		face.Fire = @native function(...: any)
			local a, b = ...
			if a == face then
				error(Text.Colon(fullName, "Fire", true), 2)
			end
			-- A new event handler thread has 40 stack slots. Keep few locals live at
			-- once to avoid growing the stack in deeper calls.
			local d = nil
			if not T[ASK] or mayTab(p) then
				if T[OWNER] == ms and T[AT] < T[END] then
					-- This member owns the tab, so only the body goes into its buffer.
					-- Apply the same checks as the direct send below and leave refused
					-- values to the ordinary sender.
					local at, buf, op, ok = T[AT], T[BUF], T[OP1], false
					if op == 0 then
						if type(a) == "table" and getmetatable(a) == nil then
							local _, _, status = T[WRITE](T[REL], buf, at, a)
							ok = status == nil
						end
					elseif op < 0 then
						local _, _, status = T[WRITE](T[REL], buf, at, a)
						ok = status == nil
					else
						if T[KEY1] then
							if type(a) == "table" and getmetatable(a) == nil then
								a, b = a[T[KEY1]], if T[OP2] ~= 0 then a[T[KEY2]] else nil
							else
								a = nil
							end
						end
						local next = -1
						if type(a) ~= "number" then
							next = -1
						elseif op == U8 then
							if band(a, 255) == a then
								writeu8(buf, at, a)
								next = at + 1
							end
						elseif op == U16 then
							if band(a, 65535) == a then
								writeu16(buf, at, a)
								next = at + 2
							end
						elseif a >= -F32_MAX and a <= F32_MAX then
							writef32(buf, at, a)
							next = at + 4
						end
						op = T[OP2]
						if next < 0 or op == 0 then
							ok = next >= 0
						elseif type(b) ~= "number" then
							ok = false
						elseif op == U8 then
							if band(b, 255) == b then
								writeu8(buf, next, b)
								ok = true
							end
						elseif op == U16 then
							if band(b, 65535) == b then
								writeu16(buf, next, b)
								ok = true
							end
						elseif b >= -F32_MAX and b <= F32_MAX then
							writef32(buf, next, b)
							ok = true
						end
					end
					if ok then
						T[AT] = at + T[BODY]
						return
					end
					a, b = ...
				end
				d = (ms :: any)._Direct
			end
			if T[OWNER] then
				closeTab(p)
			end
			-- A declined fixed-size write must leave every balance intact for the
			-- ordinary sender. Keep the watchdog, Actor and resimulation checks in the
			-- order used by Sched/Armed. Run the probe before reading the stream so any
			-- record it sends comes first.
			if d ~= nil and p._FastGate == d[1] and p._Fires + 1 < WATCHDOG_EVERY and ACTOR.Value == false then
				local s = d[2]
				-- An ordinary body follows its ID. For packed bodies, promote is 1 to
				-- start an empty run, 2 to pack the stream's single record before this
				-- body or 3 to append to the member's run.
				local at, promote = -1, 0
				do
					local packed, c = s._PackMs, s.N
					if packed == ms then
						at, promote = c, 3
					elseif packed ~= nil then
						if s.Count == 1 and d[9][1] == 0 then
							-- Restore the other member's single body as a record before
							-- appending this one.
							d[23](s)
							at = s.N + d[12]
						end
					elseif d[17] and c == 0 and s.Count == 0 then
						at, promote = PACK_HDR, 1
					elseif not (d[17] and s.Count == 1 and s.Member[1] == ms) then
						at = c + d[12]
					elseif
						s.Head == 1
						and s.HeadOff == 0
						and s.RefCommitted == 0
						and s.Gen[1] == 0
						and s.Born[1] == p.Frame
						and s.Ends[1] == d[14]
						and (if d[12] == 1 then readu8(s.Buf, 0) else readu16(s.Buf, 0)) == d[22]
					then
						at, promote = PACK_HDR + d[13], 2
					end
				end
				local nc = at + d[13]
				if
					at >= 0
					and nc <= s.Cap
					and p._Fires + 1 < WATCHDOG_EVERY
					and p.FrameNow > 0
					and ACTOR.Value == false
					and d[9][1] == 0
					and d[7].Tap == nil
				then
					-- Bytes beyond N stay unread on refusal. Write the body there
					-- before changing any balances.
					local ok = false
					local op = d[18]
					if op == 0 then
						if type(a) == "table" and getmetatable(a) == nil then
							local _, _, status = d[10](s, s.Buf, at, a)
							ok = status == nil
						end
					elseif op < 0 then
						local _, _, status = d[10](s, s.Buf, at, a)
						ok = status == nil
					else
						-- Use Arity's checks for U8, U16 and F32 arguments or a struct
						-- with one or two such fields.
						if d[20] ~= nil then
							if type(a) == "table" and getmetatable(a) == nil then
								a, b = a[d[20]], if d[19] ~= 0 then a[d[21]] else nil
							else
								a = nil
							end
						end
						-- Only integers from 0 to mask m equal band(v, m). NaN,
						-- infinities and fractions all fail.
						local buf, next = s.Buf, -1
						if type(a) ~= "number" then
							next = -1
						elseif op == U8 then
							if band(a, 255) == a then
								writeu8(buf, at, a)
								next = at + 1
							end
						elseif op == U16 then
							if band(a, 65535) == a then
								writeu16(buf, at, a)
								next = at + 2
							end
						elseif a >= -F32_MAX and a <= F32_MAX then
							writef32(buf, at, a)
							next = at + 4
						end
						op = d[19]
						if next < 0 or op == 0 then
							ok = next >= 0
						elseif type(b) ~= "number" then
							ok = false
						elseif op == U8 then
							if band(b, 255) == b then
								writeu8(buf, next, b)
								ok = true
							end
						elseif op == U16 then
							if band(b, 65535) == b then
								writeu16(buf, next, b)
								ok = true
							end
						elseif b >= -F32_MAX and b <= F32_MAX then
							writef32(buf, next, b)
							ok = true
						end
					end
					if ok then
						-- Apply Bucket.Take's refill inline.
						local t, rate, events = p.FrameNow, d[3], d[4]
						local rateLeft = 1
						if rate ~= nil then
							rateLeft = rate.Tokens
							if t > rate.Last then
								rateLeft = math.min(rateLeft + (t - rate.Last) * rate.Rate, rate.Cap)
								rate.Tokens, rate.Last = rateLeft, t
							end
						end
						local left = 0
						if rateLeft >= 1 then
							left = events.Tokens
							if t > events.Last then
								left = math.min(left + (t - events.Last) * events.Rate, events.Cap)
								events.Tokens, events.Last = left, t
							end
						end
						if left >= d[15] then
							if rate ~= nil then
								rate.Tokens = rateLeft - 1
							end
							events.Tokens = left - d[15]
							p._Fires += 1
							if promote == 3 then
								s.Count += 1
							elseif promote ~= 0 then
								if promote == 2 then
									bcopy(s.Buf, PACK_HDR, s.Buf, d[12], d[13])
									s.Member[1] = nil
								end
								s._PackMs, s._PackWire, s._PackBody = ms, d[11], d[13]
								s._PackPrio, s._PackBorn = d[16], p.Frame
								s.Count, s.HeadOff = promote, PACK_HDR
							else
								-- Multiple assignment keeps every target and value live
								-- at once. Store one at a time.
								local c, wire = at - d[12], d[11]
								if d[12] == 1 then
									writeu8(s.Buf, c, wire)
								else
									writeu8(s.Buf, c, wire % 0x80 + 0x80)
									writeu8(s.Buf, c + 1, wire // 0x80)
								end
								c = s.Count + 1
								wire = s.RefCommitted
								s.Count = c
								s.RefN = wire
								s.GenericLeft = CEILING
								s.Ends[c] = nc
								s.RefEnds[c] = wire
								s.Prio[c] = d[16]
								s.Born[c] = p.Frame
								s.Member[c] = ms
								s.Gen[c] = 0
							end
							s.N = nc
							if nc > s.Hwm then
								s.Hwm = nc
							end
							local stats = d[6]
							stats.Sent += 1
							stats.BytesOut += d[14]
							if d[17] ~= nil then
								T[NEW] = true
								if promote == 3 and T[LASTMS] == ms then
									Cold.Reopen(p, ms, T)
								end
							elseif not p.Sched.Dirty then
								markDirty(p)
							end
							return
						end
					end
				end
			end
			-- A direct send returns true on success, error text on failure or false to
			-- defer to the port.
			local fast = ms.Fast
			if fast ~= nil then
				local sent = fast(...)
				if sent == true then
					return
				elseif sent ~= false then
					error(sent, 2)
				end
			end
			if ds.Mismatch then
				error(Text.Mismatch(ds), 2)
			end
			local err = Send.Fire(rt, ms, nil, ...)
			if err ~= nil then
				error(err, 2)
			end
		end
		return
	end
	local ticketed = carriesTicket(record)
	face.Fire = @native function(player: any, ...: any)
		if player == face or (...) == face then
			error(Text.Colon(fullName, "Fire", player ~= face), 2)
		elseif ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		end
		local fast = ms.Fast
		if fast ~= nil then
			local sent = fast(player, ...)
			if sent == true then
				return
			elseif sent ~= false then
				error(sent, 2)
			end
		end
		local err = Send.Fire(rt, ms, player, ...)
		if err ~= nil then
			error(err, 2)
		end
	end
	-- An armed FireAll runs the ordinary send and hook checks before taking the direct
	-- fanout path. Defer to the runtime when the watchdog is due.
	local p = rt :: any
	local air: { any } = ms.Air or { SHUT }
	ms.Air = air
	face.FireAll = @native function(...: any)
		if (...) == face then
			error(Text.Colon(fullName, "FireAll", true), 2)
		elseif air[STATE][OPEN] and air[GATE] == p._FastGate then
			local status, bodyLen, s = air[SEND](p, air, ...)
			if status == true then
				return
			elseif status ~= false then
				if Stream == nil then
					Cold.Link()
				end
				local err = Cold.Fanout.Broadcasted(p, ms, air[PLAN], status, bodyLen, s, ...)
				if err ~= nil then
					error(err, 2)
				end
				return
			end
		end
		if ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		end
		local plan = ms.FastAll
		if plan ~= nil then
			local stale = ms.Record ~= plan.Record or p.State == "Stopped" or p._EngineState ~= "Ready"
			if stale or p._UseOutbound ~= false then
				ms.FastAll = nil
				plan = nil
			end
		end
		local fires = if plan ~= nil then p._Fires + 1 else WATCHDOG_EVERY
		local global = ms.GlobalS2C
		if
			fires < WATCHDOG_EVERY
			and global ~= nil
			and not p._OwnerFailed
			and not (ds :: any)._Revoked
			-- Only ask Env.InActor when the cached answer is missing.
			and not (ACTOR.Value or (ACTOR.Value == nil and Cold.Env.InActor()))
		then
			if Stream == nil then
				Cold.Link()
			end
			if not plan.UnicastAll then
				local gk = p.GroupKey
				if gk ~= nil and gk.Ids ~= nil then
					p._Fires = fires
					if plan.VAll then
						local err = Cold.Fanout.VDirect(p, ms, plan, global, gk.Ids, ...)
						if err ~= nil then
							error(err, 2)
						end
						return
					end
					if gk.Ids ~= plan.BIds or global ~= plan.BGlobal then
						Cold.Fanout.Address(plan, global, gk.Ids)
					end
					-- Calling AppendB directly saves a stack frame. See target in
					-- Sched/Stream.
					local S = p.Sched
					local A = S.Air
					local status, bodyLen, s =
						Stream.AppendB(if A[OPEN] or A[LONE] then Stream.ShutB(S) else S.BStream, plan, ...)
					local err = Cold.Fanout.Broadcasted(p, ms, plan, status, bodyLen, s, ...)
					if err ~= nil then
						error(err, 2)
					end
					return
				end
			else
				p._Fires = fires
				if p.Studio then -- Studio alone counts these sends
					Cold.Fanout.UnicastRateAdvisory(p, ms)
				end
				-- Encoding can run game code, so finish it once before walking
				-- recipients. Use the first recipient's stream unless a converter or
				-- metatable could change that session or an active encode diverts the
				-- append.
				local first: any = nil
				if
					plan.Flat
					and Stream.Encoding() == 0
					and not (type((...)) == "table" and getmetatable((...)) ~= nil)
				then
					for _, s in p.Sessions do
						local st = s.State
						if (st == "Est" or st == "Quarantined") and s.DrainComplete and not s.NotRequired[ds] then
							local slot, ps = s.SlotOf[ds], p.PlayerStates[s.Player]
							if slot ~= nil and s.Acks[slot] == 0 and (ps == nil or ps.Holds[ds] == nil) then
								first = s
							end
						end
						break
					end
				end
				local src, wire = nil :: any, global
				if first ~= nil then
					src = first.Rel
					wire = first.IdsS2C.Enc[global] or Cold.Ids.Encode(first.IdsS2C, global)
				else
					src = Stream.Acquire()
				end
				-- Keep few locals live across Append to meet the stack limit described
				-- by target in Sched/Stream.
				local status = plan.Append(
					src,
					plan.Codec,
					wire,
					plan.Prio,
					ms,
					if plan.Prio == PRIO_LOW then p.Clock.Now() else p.Frame,
					...
				)
				-- Nested sends finish first, so this record comes last. Its ID is below
				-- 2^14 and takes one or two bytes in Sched/Stream.
				local k, skip = src.Count, if wire < 0x80 then 1 else 2
				local bytes = (if global < 0x80 then 1 else 2) + Stream.LastBytes - skip
				local scratch: any = if first == nil then src else nil
				local born, states = src.Born[k], p.PlayerStates
				local dropped: string?, lost: any = nil, nil
				if status == nil then
					for player, s in p.Sessions do
						-- Recheck session state, drain status and the define
						-- acknowledgement before routing directly.
						local st, direct = s.State, false
						if s == first then
							continue
						elseif (st == "Est" or st == "Quarantined") and s.DrainComplete and not s.NotRequired[ds] then
							local slot, ps = s.SlotOf[ds], states[s.Player]
							direct = slot ~= nil and s.Acks[slot] == 0 and (ps == nil or ps.Holds[ds] == nil)
						end
						if direct then
							local ids = s.IdsS2C
							local id = ids.Enc[global] or Cold.Ids.Encode(ids, global)
							Stream.CopyRange(src, k, skip, s.Rel, id, nil, nil, born)
						else
							if scratch == nil then
								scratch = Stream.Acquire()
								Stream.CopyRange(src, k, skip, scratch, global, nil, nil, born)
							end
							local reason = Cold.Fanout.CopyTo(p, ms, player, scratch, (...))
							if reason ~= nil and reason ~= Cold.PreHandshake then
								if dropped ~= nil then
									Cold.Stats.DropCopy(p, ms, dropped, lost)
								end
								dropped, lost = reason, player
							end
						end
					end
				end
				if scratch ~= nil then
					Stream.Release(scratch)
				end
				if status ~= nil then
					local err = Cold.Fanout.Invalid(p, ms, "FireAll", nil, status, ...)
					if err ~= nil then
						error(err, 2)
					end
					return
				elseif dropped ~= nil then
					Cold.Stats.Drop(p, ms, dropped, lost)
				end
				local stats = ms.Stats -- same accounting as Fanout
				stats.Sent += 1
				stats.BytesOut += bytes
				local debugState = p.Debug
				local tap = if debugState ~= nil then debugState.Tap else nil
				if tap ~= nil then
					tap("Out", nil, ms, "R", bytes, ...)
				end
				p.Sched.Dirty = true -- reliable lane
				if p.Sched.Air[RESTING] then
					Cold.Wake.Rise(p)
				end
				return
			end
		end
		local err = Send.FireAll(p, ms, ...)
		if err ~= nil then
			error(err, 2)
		end
	end
	face.FireList = @native function(players: any, ...: any)
		if players == face then
			error(Text.Colon(fullName, "FireList", false), 2)
		elseif type(players) ~= "table" then
			error(`Signet: {fullName}.FireList: expected a list of players, got {Text.Describe(players)}`, 2)
		elseif ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		elseif ticketed and #players > 1 then
			error(Text.Ticket(fullName, "FireList"), 2)
		end
		local err = Send.FireList(rt, ms, players, ...)
		if err ~= nil then
			error(err, 2)
		end
	end
	face.FireExcept = @native function(except: any, ...: any)
		if except == face then
			error(Text.Colon(fullName, "FireExcept", false), 2)
		elseif ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		end
		local err = Send.FireExcept(rt, ms, except, ...)
		if err ~= nil then
			error(err, 2)
		end
	end
	face.FireFilter = @native function(predicate: any, ...: any)
		if predicate == face then
			error(Text.Colon(fullName, "FireFilter", false), 2)
		elseif type(predicate) ~= "function" then
			error(
				`Signet: {fullName}.FireFilter: expected a predicate function (player) -> boolean, got {Text.Describe(
					predicate
				)}`,
				2
			)
		elseif ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		end
		local err = Send.FireFilter(rt, ms, predicate, ...)
		if err ~= nil then
			error(err, 2)
		end
	end
	face.FireGroup = @native function(group: any, ...: any)
		if group == face then
			error(Text.Colon(fullName, "FireGroup", false), 2)
		elseif not Groups.IsGroup(group) or group._Runtime ~= rt then
			error(`Signet: {fullName}.FireGroup: expected a Net.Group of this runtime, got {Text.Describe(group)}`, 2)
		elseif group._Destroyed then
			error(`Signet: group '{group.Name}' was destroyed`, 2)
		elseif ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		end
		local err = Send.FireGroup(rt, ms, group, ...)
		if err ~= nil then
			error(err, 2)
		end
	end
	if ticketed then
		for _, verb in { "FireAll", "FireExcept", "FireFilter", "FireGroup" } do
			face[verb] = function()
				error(Text.Ticket(fullName, verb), 2)
			end
		end
	end
end

-- Listeners and handlers ------------------------------------------------------
local function addListen(rt: Runtime, ms: MemberState, face: Face, record: MemberRecord, side: Side)
	local fullName = record.FullName
	local ds = ms.Define
	local function connect(verb: string, once: boolean)
		return function(callback: any): any
			if callback == face then
				error(Text.Colon(fullName, verb, false), 2)
			end
			Text.ExpectFunction(fullName, verb, callback)
			if ds.Mismatch then
				error(Text.Mismatch(ds), 2)
			end
			local connection, err = Runtime.Connect(rt, ms, callback, once)
			if err ~= nil then
				error(err, 2)
			end
			return connection
		end
	end
	face.On = connect("On", false)
	face.Once = connect("Once", true)
	face.Wait = function(...: any): ...any
		if select("#", ...) > 0 and (...) == face then
			error(Text.Colon(fullName, "Wait", false), 2)
		elseif ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		elseif not coroutine.isyieldable() then
			error(`Signet: {fullName}.Wait yields; call it from a task or script thread`, 2)
		end
		local results = table.pack(Runtime.Wait(rt, ms))
		if results[1] ~= nil then
			error(results[1], 2)
		end
		return table.unpack(results, 2, results.n)
	end
	if side == "Server" then
		face.Guard = function(guard: any): any
			if guard == face then
				error(Text.Colon(fullName, "Guard", false), 2)
			end
			Text.ExpectFunction(fullName, "Guard", guard)
			if ds.Mismatch then
				error(Text.Mismatch(ds), 2)
			end
			local connection, err = Runtime.Guard(rt, ms, guard)
			if err ~= nil then
				error(err, 2)
			end
			return connection
		end
	end
end

local function addHandle(rt: Runtime, ms: MemberState, face: Face, record: MemberRecord)
	local fullName = record.FullName
	local ds = ms.Define
	face.Handle = function(handler: any)
		if handler == face then
			error(Text.Colon(fullName, "Handle", false), 2)
		end
		Text.ExpectFunction(fullName, "Handle", handler)
		if ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		end
		local err = Runtime.Handle(rt, ms, handler)
		if err ~= nil then
			error(err, 2)
		end
		-- Disconnect stops future calls only if this handler still owns the slot. Calls
		-- already running finish.
		return Signal.Connection.New(function()
			if ms.Handler == handler then
				ms.Handler, (ms :: any)._Plain = nil, nil
			end
		end)
	end
end

local function addGuardOnly(rt: Runtime, ms: MemberState, face: Face, record: MemberRecord)
	local fullName = record.FullName
	local ds = ms.Define
	face.Guard = function(guard: any): any
		if guard == face then
			error(Text.Colon(fullName, "Guard", false), 2)
		end
		Text.ExpectFunction(fullName, "Guard", guard)
		if ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		end
		local connection, err = Runtime.Guard(rt, ms, guard)
		if err ~= nil then
			error(err, 2)
		end
		return connection
	end
end

local OK, FAILED = Const.InvokeResult.Ok, Const.InvokeResult.Failed

-- A t.None call has no request. A table in that position is usually an options table
-- the call would ignore.
function Text.NoRequest(fullName: string, verb: string, request: any, lead: string): string
	return `Signet: {fullName}.{verb}: this call takes no request (t.None), got {Text.Describe(request)}; `
		.. `pass nil in its place, then the options: {verb}({lead}nil, options)`
end

local function addInvoke(rt: Runtime, ms: MemberState, face: Face, record: MemberRecord, side: Side)
	local fullName = record.FullName
	local ds = ms.Define
	local requestNode = record.RequestSchema
	local noRequest = requestNode ~= nil and requestNode.Kind == "None"
	if side == "Server" then
		face.Invoke = function(player: any, request: any, options: any): any
			if player == face or request == face then
				error(Text.Colon(fullName, "Invoke", player ~= face), 2)
			elseif noRequest and request ~= nil then
				error(Text.NoRequest(fullName, "Invoke", request, "player, "), 2)
			end
			checkInvokeOptions(fullName, "Invoke", options)
			if ds.Mismatch then
				error(Text.Mismatch(ds), 2)
			end
			local status, a, b = Runtime.Invoke(rt, ms, player, options, request)
			if status == OK then
				return a
			elseif status == FAILED then
				error(callFailure(a, fullName, b), 2)
			end
			error(a, 2)
		end
		face.Try = function(player: any, request: any, options: any): any
			if player == face or request == face then
				error(Text.Colon(fullName, "Try", player ~= face), 2)
			elseif noRequest and request ~= nil then
				error(Text.NoRequest(fullName, "Try", request, "player, "), 2)
			end
			checkInvokeOptions(fullName, "Try", options)
			if ds.Mismatch then
				error(Text.Mismatch(ds), 2)
			end
			local status, a = Runtime.Invoke(rt, ms, player, options, request)
			if status == OK then
				return table.freeze({ Ok = true, Value = a })
			elseif status == FAILED then
				return table.freeze({ Ok = false, Error = a })
			end
			error(a, 2)
		end
		return
	end
	if record.Tuple then
		face.Invoke = function(...: any): any
			if (...) == face then
				error(Text.Colon(fullName, "Invoke", true), 2)
			elseif ds.Mismatch then
				error(Text.Mismatch(ds), 2)
			end
			local status, a, b = Runtime.Invoke(rt, ms, nil, nil, ...)
			if status == OK then
				return a
			elseif status == FAILED then
				error(callFailure(a, fullName, b), 2)
			end
			error(a, 2)
		end
		face.Try = function(...: any): any
			if (...) == face then
				error(Text.Colon(fullName, "Try", true), 2)
			elseif ds.Mismatch then
				error(Text.Mismatch(ds), 2)
			end
			local status, a = Runtime.Invoke(rt, ms, nil, nil, ...)
			if status == OK then
				return table.freeze({ Ok = true, Value = a })
			elseif status == FAILED then
				return table.freeze({ Ok = false, Error = a })
			end
			error(a, 2)
		end
		return
	end
	face.Invoke = function(request: any, options: any): any
		if request == face then
			error(Text.Colon(fullName, "Invoke", true), 2)
		elseif noRequest and request ~= nil then
			error(Text.NoRequest(fullName, "Invoke", request, ""), 2)
		end
		checkInvokeOptions(fullName, "Invoke", options)
		if ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		end
		local status, a, b = Runtime.Invoke(rt, ms, nil, options, request)
		if status == OK then
			return a
		elseif status == FAILED then
			error(callFailure(a, fullName, b), 2)
		end
		error(a, 2)
	end
	face.Try = function(request: any, options: any): any
		if request == face then
			error(Text.Colon(fullName, "Try", true), 2)
		elseif noRequest and request ~= nil then
			error(Text.NoRequest(fullName, "Try", request, ""), 2)
		end
		checkInvokeOptions(fullName, "Try", options)
		if ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		end
		local status, a = Runtime.Invoke(rt, ms, nil, options, request)
		if status == OK then
			return table.freeze({ Ok = true, Value = a })
		elseif status == FAILED then
			return table.freeze({ Ok = false, Error = a })
		end
		error(a, 2)
	end
end

-- Replicated values -----------------------------------------------------------
local function addValue(rt: Runtime, ms: MemberState, face: Face, record: MemberRecord, side: Side)
	local fullName = record.FullName
	local function checkPlayer(verb: string, player: any)
		if player == face then
			Raise.User(Text.Colon(fullName, verb, false))
		elseif not rt.Host.IsPlayer(player) then
			local got = Raise.SimPlayer(player, rt.Default) or Text.Describe(player)
			Raise.User(`Signet: {fullName}.{verb}: expected a Player, got {got}`)
		end
	end
	face.Get = function(...: any): any
		if select("#", ...) > 0 and (...) == face then
			error(Text.Colon(fullName, "Get", false), 2)
		end
		local problem = preamble(rt, ms, fullName, "Get")
		if problem ~= nil then
			error(problem, 2)
		end
		return Values.Get(rt, ms)
	end
	if side == "Client" then
		face.Observe = function(callback: any): any
			if callback == face then
				error(Text.Colon(fullName, "Observe", false), 2)
			end
			Text.ExpectFunction(fullName, "Observe", callback)
			local problem = preamble(rt, ms, fullName, "Observe")
			if problem ~= nil then
				error(problem, 2)
			end
			return Values.Observe(rt, ms, callback)
		end
		return
	end
	face.Set = function(value: any)
		if value == face then
			error(Text.Colon(fullName, "Set", true), 2)
		end
		local problem = preamble(rt, ms, fullName, "Set") or Values.Set(rt, ms, value)
		if problem ~= nil then
			error(problem, 2)
		end
	end
	face.SetFor = function(player: any, value: any)
		checkPlayer("SetFor", player)
		local problem = preamble(rt, ms, fullName, "SetFor") or Values.SetFor(rt, ms, player, value)
		if problem ~= nil then
			error(problem, 2)
		end
	end
	face.SetForGroup = function(group: any, value: any)
		if group == face then
			error(Text.Colon(fullName, "SetForGroup", false), 2)
		end
		local problem = preamble(rt, ms, fullName, "SetForGroup") or Values.SetForGroup(rt, ms, group, value)
		if problem ~= nil then
			error(problem, 2)
		end
	end
	face.ClearFor = function(player: any)
		checkPlayer("ClearFor", player)
		local problem = preamble(rt, ms, fullName, "ClearFor")
		if problem ~= nil then
			error(problem, 2)
		end
		Values.ClearFor(rt, ms, player)
	end
	face.ClearForGroup = function(group: any)
		if group == face then
			error(Text.Colon(fullName, "ClearForGroup", false), 2)
		elseif not Groups.IsGroup(group) or group._Runtime ~= rt then
			error(
				`Signet: {fullName}.ClearForGroup: expected a Net.Group of this runtime, got {Text.Describe(group)}`,
				2
			)
		end
		local problem = preamble(rt, ms, fullName, "ClearForGroup")
		if problem ~= nil then
			error(problem, 2)
		end
		Values.ClearForGroup(rt, ms, group)
	end
	face.GetFor = function(player: any): any
		checkPlayer("GetFor", player)
		local problem = preamble(rt, ms, fullName, "GetFor")
		if problem ~= nil then
			error(problem, 2)
		end
		return Values.GetFor(rt, ms, player)
	end
end

function LAZY.FireAllEach(rt: Runtime, ms: MemberState, face: any): any
	local record = ms.Record
	local fullName, ds = record.FullName, ms.Define
	local ticketed = carriesTicket(record)
	return function(values: any)
		if values == face then
			error(Text.Colon(fullName, "FireAllEach", false), 2)
		elseif type(values) ~= "table" then
			error(`Signet: {fullName}.FireAllEach: expected a list of values, got {Text.Describe(values)}`, 2)
		elseif ds.Mismatch then
			error(Text.Mismatch(ds), 2)
		elseif ticketed then
			error(Text.Ticket(fullName, "FireAllEach"), 2)
		elseif ms.Record.Tuple then
			error(
				`Signet: {fullName}.FireAllEach: takes one value per element; this member has arguments (FireAll each)`,
				2
			)
		end
		local err = Send.FireAllEach(rt, ms, values)
		if err ~= nil then
			error(err, 2)
		end
	end
end

function LAZY.Patch(rt: Runtime, ms: MemberState, face: any): any
	local fullName = ms.Record.FullName
	return function(changes: any, removed: any)
		if changes == face then
			error(Text.Colon(fullName, "Patch", true), 2)
		end
		local problem = preamble(rt, ms, fullName, "Patch") or Values.Patch(rt, ms, changes, removed)
		if problem ~= nil then
			error(problem, 2)
		end
	end
end

function LAZY.PatchFor(rt: Runtime, ms: MemberState, face: any): any
	local fullName = ms.Record.FullName
	return function(player: any, changes: any, removed: any)
		if player == face then
			error(Text.Colon(fullName, "PatchFor", false), 2)
		elseif not rt.Host.IsPlayer(player) then
			local got = Raise.SimPlayer(player, rt.Default) or Text.Describe(player)
			error(`Signet: {fullName}.PatchFor: expected a Player, got {got}`, 2)
		end
		local problem = preamble(rt, ms, fullName, "PatchFor") or Values.PatchFor(rt, ms, player, changes, removed)
		if problem ~= nil then
			error(problem, 2)
		end
	end
end

function LAZY.PatchForGroup(rt: Runtime, ms: MemberState, face: any): any
	local fullName = ms.Record.FullName
	return function(group: any, changes: any, removed: any)
		if group == face then
			error(Text.Colon(fullName, "PatchForGroup", false), 2)
		end
		local problem = preamble(rt, ms, fullName, "PatchForGroup")
			or Values.PatchForGroup(rt, ms, group, changes, removed)
		if problem ~= nil then
			error(problem, 2)
		end
	end
end

-- Building faces --------------------------------------------------------------
local function memberFace(rt: Runtime, member: MemberRecord, side: Side): any
	local ms = Runtime.Member(rt, member)
	if ms == nil then
		return table.freeze(setmetatable({}, {
			__index = function(_: any, verb: any): any
				error(`Signet: {member.FullName}.{tostring(verb)}: {member.Define.Name} was reloaded without it`, 2)
			end,
		}))
	end
	local face: Face = {}
	local kind = member.Kind
	if kind == "ToServer" then
		if side == "Server" then
			addListen(rt, ms, face, member, side)
		else
			addFire(rt, ms, face, member, side)
		end
	elseif kind == "ToClient" then
		if side == "Server" then
			addFire(rt, ms, face, member, side)
		else
			addListen(rt, ms, face, member, side)
		end
	elseif kind == "Duplex" then
		addFire(rt, ms, face, member, side)
		addListen(rt, ms, face, member, side)
	elseif kind == "Call" then
		if side == "Server" then
			addHandle(rt, ms, face, member)
			addGuardOnly(rt, ms, face, member)
		else
			addInvoke(rt, ms, face, member, side)
		end
	elseif kind == "CallClient" then
		if side == "Server" then
			addInvoke(rt, ms, face, member, side)
		else
			addHandle(rt, ms, face, member)
		end
	else
		addValue(rt, ms, face, member, side)
	end
	setmetatable(face, FACE_META)
	faceMembers[face], faceSides[face] = ms, side
	return table.freeze(face)
end

local function namespace(
	rt: Runtime,
	record: Shapes.DefineRecord,
	side: Side,
	tree: { [string]: any },
	prefix: string
): any
	local displayName = if prefix == "" then record.Name else `{record.Name}.{prefix}`
	local ns = {}
	local populated = false
	local function populate()
		populated = true
		for key, node in tree do
			local path = if prefix == "" then key else `{prefix}.{key}`
			local member = record.ByPath[path]
			if member ~= nil then
				rawset(ns, key, memberFace(rt, member, side))
			else
				rawset(ns, key, namespace(rt, record, side, node, path))
			end
		end
		table.freeze(ns)
	end
	setmetatable(ns, {
		__index = function(self: any, key: any): any
			if not populated then
				populate()
				local found = rawget(self, key)
				if found ~= nil then
					return found
				end
			end
			local names = {}
			for name in tree do
				table.insert(names, name)
			end
			table.sort(names)
			local suggestion = if type(key) == "string" then Options.DidYouMean(key, names) else nil
			local hint = if suggestion ~= nil then ` (did you mean '{suggestion}'?)` else ""
			error(`Signet: {displayName} has no definition '{tostring(key)}'{hint}`, 2)
		end,
		__newindex = function()
			error(`Signet: {displayName} is read-only`, 2)
		end,
		__iter = function(self: any)
			if not populated then
				populate()
			end
			return next, self
		end,
		__tostring = function(): string
			return `Signet.Faces({displayName}, {side})`
		end,
	})
	return ns
end

function Faces.Build(rt: Shapes.Runtime, record: Shapes.DefineRecord, side: Shapes.Realm): any
	if side ~= "Server" and side ~= "Client" then
		error(`Signet: Faces.Build: side must be "Server" or "Client", got {Text.Describe(side)}`, 2)
	end
	-- Edit-mode mocks can use either realm because the faces remain inert.
	if side ~= rt.Realm and not rt.EditMode then
		error(`Signet: '{record.Name}.{side}' cannot be built on a {rt.Realm} runtime`, 2)
	end
	local cache: { [string]: any }? = rt.Faces[record] :: any
	if cache == nil then
		cache = {}
		rt.Faces[record] = cache :: any
	end
	local sides = cache :: { [string]: any }
	local built = sides[side]
	if built == nil then
		built = namespace(rt, record, side, record.Tree, "")
		sides[side] = built
		if Send ~= Runtime then
			(Send :: any).Warm(rt, record) -- require is available in serial
		end
	end
	return built
end

function Faces.Info(face: any): (Shapes.Runtime?, Shapes.MemberState?, Shapes.Realm?)
	local ms = faceMembers[face]
	if ms == nil then
		return nil, nil, nil
	end
	return ms.Runtime, ms, faceSides[face]
end

return Faces
