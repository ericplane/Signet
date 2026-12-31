--!nonstrict
-- These cases check option names and limits both on their own and when
-- configurations are combined.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Signet = ReplicatedStorage.Packages.Signet
local Options = require(Signet.Schema.Options)
local Presets = require(Signet.Features.Presets)
local Node = require(Signet.Schema.Node)
local Defaults = require(Signet.Core.Defaults)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local U8 = Node.Leaf("U8")
local function struct(fields)
	local order = {}
	for name in fields do
		table.insert(order, name)
	end
	table.sort(order)
	return Node.Leaf("Struct", { Fields = fields, FieldOrder = order })
end
local function member(fields)
	local base = { Name = "Hit", Path = "Hit", FullName = "Combat.Hit", Tuple = false, Arity = 1, Schema = U8 }
	for key, value in fields or {} do
		base[key] = value
	end
	return base
end
local function event(raw, kind, m)
	return Options.Event(raw, kind or "ToServer", m or member(), "Combat.Hit")
end
local function call(raw, kind, m)
	return Options.Call(raw, kind or "Call", m or member({ RequestSchema = U8, Schema = nil }), "Shop.Buy")
end
local function messageOf(fn)
	local ok, err = pcall(fn)
	assert(not ok, "expected an error")
	return tostring(err)
end

describe("Options.DidYouMean", function()
	it("matches case-insensitively and within distance 2", function()
		expect(Options.DidYouMean("delivery", { "Delivery", "Priority" })).toBe("Delivery")
		expect(Options.DidYouMean("Prority", { "Delivery", "Priority" })).toBe("Priority")
		expect(Options.DidYouMean("Banana", { "Delivery", "Priority" })).toBeNil()
	end)

	it("prefers the closest candidate", function()
		expect(Options.DidYouMean("Hott", { "Hot", "Host" })).toBe("Hot")
	end)
end)

