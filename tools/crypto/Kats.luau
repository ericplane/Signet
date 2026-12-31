--!strict
-- Runs known-answer tests with native code generation. Poly1305 and ChaCha
-- use OpenSSL vectors and RFC 8439, including sections 2.5 and 2.8.
-- BLAKE2s uses RFC 7693 and hashlib.
local Loader = require("./emu/Loader")

local Kats = {}

local function fromHex(h: string): buffer
	local b = buffer.create(#h // 2)
	for i = 0, #h // 2 - 1 do
		buffer.writeu8(b, i, tonumber(string.sub(h, 2 * i + 1, 2 * i + 2), 16) :: number)
	end
	return b
end

local function toHex(b: buffer): string
	local t = table.create(buffer.len(b))
	for i = 0, buffer.len(b) - 1 do
		t[i + 1] = string.format("%02x", buffer.readu8(b, i))
	end
	return table.concat(t)
end

local function words(w0: number, w1: number, w2: number, w3: number): string
	local b = buffer.create(16)
	buffer.writeu32(b, 0, w0)
	buffer.writeu32(b, 4, w1)
	buffer.writeu32(b, 8, w2)
	buffer.writeu32(b, 12, w3)
	return toHex(b)
end

export type Result = { checks: number, failures: { string } }

function Kats.Run(): Result
	local load = Loader.new(nil, {})
	local Poly1305 = load("src/Security/Poly1305")
	local ChaCha = { Lazy = load("src/Security/ChaChaLazy"), Bor = load("src/Security/ChaChaBor") }
	local Blake2s = { Lazy = load("src/Security/Blake2sLazy") }
	local Rfc = require("../../test/Specs/Crypto/generated/Rfc")
	local OpenSsl = require("../../test/Specs/Crypto/generated/OpenSsl")

	local checks = 0
	local failures: { string } = {}
	local function check(name: string, got: string, want: string)
		checks += 1
		if got ~= want and #failures < 20 then
			table.insert(failures, `{name}: {string.sub(got, 1, 64)}, expected {string.sub(want, 1, 64)}`)
		end
	end

	for _, variant in { "Lazy", "Bor", "Fallback" } do
		local tag = Poly1305[variant].Tag
		for i, t in Rfc.Poly1305 do
			local key, msg = fromHex(t.key), fromHex(t.msg)
			check(`Poly1305.{variant} rfc#{i}`, words(tag(key, 0, nil, 0, 0, msg, 0, buffer.len(msg), false)), t.tag)
		end
		for i, t in Rfc.Aead do
			local key, nonce = fromHex(t.key), fromHex(t.nonce)
			local otk = buffer.create(64)
			local n0, n1, n2 = buffer.readu32(nonce, 0), buffer.readu32(nonce, 4), buffer.readu32(nonce, 8)
			ChaCha.Lazy.Block(key, 0, 0, n0, n1, n2, otk, 0, 20)
			local aad, ct = fromHex(t.aad), fromHex(t.ct)
			check(
				`Poly1305.{variant} rfc-aead#{i}`,
				words(tag(otk, 0, aad, 0, buffer.len(aad), ct, 0, buffer.len(ct), true)),
				t.tag
			)
		end
		for i, t in OpenSsl.PolyMac do
			local key, msg = fromHex(t.key), fromHex(t.msg)
			check(`Poly1305.{variant} ossl#{i}`, words(tag(key, 0, nil, 0, 0, msg, 0, buffer.len(msg), false)), t.tag)
		end
		for i, t in OpenSsl.PolyAead do
			local key, aad, ct = fromHex(t.key), fromHex(t.aad), fromHex(t.ct)
			check(
				`Poly1305.{variant} ossl-aead#{i}`,
				words(tag(key, 0, aad, 0, buffer.len(aad), ct, 0, buffer.len(ct), true)),
				t.tag
			)
			if t.aad == "" and Poly1305[variant].TagFrame ~= nil then
				local f0, f1 = Poly1305[variant].TagFrame(key, 0, ct, 0, buffer.len(ct), true)
				check(
					`Poly1305.{variant} ossl-frame8#{i}`,
					string.sub(words(f0, f1, 0, 0), 1, 16),
					string.sub(t.tag, 1, 16)
				)
				local s0 = Poly1305[variant].TagFrame(key, 0, ct, 0, buffer.len(ct), false)
				check(
					`Poly1305.{variant} ossl-frame4#{i}`,
					string.sub(words(s0, 0, 0, 0), 1, 8),
					string.sub(t.tag, 1, 8)
				)
			end
		end
	end

	for kind, C in ChaCha do
		for i, t in Rfc.ChaCha do
			local key, n, pt = fromHex(t.key), fromHex(t.nonce), fromHex(t.pt)
			local out = buffer.create(buffer.len(pt))
			local n0, n1, n2 = buffer.readu32(n, 0), buffer.readu32(n, 4), buffer.readu32(n, 8)
			C.Xor(key, 0, t.counter, n0, n1, n2, pt, 0, out, 0, buffer.len(pt), t.rounds)
			check(`ChaCha{kind} rfc#{i}`, toHex(out), t.ct)
		end
		local h = Rfc.HChaCha
		local out = buffer.create(32)
		C.HChaCha(fromHex(h.key), 0, fromHex(h.nonce), 0, out, 0, 20)
		check(`ChaCha{kind} hchacha20`, toHex(out), h.out)
		if C.Otk8 ~= nil then
			local key = fromHex(h.key)
			local ref, got = buffer.create(64), buffer.create(64)
			C.Block(key, 0, 0, 123, 456, 0x4E455453, ref, 0, 8)
			C.Otk8(key, 123, 456, 0x4E455453, got)
			check(`ChaCha{kind} otk8`, string.sub(toHex(got), 1, 120), string.sub(toHex(ref), 1, 120))
		end
	end

	for kind, B in Blake2s do
		for i, t in Rfc.Blake2s do
			local key, msg = fromHex(t.key), fromHex(t.msg)
			local out = buffer.create(t.outlen)
			B.Hash(if buffer.len(key) > 0 then key else nil, buffer.len(key), msg, 0, buffer.len(msg), t.outlen, out, 0)
			check(`Blake2s{kind} rfc#{i}`, toHex(out), t.out)
		end
	end

	return { checks = checks, failures = failures }
end

return Kats
