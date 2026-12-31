--!nonstrict
-- The model checks the guide's promises about delivery order, visible values and call
-- results in random games. It uses only game actions and listener reports so its
-- answers stay independent of Signet.

local Model = {}
Model.__index = Model

export type Member = {
	Path: string, -- "Define.Name"
	Define: string,
	Kind: string, -- ToServer, ToClient, Duplex, Call, CallClient, Value
	Delivery: string,
	Priority: string,
	Small: boolean, -- at most 256 bytes, so Auto sends FireAll as copies
	Broadcast: string,
	Granted: boolean, -- Audience = "Granted"
	Late: boolean, -- a define that one side may require late
	Queue: boolean, -- waits for the handshake
	Burst: number,
	Refresh: boolean,
	Keys: number, -- number of LatestKey ids, zero without a key
	InFlight: number,
	Timeout: number,
	Idempotent: boolean,
	Polled: boolean, -- read by Net.Iter after listener delivery
}

-- A destroyed Instance or departed player can arrive as nil in an optional field. Leave
-- it out of the comparison text.
Model.Gone = {} :: { [any]: boolean }

local function isPlayer(v: any): boolean
	return typeof(v) == "table" and v.ClassName == "Player"
end

-- Give equal values the same text by sorting table keys and comparing
-- buffers by their bytes.
local function text(v: any): string
	local kind = typeof(v)
	if isPlayer(v) then
		return v.Name
	elseif kind == "table" then
		local keys = {}
		for k, x in v do
			if not Model.Gone[x] then
				table.insert(keys, k)
			end
		end
		table.sort(keys, function(a, b)
			return type(a) == type(b) and type(a) ~= "boolean" and a < b
				or type(a) ~= type(b) and type(a) < type(b)
				or a == false and b == true
		end)
		local out = {}
		for i, k in keys do
			out[i] = `{text(k)}={text(v[k])}`
		end
		return "{" .. table.concat(out, ",") .. "}"
	elseif kind == "buffer" then
		return "b" .. buffer.tostring(v)
	elseif kind == "string" then
		return string.format("%q", v)
	elseif kind == "number" then
		return string.format("%.17g", v)
	end
	return tostring(v)
end
Model.Text = text

local function copy(v: any): any
	if typeof(v) ~= "table" or isPlayer(v) then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = copy(x)
	end
	return out
end
Model.Copy = copy

local function short(s: string): string
	return if #s > 160 then string.sub(s, 1, 160) .. "..." else s
end

function Model.New(clock: () -> number)
	return setmetatable({
		Clock = clock,
		Broken = {}, -- broken promises with details and times
		Players = {}, -- state by player
		Order = 0,
		Sends = {}, -- member, direction and per-player copies by send number
		Values = {}, -- state by path
		Groups = {}, -- member set by group name
		Stamp = 0,
		Calls = {}, -- call by number
		Keys = {}, -- answering run by player, path and key
		Closed = {}, -- paths and sides without a handler or listener
		Opened = {}, -- last handler or listener start by path and side
		-- A late joiner can still get a FireAll that refreshes or waits for bandwidth.
		Lasting = {},
		Tickets = {}, -- permissions by ticket
		Shown = {}, -- ticket by send or call number
		-- A veto can cover the whole send or just one player's copy.
		Vetoed = {},
		Missing = {}, -- sends with a missing or renamed Instance
		-- Delivery can pause when one side reloads a define with different types.
		Loose = {},
		Counts = {}, -- totals for the game report
	}, Model)
end

function Model:Count(what: string, by: number?)
	self.Counts[what] = (self.Counts[what] or 0) + (by or 1)
end

function Model:Break(promise: string, detail: string)
	table.insert(self.Broken, { Promise = promise, Detail = detail, At = self.Clock() })
end

-- Players, grants and defines -------------------------------------------------

function Model:Join(player: any, name: string)
	self.Players[player] = {
		Player = player,
		Name = name,
		JoinedAt = self.Clock(),
		Here = true,
		Ready = false,
		Grants = {}, -- granted defines
		Known = {}, -- defines required by this client
		Last = {}, -- last reliable copy by direction, lane and define
		Newest = {}, -- Latest delivery order by direction, path, lane and key
		Fired = {}, -- client event count by path
		Waits = {}, -- start of each define's wait
		Waited = {}, -- longest wait per define
		Opened = {}, -- last time both sides had each define
		Seen = {}, -- history, time and value by path
		Rekeys = {},
		Cuts = {},
		RevokedAt = {}, -- last revocation per define
		Copies = {}, -- every copy to or from this player
	}
	for path, value in self.Values do
		self:_Start(self.Players[player], path, value)
	end
end

function Model:Leave(player: any)
	local p = self.Players[player]
	p.Here, p.Left = false, self.Clock()
	for _, members in self.Groups do
		members[player] = nil
	end
	self:_AllValues(player)
end

function Model:Ready(player: any)
	local p = self.Players[player]
	if p ~= nil then
		p.Ready, p.Rekeying, p.ReadyAt = true, false, self.Clock()
		for define in self.Audience do
			if self:_Open(p, define) then
				-- Each define needs confirmation again after a rekey.
				p.Opened[define] = self.Clock()
			end
		end
	end
end

-- When a reload changes types on one side, records may drop or wait until the two
-- sides agree. The model still checks content, uniqueness and order and keeps
-- checking other defines.
function Model:Loosen(define: string)
	self.Loose[define] = true
	for _, p in self.Players do
		for _, c in p.Copies do
			if c.Member.Define == define and not c.Heard then
				c.Excused = c.Excused or "reloaded"
			end
		end
	end