describe("Options.Event", function()
	it("applies every default", function()
		local options = event(nil)
		expect(options.Delivery).toBe("Reliable")
		expect(options.Priority).toBe("Normal")
		expect(options.RateLimit.PerSecond).toBe(60)
		expect(options.RateLimit.Burst).toBe(120)
		expect(options.RatePreset).toBe("Default")
		expect(options.Cost).toBe(1)
		expect(options.QueueBeforeReady).toBe(true)
		expect(options.Hot).toBe(false)
		expect(options.Broadcast).toBe("Auto")
		expect(options.Chunk).toBe(false)
		expect(options.OnInvalid).toBeNil()
		expect(options.AllowUnknown).toBe(false)
		expect(table.isfrozen(options)).toBe(true)
	end)

	it("rejects unknown keys with the nearest name and the full list", function()
		expect(messageOf(function()
			event({ Relaible = true })
		end)).toBe(
			"Signet: Combat.Hit: unknown option 'Relaible' (did you mean 'Delivery'? valid: Delivery, LatestKey, Refresh, Priority, RateLimit, Cost, QueueBeforeReady, Hot, Broadcast, Chunk, OnInvalid, AllowUnknown, AllowCustom, HandlerCpu, Validated)"
		)
		expect(messageOf(function()
			event({ delivery = "Reliable" })
		end)).toContain("unknown option 'delivery' (did you mean 'Delivery'?")
		expect(messageOf(function()
			event({ Zebra = 1 })
		end)).toContain("unknown option 'Zebra' (valid: Delivery,")
	end)

	it("rejects lower-case enum values with the PascalCase spelling", function()
		expect(messageOf(function()
			event({ Delivery = "latest" })
		end)).toBe('Signet: Combat.Hit: Delivery expected "Latest" (enum values are PascalCase), got "latest"')
		expect(messageOf(function()
			event({ Delivery = "fast" })
		end)).toBe(
			'Signet: Combat.Hit: Delivery expected "Reliable" | "Unreliable" | "Latest" | "Unordered", got "fast"'
		)
	end)

	it("makes unreliable and latest events hot and never queued", function()
		local options = event({ Delivery = "Unreliable" })
		expect(options.Hot).toBe(true)
		expect(options.QueueBeforeReady).toBe(false)
		expect(event({ Hot = true }).Hot).toBe(true)
	end)

	it("does not queue Low priority events by default", function()
		expect(event({ Priority = "Low" }).QueueBeforeReady).toBe(false)
	end)

	it("enforces the valid-on matrix", function()
		expect(messageOf(function()
			event({ Priority = "High" })
		end)).toContain('Priority "High" is only valid on Unreliable or Latest events')
		expect(event({ Priority = "High", Delivery = "Latest" }).Priority).toBe("High")
		expect(messageOf(function()
			event({ Priority = "Bulk" }, "ToServer")
		end)).toContain('Priority "Bulk" is only valid on server->client Reliable events')
		expect(event({ Priority = "Bulk" }, "ToClient").Priority).toBe("Bulk")
		expect(messageOf(function()
			event({ RateLimit = "Action" }, "ToClient")
		end)).toContain("RateLimit only applies to client-reachable definitions")
		expect(messageOf(function()
			event({ Cost = 2 }, "ToClient")
		end)).toContain("Cost only applies to client-reachable definitions")
		expect(messageOf(function()
			event({ QueueBeforeReady = true, Delivery = "Unreliable" })
		end)).toContain("QueueBeforeReady only applies to Reliable and Unordered events")
		expect(messageOf(function()
			event({ Broadcast = "Always" }, "ToServer")
		end)).toContain("Broadcast only applies to server->client Reliable events")
		expect(event({ Broadcast = "Always" }, "ToClient").Broadcast).toBe("Always")
	end)

	it("checks Chunk against the delivery and a top-level array", function()
		local array = Node.Leaf("Array", { Item = U8, MaxLength = 10 })
		expect(event({ Chunk = true, Delivery = "Unreliable" }, "ToClient", member({ Schema = array })).Chunk).toBe(
			true
		)
		expect(messageOf(function()
			event({ Chunk = true, Delivery = "Latest" }, "ToClient", member({ Schema = array }))
		end)).toContain('Chunk needs Delivery "Unreliable"')
		expect(messageOf(function()
			event({ Chunk = true, Delivery = "Unreliable" }, "ToClient")
		end)).toContain("top-level array payload")
		-- A client flush sends only one datagram, so a client would lose every chunk
		-- after the first.
		for _, kind in { "ToServer", "Duplex" } do
			expect(messageOf(function()
				event({ Chunk = true, Delivery = "Unreliable" }, kind, member({ Schema = array }))
			end)).toContain("Chunk only splits what the server sends")
			expect(messageOf(function()
				event({ Chunk = "false", Delivery = "Unreliable" }, kind, member({ Schema = array }))
			end)).toContain("Chunk expected boolean")
		end
	end)

	it("checks LatestKey against a scalar field of a struct payload", function()
		local payload = struct({ id = U8, pos = struct({ x = U8 }) })
		local m = member({ Schema = payload })
		expect(event({ Delivery = "Latest", LatestKey = "id" }, "ToClient", m).LatestKey).toBe("id")
		expect(messageOf(function()
			event({ LatestKey = "id" }, "ToClient", m)
		end)).toContain('LatestKey only applies to Delivery "Latest" events')
		expect(messageOf(function()
			event({ Delivery = "Latest", LatestKey = "di" }, "ToClient", m)
		end)).toContain("LatestKey 'di' is not a field of the payload (did you mean 'id'?)")
		expect(messageOf(function()
			event({ Delivery = "Latest", LatestKey = "pos" }, "ToClient", m)
		end)).toContain("must name a scalar field")
		expect(messageOf(function()
			event({ Delivery = "Latest", LatestKey = "id" }, "ToClient", member())
		end)).toContain("needs a struct payload")
	end)

	it('takes Validated = "Handler" or "Middleware" on client-sent events only', function()
		expect(event(nil).Validated).toBeNil()
		expect(event({ Validated = "Handler" }).Validated).toBe("Handler")
		expect(event({ Validated = "Handler" }, "Duplex").Validated).toBe("Handler")
		expect(event({ Validated = "Middleware" }).Validated).toBe("Middleware")
		expect(messageOf(function()
			event({ Validated = "handler" })
		end)).toBe('Signet: Combat.Hit: Validated expected "Handler" (enum values are PascalCase), got "handler"')
		expect(messageOf(function()
			event({ Validated = "middleware" })
		end)).toBe(
			'Signet: Combat.Hit: Validated expected "Middleware" (enum values are PascalCase), got "middleware"'
		)
		expect(messageOf(function()
			event({ Validated = true })
		end)).toBe('Signet: Combat.Hit: Validated expected "Handler" | "Middleware", got boolean true')
		expect(messageOf(function()
			event({ Validated = "Handler" }, "ToClient")
		end)).toBe(
			"Signet: Combat.Hit: Validated only applies to client-reachable definitions (Net.ToServer, Net.Duplex, Net.Call); a ToClient is not client-initiated"
		)
		-- Acknowledging validation must leave every other normalised option unchanged.
		local plain, validated = event({ Cost = 2 }), event({ Cost = 2, Validated = "Handler" })
		for key, value in plain do
			expect(validated[key]).toEqual(value)
		end
	end)

	it("validates ranges", function()
		expect(messageOf(function()
			event({ Cost = 0 })
		end)).toBe("Signet: Combat.Hit: Cost must be a finite number > 0, got number 0")
		expect(messageOf(function()
			event({ Hot = "yes" })
		end)).toBe('Signet: Combat.Hit: Hot expected boolean, got "yes"')
		expect(messageOf(function()
			event("fast")
		end)).toBe('Signet: Combat.Hit: options must be a table, got "fast"')
	end)
end)

