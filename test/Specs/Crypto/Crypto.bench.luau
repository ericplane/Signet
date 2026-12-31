--!strict
-- The benchmark measures crypto kernel throughput across modes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local function bytes(n: number, seed: number): buffer
	local b = buffer.create(n)
	local s = seed
	for i = 0, n - 1 do
		s = (s * 48271) % 2147483647
		buffer.writeu8(b, i, s % 256)
	end
	return b
end

local function setup(require: any, _mode: string): any
	-- The benchmark also runs against reference trees
	-- with the crypto modules under Crypto.
	local signet = ReplicatedStorage.Packages.Signet
	local Crypto = signet:FindFirstChild("Security") or signet:FindFirstChild("Crypto")
	local Const = require(ReplicatedStorage.Packages.Signet.Core.Const)
	local state: any = {
		Frame = require(Crypto.Frame),
		Select = require(Crypto.Select),
		Poly1305 = require(Crypto.Poly1305),
		X25519 = require(Crypto.X25519),
		KeySchedule = require(Crypto.KeySchedule),
		ChaChaLazy = require(Crypto.ChaChaLazy),
		ChaChaBor = require(Crypto.ChaChaBor),
		Blake2sLazy = require(Crypto.Blake2sLazy),
		Const = Const,
		Key = bytes(32, 7),
		Kb = bytes(1024, 11),
		Broadcast = bytes(2200, 13),
		Small = bytes(64, 17),
		Out = buffer.create(2200),
		Transcript = bytes(102, 19),
		Label = bytes(16, 23),
		Secret = bytes(32, 29),
	}
	state.Peer = state.X25519.PublicKey(state.X25519.SecretFromSeed(bytes(32, 31)), "Bor")
	state.Lazy = state.Select.Kernels("Lazy")
	state.Bor = state.Select.Kernels("Bor")
	-- selene: allow(global_usage) -- lune/bench-run --set=Mode=Off (absent elsewhere)
	local settings = (_G :: any).SignetBench or {}
	state.Profile = { Mode = Const.Mode[settings.Mode or "Integrity"], TagBytes = 4 }
	-- Seal one frame per kind. Each timed iteration opens a fresh copy just as the
	-- receive path does.
	for _, kind in { "Lazy", "Bor" } do
		local kernels = state[kind]
		local tx = state.Frame.NewTx(state.Key, Const.LaneId.R)
		state["Sealed1K" .. kind] = state.Frame.Seal(kernels, tx, state.Profile, false, 0, 0, state.Kb, 0, 1024)
		local btx = state.Frame.NewTx(state.Key, Const.LaneId.B)
		state["Sealed2K" .. kind] = state.Frame.Seal(kernels, btx, state.Profile, false, 1, 1, state.Broadcast, 0, 2200)
	end
	state.Work = buffer.create(2300)
	return state
end

local function sealCase(kind: string, label: string, src: string, len: number, prefix: number): any
	return {
		Name = `Frame.Seal {label} ({kind})`,
		Iterations = if len > 2000 then 300 else 600,
		Run = function(state: any, n: number)
			local kernels = state[kind]
			local tx = state.Frame.NewTx(state.Key, 1)
			for _ = 1, n do
				state.Frame.Seal(kernels, tx, state.Profile, false, prefix, 1, state[src], 0, len)
			end
		end,
	}
end

local function openCase(kind: string, label: string, sealed: string, prefix: number): any
	return {
		Name = `Frame.Check+Open {label} ({kind})`,
		Iterations = 600,
		Run = function(state: any, n: number)
			local kernels = state[kind]
			local frame = state[sealed .. kind]
			local len = buffer.len(frame)
			local work = buffer.create(len)
			local Frame = state.Frame
			for _ = 1, n do
				buffer.copy(work, 0, frame, 0, len)
				local rx = Frame.NewRx(state.Key, if prefix == 1 then 4 else 1, 64)
				local status, seq = Frame.Check(rx, state.Profile, false, prefix, work)
				Frame.Open(kernels, rx, state.Profile, false, prefix, work, seq)
				assert(status == 0, "bench frame must open")
			end
		end,
	}
end