end

function Model:Rekey(player: any)
	local p = self.Players[player]
	p.Rekeying = true -- until the player is ready again
	for _, c in p.Copies do
		c.Rekeyed = not c.Heard
		if not c.Member.Queue and not c.Heard then
			c.Excused = c.Excused or "it does not wait for a handshake"
		end
	end
	table.insert(p.Rekeys, self.Clock())
end

-- A server reload ends the session at once, so the server skips client
-- records still in flight.
function Model:Cut(player: any, dir: string)
	table.insert(self.Players[player].Cuts, { At = self.Clock(), Dir = dir })
end

local function cut(p: any, c: any): boolean
	for _, one in p.Cuts do
		if c.Dir == one.Dir and math.abs(c.At - one.At) < 1 then
			return true
		end
	end
	return false
end

-- A define is open to a player when both sides have it and it is granted.
function Model:_Open(p: any, define: string): boolean
	return p.Known[define] == true
		and self.ServerHas[define] == true
		and (not self.Audience[define] or p.Grants[define] == true)
end

function Model:_Waiting(p: any, define: string)
	local now = self.Clock()
	if self:_Open(p, define) then
		local since = p.Waits[define]
		if since ~= nil then
			p.Waits[define] = nil
			p.Waited[define] = math.max(p.Waited[define] or 0, now - since)
			p.Opened[define] = now
		end
	elseif p.Waits[define] == nil then
		p.Waits[define] = now
	end
end

function Model:_LongestWait(p: any, define: string): number
	local since = p.Waits[define]
	return math.max(p.Waited[define] or 0, if since ~= nil then self.Clock() - since else 0)
end

-- A grant needs client confirmation. Measure how long the define has been open before
-- requiring delivery.
function Model:_Since(p: any, define: string): number
	return if not self.Audience[define] and define ~= "Late" then math.huge else self.Clock() - (p.Opened[define] or 0)
end

-- A stalled client cannot learn of the grant. Subtract the time it spends stalled.
function Model:_Heard(p: any, define: string): number
	return self:_Since(p, define) - (if p.StoodFrom ~= nil then self.Clock() - p.StoodFrom else 0)
end

function Model:Stands(player: any)
	local p = self.Players[player]
	p.StoodFrom = p.StoodFrom or self.Clock()
end

-- Only when the client resumes can it learn of grants and revocations during the stall.
function Model:Resumes(player: any)
	local p = self.Players[player]
	p.StoodFrom = nil
	for _, times in { p.Opened, p.RevokedAt } do
		for define in times do
			times[define] = self.Clock()
		end
	end
end

-- Each define name maps to whether its audience needs a grant.
function Model:Defines(defines: { [string]: boolean })
	self.Audience, self.ServerHas = defines, {}
end

function Model:ServerRequires(define: string)
	self.ServerHas[define] = true
	for _, p in self.Players do
		self:_Waiting(p, define)
	end
end

function Model:Requires(player: any, define: string)
	local p = self.Players[player]
	p.Known[define] = true
	self:_Waiting(p, define)
end

function Model:Grant(player: any, define: string)
	local p = self.Players[player]
	if p.Grants[define] then
		return
	end
	p.Grants[define] = true
	self:_Waiting(p, define)
	self:_AllValues(player)
end

-- Revoke withdraws queued server records, though a record already sent can still reach
-- the client. The server must ignore reliable records the client sends under the
-- revoked grant.
function Model:Revoke(player: any, define: string)
	local p = self.Players[player]
	if not p.Grants[define] then
		return
	end
	p.Grants[define], p.RevokedAt[define] = nil, self.Clock()
	self:_Waiting(p, define)
	for _, c in p.Copies do
		if c.Member.Define == define and not c.Heard then
			c.Excused = "revoked"
			if c.Dir == "Up" and c.Member.Delivery == "Reliable" then
				if c.Early then
					-- A client unaware of the grant may still be
					-- waiting for the next one.
					c.Withdrawn = true
				else
					c.Never = c.Never or "it was sent before a revoke"
				end
			end
		end
	end
	for _, call in self.Calls do
		if call.Player == player and call.Member.Define == define and not call.Ended and not call.Unsure then
			-- A client unaware of the grant may keep the call for the next one.
			call.Revoked = true
		end
	end
end

-- Events ----------------------------------------------------------------------

-- A shared broadcast, per-player copies and Bulk each keep their own order. No lane
-- waits for another.
local function laneOf(member: Member, verb: string): string
	local all = verb == "FireAll" and not member.Granted
	if member.Priority == "Bulk" then
		return if all then "bulk broadcast" else "bulk"
	elseif member.Delivery == "Unreliable" or member.Delivery == "Latest" then
		return if all then "broadcast" else "copies"
	elseif
		all
		and member.Delivery == "Reliable"
		and (member.Broadcast == "Always" or (member.Broadcast == "Auto" and not member.Small))
	then
		return "broadcast"
	end
	return "copies"
end

function Model:_Copy(p: any, member: Member, n: number, dir: string, lane: string, must: boolean, at: number)
	self.Order += 1
	local vetoed = self.Vetoed[n]
	vetoed = vetoed == true or (vetoed ~= nil and vetoed[p.Player] == true)
	local reliable = member.Delivery == "Reliable" or member.Delivery == "Unordered"
	local c = {
		N = n,
		Member = member,
		Dir = dir,
		Lane = lane,
		Order = self.Order,
		At = at,
		-- In the final check the network delivers even datagrams.
		Must = must and (reliable or self.Strict) and not vetoed,
		Reliable = reliable,
		Times = 0,
		Heard = false,
		Excused = nil,
		Never = if vetoed then "a hook refused it" else nil,
	}
	if self.Missing[n] == "gone" or (self.Missing[n] ~= nil and dir == "Up") then
		c.Excused = "its Instance went"
	elseif self.Loose[member.Define] then
		c.Excused = "reloaded"
	end
	table.insert(p.Copies, c)
	self.Sends[n] = self.Sends[n] or {}
	self.Sends[n][p.Player] = c
	return c
