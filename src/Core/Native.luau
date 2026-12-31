--!optimize 2
--!strict
-- Without a crypto kernel to query, the runtime checks for native compilation once per
-- VM. A simulated clock advances in steps and the result also applies to game runtimes,
-- so measure with the real clock.

local Native = {}

local RATIO_THRESHOLD = 1.6
local PROBE_ITERATIONS = 24
local PROBE_PAIRS = 5
local PROBE_MAX_ITERATIONS = 24 * 256
local CONFIRM_BELOW = 4

local C0, C1, C2, C3 = 0x61707865, 0x3320646E, 0x79622D32, 0x6B206574
local bxor, lrot, bor = bit32.bxor, bit32.lrotate, bit32.bor

export type Detection = { Interpreted: boolean, Ratio: number }

local detected: Detection? = nil

--- Keep both probe bodies identical to ChaChaLazy.Probe. Calling through the table
--- prevents inlining.
function Native.PlainProbe(iterations: number): number
	local a, b, c, d = C0, C1, C2, C3
	for i = 1, iterations do
		a = bor(a + b, 0)
		d = lrot(bxor(d, a), 16)
		c = bor(c + d + i, 0)
		b = lrot(bxor(b, c), 12)
		a = bor(a + b, 0)
		d = lrot(bxor(d, a), 8)
		c = bor(c + d, 0)
		b = lrot(bxor(b, c), 7)
	end
	return bxor(a, b, c, d)
end

@native
function Native.NativeProbe(iterations: number): number
	local a, b, c, d = C0, C1, C2, C3
	for i = 1, iterations do
		a = bor(a + b, 0)
		d = lrot(bxor(d, a), 16)
		c = bor(c + d + i, 0)
		b = lrot(bxor(b, c), 12)
		a = bor(a + b, 0)
		d = lrot(bxor(d, a), 8)
		c = bor(c + d, 0)
		b = lrot(bxor(b, c), 7)
	end
	return bxor(a, b, c, d)
end

local function timeProbe(cpu: () -> number, probe: (number) -> number, iterations: number): number
	local t0 = cpu()
	probe(iterations)
	return cpu() - t0
end

local function measureRatio(cpu: () -> number): number
	local iterations = PROBE_ITERATIONS
	while true do
		local plain, native = math.huge, math.huge
		for _ = 1, PROBE_PAIRS do
			plain = math.min(plain, timeProbe(cpu, Native.PlainProbe, iterations))
			native = math.min(native, timeProbe(cpu, Native.NativeProbe, iterations))
		end
		if plain > 0 and native > 0 then
			return plain / native
		end
		if iterations >= PROBE_MAX_ITERATIONS then
			return if plain > 0 then math.huge else 1
		end
		iterations *= 4
	end
end

function Native.Detect(cpu: () -> number): Detection
	local known = detected
	if known ~= nil then
		return known
	end
	local ratio = measureRatio(cpu)
	if ratio >= RATIO_THRESHOLD and ratio < CONFIRM_BELOW then
		ratio = math.min(ratio, measureRatio(cpu))
	end
	local result: Detection = table.freeze({ Interpreted = ratio < RATIO_THRESHOLD, Ratio = ratio }) :: any
	detected = result
	return result
end

function Native.Interpreted(rt: any): boolean
	local crypto = rt.Crypto
	if crypto ~= nil then
		return crypto.Kernel == "Lazy"
	end
	local forced = rt._Kernel
	if forced ~= nil then
		return forced == "Lazy"
	end
	return Native.Detect(os.clock).Interpreted
end

function Native._ResetMemo(): ()
	detected = nil
end

return Native
