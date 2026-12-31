--!nonstrict
-- Audit reports client-reachable members and recognises when a handler takes
-- responsibility for validation.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local jest = JestGlobals.jest

local Signet = ReplicatedStorage.Packages.Signet
local auditRequires = 0
jest.mock(Signet.Debug.Audit, function()
	auditRequires += 1
	return jest.requireActual(Signet.Debug.Audit)
end)

local Harness = require(script.Parent.Parent.Integration.Harness)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local memberText = require(script.Parent.Parent.Parent.Helpers.MemberText)

local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach
local Net = Harness.Net
local Internal = Harness.Internal
local Env = Internal.Env
local Canon = Internal.Canon
local t = Net.T

-- Studio makes PlaceId read-only, so only Lune can simulate a published place here.
local function publish(placeId: number)
	local dataModel: any = game
	dataModel.PlaceId = placeId
end

local track = Harness.Tracker()
afterEach(function()
	track.Cleanup()
	Env.Override(nil)
	if TestHost.IsLune then
		publish(0)
	end
	TestHost.SetEcho(true)
end)

local function accept()
	return true
end

-- Attach handlers to every other reachable member so the audit
-- can isolate each finding.
local function plant(name: string, validated: boolean?)
	-- The t.String() constructor also logs DEFINE_DEFAULT_MAX in Studio.
	TestHost.SetEcho(false)
	local bundle = Net.Define(name, {
		Drop = Net.ToServer({ slot = t.U8 }, if validated then { Validated = "Handler" } else nil),
		Equip = Net.ToServer({ tool = t.Instance.Tool }),
		Buy = Net.Call({ item = t.U16 }, t.Bool, { RateLimit = "Economy" }),
		Note = Net.ToServer({ text = t.String() }),
		Blob = Net.ToServer({ data = t.Unknown(64) }, { AllowUnknown = true }),
		Ping = Net.ToServer({ at = t.U32 }),
		Move = Net.ToServer({ to = t.Vector3(), run = t.Bool }),
		Claim = Net.Call({ id = t.U16 }, t.Bool, { RateLimit = "Economy", Idempotent = true }),
		Score = Net.ToClient(t.U32),
	})
	TestHost.SetEcho(true)
	return bundle
end

local function serve(sim, guardDrop: boolean?)
	local server = sim.Server
	for _, key in { "Drop", "Equip", "Note", "Blob", "Move" } do
		server[key].On(function() end)
	end
	for _, key in { "Equip", "Note", "Blob", "Ping", "Move", "Buy", "Claim" } do
		server[key].Guard(accept)
	end
	if guardDrop then
		server.Drop.Guard(accept)
	end
	server.Buy.Handle(function()
		return true
	end)
	server.Claim.Handle(function()
		return true
	end)
end

local function brief(findings)
	local out = {}
	for _, finding in findings do
		table.insert(out, { finding.Member, finding.Kind, finding.Field or "" })
	end
	return out
end

local function planted(name: string)
	return {
		{ `{name}.Blob`, "AllowUnknown", "" },
		{ `{name}.Buy`, "EconomyNotIdempotent", "" },
		{ `{name}.Drop`, "NoGuard", "" },
		{ `{name}.Equip`, "OpenInstance", "tool" },
		{ `{name}.Note`, "DefaultMax", "text" },
		{ `{name}.Ping`, "NoListener", "" },
	}
end

local Plain = plant("AuditPlanted")
local Checked = plant("AuditValidated", true)

describe("outside Studio and on clients (first: nothing may have loaded Debug/Audit yet)", function()
	it("returns {} and never requires Debug/Audit when the host is not Studio", function()
		local sim = track.Loopback(Plain, { Players = 1 })
		serve(sim)
		local server = Harness.Server(sim)
		-- Runtime.New copies Host.IsStudio on a live server.
		server.Studio = false
		expect(sim.ServerNet.Debug.Audit()).toEqual({})
		server.Studio = true
		Env.Override({ Studio = false })
		expect(Net.Debug.Audit()).toEqual({})
		expect(auditRequires).toBe(0)
	end)

	it("gives a client {} without loading it, in Studio too", function()
		local sim = track.Loopback(Plain, { Players = 1 })
		local client = sim.ClientNet(sim.Players[1])
		expect(client.Debug.Audit()).toEqual({})
		Env.Override({ Studio = true, Realm = "Client" })
		expect(Net.Debug.Audit()).toEqual({})
		expect(auditRequires).toBe(0)
	end)
end)