end

-- Record a server send when it returns so nested sends come first. The surrounding
-- FireAllEach identifies writes that can fall between its elements.
function Model:Down(
	member: Member,
	n: number,
	verb: string,
	players: { any },
	unready: { [any]: boolean },
	around: any?
)
	local everyone = verb == "FireAll" or verb == "FireExcept" or verb == "FireFilter"
	local lane = laneOf(member, verb)
	for _, player in players do
		local p = self.Players[player]
		if p == nil or not p.Here or self.Sends[n] ~= nil and self.Sends[n][player] ~= nil then
			continue
		end
		local granted = not member.Granted or p.Grants[member.Define] == true
		if not granted and not unready[player] and not p.Rekeying then
			-- A player without a grant cannot receive the define.
			continue
		end
		-- Acknowledgements can arrive after Ready.
		local waits = unready[player] ~= nil
			or p.Rekeying
			or (not member.Queue and self.Clock() - (p.ReadyAt or 0) < 1)
			or not self:_Open(p, member.Define)
			or self:_Since(p, member.Define) < 2
		local must = if waits then member.Queue and not everyone else granted
		local c = self:_Copy(p, member, n, "Down", lane, must and unready[player] ~= "came", self.Clock())
		c.Early, c.Unready, c.Around, c.Within = waits, unready[player] ~= nil, around, self.Around
	end
	if verb == "FireAll" and lane ~= "copies" then
		self.Order += 1
		local waits = if member.Refresh or lane == "bulk broadcast" then math.huge else 5
		self.Lasting[n] = { Order = self.Order, Until = self.Clock() + waits }
	end
	self:Count(`{verb} {member.Delivery}`)
end

-- Record a client send only if the call returns without raising an error.
function Model:Up(player: any, member: Member, n: number, ready: boolean)
	local p = self.Players[player]
	p.Fired[member.Path] = (p.Fired[member.Path] or 0) + 1
	-- Until the client learns of a revoke it may keep sending. The server drops those
	-- records quietly.
	local revoked = self.Clock() - (p.RevokedAt[member.Define] or -math.huge) < 3
	local c = self:_Copy(p, member, n, "Up", "copies", (ready or member.Queue) and not revoked, self.Clock())
	c.Early = not ready or not self:_Open(p, member.Define) or self:_Since(p, member.Define) < 2
	self:Count(`Up {member.Delivery}`)
end

-- Check whether y can arrive first even though x left first.
local function overtakes(x: any, y: any): boolean
	local around = x.Within
	while around ~= nil and around ~= y.Around do
		around = around.Outer -- nested FireAllEach
	end
	if x.Lane ~= y.Lane or around ~= nil then
		return true
	elseif (x.Waited or x.Member.Polled) and x.Member ~= y.Member then
		-- The earlier record can wait for its first listener or the next poll.
		return true
	elseif x.Lane == "bulk broadcast" and (x.Early or x.Rekeyed) and not y.Unready then
		-- A FireAll sent before readiness follows the pace of the player's Bulk queue.
		return true
	end
	-- Other defines can overtake a record waiting for a require, grant
	-- confirmation or reload.
	return x.Member.Define ~= y.Member.Define
		and (x.Member.Granted or x.Member.Late or y.Early == true or x.Excused == "reloaded" or y.Excused == "reloaded")
end

-- Compare what the listener receives for record n with the value the game sent.
function Model:Heard(player: any, member: Member, dir: string, n: number, value: any, sent: any)
	local p = self.Players[player]
	local who = `{member.Path} #{n} {dir} {if p ~= nil then p.Name else "?"}`
	local c = if self.Sends[n] ~= nil then self.Sends[n][player] else nil
	-- A late joiner can hear a refresh or a broadcast still waiting for bandwidth.
	local lasting = self.Lasting[n]
	if c == nil and lasting ~= nil and p.JoinedAt <= lasting.Until then
		c = self:_Copy(p, member, n, dir, laneOf(member, "FireAll"), false, self.Clock())
		c.Order = lasting.Order
		c.Waited = self.Clock() - (self.Opened[`{member.Path} {dir} {p.Name}`] or -math.huge) < 0.1
	end
	self:Count(`heard {dir} {member.Delivery}`)
	if c ~= nil and c.Member ~= member and self.Loose[member.Define] then
		-- A reload in this frame can follow the read of the previous layout.
		return
	elseif c == nil or c.Member ~= member or c.Dir ~= dir then
		self:Break("only what was sent to you", who)
		return
	end
	local got, want = text(value), text(sent)
	if got ~= want then
		self:Break("the value that was sent", `{who}: {short(got)} instead of {short(want)}`)
	end
	c.Times += 1
	self:_Redeemed(n, who, c.Waited or member.Polled)
	if c.Withdrawn and not p.Grants[member.Define] then
		self:Break("nothing refused is heard", `{who}: its define is revoked`)
	end
	if c.Never ~= nil then
		self:Break("nothing refused is heard", `{who}: {c.Never}`)
	end
	if c.Times > 1 and not (member.Refresh and dir == "Down") then
		self:Break("at most once", `{who}: {c.Times} times`)
	end
	if c.Overtaken ~= nil and not c.Waited then
		self:Break("an answer comes after the events before it", `{who}: call #{c.Overtaken}`)
	end
	c.Heard = true
	if member.Delivery == "Reliable" then
		for _, y in p.Last do
			if y.Dir == dir and y.Order > c.Order and not overtakes(c, y) then
				self:Break("fire order", `{who} ({c.Lane}) heard after {y.Member.Path} #{y.N} ({y.Lane})`)
				break
			end
		end
		local class = `{dir} {c.Lane} {member.Define}`
		if p.Last[class] == nil or p.Last[class].Order < c.Order then
			p.Last[class] = c
		end
	elseif member.Delivery == "Latest" then
		local key = if member.Keys > 0 then n % member.Keys else 0
		local class = `{dir} {member.Path} {c.Lane} {key}`
		local newest = p.Newest[class] or 0
		if c.Order < newest then
			self:Break("Latest never goes back", who)
		end
		p.Newest[class] = math.max(newest, c.Order)
	end
