--!strict
-- RFC 7748, OpenSSL and Wycheproof vectors cover noncanonical
-- inputs and low-order points.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local Util = require(script.Parent.Util)
local Rfc = require(script.Parent.generated.Rfc)
local OpenSsl = require(script.Parent.generated.OpenSsl)
local Wycheproof = require(script.Parent.generated.Wycheproof)

local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local X25519 = require(ReplicatedStorage.Packages.Signet.Security.X25519)

local ZERO = string.rep("00", 32)
local KINDS = { "Lazy", "Bor" }

-- A nil result matches an expected all-zero secret. Return "match" on success and a
-- description of the failure otherwise.
local function verdict(scalarHex: string, publicHex: string, sharedHex: string, kind: string?): string
	local ok, result = pcall(X25519.Shared, Util.FromHex(scalarHex), Util.FromHex(publicHex), kind :: any)
	if not ok then
		return "THREW " .. tostring(result)
	end
	if result == nil then
		return if sharedHex == ZERO then "match" else "nil for " .. sharedHex
	end
	local got = Util.Hex(result)
	return if got == sharedHex then "match" else `WRONG {got} expected {sharedHex}`
end

-- The spec loader runs without fastcalls. Split Wycheproof into chunks of 65 so each
-- test stays within its timeout.
local CHUNK = 65

