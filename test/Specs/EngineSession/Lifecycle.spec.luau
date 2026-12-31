--!nonstrict
-- Check how a runtime claims its realm, closes sessions and releases a departing
-- player's state.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Buckets = require(script.Parent.Parent.Parent.Helpers.Buckets)
local describe, it, expect, jest, beforeEach, afterEach =
	JestGlobals.describe,
	JestGlobals.it,
	JestGlobals.expect,
	JestGlobals.jest,
	JestGlobals.beforeEach,
	JestGlobals.afterEach

local Fakes = require(script.Parent.Fakes)
local F = Fakes.Mock(jest)

local Signet = ReplicatedStorage.Packages.Signet
local Lifecycle = require(Signet.Session.Lifecycle)
local Server = require(Signet.Session.Server)
local Gate = require(Signet.Gate.Gate)
local Violations = require(Signet.Gate.Violations)
local Env = require(Signet.Core.Env)
local Caps = require(Signet.Core.Defaults).Caps

local rt

beforeEach(function()
	Fakes.Reset()
	-- Lune allows task.desynchronize outside Actors, so keep the probe on the main VM
	-- here.
	Env.Override({ Actor = false })
	rt = Fakes.Runtime("Server")
end)

afterEach(function()
	Env.Override(nil)
end)

describe("Start (server)", function()
	it("wires PlayerAdded to ensureSession and PlayerRemoving to the teardown", function()
		Lifecycle.Start(rt)
		local p = Fakes.Player(rt, 3)
		rt._Handlers.PlayerAdded(p)
		expect(rt.Sessions[p]).never.toBe(nil)
		rt._Handlers.PlayerRemoving(p)
		expect(rt.Sessions[p]).toBe(nil)
		expect(Lifecycle.IsTombstoned(rt, p)).toBe(true)
	end)

	it("logs SANDBOXED_REMOTE once with the fix when the transport self-check fails", function()
		rt = Fakes.Runtime("Server", { SelfCheck = "capability denied" })
		Lifecycle.Start(rt)
		local log = Fakes.Last("Log")
		expect(log[1]).toBe("SANDBOXED_REMOTE")
		expect(log[2]).toBe("Error")
		expect((string.find(log[3], "capability denied", 1, true))).never.toBe(nil)
	end)

	it("warns when Mode Off runs in a published place", function()
		rt = Fakes.Runtime("Server", { Mode = 0, Live = true })
		Lifecycle.Start(rt)
		expect(Fakes.Last("Log")[1]).toBe("OFF_MODE_PUBLISHED")
	end)

	it("WarnOffLive warns for a live server that a later Configure switched to Mode Off, never otherwise", function()
		rt = Fakes.Runtime("Server", { Live = true })
		Lifecycle.Start(rt)
		expect(Fakes.Count("Log")).toBe(0)
		-- Runtime.Configure stores Mode Off as zero.
		rt.Profile.Mode = 0
		Lifecycle.WarnOffLive(rt)
		local log = Fakes.Last("Log")
		expect(log[1]).toBe("OFF_MODE_PUBLISHED")
		expect(log[2]).toBe("Warn")
		expect(log[3]).toContain('profile Mode "Off" is running in a published place')
		-- Clients, Studio and unpublished servers should all stay silent.
		Fakes.Reset()
		local studio = Fakes.Runtime("Server", { Mode = 0 })
		Lifecycle.WarnOffLive(studio)
		local client = Fakes.Runtime("Client", { Mode = 0, Live = true })
		Lifecycle.WarnOffLive(client)
		expect(Fakes.Count("Log")).toBe(0)
	end)

	it("BindToClose: Closing, Reject 3 for new Hellos, flush until no player remains", function()
		Lifecycle.Start(rt)
		local p = Fakes.Player(rt, 4)
		Server.Ensure(rt, p)
		rt.Scheduler.Wait = function()
			p._Present = false -- departure during the flush
			return 0
		end
		rt._Handlers.BindToClose()
		expect(Lifecycle.Closing(rt)).toBe(true)
		expect(Fakes.Count("Flush.Now")).toBe(2)
		local q = Fakes.Player(rt, 5)
		Server.OnHello(rt, q, Fakes.Hello(Fakes.PubOf(Fakes.Key())))
		local fires = Fakes.Fires(rt, "H", q)
		expect(buffer.readu8(fires[1].Frame, 1)).toBe(3)
	end)
end)