end

-- Each chunk must cover consecutive array entries and each entry must arrive once.
function Model:Piece(player: any, member: Member, n: number, list: { any }, whole: number)
	local p = self.Players[player]
	local who = `{member.Path} #{n} {p.Name}`
	local c = if self.Sends[n] ~= nil then self.Sends[n][player] else nil
	self:Count("heard a piece")
	if c == nil or c.Member ~= member then
		self:Break("only what was sent to you", who)
		return
	end
	c.Heard, c.Pieces, c.Got = true, c.Pieces or {}, (c.Got or 0) + #list
	for at, one in list do
		if one.n ~= n or one.i ~= list[1].i + at - 1 or one.i > whole then
			self:Break("a piece is a run of the array that was sent", who)
			return
		elseif c.Pieces[one.i] then
			self:Break("at most once", `{who}: entry {one.i}`)
			return
		end
		c.Pieces[one.i] = true
	end
	c.Whole = whole
end

-- A required Instance can disappear or change name in flight. Losing it drops only the
-- affected event and earns the sender no strike.
function Model:Lost(n: number, how: string)
	if self.Missing[n] ~= "gone" then
		self.Missing[n] = how
	end
	for _, c in self.Sends[n] or {} do
		if not c.Heard and (how == "gone" or c.Dir == "Up") then
			c.Excused = c.Excused or "its Instance went"
		end
	end
end

-- A Guard or hook refusal must count as a drop and prevent delivery.
function Model:Refused(player: any, n: number)
	if self.Vetoed[n] ~= true then
		self.Vetoed[n] = self.Vetoed[n] or {}
		-- The model may learn about this copy after the veto.
		self.Vetoed[n][player] = true
	end
	local c = if self.Sends[n] ~= nil then self.Sends[n][player] else nil
	if c ~= nil then
		c.Never = "a guard refused it"
	end
	local call = self.Calls[n]
	if call ~= nil then
		call.Refused = true
	end
end

-- Records wait for the first listener. After a listener disconnects, records in the gap
-- may wait or drop.
function Model:Gap(member: Member, dir: string, player: any?, later: boolean)
	self.Closed[`{member.Path} {dir} {if player ~= nil then self.Players[player].Name else ""}`] = if later
		then 2
		else 1
	for who, p in self.Players do
		if player == nil or who == player then
			for _, c in p.Copies do
				if c.Member == member and c.Dir == dir and not c.Heard then
					c.Waited = true
					if later then
						c.Excused = c.Excused or "nobody listened"
					end
				end
			end
		end
	end
end

function Model:Listens(member: Member, dir: string, player: any?)
	local key = `{member.Path} {dir} {if player ~= nil then self.Players[player].Name else ""}`
	if self.Closed[key] then
		-- Include sends made during the gap.
		self:Gap(member, dir, player, self.Closed[key] == 2)
		self.Closed[key] = nil
		self.Opened[key] = self.Clock()
	end
end

-- Values ----------------------------------------------------------------------

function Model:Value(member: Member, default: any)
	self.Values[member.Path] = { Member = member, All = copy(default), Default = copy(default), Group = {}, Own = {} }
end

function Model:_Start(p: any, path: string, value: any)
	p.Seen[path] = { History = { copy(value.Default) }, At = 1, Value = nil }
	self:_See(p, path, value)
end

-- A player's own override wins. Otherwise the most recently written override among the
-- player's groups wins, followed by the shared value.
function Model:Sees(player: any, path: string): any
	local value = self.Values[path]
	if value.Own[player] ~= nil then
		return value.Own[player].Value
	end
	local best = nil
	for group, entry in value.Group do
		if self.Groups[group] ~= nil and self.Groups[group][player] and (best == nil or entry.Stamp > best.Stamp) then
			best = entry
		end
	end
	return if best ~= nil then best.Value else value.All
end