describe("Options.Call", function()
	it("applies call defaults", function()
		local options = call(nil)
		expect(options.Timeout).toBe(10)
		expect(options.InFlight).toBe(4)
		expect(options.RatePreset).toBe("Rpc")
		expect(options.RateLimit.PerSecond).toBe(20)
		expect(options.Idempotent).toBe(false)
		expect(options.OnInvalid).toBeNil()
	end)

	it("validates Timeout and InFlight ranges", function()
		expect(messageOf(function()
			call({ Timeout = 61 })
		end)).toBe("Signet: Shop.Buy: Timeout must be a number of seconds in (0, 60], got number 61")
		expect(messageOf(function()
			call({ InFlight = 17 })
		end)).toBe("Signet: Shop.Buy: InFlight must be an integer in 1..16, got number 17")
		expect(call({ InFlight = 16, Timeout = 60 }).InFlight).toBe(16)
	end)

	it("rejects Idempotent with CancelOnTimeout, on tuple calls and on CallClient", function()
		expect(messageOf(function()
			call({ Idempotent = true, CancelOnTimeout = true })
		end)).toContain("Idempotent and CancelOnTimeout cannot be combined")
		expect(messageOf(function()
			call({ Idempotent = true }, "Call", member({ Tuple = true, Args = { U8 } }))
		end)).toBe(
			"Signet: Shop.Buy: Idempotent needs InvokeOptions.Key, which tuple calls (Net.CallArgs) cannot pass; use Net.Call with a struct request"
		)
		expect(messageOf(function()
			call({ Idempotent = true }, "CallClient")
		end)).toContain("Idempotent only applies to client->server calls")
		expect(call({ Idempotent = true }).Idempotent).toBe(true)
	end)

	it("keeps request-admission keys off server->client calls but permits reply codec opt-ins", function()
		expect(call(nil, "CallClient").RateLimit).toBeNil()
		expect(messageOf(function()
			call({ RateLimit = "Economy" }, "CallClient")
		end)).toContain("RateLimit only applies to client-reachable definitions")
		expect(messageOf(function()
			call({ Cost = 2 }, "CallClient")
		end)).toContain("Cost only applies to client-reachable definitions")
		local options = call({ AllowUnknown = true, AllowCustom = true }, "CallClient")
		expect(options.AllowUnknown).toBe(true)
		expect(options.AllowCustom).toBe(true)
		expect(options.RateLimit).toBeNil()
		expect(messageOf(function()
			call({ AllowUnknown = "yes" }, "CallClient")
		end)).toContain("AllowUnknown")
	end)

	it('takes Validated = "Handler" or "Middleware" on Net.Call, never on a server->client call', function()
		expect(call(nil).Validated).toBeNil()
		expect(call({ Validated = "Handler", RateLimit = "Economy" }).Validated).toBe("Handler")
		expect(call({ Validated = "Middleware" }).Validated).toBe("Middleware")
		expect(messageOf(function()
			call({ Validated = "Handler" }, "CallClient")
		end)).toBe(
			"Signet: Shop.Buy: Validated only applies to client-reachable definitions (Net.ToServer, Net.Duplex, Net.Call); a CallClient is not client-initiated"
		)
		expect(messageOf(function()
			call({ Validated = "Guard" })
		end)).toBe('Signet: Shop.Buy: Validated expected "Handler" | "Middleware", got "Guard"')
		expect(messageOf(function()
			Options.Value({ Validated = "Handler" }, "Game.Level")
		end)).toContain("unknown option 'Validated'")
	end)

	it("rejects event options on calls", function()
		expect(messageOf(function()
			call({ Delivery = "Reliable" })
		end)).toContain("unknown option 'Delivery'")
	end)
end)