describe("findings on a server in Studio", function()
	it("returns exactly the six planted problems, never the three clean members", function()
		local sim = track.Loopback(Plain, { Players = 1 })
		serve(sim)
		local findings = sim.ServerNet.Debug.Audit()
		expect(auditRequires).toBe(1)
		expect(brief(findings)).toEqual(planted("AuditPlanted"))
		local Audit = require(Signet.Debug.Audit)
		for _, finding in findings do
			expect(finding.Rule).toBe(Audit.Rules[finding.Kind])
			expect(finding.Fix).toBe(Audit.Fixes[finding.Kind])
			expect((string.find(finding.Rule, ".md#", 1, true))).never.toBeNil()
			expect(#finding.Fix > 40).toBe(true)
		end
		-- Callers can keep or change the list, so each audit must return a fresh one.
		expect(sim.ServerNet.Debug.Audit()).never.toBe(findings)
	end)

	it('drops NoGuard for a member declared Validated = "Handler", and nothing else', function()
		local sim = track.Loopback(Checked, { Players = 1 })
		serve(sim)
		local expected = planted("AuditValidated")
		table.remove(expected, 3)
		expect(brief(sim.ServerNet.Debug.Audit())).toEqual(expected)
	end)

	it("sees a Guard attached after start on the next call, and its removal", function()
		local sim = track.Loopback(Plain, { Players = 1 })
		serve(sim)
		local function dropGuarded()
			for _, finding in sim.ServerNet.Debug.Audit() do
				if finding.Member == "AuditPlanted.Drop" and finding.Kind == "NoGuard" then
					return false
				end
			end
			return true
		end
		sim.Step(2)
		expect(dropGuarded()).toBe(false)
		local connection = sim.Server.Drop.Guard(accept)
		expect(dropGuarded()).toBe(true)
		connection:Disconnect()
		expect(dropGuarded()).toBe(false)
		sim.Server.Ping.On(function() end)
		for _, finding in sim.ServerNet.Debug.Audit() do
			expect(finding.Kind).never.toBe("NoListener")
		end
	end)

	it('keeps NoGuard under a Net.Use hook that only watches (Validated = "Middleware" says one checks)', function()
		TestHost.SetEcho(false)
		local bundle = Net.Define("AuditUse", {
			GiveCash = Net.ToServer({ amount = t.U32 }),
			Teleport = Net.ToServer({ to = t.Vector3() }),
			Aim = Net.ToServer({ at = t.Vector3() }, { Validated = "Middleware" }),
		})
		TestHost.SetEcho(true)
		local sim = track.Loopback(bundle, { Players = 1 })
		for _, key in { "GiveCash", "Teleport", "Aim" } do
			sim.Server[key].On(function() end)
		end
		local expected = { { "AuditUse.GiveCash", "NoGuard", "" }, { "AuditUse.Teleport", "NoGuard", "" } }
		expect(brief(sim.ServerNet.Debug.Audit())).toEqual(expected)
		-- The analytics middleware in concepts.md sees every record but never vetoes
		-- one. Its presence says nothing about validation.
		sim.ServerNet.Use({ Name = "analytics", Inbound = function() end })
		sim.ServerNet.Use({ Name = "Log", Outbound = accept })
		local findings = sim.ServerNet.Debug.Audit()
		expect(brief(findings)).toEqual(expected)
		expect(findings[1].Fix).toContain('or "Middleware" (an inbound Net.Use hook')
		local Audit = require(Signet.Debug.Audit)
		expect(Audit.Summary(findings)).toContain("ATTACK_SURFACE: 2 findings (AuditUse.GiveCash NoGuard, ")
	end)

	it("asks no Guard of a member that carries only tickets (Signet checks those itself)", function()
		local bundle = Net.Define("AuditTickets", {
			-- The chest example in security.md requires only a ticket.
			Open = Net.ToServer({ ticket = t.Ticket("OpenChest") }),
			Bare = Net.ToServer(t.Ticket("OpenChest")),
			-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
			Pair = Net.ToServerArgs(function(a: string, b: string) end)(t.Ticket("A"), t.Ticket("B")),
			-- The game still has to check the count and decide what
			-- a missing ticket means.
			Take = Net.ToServer({ ticket = t.Ticket("OpenChest"), count = t.U8 }),
			Maybe = Net.ToServer({ ticket = t.Optional(t.Ticket("OpenChest")) }),
		})
		local sim = track.Loopback(bundle, { Players = 1 })
		for _, key in { "Open", "Bare", "Pair", "Take", "Maybe" } do
			sim.Server[key].On(function() end)
		end
		expect(brief(sim.ServerNet.Debug.Audit())).toEqual({
			{ "AuditTickets.Maybe", "NoGuard", "" },
			{ "AuditTickets.Take", "NoGuard", "" },
		})
	end)

	it("counts a pending Wait and a Net.Iter queue as reading a member (no NoListener)", function()
		local function unread(sim): { string }
			local out = {}
			for _, finding in sim.ServerNet.Debug.Audit() do
				if finding.Kind == "NoListener" then
					table.insert(out, finding.Member)
				end
			end
			return out
		end
		local waited = track.Loopback(Plain, { Players = 1 })
		serve(waited)
		expect(unread(waited)).toEqual({ "AuditPlanted.Ping" })
		local waiter = task.spawn(waited.Server.Ping.Wait)
		expect(unread(waited)).toEqual({})
		task.cancel(waiter)
		local polled = track.Loopback(Plain, { Players = 1 })
		serve(polled)
		expect(unread(polled)).toEqual({ "AuditPlanted.Ping" })
		Net.Iter(polled.Server.Ping)
		expect(unread(polled)).toEqual({})
	end)

	it("skips decoys, flags a client-sent t.Handle, and names fields of tuples and of a CallClient response", function()
		TestHost.SetEcho(false)
		local bundle = Net.Define("AuditFields", {
			-- selene: allow(unused_variable) -- the signature names the tuple arguments; its body never runs
			Aim = Net.ToServerArgs(function(target: Instance, power: number) end)(t.AnyInstance, t.U8),
			Pick = Net.CallClient(t.U8, {
				part = t.Ref(t.Instance.Part),
				mine = t.Ref(t.Instance.Tool, { Owner = "Self" }),
			}),
			Grab = Net.ToServer({
				spot = t.Ref(t.Instance.Part, { Within = game:GetService("Workspace") }),
				counts = { t.U8 },
			}),
			-- A client can name any Model with an InstanceHandle, including another
			-- player's character.
			Use = Net.ToServer({ target = t.Handle(t.Instance.Model) }),
			GiveCash = Net.ToServer({ amount = t.U32 }),
		})
		TestHost.SetEcho(true)
		local sim = track.Loopback(bundle, { Players = 1 })
		sim.Server.Aim.On(function() end)
		for _, key in { "Grab", "Use" } do
			sim.Server[key].On(function() end)
			sim.Server[key].Guard(accept)
		end
		sim.ServerNet.Server.MarkDecoy("AuditFields.GiveCash")
		expect(brief(sim.ServerNet.Debug.Audit())).toEqual({
			{ "AuditFields.Aim", "NoGuard", "" },
			{ "AuditFields.Aim", "OpenInstance", "[1]" },
			{ "AuditFields.Grab", "DefaultMax", "counts" },
			{ "AuditFields.Pick", "OpenInstance", "part" },
			{ "AuditFields.Use", "OpenInstance", "target" },
		})
	end)
end)

describe("configuration in a published place", function()
	it("reports Policy Report and Mode Off, only for the default runtime of a published place", function()
		local sim = track.Loopback(Plain, {
			Players = 1,
			Mode = "Off",
			Config = { Server = { Policy = "Report" } },
		})
		serve(sim, true)
		local Audit = require(Signet.Debug.Audit)
		local server = Harness.Server(sim)
		expect(brief(Audit.Run(server, true))).toEqual({
			{ "AuditPlanted.Blob", "AllowUnknown", "" },
			{ "AuditPlanted.Buy", "EconomyNotIdempotent", "" },
			{ "AuditPlanted.Equip", "OpenInstance", "tool" },
			{ "AuditPlanted.Note", "DefaultMax", "text" },
			{ "AuditPlanted.Ping", "NoListener", "" },
			{ "Config.Profile.Mode", "ModeOff", "" },
			{ "Config.Server.Policy", "PolicyReport", "" },
		})
		expect(#Audit.Run(server, false)).toBe(5)
		expect(#sim.ServerNet.Debug.Audit()).toBe(5)
		if TestHost.IsLune then
			-- Only the Lune host allows the fixture to set PlaceId.
			publish(4242)
			expect(#sim.ServerNet.Debug.Audit()).toBe(5)
			server.Default = true
			local ok, findings = pcall(Audit.Run, server)
			server.Default = false
			expect(ok).toBe(true)
			expect(#findings).toBe(7)
		end
	end)
end)

describe("the ATTACK_SURFACE line", function()
	it("summarises the findings in one line", function()
		local Audit = require(Signet.Debug.Audit)
		local sim = track.Loopback(Plain, { Players = 1 })
		serve(sim)
		expect(Audit.Summary(sim.ServerNet.Debug.Audit())).toBe(
			"ATTACK_SURFACE: 6 findings (AuditPlanted.Blob AllowUnknown, AuditPlanted.Buy EconomyNotIdempotent, AuditPlanted.Drop NoGuard, AuditPlanted.Equip.tool OpenInstance, AuditPlanted.Note.text DefaultMax, AuditPlanted.Ping NoListener). Net.Debug.Audit() lists each with its fix (security.md#audit-the-attack-surface)"
		)
		local many = table.clone(sim.ServerNet.Debug.Audit())
		table.insert(many, { Member = "X.Y", Kind = "NoGuard", Rule = "", Fix = "" })
		expect(Audit.Summary(many)).toContain("ATTACK_SURFACE: 7 findings (")
		expect(Audit.Summary(many)).toContain("AuditPlanted.Ping NoListener, and 1 more).")
		expect(Audit.Summary({})).toContain("ATTACK_SURFACE: no findings")
	end)

	it("logs once, a second after the first player's handshake, with the findings at that time", function()
		local Audit = require(Signet.Debug.Audit)
		local sim = track.Loopback(Plain, { Players = 0 })
		serve(sim)
		local logs = Harness.Logs()
		TestHost.SetEcho(false)
		Audit.Arm(Harness.Server(sim))
		sim.Run(2)
		expect(#logs.Find("ATTACK_SURFACE")).toBe(0)
		sim.AddPlayer()
		expect(#logs.Find("ATTACK_SURFACE")).toBe(0)
		-- The game's OnReady callback can attach the Guard within the first second.
		sim.Server.Drop.Guard(accept)
		sim.Run(Audit.ArmDelay + 0.1)
		sim.AddPlayer()
		sim.Run(Audit.ArmDelay + 0.5)
		logs.Stop()
		local lines = logs.Find("ATTACK_SURFACE")
		expect(#lines).toBe(1)
		expect(lines[1].Level).toBe("Warn")
		expect(lines[1].Message).toBe("Signet: " .. Audit.Summary(sim.ServerNet.Debug.Audit()))
		expect(lines[1].Message).toContain("ATTACK_SURFACE: 5 findings (")
	end)

	it("says so at Info level when there is nothing to report", function()
		local Audit = require(Signet.Debug.Audit)
		local bundle = Net.Define("AuditClean", { Score = Net.ToClient(t.U32), Ready = Net.ToServer(t.None) })
		local sim = track.Loopback(bundle, { Players = 0 })
		sim.Server.Ready.On(function() end)
		local logs = Harness.Logs()
		TestHost.SetEcho(false)
		Audit.Arm(Harness.Server(sim))
		sim.AddPlayer()
		sim.Run(Audit.ArmDelay + 0.1)
		logs.Stop()
		local lines = logs.Find("ATTACK_SURFACE")
		expect(#lines).toBe(1)
		expect(lines[1].Level).toBe("Info")
		expect(lines[1].Message).toBe("Signet: " .. Audit.Summary({}))
	end)
end)

describe("Validated", function()
	it("leaves the member and define hashes and the lock text unchanged", function()
		local plain = Internal.BundleRecord(Plain)
		local checked = Internal.BundleRecord(Checked)
		local a, b = plain.ByPath.Drop, checked.ByPath.Drop
		expect(a.Options.Validated).toBeNil()
		expect(b.Options.Validated).toBe("Handler")
		expect(b.Hash0).toBe(a.Hash0)
		expect(b.Hash1).toBe(a.Hash1)
		expect(memberText(b)).toBe(memberText(a))
		local h0, h1 = Canon.DefineHash("Same", plain.Members)
		local k0, k1 = Canon.DefineHash("Same", checked.Members)
		expect(Canon.Hex(k0, k1)).toBe(Canon.Hex(h0, h1))
	end)
end)

describe("signet check agrees", function()
	-- Check.Security sees only the definitions. For findings it can detect, the members
	-- and fields must agree with the runtime audit.
	local Check = require(script.Parent.Parent.Tooling.Cli.Check)
	local CODE = {
		OpenInstance = "SECURITY_OPEN_INSTANCE",
		EconomyNotIdempotent = "SECURITY_ECONOMY_NOT_IDEMPOTENT",
		AllowUnknown = "SECURITY_ALLOW_UNKNOWN",
		AllowCustom = "SECURITY_ALLOW_CUSTOM",
		DefaultMax = "SECURITY_DEFAULT_MAX",
	}

	it("reports exactly the audit's static kinds of the same define", function()
		local sim = track.Loopback(Plain, { Players = 1 })
		serve(sim)
		local fromAudit = {}
		for _, finding in sim.ServerNet.Debug.Audit() do
			local code = CODE[finding.Kind]
			if code ~= nil then
				table.insert(fromAudit, `{code} {finding.Member} {finding.Field or "-"}`)
			end
		end
		local fromCheck = {}
		for _, item in Check.Security({ Internal.BundleRecord(Plain) }) do
			table.insert(fromCheck, `{item.Code} {item.Define}.{item.Path} {item.Field or "-"}`)
		end
		table.sort(fromAudit)
		table.sort(fromCheck)
		expect(#fromAudit).toBe(4)
		expect(fromCheck).toEqual(fromAudit)
	end)
end)