describe("X25519 known answers", function()
	it("matches the RFC 7748 / OpenSSL vectors on both fields (fx = Lazy, fxn = Bor)", function()
		expect(#Rfc.X25519).toBe(10)
		for _, kind in KINDS do
			for i, t in Rfc.X25519 do
				expect(`{kind}{i}:{verdict(t.scalar, t.u, t.out, kind)}`).toBe(`{kind}{i}:match`)
			end
		end
	end)

	it("computes RFC 7748 6.1 public keys and the shared secret both ways", function()
		local alice = Util.FromHex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
		local bob = Util.FromHex("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb")
		local alicePub = X25519.PublicKey(alice, "Lazy")
		local bobPub = X25519.PublicKey(bob, "Bor")
		expect(Util.Hex(alicePub)).toBe("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")
		expect(Util.Hex(bobPub)).toBe("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f")
		local k1 = X25519.Shared(alice, bobPub, "Bor") :: buffer
		local k2 = X25519.Shared(bob, alicePub, "Lazy") :: buffer
		expect(Util.Hex(k1)).toBe("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742")
		expect(Util.Hex(k2)).toBe(Util.Hex(k1))
	end)

	it("matches the 64 OpenSSL / non-canonical / high-bit vectors on both fields", function()
		expect(#OpenSsl.X25519).toBe(64)
		for _, kind in KINDS do
			for i, t in OpenSsl.X25519 do
				expect(`{kind}{i}:{verdict(t.scalar, t.u, t.out, kind)}`).toBe(`{kind}{i}:match`)
			end
		end
	end)

	describe("RFC 7748 5.2 iterated test (1,000 iterations, in chunks)", function()
		local k = Util.FromHex("0900000000000000000000000000000000000000000000000000000000000000")
		local u = Util.FromHex("0900000000000000000000000000000000000000000000000000000000000000")
		local done = 0
		local function iterate(n: number)
			for _ = 1, n do
				local r = X25519.Shared(k, u) :: buffer
				u = k
				k = r
			end
			done += n
		end
		it("after 1 iteration", function()
			iterate(1)
			expect(Util.Hex(k)).toBe("422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079")
		end)
		for chunk = 1, 9 do
			it(`iterations {done + 1}..{chunk * 111}`, function()
				iterate(chunk * 111 - done)
			end)
		end
		it("after 1,000 iterations", function()
			iterate(1000 - done)
			expect(done).toBe(1000)
			expect(Util.Hex(k)).toBe("684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51")
		end)
	end)
end)

describe("X25519 Wycheproof (C2SP x25519_test.json)", function()
	local tests = Wycheproof.Tests
	it("has all 518 cases", function()
		expect(#tests).toBe(518)
	end)
	for first = 1, #tests, CHUNK do
		local last = math.min(first + CHUNK - 1, #tests)
		for _, kind in KINDS do
			it(`cases {first}..{last} ({kind}): match, nil only for an all-zero secret`, function()
				for i = first, last do
					local t = tests[i]
					expect(`tc{t.Id}:{verdict(t.Private, t.Public, t.Shared, kind)}`).toBe(`tc{t.Id}:match`)
				end
			end)
		end
		it(`cases {first}..{last} with bit 255 forced: identical results (RFC 7748 masks it)`, function()
			for i = first, last do
				local t = tests[i]
				local forced = Util.FromHex(t.Public)
				buffer.writeu8(forced, 31, bit32.bor(buffer.readu8(forced, 31), 0x80))
				expect(X25519.IsCanonical(forced, 0)).toBe(false)
				local kind = KINDS[i % 2 + 1]
				expect(`tc{t.Id}:{verdict(t.Private, Util.Hex(forced), t.Shared, kind)}`).toBe(`tc{t.Id}:match`)
			end
		end)
	end
	it("IsCanonical agrees with a big-endian comparison against p on every Wycheproof key", function()
		-- Compare big-endian hex strings with p to check the ordering independently.
		local P = "7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffed"
		local nonCanonical = 0
		for _, t in tests do
			local bigEndian = {}
			for i = 31, 0, -1 do
				table.insert(bigEndian, string.sub(t.Public, 2 * i + 1, 2 * i + 2))
			end
			local expected = table.concat(bigEndian) < P
			if not expected then
				nonCanonical += 1
			end
			expect(`tc{t.Id}:{X25519.IsCanonical(Util.FromHex(t.Public), 0)}`).toBe(`tc{t.Id}:{expected}`)
		end
		-- Count high-bit keys as well as the 19 marked NonCanonicalPublic.
		expect(nonCanonical > 19).toBe(true)
	end)
end)

describe("X25519 resumable jobs", function()
	local secret = X25519.SecretFromSeed(Util.Bytes(32, 99))
	local peer = X25519.PublicKey(X25519.SecretFromSeed(Util.Bytes(32, 100)))

	-- Even when the clock is always past the deadline, Step must
	-- complete one unit per call.
	local function expired(): number
		return math.huge
	end

	it("one unit per Step with an expired deadline gives the synchronous result", function()
		local job = X25519.NewJob(secret, peer)
		local steps = 0
		while not X25519.Step(job, 0, expired) do
			steps += 1
			expect(job.Done).toBe(false)
			expect(job.Result).toBeNil()
		end
		expect(job.Done).toBe(true)
		-- Inversion follows the 255 ladder steps. Its 22 instructions include long runs
		-- of squarings split across calls.
		expect(steps > 255 and steps < 300).toBe(true)
		expect(Util.Hex(job.Result :: buffer)).toBe(Util.Hex(X25519.Shared(secret, peer) :: buffer))
		expect(X25519.Step(job, 0, expired)).toBe(true)
	end)

	it("public-key jobs, interleaved with another job, match PublicKey", function()
		local s2 = X25519.SecretFromSeed(Util.Bytes(32, 5))
		local a = X25519.NewJob(secret, nil, "Lazy")
		local b = X25519.NewJob(s2, peer, "Bor")
		local counter = 0
		local function clock(): number
			counter += 1
			return counter
		end
		repeat
			local doneA = X25519.Step(a, counter + 3, clock)
			local doneB = X25519.Step(b, counter + 5, clock)
		until doneA and doneB
		expect(Util.Hex(a.Result :: buffer)).toBe(Util.Hex(X25519.PublicKey(secret)))
		expect(Util.Hex(b.Result :: buffer)).toBe(Util.Hex(X25519.Shared(s2, peer) :: buffer))
	end)

	it("runs to completion within a generous deadline in one call", function()
		local job = X25519.NewJob(secret, peer)
		expect(X25519.Step(job, math.huge, function()
			return 0
		end)).toBe(true)
		expect(job.Result).never.toBeNil()
	end)

	it("finishes with a nil Result for low-order peers (all-zero shared secret)", function()
		for _, hex in
			{
				ZERO,
				"0100000000000000000000000000000000000000000000000000000000000000",
				"ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f", -- p - 1
				"e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800", -- order 8
			}
		do
			local job = X25519.NewJob(secret, Util.FromHex(hex))
			expect(X25519.Step(job, math.huge, function()
				return 0
			end)).toBe(true)
			expect(job.Done).toBe(true)
			expect(job.Result).toBeNil()
			expect(X25519.Shared(secret, Util.FromHex(hex))).toBeNil()
		end
	end)
end)

-- An expired deadline gives the sliced ladder one unit per step. The result must match
-- the published vector.
describe("X25519 sliced ladder on every RFC 7748 / OpenSSL known answer", function()
	local function expired(): number
		return math.huge
	end
	local function sliced(secret: buffer, peer: buffer?, kind: string): string
		local job = X25519.NewJob(secret, peer, kind :: any)
		repeat
			local done = X25519.Step(job, 0, expired)
		until done
		return if job.Result == nil then ZERO else Util.Hex(job.Result :: buffer)
	end

	for _, kind in KINDS do
		it(`{kind}: RFC 7748 vectors and 6.1 public keys`, function()
			for i, t in Rfc.X25519 do
				expect(`{i}:{sliced(Util.FromHex(t.scalar), Util.FromHex(t.u), kind)}`).toBe(`{i}:{t.out}`)
			end
			local alice = Util.FromHex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
			expect(sliced(alice, nil, kind)).toBe("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")
		end)

		it(`{kind}: the 64 OpenSSL / non-canonical / high-bit vectors`, function()
			for i, t in OpenSsl.X25519 do
				expect(`{i}:{sliced(Util.FromHex(t.scalar), Util.FromHex(t.u), kind)}`).toBe(`{i}:{t.out}`)
			end
		end)
	end
end)

describe("X25519 never throws on hostile input", function()
	local secret = X25519.SecretFromSeed(Util.Bytes(32, 1))

	it("returns nil or a finished nil job for malformed peers", function()
		for _, bad in { nil, "x", 5, buffer.create(31), buffer.create(33), buffer.create(0), {} } :: { any } do
			expect(X25519.Shared(secret, bad)).toBeNil()
			if bad ~= nil then
				local job = X25519.NewJob(secret, bad)
				expect(job.Done).toBe(true)
				expect(job.Result).toBeNil()
				expect(X25519.Step(job, 0, os.clock)).toBe(true)
			end
		end
		expect(X25519.Shared(buffer.create(3) :: any, buffer.create(32))).toBeNil()
		expect(X25519.NewJob(nil :: any, nil).Done).toBe(true)
	end)

	it("handles arbitrary 32-byte peers (random, all 0xff) without throwing", function()
		for seed = 1, 12 do
			local peer = Util.Bytes(32, seed * 977)
			if seed == 1 then
				buffer.fill(peer, 0, 0xFF, 32)
			end
			local ok, result = pcall(X25519.Shared, secret, peer, nil)
			expect(ok).toBe(true)
			expect(result == nil or buffer.len(result) == 32).toBe(true)
		end
	end)

	it("treats a programming error (bad local secret) as an error with a Signet message", function()
		expect(function()
			X25519.PublicKey(buffer.create(5))
		end).toThrow("Signet: ")
		expect(function()
			X25519.SecretFromSeed(buffer.create(16))
		end).toThrow("Signet: ")
	end)
end)

describe("X25519 helpers", function()
	it("SecretFromSeed clamps a copy of the seed", function()
		local seed = buffer.create(32)
		buffer.fill(seed, 0, 0xFF, 32)
		local secret = X25519.SecretFromSeed(seed)
		expect(buffer.readu8(secret, 0)).toBe(0xF8)
		expect(buffer.readu8(secret, 31)).toBe(0x7F)
		expect(buffer.readu8(seed, 0)).toBe(0xFF)
	end)

	it("IsCanonical accepts u < p and zero, rejects u >= p, bit 255 and short buffers", function()
		local function canon(hex: string, off: number?): boolean
			local raw = Util.FromHex(hex)
			local b = buffer.create(buffer.len(raw) + (off or 0))
			buffer.copy(b, off or 0, raw, 0, buffer.len(raw))
			return X25519.IsCanonical(b, off or 0)
		end
		expect(canon(ZERO)).toBe(true)
		expect(canon("ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")).toBe(true)
		expect(canon("edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")).toBe(false)
		-- The largest input with its high bit clear is p + 18.
		expect(canon("ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")).toBe(false)
		expect(canon("edfffffffffffffffffffffffffffffffffffffffffffffffffffffffeffff7f")).toBe(true)
		expect(canon("0900000000000000000000000000000000000000000000000000000000000080")).toBe(false)
		expect(canon("0900000000000000000000000000000000000000000000000000000000000000", 10)).toBe(true)
		-- At offset 10, a 32-byte key runs past a 41-byte buffer.
		expect(X25519.IsCanonical(buffer.create(41), 10)).toBe(false)
		expect(X25519.IsCanonical(buffer.create(42), 10)).toBe(true)
		expect(X25519.IsCanonical(nil :: any, 0)).toBe(false)
	end)

	it("FieldKat produces the self-test's known answer on both fields", function()
		for _, kind in { "Lazy", "Bor", nil } :: { any } do
			local out = buffer.create(32)
			X25519.FieldKat(out, kind)
			expect(Util.Hex(out)).toBe("192d21019ba763d30d4688ef70d4fb9372ec4ecb33aa00f8cbef34cb7563db5f")
		end
	end)
end)
