--!strict
-- Checks numeric codecs across floating-point modes against
-- a receiver that rounds to nearest.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local F = require("./emu/Fenv")
local Loader = require("./emu/Loader")
local Xform = require("./emu/Xform")

local Codec = {}

local CONFIGS = {
	{ id = "rz", mode = "rz", fuse = "none" },
	{ id = "ru", mode = "ru", fuse = "none" },
	{ id = "rd", mode = "rd", fuse = "none" },
	{ id = "x87", mode = "x87", fuse = "none" },
	{ id = "fma", mode = "rn", fuse = "all" },
	{ id = "fmamod", mode = "rn", fuse = "mod" },
	{ id = "rz+fma", mode = "rz", fuse = "all" },
}

-- Use a repeatable linear congruential generator with glibc's constants.
local seed = 0
local function rnd(): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed / 2147483648
end
local function rndInt(lo: number, hi: number): number
	return lo + math.floor(rnd() * (hi - lo + 1))
end

-- Combine fixed ranges and steps with seeded random cases.
local function floatParams(): { { number } }
	local ranges = {
		{ 0, 1 },
		{ -1, 1 },
		{ 0, 360 },
		{ -180, 180 },
		{ 0, 2 * math.pi },
		{ -100, 100 },
		{ 0, 1000 },
		{ -math.pi, math.pi },
		{ 0, 0.3 },
		{ 0, 0.7 },
		{ -0.5, 2.5 },
		{ 0, 100.1 },
	}
	local steps = {}
	for k = 1, 299 do
		table.insert(steps, 1 / k)
	end
	for _, k in { 511, 1023, 4095, 65535, 65536, 1000, 10000, 100000, 1e6 } do
		table.insert(steps, 1 / k)
	end
	for _, s in { 0.1, 0.05, 0.01, 0.001, 0.2, 0.3, 0.25, 1e-4, 0.02, 0.003, math.pi / 180, 2 * math.pi / 65536, 0.125 } do
		table.insert(steps, s)
	end
	table.insert(steps, 1 / 3)
	table.insert(steps, 2 / 3)
	local params = {}
	for _, range in ranges do
		for _, s in steps do
			if (range[2] - range[1]) / s < 2 ^ 32 then
				table.insert(params, { range[1], range[2], s })
			end
		end
	end
	seed = 1
	local function rounded(x: number, digits: number): number
		local scale = 10 ^ digits
		return math.floor(x * scale + 0.5) / scale
	end
	for _ = 1, 3000 do
		local a = rounded(-500 * rnd(), rndInt(0, 3))
		local b = rounded(500 * rnd(), rndInt(0, 3))
		local s = if rnd() < 0.5 then 10 ^ -rndInt(0, 4) * rndInt(1, 9) else 1 / rndInt(1, 70000)
		if b > a and (b - a) / s < 2 ^ 31 then
			table.insert(params, { a, b, s })
		end
	end
	return params
end

-- Exercise t.Float at the endpoints, at ties and their
-- neighbours, and at random points in the range.
local function floatValues(min: number, max: number, step: number, count: number): { number }
	-- The next value above zero is subnormal and outside the emulator's exact range.
	-- Use a fraction of a step there and the next representable value elsewhere.
	local out = { min, max, F.nextDown(max), if min == 0 then 2 ^ -40 * step else F.nextUp(min) }
	local steps = (max - min) / step
	for _ = 1, count do
		local q = math.floor(rnd() * steps)
		local tie = min + (q + 0.5) * step
		if tie >= min and tie <= max then
			table.insert(out, tie)
			table.insert(out, F.nextDown(tie))
			table.insert(out, F.nextUp(tie))
		end
		table.insert(out, min + rnd() * (max - min))
	end
	return out
end

