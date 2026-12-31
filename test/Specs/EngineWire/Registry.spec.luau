--!nonstrict
-- Check how the registry assigns and looks up hot and cold ids across define blocks.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Fixtures = require(script.Parent.Fixtures)

local Signet = Fixtures.Signet
local Const = require(Signet.Core.Const)
local Registry = require(Signet.Schema.Registry)
local KeySchedule = require(Signet.Security.KeySchedule)
local Log = require(Signet.Features.Log)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect
local afterEach = JestGlobals.afterEach

local function lookup(rt, dir: string, id: number)
	return Registry.IdMap(rt, dir)[id]
end

local restores = {}
afterEach(function()
	for i = #restores, 1, -1 do
		restores[i]()
	end
	table.clear(restores)
end)

-- Make tags deterministic by putting the counter in the first byte of the manifest key
-- and hashing the key with the hash words.
local function fakeKeySchedule(collideAtCtr0: boolean?)
	table.insert(
		restores,
		Fixtures.Patch(KeySchedule, "Manifest", function(_kernels, master, ctr)
			local k = buffer.create(32)
			buffer.writeu8(k, 0, ctr)
			buffer.writeu8(k, 1, buffer.readu8(master, 0))
			return k
		end)
	)
	table.insert(
		restores,
		Fixtures.Patch(KeySchedule, "NameTag", function(_kernels, k, n0, n1)
			if collideAtCtr0 and buffer.readu8(k, 0) == 0 then
				return 42
			end
			return Fixtures.Hash(`{buffer.readu8(k, 0)}/{buffer.readu8(k, 1)}/{n0}/{n1}`)
		end)
	)
	table.insert(
		restores,
		Fixtures.Patch(KeySchedule, "DefineTag", function(_kernels, k, h0, h1)
			local key = `{buffer.readu8(k, 0)}/{buffer.readu8(k, 1)}`
			return Fixtures.Hash(key .. "/a/" .. h0), Fixtures.Hash(key .. "/b/" .. h1)
		end)
	)
end

local function server()
	local rt = Fixtures.Runtime("Server")
	Registry.Init(rt)
	return rt
end

local function client()
	local rt = Fixtures.Runtime("Client")
	Registry.Init(rt)
	return rt
end

local COMBAT = {
	{ Path = "Aim", Kind = "ToServer", Hot = true },
	{ Path = "Move", Kind = "ToServer", Hot = true },
	{ Path = "Hit", Kind = "ToServer" },
	{ Path = "Buy", Kind = "Call" },
	{ Path = "Chat", Kind = "Duplex" },
	{ Path = "Snap", Kind = "ToClient", Hot = true },
	{ Path = "Score", Kind = "Value" },
}

local function register(rt, name, members, options)
	local ds = Fixtures.Define(rt, Fixtures.Record(name, members, options))
	if rt.Realm == "Server" then
		Registry.Allocate(rt, ds)
	end
	return ds
end

-- Give every member both directions and leave Hot unset.
local function plain(count, prefix)
	local members = {}
	for i = 1, count do
		members[i] = { Path = string.format("%s%03d", prefix or "P", i), Kind = "Duplex" }
	end
	return members
end

-- Fill automatic hot ids 1 to 95 in both directions. The reserve takes the rest of the
-- 127 hot ids.
local function fillAutoHot(rt)
	local filler = register(rt, "Filler", plain(127 - Const.Ids.HotReserve))
	expect(filler.C2SHotBase).toBe(1)
	expect(filler.C2SColdBase).toBe(0)
end