function Model:_See(p: any, path: string, value: any)
	if not p.Here or (value.Member.Granted and not p.Grants[value.Member.Define]) then
		return
	end
	local seen = p.Seen[path]
	local now = self:Sees(p.Player, path)
	if text(seen.History[#seen.History]) ~= text(now) then
		table.insert(seen.History, copy(now))
	end
end

function Model:_AllValues(player: any)
	for path, value in self.Values do
		self:_See(self.Players[player], path, value)
	end
end

function Model:_Changed(path: string)
	for _, p in self.Players do
		self:_See(p, path, self.Values[path])
	end
end

function Model:Set(path: string, v: any)
	self.Values[path].All = copy(v)
	self:_Changed(path)
end

function Model:SetFor(path: string, player: any, v: any)
	self.Values[path].Own[player] = { Value = copy(v) }
	self:_Changed(path)
end

function Model:ClearFor(path: string, player: any)
	self.Values[path].Own[player] = nil
	self:_Changed(path)
end

function Model:SetForGroup(path: string, group: string, v: any)
	self.Stamp += 1
	self.Values[path].Group[group] = { Value = copy(v), Stamp = self.Stamp }
	self:_Changed(path)
end

function Model:ClearForGroup(path: string, group: string)
	self.Values[path].Group[group] = nil
	self:_Changed(path)
end

-- Apply removals first so a key in both lists keeps its new value.
local function patched(base: any, changes: any, removed: { any }): any
	local out = copy(base)
	for _, k in removed do
		out[k] = nil
	end
	for k, v in changes do
		out[k] = copy(v)
	end
	return out
end

function Model:Patch(path: string, changes: any, removed: { any })
	self:Set(path, patched(self.Values[path].All, changes, removed))
end

local function namesNothing(changes: any, removed: { any }): boolean
	return next(changes) == nil and #removed == 0
end

-- The first patch copies the player's visible value. For a group the starting point is
-- the shared value.
function Model:PatchFor(path: string, player: any, changes: any, removed: { any })
	if not namesNothing(changes, removed) then
		self:SetFor(path, player, patched(self:Sees(player, path), changes, removed))
	end
end

function Model:PatchForGroup(path: string, group: string, changes: any, removed: { any })
	if namesNothing(changes, removed) then
		return
	end
	local value = self.Values[path]
	local entry = value.Group[group]
	local after = patched(if entry ~= nil then entry.Value else value.All, changes, removed)
	-- Only a new or changed override can take precedence.
	if entry == nil or text(entry.Value) ~= text(after) then
		self:SetForGroup(path, group, after)
	end
end

function Model:AddTo(group: string, player: any)
	self.Groups[group] = self.Groups[group] or {}
	if self.Players[player].Here then
		self.Groups[group][player] = true
		self:_AllValues(player)
	end
end

function Model:RemoveFrom(group: string, player: any)
	if self.Groups[group] ~= nil then
		self.Groups[group][player] = nil
		self:_AllValues(player)
	end
end

function Model:ClearGroup(group: string)
	for player in self.Groups[group] or {} do
		self:RemoveFrom(group, player)
	end
end

function Model:DestroyGroup(group: string)
	self:ClearGroup(group)
	self.Groups[group] = nil
	for _, value in self.Values do
		value.Group[group] = nil
	end
end

-- A Get or observer may skip intermediate values. The result must still occur in the
-- player's history since the previous read.
function Model:Read(player: any, path: string, value: any)
	local p = self.Players[player]
	local seen = p.Seen[path]
	local now = text(value)
	for at = seen.At, #seen.History do
		if text(seen.History[at]) == now then
			seen.At = at
			return
		end
	end
	local before = nil
	for at, value_ in seen.History do
		before = if text(value_) == now then at else before
	end
	self:Break(
		if before then "a value never goes back" else "a value is one this player was to see",
		`{path} {p.Name}: {short(now)} (version {before} after {seen.At} of {#seen.History})`
	)
end

function Model:Observed(player: any, path: string, value: any, previous: any, changed: { any }?, first: boolean)
	local p = self.Players[player]
	local seen = p.Seen[path]
	self:Read(player, path, value)
	self:Count(`observed {if changed ~= nil then "with keys" else "whole"}`)
	local who = `{path} {p.Name}`
	if first then
		if previous ~= nil or changed ~= nil then
			self:Break("an observer's first call has no previous", who)
		end
	elseif seen.Value ~= nil then
		if text(previous) ~= text(seen.Value) then
			self:Break(
				"previous is the value it replaced",
				`{who}: {short(text(previous))} not {short(text(seen.Value))}`
			)
		elseif type(value) ~= "table" and value == previous then
			self:Break("no observer runs for an equal number", who)
		end
		if changed ~= nil then
			local named = {}
			for _, k in changed do
				if value[k] == nil and previous[k] == nil then
					self:Break("changed lists only keys that changed", `{who}: {text(k)}`)
				end
				named[k] = true
			end
			for _, list in { value, previous } do
				for k in list do
					local differs = text(value[k]) ~= text(previous[k])
					if differs and not named[k] then
						self:Break("changed lists every key that changed", `{who}: {text(k)}`)
					elseif not differs and named[k] then
						self:Break("changed lists only keys that changed", `{who}: {text(k)}`)
					end
				end
			end
		end
	end
	seen.Value = copy(value)
end

-- Calls -----------------------------------------------------------------------

function Model:_AllFired(p: any): number
	local all = 0
	for _, fired in p.Fired do
		all += fired
	end
	return all
end

-- The number n identifies the call. A client starts an up call.
function Model:Asked(
	player: any,
	member: Member,
	n: number,
	up: boolean,
	timeout: number,
	key: string?,
	slack: () -> number
)
	local p = self.Players[player]
	local open, total = 0, 0
	for _, call in self.Calls do
		if call.Player == player and call.Up == up and call.Busy then
			total += 1
			open += if call.Member == member then 1 else 0
		end
	end
	if up then
		p.Fired[member.Path] = (p.Fired[member.Path] or 0) + 1
	end
	self.Order += 1
	-- A second caller with the same key can share the pending answer.
	local joins = false
	for _, call in self.Calls do
		joins = joins or (key ~= nil and call.Key == key and call.Player == player and call.Member == member)
	end
	self.Calls[n] = {
		N = n,
		Joins = joins,
		Player = player,
		Member = member,
		Up = up,
		At = self.Clock(),
		Timeout = timeout,
		Key = key,
		Busy = true, -- caller waiting or handler still able to run
		Runs = 0,
		Open = open,
		Total = total,
		Fired = p.Fired[member.Path] or 0,
		Unhandled = self.Closed[`{member.Path} handler {if up then "" else p.Name}`] == true
			or not self:_Open(p, member.Define),
		Unsure = not p.Ready or p.Rekeying or self:_Heard(p, member.Define) < 2,
		Slack = slack, -- time either side spends stopped
		SlackAt = slack(),
		Order = self.Order,
	}
	self:Count(`asked {member.Kind}`)
end

function Model:Ran(player: any, member: Member, n: number, context: any)
	local call = self.Calls[n]
	if call == nil or call.Player ~= player or call.Member ~= member then
		self:Break("only calls that were made are run", `{member.Path} #{n}`)
		return
	end
	if call.Key ~= nil and (context == nil or context.Key ~= call.Key) then
		self:Break("a handler receives its own key", `{member.Path} #{n}`)
	end
	call.Runs += 1
	call.Running = true
	self:_Redeemed(n, `{member.Path} #{n}`, true)
	if call.Runs > 1 then
		self:Break("a call runs once", `{member.Path} #{n}`)
	elseif call.Refused then
		self:Break("a refused call does not run", `{member.Path} #{n}`)
	elseif call.Up and call.Revoked then
		self:Break("a call of a revoked define does not run", `{member.Path} #{n}`)
	end
	if call.Key ~= nil then
		local key = `{self.Players[player].Name} {member.Path} {call.Key}`
		local first = self.Keys[key]
		if first ~= nil and first.Result ~= "threw" then
			self:Break("a key runs once", `{member.Path} #{n} after #{first.N}, key {call.Key}`)
		end
		self.Keys[key] = call
	end
	local running = 0
	for _, other in self.Calls do
		if other.Running and other.Member == member and other.Player == player and not other.Ended then
			running += 1
		end
	end
	if running > member.InFlight then
		self:Break("InFlight handlers at a time", `{member.Path}: {running}`)
	end
end

-- Record whether the handler returns or throws.
function Model:RanTo(n: number, how: string)
	local call = self.Calls[n]
	call.Running, call.Result = false, how
	if call.Ended then
		call.Busy = false
	end
end

function Model:Cancel(n: number)
	local call = self.Calls[n]
	if not call.Ended then
		call.Cancelled = true
	end
end

local CALLED: { [string]: (self: any, call: any, p: any, took: number) -> boolean } = {
	Timeout = function(_, call, _, took)
		return took >= call.Timeout - 1e-6
	end,
	RateLimited = function(self, call, p)
		return call.Up and (call.Fired > call.Member.Burst or self:_AllFired(p) > self.EventsBurst)
	end,
	Busy = function(self, call)
		return call.Open >= call.Member.InFlight
			or call.Total >= (if call.Up then self.InFlightTotal else 32)
			or self.Crowded
	end,
	-- A client can reject its own call before it learns of a grant.
	Rejected = function(self, call)
		return call.Refused == true
			or call.Revoked == true
			or call.Unhandled
			or call.Unsure
			or self.Missing[call.N] ~= nil
			or self:_Spent(call.N)
			or self:_Stale(call.N)
	end,
	-- The whole timeout can pass before the define is confirmed.
	NoHandler = function(self, call, p, took)
		return (call.Unhandled or self.Closed[`{call.Member.Path} handler {if call.Up then "" else p.Name}`] == true)
				and (call.Joins or took >= math.min(call.Timeout, call.Member.Timeout, 5) - 1e-6)
			or ((call.Unsure or self.Slow) and took >= call.Timeout - 1e-6)
	end,
	HandlerError = function(_, call)
		return call.Result == "threw"
	end,
	Disconnected = function(_, call, p)
		if not p.Here or call.Unsure then
			return true
		end
		for _, at in p.Rekeys do
			if at >= call.At - 1 then
				return true
			end
		end
		return false
	end,
	Cancelled = function(_, call)
		return call.Cancelled == true
	end,
}

-- Compare the CallResult for n with the handler's reply for the request that
-- supplies its answer.
function Model:Answered(n: number, result: any, reply: (n: number) -> any)
	local call = self.Calls[n]
	local p = self.Players[call.Player]
	local took = self.Clock() - call.At
	local who = `{call.Member.Path} #{n} {p.Name}`
	if call.Ended then
		self:Break("a call ends once", who)
		return
	end
	call.Ended, call.EndedAt = true, self.Clock()
	call.Busy = call.Running == true
		or (
			call.Runs == 0
			and not result.Ok
			and (result.Error == "Timeout" or result.Error == "Cancelled" or result.Error == "Disconnected")
		)
	self:Count(`call {if result.Ok then "Ok" else result.Error}`)
	-- Allow the measured round trip up to RpcAllowanceMax, plus time spent stalled.
	if took > call.Timeout + 5 + 0.1 + (call.Slack() - call.SlackAt) then
		self:Break("a call ends by its deadline", `{who}: {took} s of {call.Timeout}`)
	end
	if call.Cancelled then
		if result.Ok or result.Error ~= "Cancelled" then
			self:Break("a cancelled call ends Cancelled", `{who}: {text(result)}`)
		end
		return
	end
	if result.Ok then
		local ran = call
		if call.Key ~= nil then
			ran = self.Keys[`{p.Name} {call.Member.Path} {call.Key}`]
		end
		if ran == nil or ran.Runs == 0 or ran.Result ~= "ok" then
			self:Break("an answer comes from a handler that returned", who)
		elseif text(result.Value) ~= text(reply(ran.N)) then
			self:Break("the answer of its own request", `{who}: {short(text(result.Value))}`)
		end
		-- A reply must follow earlier unicast events to the same player.
		if call.Up and call.Key == nil and call.AnsweredAt ~= nil then
			for _, c in p.Copies do
				if
					c.Dir == "Down"
					and c.Must
					and not c.Heard
					and not c.Excused
					and c.Lane == "copies"
					and c.Member.Delivery == "Reliable"
					and c.Member.Priority ~= "Low"
					and c.Order < call.AnsweredAt
					and not c.Member.Granted
					and not c.Member.Late
					and not c.Member.Polled
				then
					c.Overtaken = n
				end
			end
		end
		return
	end
	local ran = call
	if call.Key ~= nil then
		ran = self.Keys[`{p.Name} {call.Member.Path} {call.Key}`] or call
	end
	local may = CALLED[result.Error]
	if self.Loose[call.Member.Define] or (result.Error == "BadResponse" and self.Renamed) then
		return
	elseif may == nil or not (may(self, call, p, took) or (ran ~= call and may(self, ran, p, took))) then
		self:Break(
			`a call ends {result.Error} only for its reason`,
			`{who} after {string.format("%.3f", took)} s of {call.Timeout}, {call.Open} others open, runs {call.Runs}`
		)
	elseif
		call.Runs > 0 and (result.Error == "Busy" or result.Error == "RateLimited" or result.Error == "NoHandler")
	then
		self:Break("a call that was not run did not run", `{who}: {result.Error}`)
	end
end

function Model:Answers(n: number)
	self.Order += 1
	self.Calls[n].AnsweredAt = self.Order
end

function Model:Handles(member: Member, player: any?, open: boolean)
	local key = `{member.Path} handler {if player ~= nil then self.Players[player].Name else ""}`
	self.Closed[key] = if open then nil else true
	if not open then
		for _, call in self.Calls do
			if call.Member == member and not call.Ended and (player == nil or call.Player == player) then
				call.Unhandled = true
			end
		end
	end
end

-- Tickets ---------------------------------------------------------------------

function Model:Issued(ticket: string, uses: number, expires: number)
	self.Tickets[ticket] = { Uses = uses, Until = self.Clock() + expires, Used = 0, Voided = math.huge, In = {} }
end

-- Record the ticket before send or call n can reach a listener.
function Model:Shows(n: number, ticket: string)
	self.Shown[n] = ticket
	table.insert(self.Tickets[ticket].In, n)
end

function Model:Void(ticket: string)
	local one = self.Tickets[ticket]
	one.Voided = math.min(one.Voided, self.Clock())
end

-- A ticket needs a use left at delivery. A late check can refer to a delivery long
-- before the check.
function Model:_Redeemed(n: number, who: string, late: boolean?)
	local one = self.Tickets[self.Shown[n]]
	if one == nil then
		return
	end
	one.Used += 1
	if one.Used > one.Uses then
		self:Break("a ticket is good for its uses", `{who}: {one.Used} of {one.Uses}`)
	elseif not late and not self.Slow and self.Clock() > math.min(one.Until, one.Voided) + 0.1 then
		self:Break("a ticket is good until it expires", who)
	end
end

-- Other calls can spend the remaining uses only if their handlers run.
function Model:_Spent(n: number): boolean
	local one = self.Tickets[self.Shown[n]]
	if one == nil then
		return false
	end
	local taken = 0
	for _, other in one.In do
		local call, mine = self.Calls[other], self.Calls[n]
		local free = call ~= nil
			and call.Ended
			and call.Runs == 0
			and not call.Refused
			and (mine == nil or call.EndedAt < mine.At)
		if other ~= n and not free then
			taken += 1
		end
	end
	return taken >= one.Uses
end

function Model:_Stale(n: number): boolean
	local one = self.Tickets[self.Shown[n]]
	return one ~= nil and self.Clock() > math.min(one.Until, one.Voided) - 0.1
end

-- The end of a quiet stretch --------------------------------------------------

-- Every counted drop needs a reason the guide allows for this member and player.
function Model:_May(p: any, member: Member, reason: string, unheard: { any }): boolean
	local up = false
	local early = false
	for _, c in unheard do
		up = up or c.Dir == "Up"
		early = early or not c.Must
	end
	local loose = member.Delivery == "Unreliable" or member.Delivery == "Latest"
	local wait = self:_LongestWait(p, member.Define)
	if reason == "RateLocal" or reason == "Rate" then
		return up and ((p.Fired[member.Path] or 0) > member.Burst or self:_AllFired(p) > self.EventsBurst)
	elseif reason == "GlobalLocal" then
		return up and self:_AllFired(p) > self.EventsBurst
	elseif reason == "Guard" or reason == "UseVeto" then
		-- A Latest refresh can be refused after the original arrives.
		for _, c in if member.Delivery == "Latest" then p.Copies else unheard do
			if c.Member == member and (c.Never == "a guard refused it" or c.Never == "a hook refused it") then
				return true
			end
		end
		-- A veto can cover a send to a player without the grant.
		return member.Granted and not up and next(self.Vetoed) ~= nil
	elseif reason == "TicketReused" or reason == "TicketExpired" then
		for _, c in unheard do
			if self[if reason == "TicketReused" then "_Spent" else "_Stale"](self, c.N) then
				return true
			end
		end
		return false
	elseif reason == "NotGranted" then
		return member.Granted
	elseif reason == "InstanceGone" or reason == "InstanceMissing" or reason == "RefMismatch" then
		-- A Latest refresh can lose an Instance after the original arrives.
		for _, c in if member.Delivery == "Latest" then p.Copies else unheard do
			if c.Member == member and self.Missing[c.N] ~= nil then
				return true
			end
		end
		return false
	elseif reason == "HoldExpired" or reason == "NotRequired" then
		return wait >= 30 - 0.1
	elseif reason == "PreHandshake" then
		return not member.Queue
	elseif reason == "PreListener" then
		-- Players share the 64 places in each event's queue.
		return loose or self.Crowded or (up and (p.Fired[member.Path] or 0) > 4)
	elseif reason == "LowShed" then
		return member.Priority == "Low"
	elseif reason == "DgramShed" or reason == "BcastShed" or reason == "BytesLocal" or reason == "HeapLocal" then
		return loose
	elseif reason == "LatestOlder" then
		return member.Delivery == "Latest"
	elseif reason == "Rehandshake" then
		-- A handshake can interrupt a client send or an Unordered datagram whose
		-- reliable copy still arrives.
		return (loose or up or member.Delivery == "Unordered") and #p.Rekeys > 0
	elseif reason == "StartupOverflow" or reason == "Held" then
		return self.Crowded or p.Flooded == true or (not up and (member.Large or p.Overheld == true))
	elseif reason == "BacklogDesync" then
		return self.Resyncs ~= nil and self.Resyncs[p.Player] == true
	elseif reason == "Iter" then
		return member.Polled and (self.Crowded or member.Max ~= nil)
	elseif reason == "Suspended" then
		return self.Crowded
	end
	return false
end

-- Once traffic settles, each reliable event must arrive once or count as a drop. Check
-- each player's values and use drop counts from both sides. Abandoned fragments count
-- separately because the server runs out of memory before it can identify the member.
function Model:Settled(drops: (player: any, member: Member) -> { [string]: number }, abandoned: number)
	for player, p in self.Players do
		if not p.Here then
			continue
		end
		local by = {}
		for _, c in p.Copies do
			if not by[c.Member] then
				by[c.Member] = { Missing = 0, Maybe = 0, List = {}, Fired = 0 }
			end
			local row = by[c.Member]
			row.Fired += 1
			if not c.Heard then
				table.insert(row.List, c)
				if
					c.Must
					and not c.Excused
					and not cut(p, c)
					and not (c.Dir == "Up" and (self.Tight or (self.Queues and #p.Rekeys > 0)))
					and not (self.Strict and c.Never)
				then
					row.Missing += 1
					row.First = row.First or c
				else
					row.Maybe += 1
				end
			end
		end
		for member, row in by do
			if self.Loose[member.Define] then
				continue
			elseif self.Strict then
				local dropped = drops(player, member)
				-- A large event just ahead of this one may exhaust the budget.
				local shed = dropped.DgramShed ~= nil or dropped.BcastShed ~= nil
				if
					row.Missing > 0 and not (shed and (member.Delivery == "Unreliable" or member.Delivery == "Latest"))
				then
					self:Break(
						"everything still works at the end",
						`{member.Path} {p.Name}: #{row.First.N} {row.First.Dir}`
					)
				end
				continue
			end
			local counted, late, reasons = 0, 0, {}
			for reason, count in drops(player, member) do
				counted += count
				if reason == "Held" and member.Broadcast ~= "Never" then
					-- Even without room for a held copy, the player may be ready in
					-- time for the broadcast.
					late += count
				end
				table.insert(reasons, `{reason} x{count}`)
				if not self:_May(p, member, reason, row.List) then
					self:Break(`no event is dropped as {reason} here`, `{member.Path} {p.Name}: {count} of {row.Fired}`)
				end
			end
			local c = row.First
			if row.Missing > counted + (if c ~= nil and c.Dir == "Up" then abandoned else 0) then
				self:Break(
					"no event is lost without being counted",
					`{member.Path} {p.Name}: {row.Missing} of {row.Fired} not heard, counted {table.concat(
						reasons,
						", "
					)}; first #{c.N} {c.Dir} ({c.Lane}) at {string.format("%.2f", c.At)}`
				)
			end
			-- A shed Low record counts once for all players.
			if
				counted - late > row.Missing + row.Maybe
				and member.Delivery == "Reliable"
				and member.Priority ~= "Low"
				and not member.Granted
			then
				self:Break(
					"no event is counted as dropped and heard",
					`{member.Path} {p.Name}: {row.Missing} to {row.Missing + row.Maybe} not heard, counted {table.concat(
						reasons,
						", "
					)}`
				)
			end
		end
	end
	for n, call in self.Calls do
		if not call.Ended and self.Players[call.Player].Here then
			self:Break("every call ends", `{call.Member.Path} #{n} {self.Players[call.Player].Name}`)
		end
	end
end

-- Start a fresh check in which the network delivers every new send.
function Model:Fresh()
	self.Strict, self.Loose = true, {}
	for _, p in self.Players do
		p.Copies = {}
	end
	for n, call in self.Calls do
		if call.Ended and not call.Busy then
			self.Calls[n] = nil
		end
	end
end

-- Once traffic settles, Get must match the value the model gives this player.
function Model:Quiet(player: any, path: string, value: any)
	local want, got = text(self:Sees(player, path)), text(value)
	if want ~= got then
		self:Break(
			"a value ends as the server's",
			`{path} {self.Players[player].Name}: {short(got)} instead of {short(want)}`
		)
	end
end

return Model