local function halfValues(maxFinite: number, minNormal: number, mantBits: number): { number }
	local out = { 0, maxFinite, F.nextDown(maxFinite), minNormal, F.nextDown(minNormal), F.nextUp(minNormal) }
	local scale = 2 ^ mantBits
	-- Check exact midpoints and the adjacent values on either
	-- side for normal and subnormal codes.
	for k = 0, 2047 do
		local sub = (k % scale + 0.5) * minNormal / scale
		local nrm = (scale + k % scale + 0.5) * 2 ^ (k // 64) * minNormal / scale
		for _, x in { sub, nrm } do
			if x < maxFinite then
				table.insert(out, F.nextDown(x))
				table.insert(out, x)
				table.insert(out, F.nextUp(x))
			end
		end
	end
	-- Sample magnitudes across the exponent range, including subnormals.
	local _, minExp = math.frexp(minNormal)
	local _, maxExp = math.frexp(maxFinite)
	local lo, hi = minExp - 1 - mantBits, maxExp - 1
	for _ = 1, 4000 do
		local x = (rnd() + 0.5) * 2 ^ (lo + math.floor(rnd() * (hi - lo)))
		if x < maxFinite then
			table.insert(out, x)
		end
	end
	local signed = {}
	for _, x in out do
		table.insert(signed, x)
		table.insert(signed, -x)
	end
	return signed
end

local function varintValues(): { number }
	local out = { 0, 1, -1, 63, 64, -64, -65, 127, 128, 2 ^ 31, -(2 ^ 31), 2 ^ 32 }
	for e = 1, 53 do
		for _, v in { 2 ^ e - 1, 2 ^ e, -(2 ^ e), -(2 ^ e) + 1 } do
			if math.abs(v) <= 2 ^ 53 then
				table.insert(out, v)
			end
		end
	end
	for _ = 1, 4000 do
		local v = math.floor(rnd() * 2 ^ rndInt(0, 53))
		if v <= 2 ^ 53 then
			table.insert(out, v)
			table.insert(out, -v)
		end
	end
	return out
end

local function hex(b: buffer, len: number): string
	local parts = table.create(len)
	for i = 0, len - 1 do
		parts[i + 1] = string.format("%02x", buffer.readu8(b, i))
	end
	return table.concat(parts)
end

export type Row = { check: string, cases: number, worst: { [string]: number } }
export type Result = {
	checks: number,
	failures: { string },
	configs: { string },
	rows: { Row },
	-- Count the parameter and configuration pairs where
	-- plain ceil gives a different result.
	canary: number,
	seconds: number,
}

function Codec.Run(): Result
	local started = os.clock()
	F.reset()
	local sites: { Xform.Site } = {}
	local load = Loader.new(
		F.hooks,
		{ ["src/Codec/Quant.luau"] = true, ["src/Codec/Ops.luau"] = true, ["src/Codec/Writer.luau"] = true },
		sites
	)
	local Quant = load("src/Codec/Quant")
	local Writer = load("src/Codec/Writer")
	local plain = Loader.new(nil, {})
	local Reader = plain("src/Codec/Reader")
	local Ops = plain("src/Codec/Ops")
	local RefQuant = plain("src/Codec/Quant")

	local failures: { string } = {}
	local rows: { Row } = {}
	local canaryFound = 0
	local checks = 0
	local function fail(message: string)
		if #failures < 40 then
			table.insert(failures, message)
		elseif #failures == 40 then
			table.insert(failures, "... (further failures not listed)")
		end
	end
	local function rn<T...>(fn: () -> T...): T...
		return F.with("rn", "none", false, fn :: any)
	end
	local instrumented: { [string]: number } = {}
	for _, site in sites do
		instrumented[site.file] = (instrumented[site.file] or 0) + 1
	end
	for _, file in { "src/Codec/Quant.luau", "src/Codec/Ops.luau", "src/Codec/Writer.luau" } do
		if (instrumented[file] or 0) == 0 then
			fail(`canary: {file} carries no instrumented arithmetic site; the emulation would prove nothing`)
		end
	end

	-- Both peers must derive the same number of quantisation
	-- steps in every rounding mode.
	local params = floatParams()
	do
		local reference = {}
		for i, p in params do
			reference[i] = rn(function()
				return Quant.FloatSteps(p[1], p[2], p[3])
			end)
			if reference[i] ~= RefQuant.FloatSteps(p[1], p[2], p[3]) then
				fail(
					`steps: the instrumented FloatSteps disagrees with the native one at t.Float({p[1]}, {p[2]}, {p[3]})`
				)
			end
		end
		local worst = {}
		for _, cfg in CONFIGS do
			local differ = 0
			F.with(cfg.mode, cfg.fuse, false, function()
				for i, p in params do
					local steps = Quant.FloatSteps(p[1], p[2], p[3])
					if steps ~= reference[i] then
						differ += 1
						fail(
							string.format(
								"steps %s: t.Float(%.17g, %.17g, %.17g) gives %d steps, %d under round-to-nearest",
								cfg.id,
								p[1],
								p[2],
								p[3],
								steps,
								reference[i]
							)
						)
					end
				end
				return nil
			end)
			worst[cfg.id] = differ
			checks += #params
		end
		table.insert(rows, { check = "FloatSteps", cases = #params, worst = worst })

		-- Plain ceil is the negative control. The emulator must detect a difference
		-- under directed rounding.
		local source = fs.readFile("src/Codec/Ops.luau")
		local plainRule = "\tlocal r = (max - min) / step\n\treturn math.ceil(r)\nend"
		local mutated, count = string.gsub(
			source,
			"(function Ops%.FloatSteps%(min: number, max: number, step: number%): number\n).-\nend",
			function(header: string): string
				return header .. plainRule
			end
		)
		local canaryDiffer = 0
		if count == 1 then
			local chunk = Xform.PRELUDE
				.. "\nreturn function(script, require)\n"
				.. Xform.transform((string.gsub(mutated, "%-%-!native\n", "")), "canary/Ops.luau", {})
				.. "\nend\n"
			local ok, loaded = pcall(luau.load, chunk, { debugName = "canary/Ops", codegenEnabled = false })
			if ok then
				-- Ops only requires script.Parent.Heap.
				-- Supply the uninstrumented Codec/Heap.
				local heap = plain("src/Codec/Heap")
				local Plain = (loaded :: any)(F.hooks)({ Parent = { Heap = heap } }, function(): any
					return heap
				end)
				for _, cfg in CONFIGS do
					F.with(cfg.mode, cfg.fuse, false, function()
						for _, p in params do
							local steps = Plain.FloatSteps(p[1], p[2], p[3])
							local ref = math.ceil((p[2] - p[1]) / p[3])
							if steps ~= ref then
								canaryDiffer += 1
							end
						end
						return nil
					end)
				end
			else
				fail(`canary: the mutated Ops failed to load: {loaded}`)
			end
		end
		canaryFound = canaryDiffer
		if canaryDiffer == 0 then
			fail("canary: plain ceil((max - min) / step) shows no difference under directed rounding (expected many)")
		end
	end

	-- Unclamped codes must fit the receiver's range and stay
	-- within one quantum of the reference.
	do
		seed = 77
		local sample = {}
		for i = 1, #params, 7 do
			table.insert(sample, params[i])
		end
		local cases = {}
		for _, p in sample do
			local steps = RefQuant.FloatSteps(p[1], p[2], p[3])
			for _, v in floatValues(p[1], p[2], p[3], 12) do
				local q = rn(function()
					return Quant.FloatIndex(v, p[1], p[3])
				end)
				if q < 0 or q > steps then
					fail(
						`t.Float: round-to-nearest code {q} for {v} leaves 0..{steps} at t.Float({p[1]}, {p[2]}, {p[3]})`
					)
				end
				table.insert(cases, { p = p, v = v, q = q, steps = steps })
			end
		end
		local worst = {}
		for _, cfg in CONFIGS do
			local bad = 0
			F.with(cfg.mode, cfg.fuse, false, function()
				for _, case in cases do
					local p = case.p
					local q = Quant.FloatIndex(case.v, p[1], p[3])
					if q < 0 or q > case.steps or math.abs(q - case.q) > 1 then
						bad += 1
						fail(
							string.format(
								"t.Float %s: %.17g in t.Float(%.17g, %.17g, %.17g) quantizes to %d (receiver 0..%d, reference %d)",
								cfg.id,
								case.v,
								p[1],
								p[2],
								p[3],
								q,
								case.steps,
								case.q
							)
						)
					end
				end
				return nil
			end)
			worst[cfg.id] = bad
			checks += #cases
		end
		table.insert(rows, { check = "FloatIndex", cases = #cases, worst = worst })
	end

	-- Encoding tolerates one unit of error. Decoding must
	-- agree exactly for every tested code.
	local function halfCheck(label: string, bitsFn: string, valueFn: string, values: { number }, codes: { number })
		local reference = {}
		for i, x in values do
			reference[i] = rn(function()
				return (Quant :: any)[bitsFn](x)
			end)
		end
		local decoded = {}
		for _, h in codes do
			decoded[h] = (RefQuant :: any)[valueFn](h)
		end
		local worst = {}
		for _, cfg in CONFIGS do
			local bad = 0
			F.with(cfg.mode, cfg.fuse, false, function()
				for i, x in values do
					local h = (Quant :: any)[bitsFn](x)
					local value = decoded[h]
					if value == nil and decoded[h] == nil then
						value = (RefQuant :: any)[valueFn](h)
					end
					if value == nil or math.abs(h - reference[i]) > 1 then
						bad += 1
						fail(
							string.format(
								"%s %s: %.17g encodes to 0x%x (reference 0x%x)%s",
								label,
								cfg.id,
								x,
								h,
								reference[i],
								if value == nil then ", which no receiver decodes" else ""
							)
						)
					end
				end
				for _, h in codes do
					local value = (Quant :: any)[valueFn](h)
					local want = decoded[h]
					if
						value ~= want
						and not (value ~= value and want ~= want)
						and not (value == 0 and want == 0 and (1 / value > 0) == (1 / (want :: number) > 0))
					then
						bad += 1
						fail(
							`{label} {cfg.id}: code 0x{string.format("%x", h)} decodes to {value}, {want} under round-to-nearest`
						)
					end
				end
				return nil
			end)
			worst[cfg.id] = bad
			checks += #values + #codes
		end
		table.insert(rows, { check = label, cases = #values + #codes, worst = worst })
	end
	local f16Codes = table.create(65536)
	for h = 0, 65535 do
		table.insert(f16Codes, h)
	end
	local f24Codes = {}
	for h = 0, 2 ^ 24 - 1, 251 do
		table.insert(f24Codes, h)
	end
	for sign = 0, 1 do
		for e = 0, 63 do
			local base = sign * 0x800000 + e * 131072
			table.insert(f24Codes, base)
			table.insert(f24Codes, base + 131071)
		end
	end
	seed = 1616
	halfCheck("f16", "F16Bits", "F16Value", halfValues(65504, 2 ^ -14, 10), f16Codes)
	seed = 2424
	halfCheck("f24", "F24Bits", "F24Value", halfValues(4294950912, 2 ^ -30, 17), f24Codes)

	-- Compare angles and timestamps modulo their wrap.
	local function wrapCheck(label: string, fn: (number) -> number, values: { number }, modulo: number)
		local reference = {}
		for i, v in values do
			reference[i] = rn(function()
				return fn(v)
			end)
		end
		local worst = {}
		for _, cfg in CONFIGS do
			local bad = 0
			F.with(cfg.mode, cfg.fuse, false, function()
				for i, v in values do
					local q = fn(v)
					local d = (q - reference[i]) % modulo
					if q ~= q // 1 or q < 0 or q >= modulo or (d ~= 0 and d ~= 1 and d ~= modulo - 1) then
						bad += 1
						fail(
							string.format(
								"%s %s: %.17g encodes to %s (reference %d)",
								label,
								cfg.id,
								v,
								tostring(q),
								reference[i]
							)
						)
					end
				end
				return nil
			end)
			worst[cfg.id] = bad
			checks += #values
		end
		table.insert(rows, { check = label, cases = #values, worst = worst })
	end
	seed = 3131
	local angles = { 0, math.pi, 2 * math.pi, -math.pi, F.nextDown(2 * math.pi), 1e6, -1e6 }
	for q = 0, 65535, 7 do
		local tie = (q + 0.5) * (2 * math.pi / 65536)
		table.insert(angles, tie)
		table.insert(angles, F.nextDown(tie))
		table.insert(angles, F.nextUp(tie))
	end
	for _ = 1, 4000 do
		table.insert(angles, (rnd() - 0.5) * 200)
	end
	wrapCheck("AngleIndex", function(v)
		return Quant.AngleIndex(v)
	end, angles, 65536)
	local times = { 0, 0.0005, 0.0015, 16777.216, 86400.0005 }
	for _ = 1, 4000 do
		local t = rnd() * 1e6
		table.insert(times, t)
		table.insert(times, math.floor(t * 1000) / 1000 + 0.0005)
	end
	wrapCheck("TimestampEncode", function(v)
		return Quant.TimestampEncode(v)
	end, times, 16777216)

	-- Varints must round-trip exactly and encode to the same bytes in every mode.
	do
		seed = 5353
		local values = varintValues()
		local scratch = buffer.create(16)
		local reference = {}
		local r = Reader.New()
		local plan = { Op = Ops.VARINT }
		for i, v in values do
			local len = rn(function()
				return Writer.VarInt(scratch, 0, v)
			end)
			reference[i] = hex(scratch, len)
			Reader.Reset(r, scratch, 0, len, {}, 0, "C2S")
			local status, cursor, back = Reader.ReadField(plan, r, 0, 0, 0)
			if status ~= 0 or cursor ~= len or back ~= v or r.FailStatus ~= 0 then
				fail(`VarInt: {v} does not round-trip under round-to-nearest (status {status}, read {back})`)
			end
		end
		local unsigned = {}
		for _, v in values do
			if v >= 0 then
				table.insert(unsigned, v)
			end
		end
		local unsignedReference = {}
		plan = { Op = Ops.VARUINT }
		for i, v in unsigned do
			local len = rn(function()
				return Writer.VarUInt(scratch, 0, v)
			end)
			unsignedReference[i] = hex(scratch, len)
			Reader.Reset(r, scratch, 0, len, {}, 0, "C2S")
			local status, cursor, back = Reader.ReadField(plan, r, 0, 0, 0)
			if status ~= 0 or cursor ~= len or back ~= v or r.FailStatus ~= 0 then
				fail(`VarUInt: {v} does not round-trip under round-to-nearest (status {status}, read {back})`)
			end
		end
		local worst = {}
		for _, cfg in CONFIGS do
			local bad = 0
			F.with(cfg.mode, cfg.fuse, false, function()
				for i, v in values do
					local len = Writer.VarInt(scratch, 0, v)
					if hex(scratch, len) ~= reference[i] then
						bad += 1
						fail(
							`VarInt {cfg.id}: {v} encodes to {hex(scratch, len)}, {reference[i]} under round-to-nearest`
						)
					end
				end
				for i, v in unsigned do
					local len = Writer.VarUInt(scratch, 0, v)
					if hex(scratch, len) ~= unsignedReference[i] then
						bad += 1
						fail(`VarUInt {cfg.id}: {v} encodes to {hex(scratch, len)}`)
					end
				end
				return nil
			end)
			worst[cfg.id] = bad
			checks += #values + #unsigned
		end
		table.insert(rows, { check = "VarInt / VarUInt", cases = #values + #unsigned, worst = worst })
	end

	-- Results are trustworthy only within the exact range
	-- of the emulator's transformations.
	for _, event in { "eft-range", "dy-range", "div-subnormal", "sqrt-inexact" } do
		local count = F.events[event]
		if count ~= nil and count > 0 then
			fail(`emulator range event {event} x{count}: the emulation itself is not exact here`)
		end
	end

	local ids = {}
	for _, cfg in CONFIGS do
		table.insert(ids, cfg.id)
	end
	return {
		checks = checks,
		failures = failures,
		configs = ids,
		rows = rows,
		canary = canaryFound,
		seconds = os.clock() - started,
	}
end

return Codec
