--!strict
-- Each realm has one runtime that owns the network. On departure, mark the player as
-- closed before cleanup and protect each step so a failure cannot prevent later steps
-- from releasing their state.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Lazy = require(script.Parent.Parent.Core.Lazy)
local Defaults = require(script.Parent.Parent.Core.Defaults)
local Env = require(script.Parent.Parent.Core.Env)
local Const = require(script.Parent.Parent.Core.Const)
local Nonce = require(script.Parent.Parent.Core.Nonce)
local Registry = require(script.Parent.Parent.Schema.Registry)
local Log = require(script.Parent.Parent.Features.Log)
local Groups = require(script.Parent.Parent.Features.Groups)
local Values = require(script.Parent.Parent.Features.Values)
local Near = require(script.Parent.Parent.Features.Near)
local PlayerState = require(script.Parent.PlayerState)
local Violations = require(script.Parent.Parent.Gate.Violations)
local Wake = require(script.Parent.Parent.Sched.Wake)
local Armed = require(script.Parent.Parent.Sched.Armed)

type Runtime = Shapes.Runtime

type State = {
	Closed: { [Shapes.PlayerRef]: boolean }, -- weak keys keep the mark only as long as the Player
	Closing: boolean,
	Disconnects: { () -> () },
	Owner: "None" | "Owned" | "Waiting" | "Failed",
	Token: string,
	WaitSince: number,
	NextRefresh: number,
	OwnerDestroyedLogged: boolean,
}

local Caps = Defaults.Caps

local loaded, load = Lazy.Loaded, Lazy.Load
local function sibling(name: Lazy.Name): any
	return loaded[name] or load(name)
end

local FlushModule: any = nil

local Lifecycle = {}

local function state(rt: Runtime): State
	return rt.Lifecycle :: State
end

local function hex(b: buffer): string
	local out = table.create(buffer.len(b))
	for i = 0, buffer.len(b) - 1 do
		out[i + 1] = string.format("%02x", buffer.readu8(b, i))
	end
	return table.concat(out)
end

-- Owner stamps use process-wide CPU time so separate copies can compare them.
local function parseStamp(stamp: string?): (string?, number?)
	if type(stamp) ~= "string" then
		return nil, nil
	end
	local token, at = string.match(stamp, "^(.-)|(.+)$")
	local clock = if at ~= nil then tonumber(at) else nil
	if token == nil or token == "" or clock == nil then
		return nil, nil
	end
	return token, clock
end

local function writeStamp(rt: Runtime, st: State)
	rt.Host.OwnerStamp(rt.Realm, `{st.Token}|{string.format("%.3f", rt.Clock.Cpu())}`)
end

local function claim(rt: Runtime, st: State, now: number)
	st.Owner = "Owned"
	st.NextRefresh = now + Caps.OwnerStampRefresh
	Wake.At(rt, st.NextRefresh, true)
	writeStamp(rt, st)
	-- Each realm owner connects one bridge for its Actors and loads the intake on the
	-- first batch.
	local listen = rt.Host.ActorBridgeListen
	if listen ~= nil then
		table.insert(
			st.Disconnects,
			listen(function(...: any)
				sibling("ActorIntake").Accept(rt, ...)
			end, st.Token)
		)
	end
	local answer = rt.Host.DebugListen
	if answer ~= nil and (rt.Studio or rt.Realm == "Server") then
		table.insert(
			st.Disconnects,
			answer(function(...: any): ...any
				return sibling("Why").Answer(rt, ...)
			end, st.Token)
		)
	end
end

-- A future stamp belongs to another process. Saving a running place can preserve a copy
-- of that session's stamp.
local function live(rt: Runtime, at: number): boolean
	local age = rt.Clock.Cpu() - at
	return age < Caps.OwnerStaleSeconds and age > -1
end

--- Returns the token Actors use to find the owner's bridge. A missing or stale stamp
--- has no owner.
function Lifecycle.LiveOwner(rt: Runtime): string?
	local token, at = parseStamp(rt.Host.OwnerStamp(rt.Realm, nil))
	return if at ~= nil and live(rt, at) then token else nil
end

local function secondCopyText(where: string): string
	return `Signet: '{where}' cannot use the network: another live copy of Signet owns this realm (SECOND_COPY). Require the one package in ReplicatedStorage.Packages from every script; a copy inside a resetting container (a GUI) is unsupported.`
end

function Lifecycle.Init(rt: Runtime): ()
	local st: State = {
		Closed = setmetatable({}, { __mode = "k" }) :: any,
		Closing = false,
		Disconnects = {},
		Owner = "None",
		Token = "",
		WaitSince = 0,
		NextRefresh = 0,
		OwnerDestroyedLogged = false,
	}
	(rt :: any)._OwnerFailed = false
	rt.Lifecycle = st