describe("Options.Value and Options.Define", function()
	it("returns the default separately", function()
		local options, default, has = Options.Value({ Default = 3, OnInvalid = "Error" }, "Game.Lives")
		expect(default).toBe(3)
		expect(has).toBe(true)
		expect(options.OnInvalid).toBe("Error")
		local _, none, hasNone = Options.Value(nil, "Game.Lives")
		expect(none).toBeNil()
		expect(hasNone).toBe(false)
	end)

	it("validates define options", function()
		local options = Options.Define({ Audience = "Granted", Lazy = true }, "Admin")
		expect(options.Audience).toBe("Granted")
		expect(options.Lazy).toBe(true)
		expect(messageOf(function()
			Options.Define({ Audience = "granted" }, "Admin")
		end)).toBe('Signet: Admin: Audience expected "Granted" (enum values are PascalCase), got "granted"')
		expect(messageOf(function()
			Options.Define({ Types = {} }, "Admin")
		end)).toContain("Types must be the generated types module")
		expect(messageOf(function()
			Options.Define({ types = {} }, "Admin")
		end)).toContain("unknown define option 'types' (did you mean 'Types'?")
		expect(messageOf(function()
			Options.Define({ Baked = true }, "Admin")
		end)).toContain("unknown define option 'Baked'")
	end)
end)

describe("Features/Presets", function()
	it("resolves presets and tables", function()
		local rate, name = Presets.Resolve("Action", false, "X.Y")
		expect(rate.PerSecond).toBe(10)
		expect(rate.Burst).toBe(20)
		expect(name).toBe("Action")
		local custom, customName = Presets.Resolve({ PerSecond = 5 }, false, "X.Y")
		expect(custom.Burst).toBe(10)
		expect(customName).toBeNil()
	end)

	it("rejects lower-case presets and bad numbers", function()
		expect(messageOf(function()
			Presets.Resolve("action", false, "X.Y")
		end)).toContain("unknown RateLimit preset 'action' (did you mean 'Action'?")
		expect(messageOf(function()
			Presets.Resolve({ PerSecond = 65536 }, false, "X.Y")
		end)).toContain(
			"RateLimit.PerSecond must be a number in (0, 65535] (the most Server.Limits.EventsPerSecond can be)"
		)
		expect(messageOf(function()
			Presets.Resolve({ PerSecond = 0 }, true, "X.Y")
		end)).toContain("RateLimit.PerSecond must be a number in (0, 65535]")
		expect(messageOf(function()
			Presets.Resolve({ PerSecond = 1, Burst = 0.5 }, false, "X.Y")
		end)).toContain("RateLimit.Burst must be a finite number >= 1")
		expect(messageOf(function()
			Presets.Resolve({ perSecond = 1 }, false, "X.Y")
		end)).toContain("unknown RateLimit key 'perSecond' (did you mean 'PerSecond'?")
	end)

	it("bounds PerSecond at Net.Define by the most the global events rate can be, not its default", function()
		-- Net.Define can run before the server has its configuration. The server checks
		-- the global rate later.
		expect(Presets.Resolve({ PerSecond = 601 }, false, "X.Y").PerSecond).toBe(601)
		expect(Presets.Resolve({ PerSecond = 65535 }, true, "X.Y").Burst).toBe(131070)
		local function limits(perSecond)
			return { EventsPerSecond = perSecond, EventsBurst = 2 * perSecond }
		end
		local function record(perSecond)
			return {
				Members = {
					{ FullName = "Combat.Snap", Options = { RateLimit = nil } },
					{ FullName = "Combat.Hit", Options = { RateLimit = { PerSecond = perSecond, Burst = 1 } } },
				},
			}
		end
		expect(Presets.AboveGlobal(record(600) :: any, limits(600))).toBeNil()
		expect(Presets.AboveGlobal(record(601) :: any, limits(600))).toBe(
			"Signet: Combat.Hit: RateLimit.PerSecond is 601, above Server.Limits.EventsPerSecond (600, the player's global events rate), so it could never be reached. Lower RateLimit.PerSecond, or raise Server.Limits.EventsPerSecond in ServerScriptService.SignetConfig"
		)
		expect(Presets.AboveGlobal(record(65535) :: any, limits(65535))).toBeNil()
		-- When the global limit falls below a built-in preset, the global bucket runs
		-- out first. The preset remains valid.
		local preset = {
			Members = {
				{
					FullName = "Combat.Hit",
					Options = { RateLimit = { PerSecond = 60, Burst = 120 }, RatePreset = "Default" },
				},
			},
		}
		expect(Presets.AboveGlobal(preset :: any, limits(20))).toBeNil()
	end)

	it("refuses a Cost above what a client may spend at once, whose every send would be dropped", function()
		local function record(cost, c2s)
			return { Members = { { FullName = "Combat.Hit", C2S = c2s, Options = { Cost = cost } } } }
		end
		local limits = { EventsPerSecond = 600, EventsBurst = 100 }
		expect(Presets.AboveGlobal(record(100, true) :: any, limits)).toBeNil()
		expect(Presets.AboveGlobal(record(5000, false) :: any, limits)).toBeNil()
		expect(Presets.AboveGlobal(record(100.5, true) :: any, limits)).toBe(
			"Signet: Combat.Hit: Cost is 100.5, above Server.Limits.EventsBurst (100, the most a client may spend at once), so it could never be sent. Lower Cost, or raise Server.Limits.EventsBurst in ServerScriptService.SignetConfig"
		)
	end)

	it("implements the Upload rule", function()
		expect(Presets.IsUploadOrStricter({ PerSecond = 1, Burst = 4 })).toBe(true)
		expect(Presets.IsUploadOrStricter({ PerSecond = 2, Burst = 4 })).toBe(false)
		expect(Presets.IsUploadOrStricter({ PerSecond = 1, Burst = 5 })).toBe(false)
	end)
end)

