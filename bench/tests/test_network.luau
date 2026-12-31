-- Checks impairment labels and preset settings, including the native library load
-- order.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")

local Impairment = luau.load(fs.readFile(process.args[1] or "bench/src/Shared/Impairment.luau"))()
local Scheduler = require("../tools/sim/Scheduler")
local Net = require("../tools/sim/Net")

local tests = 0
local function is(a: any, b: any, what: string)
	assert(a == b, `{what}: {a} ~= {b}`)
	tests += 1
end
local function decode(text: string): any
	return serde.decode("json", text)
end
local function record(values: { [string]: number }, name: string?): string
	return serde.encode("json", { Values = values, Name = name, By = "test" })
end
local function values(overrides: { [string]: number }?): { [string]: number }
	local out = {}
	for _, key in Impairment.KEYS do
		out[key] = 0
	end
	for key, v in overrides or {} do
		out[key] = v
	end
	return out
end

for _, id in Impairment.PRESET_ORDER do
	local preset = Impairment.PRESETS[id]
	for _, key in Impairment.KEYS do
		local v = preset[key]
		is(type(v) == "number" and v >= 0 and v <= Impairment.RANGES[key], true, `{id}.{key} inside the engine's range`)
	end
	is(Impairment.NameOf(preset), id, `{id} reads back as itself`)
end
is(Impairment.PRESETS["4G"].InboundNetworkMinDelayMs, 45, "4G inbound delay")
is(Impairment.PRESETS["4G"].OutboundNetworkLossPercent, 0.5, "4G outbound loss")
is(Impairment.PRESETS.Bad3G.OutboundNetworkMinDelayMs, 180, "Bad 3G outbound delay")

is(Impairment.Read(nil, decode).Recorded, false, "no attribute")
is(Impairment.Read(nil, decode).Error, nil, "no attribute is no error")
is(Impairment.Read(45, decode).Error ~= nil, true, "a number attribute is an error")
is(Impairment.Read("{not json", decode).Recorded, false, "bad JSON")
is(string.find(Impairment.Read("{not json", decode).Error, "not JSON", 1, true) ~= nil, true, "bad JSON says so")
local missing = values({ InboundNetworkMinDelayMs = 45 })
missing.IncomingReplicationLag = nil
is(Impairment.Read(record(missing), decode).Recorded, false, "a member missing")
is(Impairment.Read(record(values({ InboundNetworkJitterMs = -1 })), decode).Recorded, false, "a negative value")
local read = Impairment.Read(record(values(Impairment.PRESETS["4G"]), "4G"), decode)
is(read.Recorded, true, "a whole record")
is(read.Values.OutboundNetworkJitterMs, 30, "its values")
is(read.Name, "4G", "its name")
is(read.By, "test", "who applied it")

is(Impairment.NameOf(values()), nil, "every value 0 is clean")
local custom = values({ InboundNetworkMinDelayMs = 45, OutboundNetworkMinDelayMs = 45 })
is(
	Impairment.NameOf(custom),
	"custom: inbound delay 45 ms, jitter 0 ms, loss 0 %; outbound delay 45 ms, jitter 0 ms, loss 0 %",
	"other values are custom, in words"
)
is(Impairment.Describe(values({ IncomingReplicationLag = 0.15 })), "replication lag 0.15 s", "the lag alone")
is(Impairment.Describe(values()), "no impairment", "nothing")
-- One mismatched value rules out an exact preset match.
is(Impairment.NameOf(values({
	InboundNetworkMinDelayMs = 45,
	InboundNetworkJitterMs = 20,
	InboundNetworkLossPercent = 0.4,
	OutboundNetworkMinDelayMs = 55,
	OutboundNetworkJitterMs = 30,
	OutboundNetworkLossPercent = 0.4,
})) ~= "4G", true, "a clamped or edited preset is custom")

-- Recorded values take precedence. Without them, a name or ping can still rule out a
-- clean network.
local function label(attribute: any, configured: string?, studio: boolean?, ping: number?)
	return Impairment.Label(Impairment.Read(attribute, decode), configured, studio, ping)
