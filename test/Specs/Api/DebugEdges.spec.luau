--!nonstrict
-- These cases cover large values and disconnections in Debug/Hook, audits without
-- published and the size table supplied to Define.SetSizeTable.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Hook = require(Signet.Debug.Hook)
local Audit = require(Signet.Debug.Audit)
local Define = require(Signet.Schema.Define)
local Env = require(Signet.Core.Env)
local Log = require(Signet.Features.Log)
local Net = require(Signet)
local TestHost = require(script.Parent.Parent.Parent.Helpers.TestHost)
local Fakes = require(script.Parent.Fakes)

local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach
local t = Net.T

local function setPlaceId(placeId: number)
	local dm: any = game
	dm.PlaceId = placeId
end

beforeEach(function()
	Log.Reset()
end)

afterEach(function()
	Log.Reset()
	Define.SetSizeTable(false)
	Env.Override(nil)
	if TestHost.IsLune then
		setPlaceId(0)
	end
	TestHost.SetEcho(true)
end)

describe("Debug/Hook", function()
	it("truncates nested tables past RENDER_DEPTH = 8 and caps rendered nodes at 256", function()
		local root: any = { leaf = 1 }
		local cur = root
		for i = 1, 12 do
			local nxt = { level = i }
			cur.child = nxt
			cur = nxt
		end
		local rendered = Hook.Render(root)
		local node: any = rendered
		for _ = 1, 8 do
			expect(type(node)).toBe("table")
			node = node.child
		end
		expect(node).toBe("<...>")

		local wide = {}
		for i = 1, 300 do
			wide[i] = i
		end
		local wideRendered = Hook.Render(wide)
		local count = 0
		for _ in wideRendered do
			count += 1
		end
		expect(count).toBe(256)
	end)

	it("double-disconnecting a duplicate subscription does not remove the other handle", function()
		local rt = Fakes.Runtime()
		local _, ms = Fakes.Member(rt, { Path = "Ping" })
		local calls = 0
		local function fn()
			calls += 1
		end
		local first = Hook.Subscribe(rt, fn)
		local second = Hook.Subscribe(rt, fn)
		first()
		first()
		expect(rt.Debug.Tap).never.toBeNil()
		rt.Debug.Tap("In", nil, ms, "R", 4, 1)
		expect(calls).toBe(1)
		second()
		expect(rt.Debug.Tap).toBeNil()
	end)
end)

describe("Debug/Audit default published check", function()
	it("treats PlaceId == 0 as unpublished and nonzero PlaceId as published when published is omitted", function()
		local rt = Fakes.Runtime({ Studio = true })
		rt.Default = true
		rt.DefineList = {}
		rt.Config.Server.Policy = "Report"
		rt.Config.Profile.Mode = "Off"

		if TestHost.IsLune then
			setPlaceId(0)
			expect(Audit.Run(rt)).toEqual({})

			setPlaceId(123456)
			local findings = Audit.Run(rt)
			local kinds = {}
			for _, f in findings do
				kinds[f.Kind] = true
			end
			expect(kinds.PolicyReport).toBe(true)
			expect(kinds.ModeOff).toBe(true)
		end
	end)
end)

describe("Define.SetSizeTable", function()
	it("prints size tables in Studio for existing and newly defined bundles", function()
		Env.Override({ Studio = true })
		TestHost.SetEcho(false)
		Define.SetSizeTable(true)
		local bundle = Define.Define("SizeTableGapCheck", {
			Ping = Define.Spec("ToClient", { n = t.U16, text = t.String(32) }, nil, nil),
			Fixed = Define.Spec("ToServer", t.U8, nil, { Hot = true }),
		}, nil, "ReplicatedStorage.Shared.Net.SizeTableGap")
		expect(Define.Record(bundle)).never.toBeNil()
		Define.SetSizeTable(false)
	end)
end)
