--!strict
-- Checks sliced X25519 jobs against one-shot results across fields and slicing
-- schedules. Vectors include RFC 7748 section 6.1, OpenSSL and Wycheproof.
local Loader = require("./emu/Loader")

local Ladder = {}

local function fromHex(h: string): buffer
	local b = buffer.create(#h // 2)
	for i = 0, #h // 2 - 1 do
		buffer.writeu8(b, i, tonumber(string.sub(h, 2 * i + 1, 2 * i + 2), 16) :: number)
	end
	return b
end

local function hexOf(b: buffer?): string
	if b == nil then
		return "nil"
	end
	local t = table.create(buffer.len(b))
	for i = 0, buffer.len(b) - 1 do
		t[i + 1] = string.format("%02x", buffer.readu8(b, i))
	end
	return table.concat(t)
end

local ZERO32 = string.rep("00", 32)
local KINDS = { "Lazy", "Bor" }

export type Result = { kats: number, jobs: number, units: number, failures: { string }, seconds: number }

function Ladder.Run(): Result
	local started = os.clock()
	local X = Loader.new(nil, {})("src/Security/X25519")
	local Rfc = require("../../test/Specs/Crypto/generated/Rfc")
	local OpenSsl = require("../../test/Specs/Crypto/generated/OpenSsl")
	local Wycheproof = require("../../test/Specs/Crypto/generated/Wycheproof")

	local kats: { { name: string, secret: buffer, peer: buffer?, want: string } } = {}
	for i, t in Rfc.X25519 do
		table.insert(kats, { name = `rfc#{i}`, secret = fromHex(t.scalar), peer = fromHex(t.u), want = t.out })
	end
	for i, t in OpenSsl.X25519 do
		table.insert(kats, { name = `ossl#{i}`, secret = fromHex(t.scalar), peer = fromHex(t.u), want = t.out })
	end
	for _, t in Wycheproof.Tests do
		table.insert(
			kats,
			{ name = `wycheproof#{t.Id}`, secret = fromHex(t.Private), peer = fromHex(t.Public), want = t.Shared }
		)
	end
	-- Check public keys for Alice and Bob from RFC 7748
	-- section 6.1 and for every RFC scalar.
	local publics: { { name: string, secret: buffer, want: string? } } = {
		{
			name = "rfc7748-6.1-alice",
			secret = fromHex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"),
			want = "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a",
		},
		{
			name = "rfc7748-6.1-bob",
			secret = fromHex("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb"),
			want = "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f",
		},
	}
	for i, t in Rfc.X25519 do
		table.insert(publics, { name = `rfc#{i}-public`, secret = fromHex(t.scalar) })
	end

	local failures: { string } = {}
	local jobs, units = 0, 0
	local function fail(msg: string)
		if #failures < 20 then
			table.insert(failures, msg)
		elseif #failures == 20 then
			table.insert(failures, "... (further failures not listed)")
		end
	end

	local function expired(): number
		return math.huge
	end
	local function unitJob(secret: buffer, peer: buffer?, kind: string): string
		local job = X.NewJob(secret, peer, kind :: any)
		jobs += 1
		local n = 1
		while not X.Step(job, 0, expired) do
			n += 1
		end
		units += n
		return hexOf(job.Result)
	end
	local seed = 1
	local function budgetJob(secret: buffer, peer: buffer?, kind: string): string
		local job = X.NewJob(secret, peer, kind :: any)
		jobs += 1
		local clock = 0
		local function cpu(): number
			clock += 1
			return clock
		end
		repeat
			seed = (seed * 1103515245 + 12345) % 2147483648
			local budget = 1 + (seed // 65536) % 40
			local done = X.Step(job, clock + budget, cpu)
		until done
		units += clock
		return hexOf(job.Result)
	end
	local function pairJobs(secret: buffer, peer: buffer?): (string, string)
		local a = X.NewJob(secret, peer, "Lazy")
		local b = X.NewJob(secret, peer, "Bor")
		jobs += 2
		local doneA, doneB = false, false
		repeat
			if not doneA then
				doneA = X.Step(a, 0, expired)
			end
			if not doneB then
				doneB = X.Step(b, 0, expired)
			end
		until doneA and doneB
		return hexOf(a.Result), hexOf(b.Result)
	end

	for _, kat in kats do
		local want = if kat.want == ZERO32 then "nil" else kat.want
		for _, kind in KINDS do
			local oneShot = hexOf(X.Shared(kat.secret, kat.peer :: buffer, kind :: any))
			if oneShot ~= want then
				fail(`{kat.name} {kind}: one-shot {oneShot}, expected {want}`)
			end
			local unit = unitJob(kat.secret, kat.peer, kind)
			if unit ~= oneShot then
				fail(`{kat.name} {kind}: one unit per Step gave {unit}, one-shot {oneShot}`)
			end
			local budget = budgetJob(kat.secret, kat.peer, kind)
			if budget ~= oneShot then
				fail(`{kat.name} {kind}: budgeted slices gave {budget}, one-shot {oneShot}`)
			end
		end
		local lazy, bor = pairJobs(kat.secret, kat.peer)
		if lazy ~= want or bor ~= want then
			fail(`{kat.name}: interleaved Lazy/Bor jobs gave {lazy} / {bor}, expected {want}`)
		end
	end
	for _, p in publics do
		for _, kind in KINDS do
			local oneShot = hexOf(X.PublicKey(p.secret, kind :: any))
			if p.want and oneShot ~= p.want then
				fail(`{p.name} {kind}: PublicKey {oneShot}, expected {p.want}`)
			end
			local unit = unitJob(p.secret, nil, kind)
			local budget = budgetJob(p.secret, nil, kind)
			if unit ~= oneShot or budget ~= oneShot then
				fail(`{p.name} {kind}: public-key job gave {unit} / {budget}, PublicKey {oneShot}`)
			end
		end
	end
	return {
		kats = #kats + #publics,
		jobs = jobs,
		units = units,
		failures = failures,
		seconds = os.clock() - started,
	}
end

return Ladder