end

local function onClose(rt: Runtime)
	if rt.State == "Stopped" then
		return
	end
	local st = state(rt)
	st.Closing = true
	-- The gate's fast path skips the closing check, so invalidate it here.
	Armed.Bump(rt)
	if rt.ServerHandshake ~= nil then
		rt.ServerHandshake.Closing = true
	end
	-- Keep flushing during shutdown so other BindToClose callbacks can still send.
	local deadline = rt.Clock.Now() + Caps.ShutdownFlushSeconds
	local Flush = sibling("Flush")
	while rt.State ~= "Stopped" do
		-- A send that yields during encoding would block Net.Flush.
		pcall(Flush.SettleYielded, rt)
		pcall(Flush.Now, rt)
		if #rt.Host.GetPlayers() == 0 or rt.Clock.Now() >= deadline then
			break
		end
		rt.Scheduler.Wait()
	end
end

--- Warns once when a published server enters Off mode, even through a live
--- configuration change.
function Lifecycle.WarnOffLive(rt: Runtime): ()
	if rt.Realm == "Server" and rt.Profile.Mode == Const.Mode.Off and rt.Host.IsLive then
		Log.OncePer(
			rt,
			"OFF_MODE_PUBLISHED",
			"OFF_MODE_PUBLISHED",
			"Warn",
			'Signet: profile Mode "Off" is running in a published place: frames are not signed, so replayed and forged traffic is accepted. Use "Integrity" (the default) in ServerScriptService.SignetConfig.'
		)
	end
end

function Lifecycle.Start(rt: Runtime): ()
	local st = state(rt)
	local host = rt.Host
	local now = rt.Clock.Now()
	if rt.Realm == "Server" then
		table.insert(
			st.Disconnects,
			host.OnPlayerAdded(function(player: Shapes.PlayerRef)
				sibling("Server").Ensure(rt, player)
			end)
		)
		table.insert(
			st.Disconnects,
			host.OnPlayerRemoving(function(player: Shapes.PlayerRef)
				Lifecycle.PlayerRemoving(rt, player)
			end)
		)
		host.BindToClose(function()
			onClose(rt)
		end)
		Lifecycle.WarnOffLive(rt)
	end
	local okCheck, reason = pcall(rt.Transport.SelfCheck)
	local problem = if okCheck then reason else tostring(reason)
	if problem ~= nil then
		Log.Once(
			rt,
			`SANDBOXED_REMOTE|{rt.Realm}`,
			"SANDBOXED_REMOTE",
			"Error",
			`Signet: this copy of Signet cannot fire its remotes ({problem}). Move the package out of the Creator Store insert container, or grant its folder the RemoteEvent capability.`
		)
	end
	if rt.Default then
		st.Token = hex(Nonce.Bytes(rt, 8))
		local token, at = parseStamp(host.OwnerStamp(rt.Realm, nil))
		if token ~= nil and token ~= st.Token and at ~= nil and live(rt, at) then
			-- A stale stamp allows a reload. A fresh stamp from another owner means a
			-- second copy is running.
			st.Owner = "Waiting"
			st.WaitSince = now
			Wake.At(rt, now)
		else
			claim(rt, st, now)
		end
	end
end

@native
function Lifecycle.RefreshOwner(rt: Runtime, now: number): ()
	local st = rt.Lifecycle :: State?
	if st == nil then
		return
	end
	local owner = st.Owner
	if owner == "Owned" then
		if now >= st.NextRefresh then
			st.NextRefresh = now + Caps.OwnerStampRefresh
			writeStamp(rt, st)
		end
		Wake.At(rt, st.NextRefresh, true)
	elseif owner == "Waiting" then
		Wake.At(rt, now) -- every Heartbeat until ownership succeeds or fails
		local token, at = parseStamp(rt.Host.OwnerStamp(rt.Realm, nil))
		if token == nil or token == st.Token or at == nil or not live(rt, at) then
			claim(rt, st, now)
		elseif now - st.WaitSince >= Caps.OwnerStaleSeconds then
			st.Owner = "Failed"
			(rt :: any)._OwnerFailed = true
			Armed.Open(rt)
			Log.Once(rt, `SECOND_COPY|{rt.Realm}`, "SECOND_COPY", "Error", secondCopyText("Signet"))
		end
	end
end