describe("Options.Config", function()
	it("resolves defaults: Mode Integrity (every frame signed)", function()
		local config = Options.Config({})
		expect(config.Profile.Mode).toBe("Integrity")
		expect(config.Server.Limits.RelFps).toBe(Defaults.Config.Server.Limits.RelFps)
		expect(Options.Config({ Profile = { Mode = "Off" } }).Profile.Mode).toBe("Off")
		expect(Options.Config({ Profile = { Mode = "Integrity" } }).Profile.Mode).toBe("Integrity")
	end)

	it("accepts only Integrity and Off as modes and has no other profile keys", function()
		expect(messageOf(function()
			Options.Config({ Profile = { Mode = "Fast" } })
		end)).toContain('Config.Profile.Mode expected "Integrity" | "Off", got "Fast"')
		expect(messageOf(function()
			Options.Config({ Profile = { BroadcastMode = "Integrity" } })
		end)).toContain("Signet: Config.Profile: unknown key 'BroadcastMode'")
	end)

	it("resolves Profile.Mac: Hybrid by default, Poly1305 as the kill switch, Blake3 everywhere", function()
		expect(Options.Config({}).Profile.Mac).toBe("Hybrid")
		expect(Defaults.Config.Profile.Mac).toBe("Hybrid")
		expect(Options.Config({ Profile = { Mac = "Poly1305" } }).Profile.Mac).toBe("Poly1305")
		expect(Options.Config({ Profile = { Mac = "Blake3" } }).Profile.Mac).toBe("Blake3")
		expect(messageOf(function()
			Options.Config({ Profile = { Mac = "Sha256" } })
		end)).toBe('Signet: Config.Profile.Mac expected "Hybrid" | "Poly1305" | "Blake3", got "Sha256"')
		expect(messageOf(function()
			Options.Config({ Profile = { Mac = "hybrid" } })
		end)).toBe('Signet: Config.Profile.Mac expected "Hybrid" (enum values are PascalCase), got "hybrid"')
	end)

	it("rejects unknown keys and bad values with paths", function()
		expect(messageOf(function()
			Options.Config({ Server = { Polcy = "Kick" } })
		end)).toContain("Signet: Config.Server: unknown key 'Polcy' (did you mean 'Policy'?")
		expect(messageOf(function()
			Options.Config({ Server = { policy = "Report" } })
		end)).toContain(
			"Signet: Config.Server: unknown key 'policy' (did you mean 'Policy'? valid: Policy, KickMessage, "
		)
		expect(messageOf(function()
			Options.Config({ Server = { Policy = "kick" } })
		end)).toBe('Signet: Config.Server.Policy expected "Kick" (enum values are PascalCase), got "kick"')
		expect(messageOf(function()
			Options.Config({ Profile = { TagBytes = 6 } })
		end)).toBe("Signet: Config.Profile.TagBytes expected 4 or 8, got number 6")
		expect(messageOf(function()
			Options.Config({ Server = { Limits = { FlushHz = 241, RelFps = 241, UnrelFps = 241 } } })
		end)).toBe("Signet: Config.Server.Limits.FlushHz must be an integer in 1..240, got number 241")
		expect(messageOf(function()
			Options.Config({ Client = { KeyExchange = "Auto" } })
		end)).toContain('Config.Client.KeyExchange expected "X25519" | "ServerRandom"')
		expect(messageOf(function()
			Options.Config({ Server = { BacklogSoft = 10, BacklogHard = 5 } })
		end)).toContain("BacklogHard (5) must be at least BacklogSoft (10)")
	end)

	it("takes FlushHz above 60 only with RelFps and UnrelFps at least as high", function()
		local cfg = Options.Config({
			Server = { Limits = { FlushHz = 240, RelFps = 240, UnrelFps = 240, UnrelBps = 17067 } },
		})
		expect(cfg.Server.Limits.FlushHz).toBe(240)
		cfg = Options.Config({ Server = { Limits = { FlushHz = 120, RelFps = 300, UnrelFps = 120 } } })
		expect(cfg.Server.Limits.FlushHz).toBe(120)
		expect(Options.Config({}).Server.Limits.FlushHz).toBe(60)
		-- Below 60 Hz the reliable rate can limit a flush to one frame.
		cfg = Options.Config({ Server = { Limits = { FlushHz = 60, RelFps = 30, UnrelFps = 30 } } })
		expect(cfg.Server.Limits.FlushHz).toBe(60)
		expect(messageOf(function()
			Options.Config({ Server = { Limits = { FlushHz = 120 } } })
		end)).toBe(
			"Signet: Config.Server.Limits.FlushHz 120 is above 60: RelFps and UnrelFps must be at least 120 (got RelFps 60, UnrelFps 60)"
		)
		expect(messageOf(function()
			Options.Config({ Server = { Limits = { FlushHz = 120, RelFps = 120 } } })
		end)).toBe(
			"Signet: Config.Server.Limits.FlushHz 120 is above 60: RelFps and UnrelFps must be at least 120 (got RelFps 120, UnrelFps 60)"
		)
		expect(messageOf(function()
			Options.Config({ Server = { Limits = { FlushHz = 61, UnrelFps = 61 } } })
		end)).toBe(
			"Signet: Config.Server.Limits.FlushHz 61 is above 60: RelFps and UnrelFps must be at least 61 (got RelFps 60, UnrelFps 61)"
		)
		-- A later configuration must keep RelFps high enough
		-- for the FlushHz already in use.
		local current = Options.Config({ Server = { Limits = { FlushHz = 120, RelFps = 120, UnrelFps = 120 } } })
		expect(messageOf(function()
			Options.Config({ Server = { Limits = { RelFps = 90 } } }, current)
		end)).toContain("RelFps and UnrelFps must be at least 120 (got RelFps 90, UnrelFps 120)")
	end)

	it("takes ClientFlush Phase (the default) or Timer; Phase with another FlushHz is no error", function()
		expect(Options.Config({}).Server.ClientFlush).toBe("Phase")
		expect(Options.Config({ Server = { ClientFlush = "Timer" } }).Server.ClientFlush).toBe("Timer")
		expect(messageOf(function()
			Options.Config({ Server = { ClientFlush = "phase" } })
		end)).toContain("Phase")
		expect(messageOf(function()
			Options.Config({ Server = { ClientFlush = true } })
		end)).toContain("Config.Server.ClientFlush")
		-- Gate sends PHASE only at 60 Hz. At any other rate the client keeps its timer,
		-- so the server can change FlushHz without changing ClientFlush.
		local fast = Options.Config({ Server = { Limits = { FlushHz = 120, RelFps = 120, UnrelFps = 120 } } })
		expect({ fast.Server.ClientFlush, fast.Server.Limits.FlushHz }).toEqual({ "Phase", 120 })
		local slow = Options.Config({ Server = { ClientFlush = "Phase", Limits = { FlushHz = 30 } } })
		expect(slow.Server.Limits.FlushHz).toBe(30)
		-- The same rule applies when the server changes only FlushHz in a later
		-- configuration.
		local current = Options.Config({})
		expect(Options.Config({ Server = { Limits = { FlushHz = 50 } } }, current).Server.Limits.FlushHz).toBe(50)
	end)

	it("takes FlushHz above 60 only with UnrelBps for a datagram on every flush", function()
		-- Even an empty datagram costs the minimum frame charge.
		local function limits(extra)
			local out = { RelFps = 240, UnrelFps = 240 }
			for key, value in extra do
				out[key] = value
			end
			return { Server = { Limits = out } }
		end
		expect(messageOf(function()
			Options.Config(limits({ FlushHz = 240 })) -- default UnrelBps of 16,384
		end)).toBe(
			"Signet: Config.Server.Limits.FlushHz 240 is above 60: UnrelBps must be at least 17067 for a datagram on every flush (each is charged at least 64 B and the client's copy refills at 0.9x), got UnrelBps 16384"
		)
		expect(messageOf(function()
			Options.Config(limits({ FlushHz = 240, UnrelBps = 17066 }))
		end)).toContain("UnrelBps must be at least 17067")
		expect(Options.Config(limits({ FlushHz = 240, UnrelBps = 17067 })).Server.Limits.UnrelBps).toBe(17067)
		-- At the default UnrelBps, 16,384 x 0.9 / 64 = 230.4. That
		-- covers 230 flushes a second.
		expect(Options.Config(limits({ FlushHz = 230 })).Server.Limits.FlushHz).toBe(230)
		expect(messageOf(function()
			Options.Config(limits({ FlushHz = 231 }))
		end)).toContain("UnrelBps must be at least 16427")
		expect(Options.Config(limits({ FlushHz = 120, UnrelBps = 8534 })).Server.Limits.FlushHz).toBe(120)
		expect(messageOf(function()
			Options.Config(limits({ FlushHz = 120, UnrelBps = 8533 }))
		end)).toContain("UnrelBps must be at least 8534")
		expect(Options.Config({ Server = { Limits = { UnrelBps = 1000 } } }).Server.Limits.UnrelBps).toBe(1000)
		-- A later configuration must still cover every flush at the existing FlushHz.
		local current = Options.Config(limits({ FlushHz = 240, UnrelBps = 20000 }))
		expect(messageOf(function()
			Options.Config({ Server = { Limits = { UnrelBps = 16384 } } }, current)
		end)).toContain("UnrelBps must be at least 17067 for a datagram on every flush")
	end)

	it("names every wrong type, with what it expected", function()
		for _, row in
			{
				{ "Config must be a table, got number 5", 5 },
				{ 'expected a non-empty string, got ""', { Server = { KickMessage = "" } } },
				{ "expected a non-empty string, got number 1", { Server = { KickMessage = 1 } } },
				{
					"expected a function (player) -> Vector3?, got boolean true",
					{ Server = { PlayerPosition = true } },
				},
				{ "must be seconds per Heartbeat > 0 (math.huge: off), got number 0", { Server = { ShieldCpu = 0 } } },
				{ "Config.Server.RotateEvery must be at least 1 s, got 0.5", { Server = { RotateEvery = 0.5 } } },
			}
		do
			local text = messageOf(function()
				Options.Config(row[2])
			end)
			expect(text).toContain(row[1])
		end
		expect(messageOf(function()
			event({ HandlerCpu = 1 })
		end)).toContain("HandlerCpu expected { PerSecond = seconds, Burst = seconds? }, got number 1")
		expect(messageOf(function()
			event({ HandlerCpu = { PerSecond = 0.1, Brust = 1 } })
		end)).toContain('HandlerCpu: unknown key "Brust" (valid: PerSecond, Burst)')
		expect(messageOf(function()
			event({ Delivery = "Latest", LatestKey = 5 }, "ToClient")
		end)).toContain("LatestKey expected the name of a payload field (string), got number 5")
	end)

	it("layers over the current config without mutating it", function()
		local current = Options.Config({ Server = { Policy = "Report" } })
		local next = Options.Config({ Debug = { ProfileDetail = true } }, current)
		expect(next.Server.Policy).toBe("Report")
		expect(next.Debug.ProfileDetail).toBe(true)
		expect(current.Debug.ProfileDetail).toBe(false)
	end)
end)