end
local g4 = record(Impairment.PRESETS["4G"], "4G")
local l = label(g4, "4G", true, 125)
is(l.Network, "4G", "recorded 4G")
is(l.Status, "applied", "applied")
is(l.Note, nil, "agrees with the config")
is(string.sub(l.Text, 1, 8), "4G/LTE: ", "named in words")
l = label(g4, "Bad3G", true, 125)
is(l.Network, "4G", "the record wins over the config")
is(string.find(l.Note, 'Config.Impairment is "Bad3G", but the applier recorded 4G', 1, true) ~= nil, true, "said")
l = label(record(values()), "4G", true, 0.3)
is(l.Network, nil, "recorded nothing applied: clean")
is(l.Status, "none applied", "none applied")
is(l.Note ~= nil, true, "a config that disagrees is said")
l = label(nil, "4G", true, 0.3)
is(l.Network, "4G (not recorded)", "a name with nothing recorded is not that preset and not clean")
is(l.Status, "not recorded", "not recorded")
l = label(nil, nil, true, 61.4)
is(l.Network, "not recorded (ping 61 ms)", "a Studio ping with nothing recorded is not clean")
is(label(nil, nil, true, 19.9).Network, nil, "below the ping rule: clean")
is(label(nil, nil, false, 61.4).Network, nil, "a live server's ping is its own: clean")
is(label(nil, nil, true, nil).Network, nil, "no ping read")
l = label("{bad", nil, true, 0.4)
is(l.Network, nil, "an unreadable record with nothing else: clean")
is(l.Note ~= nil, true, "with the reason")
is(label("{bad", "4G", true, 0.4).Network, "4G (not recorded)", "an unreadable record with a name")
is(label(record(custom), nil, true, 90).Network, Impairment.NameOf(custom), "custom values")
l = label(g4, nil, true, 0.8)
is(l.Network, "record disagrees (ping 1 ms)", "a 4G record with a loopback ping")
is(l.Status, "record disagrees", "said as such")
is(l.Note ~= nil, true, "and warned")
is(label(g4, nil, false, 0.8).Network, "record disagrees (ping 1 ms)", "on a live server too")
is(
	label(record(values()), nil, true, 153).Network,
	"record disagrees (ping 153 ms)",
	"a zero record with a 153 ms ping"
)
is(label(record(values()), nil, false, 153).Network, nil, "a live server's ping is its own: clean")
is(label(record(values()), nil, true, 19.9).Network, nil, "a zero record below the ping rule: clean")
is(label(g4, nil, true, 20).Network, "4G", "a 4G record at the ping rule: 4G")
local low = label(record(values({ InboundNetworkMinDelayMs = 30, OutboundNetworkMinDelayMs = 29 })), nil, true, 1)
is(string.sub(low.Network or "", 1, 7), "custom:", "delays under every preset's: the record stands")
is(
	label(record(values({ InboundNetworkLossPercent = 0.5 })), nil, true, 1).Network ~= nil,
	true,
	"loss alone, loopback ping: the record stands"
)

is(Impairment.Median({}), nil, "median of nothing")
is(Impairment.Median({ 3, 1, 2 }), 2, "odd median")
is(Impairment.Median({ 4, 1, 2, 3 }), 2.5, "even median")