--- Releases connections and WaitReady callers and keeps the sessions. After a failed
--- Start, undo also keeps the queued exchanges so Start can retry.
function Lifecycle.Stop(rt: Runtime, undo: boolean?): ()
	local st = rt.Lifecycle :: State?
	if st == nil then
		return
	end
	local list = st.Disconnects
	st.Disconnects = {}
	for _, disconnect in list do
		pcall(disconnect)
	end
	if rt.Realm == "Server" then
		sibling("Gate").Disconnect(rt)
		sibling("Server").Stop(rt, undo)
	else
		sibling("Client").Stop(rt)
	end
	if st.Owner == "Owned" then
		-- Release ownership immediately so the next runtime can start.
		pcall(rt.Host.OwnerStamp, rt.Realm, `{st.Token}|-1e9`)
	end
	st.Owner = "None"
	(rt :: any)._OwnerFailed = false
	Armed.Open(rt)
end

function Lifecycle.Tombstone(rt: Runtime, player: Shapes.PlayerRef): ()
	state(rt).Closed[player] = true
end

function Lifecycle.PlayerRemoving(rt: Runtime, player: Shapes.PlayerRef): ()
	-- Mark the player as closed first so deferred callbacks cannot recreate the
	-- session.
	Lifecycle.Tombstone(rt, player)
	local ps = PlayerState.Get(rt, player)
	local steps: { () -> () } = {
		function()
			sibling("Server").Close(rt, player)
		end,
		function()
			sibling("Rpc").PlayerRemoving(rt, player)
		end,
		function()
			sibling("Dispatch").PlayerRemoving(rt, player)
		end,
		function()
			sibling("Hold").PlayerRemoving(rt, player)
		end,
		function()
			sibling("Datagram").PlayerRemoving(rt, player)
		end,
		function()
			if ps ~= nil then
				sibling("Backlog").Clear(rt, ps)
			end
		end,
		function()
			Violations.PlayerRemoving(rt, player)
		end,
		function()
			Registry.PlayerRemoving(rt, player)
		end,
		function()
			Groups.PlayerRemoving(rt, player)
		end,
		function()
			Values.PlayerRemoving(rt, player)
		end,
		function()
			Near.PlayerRemoving(rt, player)
		end,
		function()
			if rt.Tickets ~= nil then
				(require :: any)(script.Parent.Parent.Security.Tickets).PlayerRemoving(rt, player)
			end
		end,
		function()
			PlayerState.Drop(rt, player)
		end,
	}
	local firstError: any = nil
	for _, step in steps do
		local ok, err = pcall(step)
		if not ok and firstError == nil then
			firstError = err
		end
	end
	if firstError ~= nil then
		error(firstError, 0)
	end
end

function Lifecycle.IsTombstoned(rt: Runtime, player: Shapes.PlayerRef): boolean
	local st = rt.Lifecycle :: State?
	return st ~= nil and st.Closed[player] == true
end

--- Checks every Fire, so it builds the full call name only on failure.
function Lifecycle.AssertNetwork(rt: Runtime, where: string, verb: string?): string?
	if Env.InActor() then
		return Env.ActorText(if verb ~= nil then where .. "." .. verb else where)
	end
	local st = rt.Lifecycle :: State?
	if st ~= nil and st.Owner == "Failed" then
		return secondCopyText(if verb ~= nil then where .. "." .. verb else where)
	end
	return nil
end

function Lifecycle.IsResimulating(rt: Runtime): boolean
	if rt.Host.NeverResimulates or not rt.Host.IsResimulating() then
		return false
	end
	if rt.Studio then
		Log.Once(
			rt,
			"RESIMULATION_DROP",
			"RESIMULATION_DROP",
			"Warn",
			"Signet: a Fire during a Server Authority resimulation was dropped (a rollback must not duplicate events). Do not send predicted input over Signet under Server Authority."
		)
	end
	return true
end

function Lifecycle.Closing(rt: Runtime): boolean
	local st = rt.Lifecycle :: State?
	return st ~= nil and st.Closing
end

function Lifecycle.Watchdog(rt: Runtime): ()
	if rt.State ~= "Started" or (rt :: any)._Connecting then
		return
	end
	local Flush = FlushModule
	if Flush == nil then
		Flush = sibling("Flush")
		FlushModule = Flush
	end
	if Flush.Alive(rt) then
		return
	end
	local st = state(rt)
	if not st.OwnerDestroyedLogged then
		st.OwnerDestroyedLogged = true
		Log.Emit(
			rt,
			"OWNER_DESTROYED",
			"Error",
			"Signet: the thread that sends Signet's frames had ended and was started again. Either a script ran so long that Roblox stopped it together with everything else due in that frame (look for \"Script timeout\" in the output), or the script that started Signet was destroyed. Keep Signet's Boot scripts intact (a loading script that calls script:Destroy() must not start Signet)."
		)
	end
	Flush.Start(rt)
end

return Lifecycle