describe("Registry.Allocate", function()
	it("gives a define that fits below the reserve one hot block for every member, calls and values too", function()
		local rt = server()
		local ds = register(rt, "Combat", COMBAT)
		expect(ds.C2SHotBase).toBe(1)
		expect(ds.C2SColdBase).toBe(0)
		expect(ds.S2CHotBase).toBe(1)
		expect(ds.S2CColdBase).toBe(0)
		-- In C2S order the hot members Aim and Move precede Buy, Chat and Hit.
		expect(Fixtures.MemberState(ds, "Aim").GlobalC2S).toBe(1)
		expect(Fixtures.MemberState(ds, "Move").GlobalC2S).toBe(2)
		expect(Fixtures.MemberState(ds, "Buy").GlobalC2S).toBe(3)
		expect(Fixtures.MemberState(ds, "Chat").GlobalC2S).toBe(4)
		expect(Fixtures.MemberState(ds, "Hit").GlobalC2S).toBe(5)
		-- In S2C order the hot member Snap precedes Chat and Score.
		expect(Fixtures.MemberState(ds, "Snap").GlobalS2C).toBe(1)
		expect(Fixtures.MemberState(ds, "Chat").GlobalS2C).toBe(2)
		expect(Fixtures.MemberState(ds, "Score").GlobalS2C).toBe(3)
		expect(Fixtures.MemberState(ds, "Hit").GlobalS2C).toBeNil()
	end)

	it("gives hot members a hot block and the rest a cold block once the define no longer fits", function()
		local rt = server()
		fillAutoHot(rt)
		local ds = register(rt, "Combat", COMBAT)
		expect(ds.C2SHotBase).toBe(96)
		expect(ds.C2SColdBase).toBe(128)
		expect(ds.S2CHotBase).toBe(96)
		expect(ds.S2CColdBase).toBe(128)
		expect(Fixtures.MemberState(ds, "Aim").GlobalC2S).toBe(96)
		expect(Fixtures.MemberState(ds, "Move").GlobalC2S).toBe(97)
		expect(Fixtures.MemberState(ds, "Buy").GlobalC2S).toBe(128)
		expect(Fixtures.MemberState(ds, "Chat").GlobalC2S).toBe(129)
		expect(Fixtures.MemberState(ds, "Hit").GlobalC2S).toBe(130)
		expect(Fixtures.MemberState(ds, "Snap").GlobalS2C).toBe(96)
		expect(Fixtures.MemberState(ds, "Chat").GlobalS2C).toBe(128)
		expect(Fixtures.MemberState(ds, "Score").GlobalS2C).toBe(129)
	end)

	it("stops automatic hot ids at the reserve and keeps the reserve for declared hot members", function()
		local rt = server()
		register(rt, "Filler", plain(94))
		-- The hot reserve starts at 96, so only the first member fits before it.
		local two = register(rt, "Two", plain(2))
		expect(two.C2SHotBase).toBe(95)
		expect(two.C2SColdBase).toBe(128)
		expect(Fixtures.MemberState(two, "P001").GlobalC2S).toBe(95)
		expect(Fixtures.MemberState(two, "P002").GlobalC2S).toBe(128)
		-- With no automatic hot ids left, the next member needs a cold id.
		local one = register(rt, "One", plain(1))
		expect(one.C2SHotBase).toBe(0)
		expect(one.C2SColdBase).toBe(129)
		-- Only declared hot members can use the reserve. The rest of the define stays
		-- cold.
		local mixed = register(rt, "Mixed", {
			{ Path = "Aim", Kind = "ToServer", Hot = true },
			{ Path = "Hit", Kind = "ToServer" },
		})
		expect(mixed.C2SHotBase).toBe(96)
		expect(mixed.C2SColdBase).toBe(130)
		expect(Fixtures.MemberState(mixed, "Aim").GlobalC2S).toBe(96)
		expect(Fixtures.MemberState(mixed, "Hit").GlobalC2S).toBe(130)
		local allHot = register(rt, "AllHot", {
			{ Path = "X", Kind = "ToServer", Hot = true },
			{ Path = "Y", Kind = "ToServer", Hot = true },
		})
		expect(allHot.C2SHotBase).toBe(97)
		expect(allHot.C2SColdBase).toBe(0)
		expect(Fixtures.MemberState(allHot, "Y").GlobalC2S).toBe(98)
	end)

	it("gives a define over the automatic pool the hot ids left: declared hot first, then the rest in order", function()
		local rt = server()
		register(rt, "Bench", plain(6))
		-- Ids 7 through 95 cover the first 89 of 100 members. The last 11 need cold
		-- ids.
		local many = register(rt, "Many", plain(100, "E"))
		expect(many.C2SHotBase).toBe(7)
		expect(many.C2SColdBase).toBe(128)
		expect(Fixtures.MemberState(many, "E001").GlobalC2S).toBe(7)
		expect(Fixtures.MemberState(many, "E089").GlobalC2S).toBe(95)
		expect(Fixtures.MemberState(many, "E090").GlobalC2S).toBe(128)
		expect(Fixtures.MemberState(many, "E100").GlobalS2C).toBe(138)
		-- The automatic allocation leaves id 96 available for a declared hot member.
		local hot = register(rt, "Hot", { { Path = "X", Kind = "ToServer", Hot = true } })
		expect(hot.C2SHotBase).toBe(96)
		-- Allocate declared hot members first, then fill the remaining ids through 95
		-- in order.
		local rt2 = server()
		register(rt2, "Bench", plain(90))
		local members = plain(10, "M")
		members[10].Hot = true
		local mixed = register(rt2, "Mixed", members)
		expect(mixed.C2SHotBase).toBe(91)
		expect(mixed.C2SColdBase).toBe(128)
		expect(Fixtures.MemberState(mixed, "M010").GlobalC2S).toBe(91)
		expect(Fixtures.MemberState(mixed, "M001").GlobalC2S).toBe(92)
		expect(Fixtures.MemberState(mixed, "M004").GlobalC2S).toBe(95)
		expect(Fixtures.MemberState(mixed, "M005").GlobalC2S).toBe(128)
		-- Only declared hot members can continue past 95 into the reserve.
		local rt3 = server()
		register(rt3, "Bench", plain(94))
		local late = plain(5, "L")
		late[1].Hot, late[2].Hot, late[3].Hot = true, true, true
		local split = register(rt3, "Late", late)
		expect(split.C2SHotBase).toBe(95)
		expect(Fixtures.MemberState(split, "L003").GlobalC2S).toBe(97)
		expect(Fixtures.MemberState(split, "L004").GlobalC2S).toBe(128)
	end)

	it("allocates first come, first served and never moves earlier blocks", function()
		local rt = server()
		local a = register(rt, "A", COMBAT)
		local b = register(rt, "B", COMBAT)
		expect(b.C2SHotBase).toBe(6)
		expect(b.C2SColdBase).toBe(0)
		expect(b.S2CHotBase).toBe(4)
		expect(b.S2CColdBase).toBe(0)
		expect(a.C2SHotBase).toBe(1)
		local c = register(rt, "C", { { Path = "OnlyIn", Kind = "ToServer" } })
		expect(c.C2SHotBase).toBe(11)
		expect(c.C2SColdBase).toBe(0)
		expect(c.S2CHotBase).toBe(0)
		expect(c.S2CColdBase).toBe(0)
	end)

	it("IdMap resolves every allocated id to its MemberState, per direction", function()
		local rt = server()
		local ds = register(rt, "Combat", COMBAT)
		for _, ms in ds.Members do
			if ms.GlobalC2S then
				expect(lookup(rt, "C2S", ms.GlobalC2S)).toBe(ms)
			end
			if ms.GlobalS2C then
				expect(lookup(rt, "S2C", ms.GlobalS2C)).toBe(ms)
			end
		end
		expect(lookup(rt, "C2S", 6)).toBeNil()
		expect(lookup(rt, "S2C", 4)).toBeNil()
		expect(lookup(rt, "C2S", 128)).toBeNil()
		expect(lookup(rt, "C2S", 0)).toBeNil()
		expect(lookup(rt, "C2S", 99999)).toBeNil()
	end)

	it("puts hot members at the start of the cold block once the hot pool is exhausted", function()
		local rt = server()
		local many = {}
		for i = 1, 126 do
			table.insert(many, { Path = string.format("H%03d", i), Kind = "ToServer", Hot = true })
		end
		register(rt, "Big", many)
		local ds = register(rt, "Late", {
			{ Path = "X", Kind = "ToServer", Hot = true },
			{ Path = "Y", Kind = "ToServer", Hot = true },
			{ Path = "Z", Kind = "ToServer" },
		})
		expect(ds.C2SHotBase).toBe(0)
		expect(ds.C2SColdBase).toBe(128)
		expect(Fixtures.MemberState(ds, "X").GlobalC2S).toBe(128)
		expect(Fixtures.MemberState(ds, "Y").GlobalC2S).toBe(129)
		expect(Fixtures.MemberState(ds, "Z").GlobalC2S).toBe(130)
		local one = register(rt, "One", { { Path = "Q", Kind = "ToServer", Hot = true } })
		expect(one.C2SHotBase).toBe(127)
	end)

	it("warns HOT_POOL_EXHAUSTED once in Studio", function()
		local logged = {}
		table.insert(
			restores,
			Fixtures.Patch(Log, "Once", function(_rt, key, code, level, message)
				table.insert(logged, { key, code, level, message })
			end)
		)
		local rt = server()
		rt.Studio = true
		local many = {}
		for i = 1, 127 do
			table.insert(many, { Path = string.format("H%03d", i), Kind = "ToServer", Hot = true })
		end
		register(rt, "Big", many)
		expect(#logged).toBe(0)
		register(rt, "Shop", { { Path = "X", Kind = "ToServer", Hot = true } })
		expect(#logged).toBe(1)
		expect(logged[1][2]).toBe("HOT_POOL_EXHAUSTED")
		expect(logged[1][4]).toMatch("^Signet: hot pool exhausted: Shop costs 2 B ids")
	end)

	it("makes running out of cold ids a definition error", function()
		local rt = server()
		-- A define that fits below the reserve leaves all cold ids available.
		local small = register(rt, "Small", { { Path = "X", Kind = "ToServer" } })
		expect(small.C2SHotBase).toBe(1)
		local members = {}
		for i = 1, 16256 + 94 do
			members[i] = { Path = string.format("E%05d", i), Kind = "ToServer" }
		end
		local ds = register(rt, "Huge", members)
		expect(ds.C2SHotBase).toBe(2)
		expect(ds.C2SColdBase).toBe(128)
		expect(Fixtures.MemberState(ds, "E00094").GlobalC2S).toBe(95)
		expect(Fixtures.MemberState(ds, "E16350").GlobalC2S).toBe(16383)
		-- Use one more member than the automatic pool holds so either direction needs a
		-- cold id.
		local over = {}
		for i = 1, 127 - Const.Ids.HotReserve + 1 do
			over[i] = { Path = string.format("X%03d", i), Kind = "ToServer" }
		end
		expect(function()
			register(rt, "OneMore", over)
		end).toThrow("Signet: OneMore: out of C2S wire ids")
		-- Exhausting C2S ids must leave the S2C pool intact.
		for _, member in over do
			member.Kind = "ToClient"
		end
		local s2c = register(rt, "Down", over)
		expect(s2c.S2CHotBase).toBe(1)
		expect(s2c.S2CColdBase).toBe(128)
	end)

	it("keeps ids across a hot reload with the same shape, and retires them when the shape changes", function()
		local rt = server()
		local ds = register(rt, "Combat", COMBAT)
		local hitBefore = Fixtures.MemberState(ds, "Hit")
		-- Rebinding the same name and shape must preserve both blocks.
		local again = Fixtures.Define(rt, Fixtures.Record("Combat", COMBAT))
		Registry.Allocate(rt, again)
		expect(again.C2SHotBase).toBe(1)
		local hitAfter = Fixtures.MemberState(again, "Hit")
		expect(lookup(rt, "C2S", 5)).toBe(hitAfter)
		expect(hitAfter).never.toBe(hitBefore)
		local grown = table.clone(COMBAT)
		table.insert(grown, { Path = "Zap", Kind = "ToServer" })
		local reshaped = Fixtures.Define(rt, Fixtures.Record("Combat", grown))
		Registry.Allocate(rt, reshaped)
		expect(reshaped.C2SHotBase).toBe(6)
		expect(reshaped.C2SColdBase).toBe(0)
		expect(lookup(rt, "C2S", 5)).toBeNil()
		expect(lookup(rt, "C2S", 1)).toBeNil()
		expect(lookup(rt, "C2S", 11)).toBe(Fixtures.MemberState(reshaped, "Zap"))
	end)

	it("retires split blocks on a reshaping hot reload too", function()
		local rt = server()
		fillAutoHot(rt)
		register(rt, "Combat", COMBAT)
		local grown = table.clone(COMBAT)
		table.insert(grown, { Path = "Zap", Kind = "ToServer" })
		local reshaped = Fixtures.Define(rt, Fixtures.Record("Combat", grown))
		Registry.Allocate(rt, reshaped)
		expect(reshaped.C2SHotBase).toBe(98)
		expect(reshaped.C2SColdBase).toBe(131)
		expect(lookup(rt, "C2S", 96)).toBeNil()
		expect(lookup(rt, "C2S", 130)).toBeNil()
		expect(lookup(rt, "C2S", 134)).toBe(Fixtures.MemberState(reshaped, "Zap"))
	end)
end)

describe("visibility and grants", function()
	it("shows Everyone defines to all and Granted defines only to granted players", function()
		local rt = server()
		local pub = register(rt, "Pub", COMBAT)
		local admin = register(rt, "Admin", COMBAT, { Audience = "Granted" })
		local alice, bob = {}, {}
		expect(Registry.Visible(rt, alice, pub)).toBe(true)
		expect(Registry.Visible(rt, alice, admin)).toBe(false)
		local ds, newly = Registry.Grant(rt, alice, "Admin")
		expect(ds).toBe(admin)
		expect(newly).toBe(true)
		expect(Registry.Visible(rt, alice, admin)).toBe(true)
		expect(Registry.Visible(rt, bob, admin)).toBe(false)
		ds, newly = Registry.Grant(rt, alice, "Admin")
		expect(newly).toBe(false)
		ds, newly = Registry.Grant(rt, alice, "Pub")
		expect(ds).toBe(pub)
		expect(newly).toBe(false)
	end)

	it("keeps grants by NAME before the define is registered", function()
		local rt = server()
		local alice = {}
		local ds, newly = Registry.Grant(rt, alice, "Later")
		expect(ds).toBeNil()
		expect(newly).toBe(false)
		local later = register(rt, "Later", COMBAT, { Audience = "Granted" })
		expect(Registry.Visible(rt, alice, later)).toBe(true)
	end)

	it("Revoke reports whether the define was visible, and PlayerRemoving drops every grant", function()
		local rt = server()
		local admin = register(rt, "Admin", COMBAT, { Audience = "Granted" })
		local pub = register(rt, "Pub", COMBAT)
		local alice = {}
		Registry.Grant(rt, alice, "Admin")
		local ds, was = Registry.Revoke(rt, alice, "Admin")
		expect(ds).toBe(admin)
		expect(was).toBe(true)
		expect(Registry.Visible(rt, alice, admin)).toBe(false)
		ds, was = Registry.Revoke(rt, alice, "Admin")
		expect(was).toBe(false)
		ds, was = Registry.Revoke(rt, alice, "Pub")
		expect(ds).toBe(pub)
		expect(was).toBe(false)
		expect((Registry.Revoke(rt, alice, "Nope"))).toBeNil()

		Registry.Grant(rt, alice, "Admin")
		Registry.Grant(rt, alice, "Other")
		Registry.PlayerRemoving(rt, alice)
		expect(rt.Registry.Grants[alice]).toBeNil()
		expect(next(rt.Registry.Grants)).toBeNil()
	end)
end)

describe("manifests", function()
	local function pair()
		local srv = server()
		register(srv, "Combat", COMBAT)
		register(srv, "Admin", { { Path = "Kick", Kind = "Call" } }, { Audience = "Granted" })
		register(srv, "Shop", { { Path = "Buy", Kind = "Call" }, { Path = "Stock", Kind = "ToClient" } })
		local cli = client()
		return srv, cli
	end

	it("lists the session's visible defines in slot order and records them on the session", function()
		fakeKeySchedule()
		local srv = pair()
		local player = {}
		local session = Fixtures.Session(player, buffer.create(32))
		local entries = Registry.ManifestEntries(srv, session)
		expect(#entries).toBe(2)
		expect(session.Manifest[1].Record.Name).toBe("Combat")
		expect(session.Manifest[2].Record.Name).toBe("Shop")
		expect(session.SlotOf[session.Manifest[2]]).toBe(2)
		expect(entries[2].Slot).toBe(2)
		expect(entries[1].C2SHotBase).toBe(1)
		expect(entries[1].C2SColdBase).toBe(0)
		expect(session.ManifestCtr).toBe(0)
		expect(session.KManifest).never.toBeNil()
		-- The grant must include Admin in a fresh manifest.
		Registry.Grant(srv, player, "Admin")
		expect(#Registry.ManifestEntries(srv, Fixtures.Session(player, buffer.create(32)))).toBe(3)
	end)

	it("a define that becomes visible later takes the next slot without renumbering", function()
		fakeKeySchedule()
		local srv = pair()
		local player = {}
		local session = Fixtures.Session(player, buffer.create(32))
		local first = Registry.ManifestEntries(srv, session)
		expect(#first).toBe(2)
		local key = session.KManifest
		-- Admin registers before Shop but becomes visible later. It must take slot 3
		-- and leave Shop in slot 2.
		Registry.Grant(srv, player, "Admin")
		local entry = Registry.AddToManifest(srv, session, srv.DefinesByName.Admin)
		expect(entry.Slot).toBe(3)
		expect(session.Manifest[2].Record.Name).toBe("Shop")
		expect(session.Manifest[3].Record.Name).toBe("Admin")
		expect(session.KManifest).toBe(key)
		local fresh = Registry.ManifestEntries(srv, session)
		expect(fresh[2].Define.Record.Name).toBe("Admin")
	end)

	it("compares each name just once when the manifest is in local order", function()
		fakeKeySchedule()
		local srv, cli = server(), client()
		for i = 1, 48 do
			register(srv, "Match" .. i, plain(1))
			register(cli, "Match" .. i, plain(1))
		end
		local session = Fixtures.Session({}, buffer.create(32))
		local entries = Registry.ManifestEntries(srv, session)
		local inspected = 0
		for _, entry in entries do
			local name = entry.NameTag
			entry.NameTag = nil
			setmetatable(entry, {
				__index = function(_, k)
					if k == "NameTag" then
						inspected += 1
						return name
					end
					return nil
				end,
			})
		end
		Registry.MatchManifest(cli, entries, session.KManifest, 1)
		for i = 1, 48 do
			expect(cli.DefinesByName["Match" .. i].Slot).toBe(i)
		end
		expect(inspected).toBe(48)
	end)

	it("does not rebuild the record index when allocating a define", function()
		local srv = server()
		local ds = Fixtures.Define(srv, Fixtures.Record("Arena", COMBAT))
		local scans = 0
		setmetatable(ds.Members, {
			__iter = function(members)
				scans += 1
				return ipairs(members)
			end,
		})
		Registry.Allocate(srv, ds)
		setmetatable(ds.Members, nil)
		for _, ms in ds.Members do
			if ms.GlobalS2C then
				expect(lookup(srv, "S2C", ms.GlobalS2C)).toBe(ms)
			end
			if ms.GlobalC2S then
				expect(lookup(srv, "C2S", ms.GlobalC2S)).toBe(ms)
			end
		end
		expect(scans).toBe(0)
	end)

	it("bumps ManifestCtr when two entries share a name tag", function()
		fakeKeySchedule(true)
		local srv = pair()
		local session = Fixtures.Session({}, buffer.create(32))
		local entries = Registry.ManifestEntries(srv, session)
		expect(session.ManifestCtr).toBe(1)
		expect(entries[1].NameTag).never.toBe(entries[2].NameTag)
		expect(buffer.readu8(session.KManifest, 0)).toBe(1)
	end)

	it(
		"lets the client compute exactly the server's ids, mark mismatches and leave unknown defines unmatched",
		function()
			fakeKeySchedule()
			local srv, cli = pair()
			local session = Fixtures.Session({}, buffer.create(32))
			local entries = Registry.ManifestEntries(srv, session)
			-- Encode and parse every entry just as Welcome does.
			local parsed = {}
			for i, entry in entries do
				local b = buffer.create(Registry.EntrySize(entry))
				Registry.EncodeEntry(b, 0, entry)
				parsed[i] = (Registry.ReadEntry(b, 0, buffer.len(b)))
			end
			local combat = Fixtures.Define(cli, Fixtures.Record("Combat", COMBAT))
			local shop = Fixtures.Define(
				cli,
				Fixtures.Record("Shop", { { Path = "Buy", Kind = "Call" }, { Path = "Stock", Kind = "ToClient" } }, {
					Salt = "different schema",
				})
			)
			local local_ = Fixtures.Define(cli, Fixtures.Record("ClientOnly", COMBAT))
			Registry.MatchManifest(cli, parsed, session.KManifest, 1)

			expect(combat.Slot).toBe(1)
			expect(combat.Mismatch).toBe(false)
			local serverCombat = srv.DefinesByName.Combat
			for _, ms in combat.Members do
				local twin = Fixtures.MemberState(serverCombat, ms.Record.Path)
				expect(ms.GlobalC2S).toBe(twin.GlobalC2S)
				expect(ms.GlobalS2C).toBe(twin.GlobalS2C)
				if ms.GlobalS2C then
					expect(lookup(cli, "S2C", ms.GlobalS2C)).toBe(ms)
				end
			end
			expect(shop.Slot).toBe(2)
			expect(shop.Mismatch).toBe(true)
			expect(Fixtures.MemberState(shop, "Buy").GlobalC2S).toBeNil()
			expect(local_.Slot).toBeNil()
			expect(cli.Registry.Manifest[1]).toBe(parsed[1])
			expect(parsed[1].Define).toBe(combat)
			-- On reload Runtime clears Slot first. The same entry must match again.
			local hit = Fixtures.MemberState(combat, "Hit")
			local hitId = hit.GlobalC2S
			combat.Slot = nil
			expect(Registry.MatchDefine(cli, combat)).toBe(true)
			expect(combat.Slot).toBe(1)
			expect(hit.GlobalC2S).toBe(hitId)
			expect(lookup(cli, "C2S", hitId)).toBe(hit)
		end
	)

	it("extends an established session (DEFINES) and matches defines registered later on the client", function()
		fakeKeySchedule()
		local srv, cli = pair()
		local session = Fixtures.Session({}, buffer.create(32))
		local entries = Registry.ManifestEntries(srv, session)
		Registry.MatchManifest(cli, entries, session.KManifest, 1)

		-- Register a define on the server after the handshake.
		local late = register(srv, "Late", { { Path = "Ping", Kind = "ToServer", Hot = true } })
		local entry = Registry.AddToManifest(srv, session, late)
		expect(entry.Slot).toBe(3)
		expect(session.Manifest[3]).toBe(late)
		expect(Registry.AddToManifest(srv, session, late)).toBeNil()
		-- EncodeEntry supplies the bytes for DEFINES.
		local bytes = buffer.create(2 + Registry.EntrySize(entry))
		expect(Registry.EncodeEntry(bytes, 2, entry)).toBe(buffer.len(bytes))
		local back = Registry.ReadEntry(bytes, 2, buffer.len(bytes))
		expect(back.NameTag).toBe(entry.NameTag)

		Registry.MatchManifest(cli, { back }, session.KManifest, 3)
		-- Delay the client's require until after DEFINES arrives.
		local clientLate =
			Fixtures.Define(cli, Fixtures.Record("Late", { { Path = "Ping", Kind = "ToServer", Hot = true } }))
		expect(Registry.MatchDefine(cli, clientLate)).toBe(true)
		expect(clientLate.Slot).toBe(3)
		expect(Fixtures.MemberState(clientLate, "Ping").GlobalC2S).toBe(Fixtures.MemberState(late, "Ping").GlobalC2S)
		expect(Registry.MatchDefine(cli, clientLate)).toBe(false)
	end)

	it("a new Welcome (firstSlot 1) resets slots and ids", function()
		fakeKeySchedule()
		local srv, cli = pair()
		local session = Fixtures.Session({}, buffer.create(32))
		local combat = Fixtures.Define(cli, Fixtures.Record("Combat", COMBAT))
		Registry.MatchManifest(cli, Registry.ManifestEntries(srv, session), session.KManifest, 1)
		expect(combat.Slot).toBe(1)
		-- Change the key byte on rekey and omit Combat from the new manifest.
		local rekeyed = Fixtures.Session({}, Fixtures.Bytes(table.create(32, 9)))
		Registry.MatchManifest(cli, {}, Registry.ManifestKey(srv, rekeyed.Keys.Master, 0), 1)
		expect(combat.Slot).toBeNil()
		expect(Fixtures.MemberState(combat, "Hit").GlobalC2S).toBeNil()
		expect(next(cli.Registry.C2S)).toBeNil()
	end)

	it("treats bases that cannot hold the define as a mismatch instead of corrupting lookups", function()
		fakeKeySchedule()
		local srv, cli = pair()
		local session = Fixtures.Session({}, buffer.create(32))
		local entries = Registry.ManifestEntries(srv, session)
		local combat = Fixtures.Define(cli, Fixtures.Record("Combat", COMBAT))
		local shop = Fixtures.Define(
			cli,
			Fixtures.Record("Shop", { { Path = "Buy", Kind = "Call" }, { Path = "Stock", Kind = "ToClient" } })
		)
		-- Each case supplies a define, a manifest entry number and the C2S hot and cold
		-- bases.
		local cases = {
			-- Aim and Move fit at 94, but three cold members cannot start at 16382.
			{ combat, 1, 94, 16382 },
			-- Five hot ids starting at 124 would run past 127.
			{ combat, 1, 124, 0 },
			{ combat, 1, 0, 0 },
			-- Shop's only C2S member cannot split across both blocks.
			{ shop, 2, 50, 128 },
			-- Shop has no declared hot member to claim reserved id 96.
			{ shop, 2, 96, 128 },
		}
		for _, case in cases do
			local ds, entry = case[1], entries[case[2]]
			local hotBase, coldBase = entry.C2SHotBase, entry.C2SColdBase
			entry.C2SHotBase, entry.C2SColdBase = case[3], case[4]
			Registry.MatchManifest(cli, entries, session.KManifest, 1)
			expect(ds.Mismatch).toBe(true)
			expect(lookup(cli, "C2S", case[3])).toBeNil()
			entry.C2SHotBase, entry.C2SColdBase = hotBase, coldBase
		end
		-- Restoring the server's own bases should clear the mismatch.
		Registry.MatchManifest(cli, entries, session.KManifest, 1)
		expect(combat.Mismatch).toBe(false)
		expect(shop.Mismatch).toBe(false)
	end)

	it("computes the server's ids for a define over the automatic pool", function()
		fakeKeySchedule()
		local srv = server()
		register(srv, "Bench", plain(6))
		register(srv, "Many", plain(100, "E"))
		local cli = client()
		local session = Fixtures.Session({}, buffer.create(32))
		local entries = Registry.ManifestEntries(srv, session)
		local bench = Fixtures.Define(cli, Fixtures.Record("Bench", plain(6)))
		local many = Fixtures.Define(cli, Fixtures.Record("Many", plain(100, "E")))
		Registry.MatchManifest(cli, entries, session.KManifest, 1)
		expect(bench.Mismatch).toBe(false)
		expect(many.Mismatch).toBe(false)
		for _, ms in many.Members do
			local twin = Fixtures.MemberState(srv.DefinesByName.Many, ms.Record.Path)
			expect(ms.GlobalC2S).toBe(twin.GlobalC2S)
			expect(ms.GlobalS2C).toBe(twin.GlobalS2C)
		end
		expect(Fixtures.MemberState(many, "E089").GlobalC2S).toBe(95)
		expect(Fixtures.MemberState(many, "E090").GlobalS2C).toBe(128)
	end)

	it("computes the server's ids for split blocks too", function()
		fakeKeySchedule()
		local srv = server()
		fillAutoHot(srv)
		register(srv, "Combat", COMBAT)
		local cli = client()
		local session = Fixtures.Session({}, buffer.create(32))
		local entries = Registry.ManifestEntries(srv, session)
		local combat = Fixtures.Define(cli, Fixtures.Record("Combat", COMBAT))
		Registry.MatchManifest(cli, entries, session.KManifest, 1)
		expect(combat.Mismatch).toBe(false)
		expect(combat.C2SColdBase).toBe(128)
		for _, ms in combat.Members do
			local twin = Fixtures.MemberState(srv.DefinesByName.Combat, ms.Record.Path)
			expect(ms.GlobalC2S).toBe(twin.GlobalC2S)
			expect(ms.GlobalS2C).toBe(twin.GlobalS2C)
		end
		expect(Fixtures.MemberState(combat, "Hit").GlobalC2S).toBe(130)
	end)

	it(
		"matches with the crypto area's real keyed tags (keyed modes: the master; Mode Off: the define's own hashes)",
		function()
			local Select = require(Signet.Security.Select)
			local ok, kernels = pcall(Select.Kernels, "Lazy")
			if not ok then
				return
			end
			local srv, cli = pair()
			srv.Crypto, cli.Crypto = kernels, kernels
			-- Match using the profile the client adopts from Welcome.
			srv.Profile.Mode, cli.Profile.Mode = 0, 0
			local session = Fixtures.Session({}, buffer.create(32))
			local entries = Registry.ManifestEntries(srv, session)
			local record = srv.DefinesByName.Combat.Record
			expect(entries[1].NameTag).toBe(record.NameHash0)
			expect(entries[1].Tag0).toBe(record.Hash0)
			expect(entries[1].Tag1).toBe(record.Hash1)
			local combat = Fixtures.Define(cli, Fixtures.Record("Combat", COMBAT))
			local kManifest = Registry.ManifestKey(cli, nil, session.ManifestCtr)
			expect(kManifest).toEqualBuffer(buffer.create(32))
			expect(kManifest).toEqualBuffer(session.KManifest)
			Registry.MatchManifest(cli, entries, kManifest, 1)
			expect(combat.Slot).toBe(1)
			expect(combat.Mismatch).toBe(false)
			-- With keys enabled, both sides derive the manifest key from the master and
			-- the counter.
			srv.Profile.Mode, cli.Profile.Mode = 2, 1
			local master = Fixtures.Bytes(table.create(32, 7))
			local keyed = Fixtures.Session({}, master)
			local keyedEntries = Registry.ManifestEntries(srv, keyed)
			local clientKey = KeySchedule.Manifest(kernels, master, keyed.ManifestCtr)
			expect(clientKey).toEqualBuffer(keyed.KManifest)
			Registry.MatchManifest(cli, keyedEntries, clientKey, 1)
			expect(combat.Slot).toBe(1)
			expect(combat.Mismatch).toBe(false)
			expect(Fixtures.MemberState(combat, "Hit").GlobalC2S).toBe(
				Fixtures.MemberState(srv.DefinesByName.Combat, "Hit").GlobalC2S
			)
		end
	)
end)