local configSource = fs.readFile("bench/src/Config.luau")
local function configWith(preset: string, impairment: string?): any
	local source, n = string.gsub(configSource, "\n\tPreset = nil,", `\n\tPreset = "{preset}",`)
	assert(n == 1, "Config's Preset line")
	if impairment then
		source, n = string.gsub(source, "\n\tImpairment = nil,", `\n\tImpairment = "{impairment}",`)
		assert(n == 1, "Config's Impairment line")
	end
	local warned = {}
	-- selene: allow(global_usage) -- Config's own globals, with warn captured
	local env = setmetatable({
		warn = function(text)
			table.insert(warned, text)
		end,
	}, { __index = _G })
	local config = luau.load(source, { environment = env })()
	is(#warned, 0, `{preset}: no warning`)
	return config
end
for preset, network in { ImpairedWiFi = "HomeWiFi", Impaired4G = "4G", Impaired3G = "Bad3G" } do
	local c = configWith(preset)
	is(c.Impairment, network, `{preset} names its network`)
	is(Impairment.PRESETS[c.Impairment] ~= nil, true, `{preset}'s network is a preset of Shared/Impairment`)
	is(c.Duration, 30, `{preset}: 30 s windows`)
	is(c.Repeat, 3, `{preset}: three rounds`)
	is(table.concat(c.Libraries, ","), "RemoteEvent,Blink,Zap,Courier,Signet,SignetOff", `{preset} setups`)
	is(
		table.concat(c.Scenarios, ","),
		"EntitiesMoving20,EntitiesMoving60,MixedStrings,RpcRoundTrip,InstanceRefs,ManyEvents",
		`{preset} scenarios`
	)
	is(c.RelaxLimits, true, `{preset}: raised limits`)
end
do
	local c = configWith("LiveState")
	is(
		table.concat(c.Libraries, ","),
		"RemoteEvent,Blink,Zap,Courier,Lync,Satset,Signet,SignetOff",
		"LiveState setups, Signet's entries last"
	)
	is(c.Scenarios, "StateSync", "LiveState: S12's group")
	is(c.RelaxLimits, true, "LiveState: raised limits")
	is(c.Repeat, 3, "LiveState: three rounds")
	is(c.Duration, 10, "LiveState: the live windows")
	is(c.KeyedJoinAt <= c.Duration / 2, true, "LiveState: the rejoin inside the window's first half")
	is(c.MinPlayers, 1, "LiveState: one client")
	is(c.Impairment, nil, "LiveState: no network named")
end
do
	local c = configWith("LiveCpu")
	is(
		table.concat(c.Libraries, ","),
		"RemoteEvent,Courier,Zap,Blink,BlinkBlox,Signet,SignetSigned,SignetOff",
		"LiveCpu setups, Signet's three entries last"
	)
	is(
		table.concat(c.Scenarios, ","),
		"EntitiesMoving20,EntitiesMoving60,Booleans,SmallEvents,SmallEventsStress,Burst",
		"LiveCpu: the ranked CPU cells"
	)
	is(c.Ballast, "All", "LiveCpu: the whole field as ballast")
	is(c.LoadAll, true, "LiveCpu: every library set up before the first pair")
	is(c.Repeat, 3, "LiveCpu: three rounds")
	is(c.RelaxLimits, true, "LiveCpu: raised limits")
end
do
	local c = configWith("LiveBlake3")
	is(table.concat(c.Libraries, ","), "Signet,SignetBlake3", "LiveBlake3 setups: Signet, then its Blake3 copy")
	is(
		table.concat(c.Scenarios, ","),
		"EntitiesMoving20,EntitiesMoving60,Booleans,SmallEvents,SmallEventsStress,Burst",
		"LiveBlake3: the ranked CPU cells"
	)
	is(c.Ballast, "All", "LiveBlake3: the whole field as ballast")
	is(c.LoadAll, true, "LiveBlake3: every library set up before the first pair")
	is(c.Repeat, 6, "LiveBlake3: six rounds")
	is(c.RelaxLimits, true, "LiveBlake3: raised limits")
	is(c.Baseline, configWith("LiveCpu").Baseline, "LiveBlake3: LiveCpu's baseline")
end
do
	local c, plain = configWith("LiveAll"), luau.load(configSource)()
	is(
		table.concat(c.Libraries, ","),
		"All,SignetSigned,SignetOff,Warp10",
		"LiveAll: every library, then Signet's two variants, then Warp10"
	)
	is(c.Ballast, nil, "LiveAll: no ballast")
	is(c.Scenarios, "All", "LiveAll: every scenario")
	is(c.RelaxLimits, true, "LiveAll: raised limits")
	for _, key in { "Baseline", "Warmup", "Gap", "Duration", "Drain", "Quiet" } do
		is(c[key], plain[key], `LiveAll: the default {key}`)
	end
	is(c.MinPlayers, 1, "LiveAll: one client")
end
for _, name in { "LiveAll", "LiveState", "Pilot" } do
	local c = configWith(name)
	is(c.LoadAll, true, `{name}: every library set up first`)
	is(c.Ballast, nil, `{name}: no ballast`)
end
for _, name in { "Security", "LiveSecurity" } do
	is(configWith(name).LoadAll, false, `{name}: each library at its turn`)
end
local nativeOf: { [string]: boolean } = {}
local function scanNative(path: string): boolean
	if fs.isDir(path) then
		for _, entry in fs.readDir(path) do
			if scanNative(`{path}/{entry}`) then
				return true
			end
		end
		return false
	end
	if not string.match(path, "%.luau?$") then
		return false
	end
	local source = fs.readFile(path)
	return string.find(source, "^%s*%-%-!native") ~= nil
		or string.find(source, "\n%s*%-%-!native") ~= nil
		or string.find(source, "@native", 1, true) ~= nil
end
local function hasNative(lib: string): boolean
	if nativeOf[lib] == nil then
		local folders = { [`bench/vendor/{lib}`] = true, [`bench/generated/{lib}`] = true }
		local adapter = `bench/src/Adapters/{lib}.luau`
		if fs.isFile(adapter) then
			local source = fs.readFile(adapter)
			for name in string.gmatch(source, "Vendor%.(%w+)") do
				folders[`bench/vendor/{name}`] = true
			end
			for name in string.gmatch(source, "Generated%.(%w+)") do
				folders[`bench/generated/{name}`] = true
			end
		end
		local found = false
		for folder in folders do
			if fs.isDir(folder) and scanNative(folder) then
				found = true
				break
			end
		end
		nativeOf[lib] = found
	end
	return nativeOf[lib]
end
-- Include vendored and generated native code and libraries with neither.
is(hasNative("Warp10"), true, "native code: Warp10's vendored modules")
is(hasNative("Blink"), true, "native code: Blink's generated modules")
is(hasNative("NetRayCompile"), true, "native code: NetRay Compile's generated modules")
is(hasNative("Red"), false, "no native code: Red")
is(hasNative("RemoteEvent"), false, "no native code: RemoteEvent")
is(hasNative("CpuCalibration"), false, "no native code: CpuCalibration")
do
	local SIGNET = { Signet = true, SignetSigned = true, SignetOff = true, SignetBlake3 = true }
	local names = {}
	for name in string.gmatch(configSource, "\n\t(%w+) = live%(") do
		table.insert(names, name)
	end
	for name in string.gmatch(configSource, "\n\t(%w+) = impaired%(") do
		table.insert(names, name)
	end
	is(#names >= 10, true, `every live and impaired preset found ({#names})`)
	is(table.find(names, "LiveState") ~= nil, true, "LiveState is a live preset")
	for _, name in names do
		local c = configWith(name)
		local libs = c.Libraries
		if type(libs) ~= "table" then
			continue
		end
		-- test_loadall_sim checks Signet's setup order under LoadAll.
		if c.LoadAll then
			local others, signet = {}, {}
			for _, lib in libs do
				table.insert(if SIGNET[lib] then signet else others, lib)
			end
			libs = table.move(signet, 1, #signet, #others + 1, others)
		end
		local firstSignet, lastNative = math.huge, 0
		for i, lib in libs do
			if SIGNET[lib] then
				firstSignet = math.min(firstSignet, i)
			elseif hasNative(lib) then
				lastNative = i
			end
		end
		is(
			firstSignet == math.huge or firstSignet > lastNative,
			true,
			`{name}: Signet's entries after every library with native code`
		)
		local ranked = table.find(libs, "Signet")
		for _, variant in { "SignetSigned", "SignetOff", "SignetBlake3" } do
			local at = table.find(libs, variant)
			is(at == nil or ranked == nil or ranked < at, true, `{name}: Signet listed before {variant}`)
		end
	end
end
do
	local SIGNET = { Signet = true, SignetSigned = true, SignetOff = true, SignetBlake3 = true }
	local registry = fs.readFile("bench/src/Adapters/init.luau")
	local function list(name: string): { string }
		local body = string.match(registry, `\nlocal {name} = (%b\{\})`)
		assert(body, `Adapters/init.luau's {name}`)
		local out = {}
		for entry in string.gmatch(body, '\n\t"(%w+)",') do
			table.insert(out, entry)
		end
		return out
	end
	local order, apart = list("ORDER"), list("APART")
	is(#order >= 20, true, `ORDER read ({#order} entries)`)
	is(table.find(apart, "SignetOff") ~= nil, true, "SignetOff is apart (by name only)")
	is(table.find(apart, "SignetSigned") ~= nil, true, "SignetSigned is apart (by name only)")
	is(table.find(apart, "SignetBlake3") ~= nil, true, "SignetBlake3 is apart (by name only)")
	for _, entry in fs.readDir("bench/src/Adapters") do
		local name = string.match(entry, "^(%w+)%.luau$")
		if name and name ~= "init" then
			is(table.find(order, name) ~= nil or table.find(apart, name) ~= nil, true, `{name} is in ORDER or APART`)
		end
	end
	local firstSignet, lastOther = math.huge, 0
	for i, lib in order do
		if SIGNET[lib] then
			firstSignet = math.min(firstSignet, i)
		else
			lastOther = i
		end
	end
	is(firstSignet ~= math.huge and firstSignet > lastOther, true, `ORDER: Signet's entries after every other library`)
	is(order[1], "RemoteEvent", "ORDER: RemoteEvent (no native code) first")
	is(order[#order], "Signet", "ORDER: the Signet entry last")
	is(table.find(order, "SignetBlake3"), nil, 'ORDER: SignetBlake3 is not in "All"')
	local liveAll = configWith("LiveAll")
	is(#liveAll.Skip, 0, "LiveAll skips no library")
	local expanded = {}
	-- Expanding All must leave explicit entries in place so Warp10 runs last.
	for _, lib in liveAll.Libraries do
		if lib == "All" then
			for _, name in order do
				if not table.find(liveAll.Libraries, name) then
					table.insert(expanded, name)
				end
			end
		else
			table.insert(expanded, lib)
		end
	end
	is(#expanded, 24, "LiveAll sets up 24 entries: the field of ORDER and Signet's two variants")
	is(expanded[#expanded], "Warp10", "LiveAll runs Warp10 last")
	is(table.find(expanded, "SignetBlake3"), nil, "LiveAll never sets SignetBlake3 up")
end
-- Check every live preset against the list of runs with multiple rounds.
do
	local several = {}
	for _, kind in { "live", "impaired" } do
		for name in string.gmatch(configSource, `\n\t(%w+) = {kind}%(`) do
			if configWith(name).Repeat ~= 1 then
				table.insert(several, name)
			end
		end
	end
	table.sort(several)
	is(
		table.concat(several, ","),
		"Impaired3G,Impaired4G,ImpairedWiFi,LiveAll,LiveBlake3,LiveCpu,LiveShort,LiveState",
		"the live presets with more than one round"
	)
	for _, kind in { "live", "impaired" } do
		for name in string.gmatch(configSource, `\n\t(%w+) = {kind}%(`) do
			local c = configWith(name)
			if name == "LiveAll" or name == "LiveShort" then
				is(c.Repeat, 2, `{name}: two rounds`)
				is(c.ByScenario, name ~= "LiveShort", `{name}: scenario by scenario`)
				-- Allocations cost less early in a run. Put client scenarios first so
				-- the server measurements start later.
				local cells = table.clone(c.Remeasure.Cells.Client)
				table.move(c.Remeasure.Cells.Server, 1, #c.Remeasure.Cells.Server, #cells + 1, cells)
				is(table.concat(c.LaterRounds, ","), table.concat(cells, ","), `{name}: the second round's eight cells`)
			else
				is(c.LaterRounds, nil, `{name}: every scenario in every round`)
			end
			-- A reading settles when its floor is within 25% of the total or 1 ms/s.
			if c.Remeasure then
				is(c.Remeasure.Rel, 0.25, `{name}: Remeasure.Rel`)
				is(c.Remeasure.Abs, 1, `{name}: Remeasure.Abs`)
			end
		end
	end
end
for _, kind in { "live", "impaired" } do
	for name in string.gmatch(configSource, `\n\t(%w+) = {kind}%(`) do
		is(configWith(name).Capture, true, `{name}: the capture on`)
	end
end
do
	local source = string.gsub(configSource, "\n\tRounds = nil,", "\n\tRounds = 1,")
	local c = luau.load((string.gsub(source, "\n\tPreset = nil,", '\n\tPreset = "LiveAll",')))()
	is(c.Repeat, 1, "LiveAll with Rounds = 1: one round")
end
is(configWith("LiveCpu", "4G").Impairment, nil, "a live preset names no network, whatever the key says")
is(configWith("Security", "4G").Impairment, "4G", "a Studio preset keeps the key as written")

local REMOTE, UREMOTE = {}, {}
local function newNet(c: any?): any
	local net = setmetatable({
		server = {
			state = { [REMOTE] = { ClassName = "RemoteEvent" }, [UREMOTE] = { ClassName = "UnreliableRemoteEvent" } },
		},
	}, Net)
	if c then
		net:setConditions(c)
	end
	return net
end
local function conditions(delay: number, jitter: number, loss: number, lag: number?): any
	return {
		S2C = { Delay = delay, Jitter = jitter, Loss = loss },
		C2S = { Delay = delay, Jitter = jitter, Loss = loss },
		Lag = lag or 0,
	}
end
local sendCount = 0
local function items(spec: { { boolean | number } }, from: any?): { any }
	local out = {}
	for i, s in spec do
		sendCount += 1
		out[i] = {
			kind = "event",
			remote = if s[1] then REMOTE else UREMOTE,
			bytes = s[2],
			id = i,
			from = from,
			sent = sendCount,
		}
	end
	return out
end
local function ids(list: { any }): string
	local out = {}
	for _, it in list do
		table.insert(out, tostring(it.id))
	end
	return table.concat(out, ",")
end

-- Without impairment the queue passes through unchanged.
Scheduler.now = 10
local plain = items({ { true, 10 }, { false, 10 } })
is(newNet():_arrive(plain, "c", "S2C"), plain, "no conditions: the same queue")
is(newNet():pingOf(nil, nil), 0, "no conditions: ping 0")

local zero = newNet(conditions(0, 0, 0))
is(
	ids(zero:_arrive(items({ { true, 10 }, { false, 10 }, { true, 5000 }, { false, 20 } }), "c", "S2C")),
	"1,2,3,4",
	"zero"
)

-- Hold the entire queue until the delay expires.
local delayed = newNet(conditions(45, 0, 0))
is(#delayed:_arrive(items({ { true, 10 }, { false, 10 } }), "c", "S2C"), 0, "not before the delay")
Scheduler.now = 10.044
is(#delayed:_arrive({}, "c", "S2C"), 0, "not 1 ms before")
Scheduler.now = 10.045
is(ids(delayed:_arrive({}, "c", "S2C")), "1,2", "at the delay, in send order")
is(delayed:pingOf(nil, nil), 0.09, "ping: both directions' delays")
is(newNet(conditions(45, 20, 0)):pingOf(nil, nil), 0.11, "ping: plus half of both jitters")
is(newNet(conditions(0, 0, 0, 0.15)):pingOf(nil, nil), 0, "ping: not the replication lag")
Scheduler.now = 20
local lagged = newNet(conditions(0, 0, 0, 0.15))
is(#lagged:_arrive(items({ { true, 10 } }, "a"), nil, "C2S"), 0, "the lag delays")
Scheduler.now = 20.15
is(#lagged:_arrive({}, nil, "C2S"), 1, "by the lag")

-- Jitter must respect order and the minimum delay.
local jittery = newNet(conditions(30, 40, 0))
local seen, last = 0, -1
for frame = 0, 599 do
	Scheduler.now = 100 + frame / 60
	local batch = items({ { true, 50 }, { false, 50 } })
	for _, it in batch do
		it.sentAt = Scheduler.now
	end
	for _, it in jittery:_arrive(batch, "c", "S2C") do
		is(it.sent > last, true, "delivered in send order, reliable and unreliable alike")
		is(it.at >= it.sentAt + 0.03 - 1e-9, true, "never before the delay")
		last = it.sent
		seen += 1
	end
end
is(seen > 1100, true, "jittered items arrive")

-- A lost reliable packet delays every reliable item behind it. Lost unreliable items
-- drop immediately.
local lossy = newNet(conditions(20, 0, 49))
local relAt, dropped, unrelLate = -1, 0, 0
local sentU = 0
for frame = 0, 599 do
	Scheduler.now = 200 + frame / 60
	local batch = items({ { true, 800 }, { true, 800 }, { false, 100 }, { false, 2500 } })
	sentU += 2
	local before = lossy.netStats.DroppedItems
	for _, it in lossy:_arrive(batch, "c", "S2C") do
		if it.remote == REMOTE then
			is(it.sent > relAt, true, "the reliable stream is delivered in send order")
			relAt = it.sent
		elseif it.at > Scheduler.now + 0.02 + 1e-9 then
			unrelLate += 1
		end
	end
	dropped += lossy.netStats.DroppedItems - before
end
local stats = lossy.netStats
is(stats.LostReliable > 0, true, "reliable packets are lost and resent")
is(stats.LostUnreliable > 0, true, "unreliable packets are lost")
is(dropped, stats.DroppedItems, "dropped items counted")
is(dropped > 0 and dropped < sentU, true, "some unreliable items dropped, not all")
is(unrelLate, 0, "an unreliable item is never held up by a resend")
local maxAt = 0
for _, it in lossy.inflightS2C.c do
	maxAt = math.max(maxAt, it.at - Scheduler.now)
end
is(maxAt > 0.02 + 1e-9, true, "a resend keeps reliable items in flight past the delay")
-- With 40 one-packet items at 50 % loss, every arrival is the delay plus a whole number
-- of resends.
for _, case in { { 0, 0.033 }, { 20, 0.073 } } do
	local delay, resend = case[1], case[2]
	local resent = newNet(conditions(delay, 0, 50))
	Scheduler.now = 500
	local spec = {}
	for i = 1, 40 do
		spec[i] = { true, 1200 }
	end
	local most, whole = 0, true
	for _, it in resent:_schedule(items(spec), "r", "S2C", Scheduler.now) do
		local k = (it.at - Scheduler.now - delay / 1000) / resend
		whole = whole and math.abs(k - math.round(k)) < 1e-6
		most = math.max(most, math.round(k))
	end
	is(whole, true, `{delay} ms: each arrival is the delay plus whole resends of {resend * 1000} ms`)
	is(most >= 1, true, `{delay} ms: some packets were resent`)
end
local spans = newNet(conditions(0, 0, 0))
Scheduler.now = 300
spans:_arrive(items({ { false, 2500 } }), "c", "S2C")
is(spans.netStats.Packets, 3, "2,500 B: three packets")
spans:_arrive(items({ { true, 600 }, { true, 600 }, { true, 1 } }), "c", "S2C")
is(spans.netStats.Packets, 5, "600 + 600 fill one packet, 1 B opens the next")

-- Merge arrivals in order from separate client connections.
local c2s = newNet(conditions(10, 0, 0))
Scheduler.now = 400
local queue = items({ { true, 10 }, { true, 10 } }, "a")
for _, it in items({ { true, 10 } }, "b") do
	it.id = 3
	table.insert(queue, it)
end
is(#c2s:_arrive(queue, nil, "C2S"), 0, "C2S waits for its delay")
Scheduler.now = 400.01
is(ids(c2s:_arrive({}, nil, "C2S")), "1,2,3", "C2S: both clients, in send order")
is(c2s.pipes.a ~= nil and c2s.pipes.b ~= nil, true, "one connection per client")

local ok = pcall(function()
	newNet(conditions(0, 0, 100))
end)
is(ok, false, "a loss of 100 % is refused")

local World = require("../tools/sim/World")
local Signal = require("../tools/sim/Signal")

-- Allocate until fresh weak references clear twice, as in Collect.spec.
local function collect()
	for _ = 1, 2 do
		local sentinel = setmetatable({ {} }, { __mode = "v" })
		while sentinel[1] ~= nil do
			local _junk = table.create(16, 0)
		end
	end
end
local function count(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local S = World.new({ label = "S", isServer = true, out = function() end })
local players = S.getService("Players")

local held = setmetatable({}, { __mode = "k" })
local resumed = false
local conn
-- Use a separate function so no register in this chunk retains the Player.
local function destroyedPlayer()
	local function make()
		local p = S.new("Player")
		S.rawSetParent(p, players)
		conn = S.signal(p, "AncestryChanged"):Connect(function()
			local _ = p
		end)
		S.methods.GetAttributeChangedSignal(p, "X"):Connect(function()
			local _ = p
		end)
		S.methods.AddTag(p, "Tagged")
		Scheduler.spawn(function()
			S.methods.WaitForChild(p, "Never")
			resumed = true
		end)
		held[p] = true
		return p
	end
	local p = make()
	is(#S.methods.GetTagged(p, "Tagged"), 1, "tagged before Destroy")
	local pending = Scheduler.pending()
	S.methods.Destroy(p)
	is(conn.Connected, false, "Destroy disconnects the Instance's connections")
	is(#S.methods.GetTagged(p, "Tagged"), 0, "a destroyed Instance leaves CollectionService")
	is(Scheduler.pending(), pending - 1, "its infinite WaitForChild timer leaves the scheduler")
end
destroyedPlayer()
collect()
is(count(held), 0, "a destroyed Player that only its own connections held is collected")
is(resumed, false, "an infinite WaitForChild on a destroyed Instance never resumes")

do
	local q = S.new("Folder")
	local got = "pending"
	Scheduler.spawn(function()
		got = tostring(S.methods.WaitForChild(q, "Never", 0.5))
	end)
	S.methods.Destroy(q)
	Scheduler.now += 1
	Scheduler.runTimers()
	is(got, "nil", "a timed WaitForChild resumes with nil at its timeout")
end

do
	local woken = 0
	local owned = Scheduler.taskFor("Gone")
	for _ = 1, 3 do
		owned.delay(0.1, function()
			woken += 1
		end)
	end
	local before = Scheduler.pending()
	Scheduler.dropOwner("Gone")
	is(Scheduler.pending(), before - 3, "dropOwner takes the owner's timers out")
	owned.delay(0, function()
		woken += 1
	end)
	Scheduler.now += 1
	Scheduler.runTimers()
	is(woken, 0, "a dropped owner's timers never resume")
	is(Signal.new("x"):HasConnections(), false, "a fresh signal has no connections")
end

do
	local net = Net.new(S)
	local c1 = World.new({ label = "C1", isServer = false, out = function() end })
	local c2 = World.new({ label = "C2", isServer = false, out = function() end })
	for _, w in { c1, c2 } do
		net:addClient(w)
		net:pair(w, S.game, w.game, true)
	end
	local sp2 = S.new("Player")
	S.rawSetParent(sp2, players)
	local cp2 = c2.new("Player")
	net:bindPlayer(c2, sp2, cp2)
	local copy = c1.new("Player")
	net:pair(c1, sp2, copy, true)
	local remote = S.new("RemoteEvent")
	net.pendingServerEvents[remote] = { { player = sp2, args = { n = 0 } }, { player = "other", args = { n = 0 } } }
	table.insert(net.serverQueue, { kind = "event", from = c2, remote = remote, args = { n = 0 }, bytes = 0 })
	table.insert(net.serverQueue, { kind = "event", from = c1, remote = remote, args = { n = 0 }, bytes = 0 })
	net:removeClient(c2)
	is(table.find(net.clients, c2), nil, "the client leaves the client list")
	is(net.playerOf[c2], nil, "its Player binding goes")
	is(net.clientOfPlayer[sp2], nil, "its Player maps to no client")
	is(net.toClient[c2] == nil and net.toServer[c2] == nil and net.pinned[c2] == nil, true, "its maps go")
	is(net.clientQueues[c2] == nil and net.pendingClientEvents[c2] == nil, true, "its queues go")
	is(net.toClient[c1][sp2], nil, "another client's mapping of its Player goes")
	is(net.toServer[c1][copy], nil, "and back")
	is(net.pinned[c1][sp2], nil, "and its pin")
	is(#net.pendingServerEvents[remote], 1, "its events waiting for a listener are dropped")
	is(#net.serverQueue, 1, "what it sent that has not arrived never arrives")
	is(net.serverQueue[1].from, c1, "the other client's send stays")
	-- A departed world cannot send or receive a call reply.
	c2.net.fireServer(c2, c2.new("RemoteEvent"), { n = 0 })
	is(#net.serverQueue, 1, "a departed world's FireServer goes nowhere")
	local answered = false
	local caller = coroutine.create(function()
		c2.net.invokeServer(c2, c2.new("RemoteFunction"), { n = 0 })
		answered = true
	end)
	coroutine.resume(caller)
	is(answered or coroutine.status(caller) ~= "suspended", false, "a departed world's InvokeServer never returns")

	local folder = S.new("Folder")
	S.state[folder].Name = "Late"
	S.methods.SetAttribute(folder, "Made", "late")
	S.rawSetParent(folder, S.getService("ReplicatedStorage"))
	local c3 = World.new({ label = "C2.2", isServer = false, out = function() end })
	net:addClient(c3)
	net:mirrorClient(c3)
	local mirrored = c3.methods.FindFirstChild(c3.getService("ReplicatedStorage"), "Late")
	is(mirrored ~= nil, true, "a joining client gets what the server made before it joined")
	is(mirrored and c3.methods.GetAttribute(mirrored, "Made"), "late", "with its attributes")
	is(net.toClient[c3][S.getService("Players")], c3.getService("Players"), "and the services paired")
end

do
	local encoding = S.getService("EncodingService")
	local digest = S.methods.ComputeBufferHash(encoding, buffer.fromstring("abc"), nil)
	is(typeof(digest), "buffer", "ComputeBufferHash returns a buffer")
	is(buffer.len(digest), 32, "of the digest's 32 bytes")
	is(buffer.readu32(digest, 0), 0xacb33764, "BLAKE3 of abc, its first word")
	is(S.methods.ComputeStringHash(encoding, "abc", nil), buffer.tostring(digest), "ComputeStringHash: the same bytes")
end

-- Live code mode preserves builtin fastcalls and native compilation for the kernel
-- probe.
do
	local LOOP = [[
local bxor, lrot, bor = bit32.bxor, bit32.lrotate, bit32.bor
return function(n)
	local a, b, c, d = 0x61707865, 0x3320646E, 0x79622D32, 0x6B206574
	for i = 1, n do
		a = bor(a + b, 0)
		d = lrot(bxor(d, a), 16)
		c = bor(c + d + i, 0)
		b = lrot(bxor(b, c), 12)
	end
	return bxor(a, b, c, d)
end
]]
	local W = World.new({ label = "S.live", isServer = true, out = function() end, liveCode = true })
	local folder = W.new("Folder")
	local function probe(source: string): (number) -> number
		local m = W.new("ModuleScript")
		W.state[m].props.Source = source
		W.rawSetParent(m, folder)
		return W.require(m)
	end
	local interpreted, native = probe("--!strict\n" .. LOOP), probe("--!native\n--!strict\n" .. LOOP)
	is(W.liveCode.native, 1, "one of the two compiled with native code")
	local function best(f: (number) -> number): number
		local t = math.huge
		for _ = 1, 7 do
			local t0 = os.clock()
			f(4096)
			t = math.min(t, os.clock() - t0)
		end
		return t
	end
	local ratio = best(interpreted) / best(native)
	is(ratio >= 3, true, `plain over native {string.format("%.2f", ratio)}, at least 3 (Select's threshold is 1.6)`)
end

print(`test_network: {tests} checks passed`)