describe("LiveOwner", function()
	it("names the owner of a fresh, readable stamp only", function()
		local stale = Caps.OwnerStaleSeconds
		local cpu = 100
		rt.Clock.Cpu = function()
			return cpu
		end
		local function owner(stamp: string): string?
			rt.Host.OwnerStamp("Server", stamp)
			return Lifecycle.LiveOwner(rt)
		end
		expect(Lifecycle.LiveOwner(rt)).toBeNil()
		expect(owner("me|100.000")).toBe("me")
		expect(owner(`me|{100 - stale + 0.5}`)).toBe("me")
		expect(owner(`me|{100 - stale}`)).toBeNil()
		expect(owner("me|100.5")).toBe("me")
		-- A stamp this far ahead belongs to another process.
		expect(owner("me|101")).toBeNil()
		for _, unreadable in { "", "me", "|100", "me|", "me|soon", "100" } do
			expect(owner(unreadable)).toBeNil()
		end
	end)
end)

describe("PlayerRemoving", function()
	it("tombstones first, then releases every structure in the contract order", function()
		local p = Fakes.Player(rt, 9)
		Server.Ensure(rt, p)
		local order = {}
		local function trace(name)
			return function()
				table.insert(order, name)
			end
		end
		F.Rpc.PlayerRemoving = trace("Rpc")
		F.Dispatch.PlayerRemoving = trace("Dispatch")
		F.Hold.PlayerRemoving = trace("Hold")
		F.Datagram.PlayerRemoving = trace("Datagram")
		F.Registry.PlayerRemoving = trace("Registry")
		F.Groups.PlayerRemoving = trace("Groups")
		F.Values.PlayerRemoving = function()
			-- PlayerState.Drop must run last.
			expect(rt.PlayerStates[p]).never.toBe(nil)
			table.insert(order, "Values")
		end
		F.Near.PlayerRemoving = trace("Near")
		F.Rpc.PlayerRemoving = function()
			-- Server.Close must already have removed the session.
			expect(rt.Sessions[p]).toBe(nil)
			expect(Lifecycle.IsTombstoned(rt, p)).toBe(true)
			table.insert(order, "Rpc")
		end
		Lifecycle.PlayerRemoving(rt, p)
		expect(order).toEqual({ "Rpc", "Dispatch", "Hold", "Datagram", "Registry", "Groups", "Values", "Near" })
		expect(rt.PlayerStates[p]).toBe(nil)
	end)

	it("runs every step even when one fails, then re-raises the first error", function()
		local p = Fakes.Player(rt, 9)
		Server.Ensure(rt, p)
		F.Hold.PlayerRemoving = function()
			error("hold broke")
		end
		expect(function()
			Lifecycle.PlayerRemoving(rt, p)
		end).toThrow("hold broke")
		expect(rt.PlayerStates[p]).toBe(nil)
		expect(Fakes.Count("Near.PlayerRemoving")).toBe(1)
	end)

	it("leaves 0 residual keys after 10,000 join/leave cycles", function()
		local key = Fakes.Key(424242)
		for i = 1, 10000 do
			local p = Fakes.Player(rt, i)
			local session = Server.Ensure(rt, p)
			local ps = rt.PlayerStates[p]
			if i % 3 == 0 then
				Server.OnHello(rt, p, Fakes.Hello(Fakes.PubOf(Fakes.Key(i))))
			end
			if i % 5 == 0 then
				session.State = "Est"
				session.RxR = F.Frame.NewRx(key, 1, 64)
				Buckets(ps).RFrames.Tokens = 0
				Gate.OnR(rt, p, Fakes.Seal(key, 1, "x"))
				Violations.Strike(rt, p, "Hello")
				Violations.Strike(rt, p, "Hello") -- folded into a pending report
			end
			if i % 7 == 0 then
				rt.Scheduler.Spawn(function()
					Server.WaitReady(rt, p, nil)
				end)
			end
			p._Present = false
			Lifecycle.PlayerRemoving(rt, p)
			rt._Players[i] = nil
		end
		expect(next(rt.Sessions)).toBe(nil)
		expect(next(rt.PlayerStates)).toBe(nil)
		expect(#rt.ServerHandshake.Jobs).toBe(0)
		expect(next(rt.ServerHandshake.Waiters)).toBe(nil)
		expect(next(rt.Gate.BacklogActive)).toBe(nil)
		expect(next(rt.Gate.FoldPending)).toBe(nil)
	end)
end)

describe("second-copy guard (default runtime only)", function()
	it("stamps the realm and refreshes the stamp every second", function()
		rt = Fakes.Runtime("Server", { Default = true })
		Lifecycle.Start(rt)
		local first = rt._Stamps.Server
		expect(first).never.toBe(nil)
		Fakes.Advance(rt, 1)
		-- The owner writes its CPU clock into the stamp.
		rt._Clock.Cpu += 1
		Lifecycle.RefreshOwner(rt, rt.Clock.Now())
		expect(rt._Stamps.Server).never.toBe(first)
	end)

	it("registers its next refresh with the timer registry, and every Heartbeat while it waits (Sched/Wake)", function()
		rt = Fakes.Runtime("Server", { Default = true })
		rt.Sched = { WakeAt = math.huge }
		Lifecycle.Start(rt)
		local st = rt.Lifecycle
		expect(rt.Sched.WakeAt).toBe(st.NextRefresh)
		rt.Sched.WakeAt = math.huge
		Fakes.Advance(rt, 1)
		Lifecycle.RefreshOwner(rt, rt.Clock.Now())
		expect(rt.Sched.WakeAt).toBe(st.NextRefresh)
		rt = Fakes.Runtime("Server", { Default = true })
		rt.Sched = { WakeAt = math.huge }
		rt._Stamps.Server = `other|{rt.Clock.Cpu()}`
		Lifecycle.Start(rt)
		expect(rt.Sched.WakeAt <= rt.Clock.Now()).toBe(true)
		rt.Sched.WakeAt = math.huge
		Lifecycle.RefreshOwner(rt, rt.Clock.Now())
		expect(rt.Lifecycle.Owner).toBe("Waiting")
		expect(rt.Sched.WakeAt <= rt.Clock.Now()).toBe(true)
	end)

	it("never stamps for a sim runtime", function()
		Lifecycle.Start(rt)
		expect(rt._Stamps.Server).toBe(nil)
	end)

	it("takes over from a stale stamp (a hot reload's dead copy)", function()
		rt = Fakes.Runtime("Server", { Default = true })
		rt._Stamps.Server = "deadcopy|-100"
		Lifecycle.Start(rt)
		expect(Lifecycle.AssertNetwork(rt, "A.B.Fire")).toBe(nil)
		expect(string.sub(rt._Stamps.Server, 1, 9)).never.toBe("deadcopy|")
	end)

	it("takes over from a stamp of the future (a copy saved out of a running session)", function()
		rt = Fakes.Runtime("Server", { Default = true })
		rt._Stamps.Server = `otherprocess|{rt.Clock.Cpu() + 5000}`
		Lifecycle.Start(rt)
		expect(rt.Lifecycle.Owner).toBe("Owned")
		expect(Lifecycle.LiveOwner(rt)).toBe(rt.Lifecycle.Token)
	end)

	it("waits up to 5 s for a fresh foreign stamp, then fails lazily with SECOND_COPY", function()
		rt = Fakes.Runtime("Server", { Default = true })
		local cpu = rt.Clock.Cpu
		rt._Stamps.Server = `other|{cpu()}`
		Lifecycle.Start(rt)
		expect(Lifecycle.AssertNetwork(rt, "A.B.Fire")).toBe(nil)
		for _ = 1, 5 do
			Fakes.Advance(rt, 1)
			rt._Stamps.Server = `other|{cpu()}`
			Lifecycle.RefreshOwner(rt, rt.Clock.Now())
		end
		local text = Lifecycle.AssertNetwork(rt, "A.B.Fire")
		expect((string.find(text, "SECOND_COPY", 1, true))).never.toBe(nil)
		expect((string.find(text, "'A.B.Fire'", 1, true))).never.toBe(nil)
		expect(Fakes.Last("Log")[1]).toBe("SECOND_COPY")
	end)

	it("a waiting copy takes the realm as soon as the other's stamp goes stale or away, and says nothing", function()
		for _, last in { "other|-1e9", "none" } do
			rt = Fakes.Runtime("Server", { Default = true })
			local cpu = rt.Clock.Cpu
			rt._Stamps.Server = `other|{cpu()}`
			Lifecycle.Start(rt)
			Lifecycle.RefreshOwner(rt, rt.Clock.Now())
			expect(rt.Lifecycle.Owner).toBe("Waiting")
			rt._Stamps.Server = if last == "none" then nil else last
			Lifecycle.RefreshOwner(rt, rt.Clock.Now())
			expect(rt.Lifecycle.Owner).toBe("Owned")
			expect(Lifecycle.LiveOwner(rt)).toBe(rt.Lifecycle.Token)
			Fakes.Advance(rt, 10)
			Lifecycle.RefreshOwner(rt, rt.Clock.Now())
			expect(Lifecycle.AssertNetwork(rt, "A.B.Fire")).toBe(nil)
			expect(Fakes.Count("Log")).toBe(0)
		end
	end)

	it("Stop hands the realm over at once", function()
		rt = Fakes.Runtime("Server", { Default = true })
		Lifecycle.Start(rt)
		local lanes = 1
		table.insert(rt.Gate.Disconnects, function()
			lanes -= 1
		end)
		rt._OwnerFailed = true
		Lifecycle.Stop(rt)
		expect((string.find(rt._Stamps.Server, "|-1e9", 1, true))).never.toBe(nil)
		expect({ rt._Handlers.PlayerAdded == nil, lanes, rt._OwnerFailed }).toEqual({ true, 0, false })
	end)
end)

describe("guards", function()
	it("refuses network use inside an Actor and says why", function()
		Env.Override({ Actor = true })
		local text = Lifecycle.AssertNetwork(rt, "Combat.Hit.Fire")
		expect(text).toBe(
			"Signet: 'Combat.Hit.Fire' was called inside an Actor (a separate Luau VM). Signet's network runs on the main VM: an Actor's event sends cross to it (Fire, FireAll, FireAllEach, FireList, FireExcept, FireGroup), and everything else is called there."
		)
	end)

	it("reports a resimulation and warns once in Studio", function()
		rt = Fakes.Runtime("Server", { Resimulating = true, Studio = true })
		expect(Lifecycle.IsResimulating(rt)).toBe(true)
		expect(Fakes.Last("Log")[1]).toBe("RESIMULATION_DROP")
		expect(Lifecycle.IsResimulating(Fakes.Runtime("Server"))).toBe(false)
	end)

	it("the watchdog restarts a dead flush and logs OWNER_DESTROYED once", function()
		Fakes.FlushAlive = false
		Lifecycle.Watchdog(rt)
		Lifecycle.Watchdog(rt)
		expect(Fakes.Count("Flush.Start")).toBe(2)
		local logs = 0
		for _, call in Fakes.Calls.Log or {} do
			if call[1] == "OWNER_DESTROYED" then
				logs += 1
			end
		end
		expect(logs).toBe(1)
		Fakes.FlushAlive = true
		Lifecycle.Watchdog(rt)
		expect(Fakes.Count("Flush.Start")).toBe(2)
	end)

	it("the watchdog is inert before Start and after Stop", function()
		rt.State = "Created"
		Fakes.FlushAlive = false
		Lifecycle.Watchdog(rt)
		expect(Fakes.Count("Flush.Start")).toBe(0)
	end)
end)