local cases = {
	{
		Name = "ChaCha8 one-time key block (Lazy)",
		Iterations = 20000,
		Run = function(state: any, n: number)
			for i = 1, n do
				state.ChaChaLazy.Block(state.Key, 0, 0, i, 2, 3, state.Out, 0, 8)
			end
		end,
	},
	{
		Name = "ChaCha8 one-time key block (Bor)",
		Iterations = 20000,
		Run = function(state: any, n: number)
			for i = 1, n do
				state.ChaChaBor.Block(state.Key, 0, 0, i, 2, 3, state.Out, 0, 8)
			end
		end,
	},
	{
		Name = "Poly1305 AEAD tag 1 KB (Lazy = fx)",
		Iterations = 2000,
		Run = function(state: any, n: number)
			local tag = state.Poly1305.Lazy.Tag
			for _ = 1, n do
				tag(state.Key, 0, nil, 0, 0, state.Kb, 0, 1024, true)
			end
		end,
	},
	{
		Name = "Poly1305 AEAD tag 1 KB (Bor = fxn)",
		Iterations = 2000,
		Run = function(state: any, n: number)
			local tag = state.Poly1305.Bor.Tag
			for _ = 1, n do
				tag(state.Key, 0, nil, 0, 0, state.Kb, 0, 1024, true)
			end
		end,
	},
	{
		Name = "Poly1305 AEAD tag 1 KB (Fallback = r22)",
		Iterations = 2000,
		Run = function(state: any, n: number)
			local tag = state.Poly1305.Fallback.Tag
			for _ = 1, n do
				tag(state.Key, 0, nil, 0, 0, state.Kb, 0, 1024, true)
			end
		end,
	},
	sealCase("Lazy", "1 KB R", "Kb", 1024, 0),
	sealCase("Bor", "1 KB R", "Kb", 1024, 0),
	sealCase("Lazy", "64 B R", "Small", 64, 0),
	sealCase("Bor", "64 B R", "Small", 64, 0),
	sealCase("Lazy", "2.2 KB B", "Broadcast", 2200, 1),
	sealCase("Bor", "2.2 KB B", "Broadcast", 2200, 1),
	openCase("Lazy", "1 KB R", "Sealed1K", 0),
	openCase("Bor", "1 KB R", "Sealed1K", 0),
	openCase("Lazy", "2.2 KB B", "Sealed2K", 1),
	openCase("Bor", "2.2 KB B", "Sealed2K", 1),
	{
		Name = "Frame.Check replay reject (before MAC)",
		Iterations = 20000,
		Run = function(state: any, n: number)
			local rx = state.Frame.NewRx(state.Key, 1, 64)
			rx.Last = 5
			local frame = state.Sealed1KBor
			for _ = 1, n do
				state.Frame.Check(rx, state.Profile, false, 0, frame)
			end
		end,
	},
	{
		Name = "HChaCha20 (Lazy)",
		Iterations = 5000,
		Run = function(state: any, n: number)
			for _ = 1, n do
				state.ChaChaLazy.HChaCha(state.Key, 0, state.Label, 0, state.Out, 0, 20)
			end
		end,
	},
	{
		Name = "HChaCha20 (Bor)",
		Iterations = 5000,
		Run = function(state: any, n: number)
			for _ = 1, n do
				state.ChaChaBor.HChaCha(state.Key, 0, state.Label, 0, state.Out, 0, 20)
			end
		end,
	},
	{
		Name = "KeySchedule Master+Session (Lazy)",
		Iterations = 500,
		Run = function(state: any, n: number)
			for _ = 1, n do
				local master = state.KeySchedule.Master(state.Lazy, state.Key, state.Transcript)
				state.KeySchedule.Session(state.Lazy, master)
			end
		end,
	},
	{
		Name = "KeySchedule Master+Session (Bor)",
		Iterations = 500,
		Run = function(state: any, n: number)
			for _ = 1, n do
				local master = state.KeySchedule.Master(state.Bor, state.Key, state.Transcript)
				state.KeySchedule.Session(state.Bor, master)
			end
		end,
	},
	{
		Name = "KeySchedule NameTag+DefineTag (Lazy)",
		Iterations = 2000,
		Run = function(state: any, n: number)
			for i = 1, n do
				state.KeySchedule.NameTag(state.Lazy, state.Key, i, 7)
				state.KeySchedule.DefineTag(state.Lazy, state.Key, i, 9)
			end
		end,
	},
	{
		Name = "KeySchedule NameTag+DefineTag (Bor)",
		Iterations = 2000,
		Run = function(state: any, n: number)
			for i = 1, n do
				state.KeySchedule.NameTag(state.Bor, state.Key, i, 7)
				state.KeySchedule.DefineTag(state.Bor, state.Key, i, 9)
			end
		end,
	},
	{
		Name = "X25519 shared (Lazy = fx)",
		Iterations = 20,
		Run = function(state: any, n: number)
			for _ = 1, n do
				state.X25519.Shared(state.Secret, state.Peer, "Lazy")
			end
		end,
	},
	{
		Name = "X25519 shared (Bor = fxn)",
		Iterations = 20,
		Run = function(state: any, n: number)
			for _ = 1, n do
				state.X25519.Shared(state.Secret, state.Peer, "Bor")
			end
		end,
	},
	{
		Name = "X25519 job, one unit per Step (Bor)",
		Iterations = 20,
		Run = function(state: any, n: number)
			local function expired(): number
				return math.huge
			end
			for _ = 1, n do
				local job = state.X25519.NewJob(state.Secret, state.Peer, "Bor")
				repeat
					local done = state.X25519.Step(job, 0, expired)
				until done
			end
		end,
	},
	{
		Name = "Self-test (Lazy kernels)",
		Iterations = 100,
		Run = function(state: any, n: number)
			for _ = 1, n do
				state.Select.SelfTest(state.Lazy)
			end
		end,
	},
	{
		Name = "Self-test (Bor kernels)",
		Iterations = 100,
		Run = function(state: any, n: number)
			for _ = 1, n do
				state.Select.SelfTest(state.Bor)
			end
		end,
	},
	{
		Name = "Detector (Select.Detect, memo reset)",
		Iterations = 100,
		Run = function(state: any, n: number)
			for _ = 1, n do
				state.Select._ResetMemo()
				state.Select.Detect(os.clock)
			end
			state.Ratio = state.Select.Detect(os.clock).Ratio
		end,
	},
}

return {
	Name = "Crypto",
	Setup = setup,
	Cases = cases,
}
