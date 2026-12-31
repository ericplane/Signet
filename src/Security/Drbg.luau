--!strict
-- The ChaCha20 random generator replaces its key on every refill and wipes consumed
-- bytes and scratch space.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local ChaChaLazy = require(script.Parent.ChaChaLazy)
local Blake2sLazy = require(script.Parent.Blake2sLazy)

local Drbg = {}

local ROUNDS = 20
local REFILL_BYTES = 256 -- four ChaCha blocks per refill
local POOL_BYTES = REFILL_BYTES - 32
-- The nonce word spells "DRBG" to separate this keystream from other uses of ChaCha.
local NONCE_WORD = 0x47425244
local TWO32 = 4294967296

-- A refill never yields, so the VM can share scratch buffers. Wipe them after use.
local work = buffer.create(REFILL_BYTES)
local word = buffer.create(4)

type Private = Shapes.Drbg & { _ChaCha: any, _Blake2s: any }

local function refill(d: Private): ()
	buffer.fill(work, 0, 0, REFILL_BYTES)
	local counter = d.Counter
	d._ChaCha.Xor(d.Key, 0, 0, counter % TWO32, counter // TWO32, NONCE_WORD, work, 0, work, 0, REFILL_BYTES, ROUNDS)
	buffer.copy(d.Key, 0, work, 0, 32)
	buffer.copy(d.Pool, 0, work, 32, POOL_BYTES)
	buffer.fill(work, 0, 0, REFILL_BYTES)
	d.Counter = counter + 1
	d.PoolLeft = POOL_BYTES
end

local function checkCount(n: number, what: string): ()
	-- For an infinite n, n % 1 returns NaN and fails the integer check.
	if type(n) ~= "number" or n < 0 or n % 1 ~= 0 then
		error(`Signet: Drbg.{what}: byte count must be a non-negative integer, got {tostring(n)}`, 3)
	end
end

--- Requires the caller to supply the seed entropy.
function Drbg.New(seed: buffer, kernels: any): Shapes.Drbg
	if type(seed) ~= "buffer" then
		error(`Signet: Drbg.New expects a seed buffer, got {typeof(seed)}`, 2)
	end
	local chacha: any = if kernels then kernels.ChaCha else ChaChaLazy
	local blake2s: any = if kernels then kernels.Blake2s else Blake2sLazy
	local key = buffer.create(32)
	blake2s.Hash(nil, 0, seed, 0, buffer.len(seed), 32, key, 0)
	local d: Private = {
		Key = key,
		Counter = 0,
		Pool = buffer.create(POOL_BYTES),
		PoolLeft = 0,
		_ChaCha = chacha,
		_Blake2s = blake2s,
	}
	return d
end

function Drbg.Fill(d: Shapes.Drbg, out: buffer, off: number, n: number): ()
	checkCount(n, "Fill")
	local p = d :: Private
	local pool = p.Pool
	while n > 0 do
		if p.PoolLeft == 0 then
			refill(p)
		end
		local left = p.PoolLeft
		local take = math.min(left, n)
		local from = POOL_BYTES - left
		buffer.copy(out, off, pool, from, take)
		buffer.fill(pool, from, 0, take)
		p.PoolLeft = left - take
		off += take
		n -= take
	end
end

function Drbg.Bytes(d: Shapes.Drbg, n: number): buffer
	checkCount(n, "Bytes")
	local out = buffer.create(n)
	Drbg.Fill(d, out, 0, n)
	return out
end

function Drbg.U32(d: Shapes.Drbg): number
	Drbg.Fill(d, word, 0, 4)
	local v = buffer.readu32(word, 0)
	buffer.writeu32(word, 0, 0)
	return v
end

--- Replaces K with BLAKE2s-256 keyed by K over data. Discards unused pool bytes so
--- every later output depends on data.
function Drbg.Reseed(d: Shapes.Drbg, data: buffer): ()
	if type(data) ~= "buffer" then
		error(`Signet: Drbg.Reseed expects a buffer, got {typeof(data)}`, 2)
	end
	local p = d :: Private
	local key = buffer.create(32)
	p._Blake2s.Hash(p.Key, 32, data, 0, buffer.len(data), 32, key, 0)
	buffer.copy(p.Key, 0, key, 0, 32)
	buffer.fill(key, 0, 0, 32)
	buffer.fill(p.Pool, 0, 0, POOL_BYTES)
	p.PoolLeft = 0
end

return Drbg
