--!strict
-- Exercises the codecs and their options together in one define.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T
local Item = t.Struct({ id = t.U16, name = t.String(24), rarity = t.Enum("common", "rare", "epic") })
local Entity = t.Struct({
	id = t.U16, pos = t.Vector3(), rot = t.Vector3(t.Angle), hp = t.U8,
	alive = t.Bool, crouching = t.Bool, sprinting = t.Bool, grounded = t.Bool,
})
return Net.Define("Worked", {
	Hit = Net.ToServer({ target = t.Instance.BasePart, damage = t.U16, crit = t.Bool }, { Hot = true }),
	Move = Net.ToServerArgs(function(position: Vector3, speed: number, sprinting: boolean) end, { Hot = true })(
		t.Vector3(), t.F32, t.Bool
	),
	Snapshot = Net.ToClient(t.Array(Entity, 128), { Hot = true }),
	Buy = Net.Call({ item = t.String(32), qty = t.U8 },
		t.Result({ coins = t.U32, item = Item }, t.Enum("not-enough-coins", "sold-out"))),
	Pos = Net.ToClient(t.Array(t.Struct({ id = t.U8, pos = t.Vector3(t.Float(-2040, 2040, 1/16)), yaw = t.Angle }), 32),
		{ Delivery = "Latest" }),
	Meta = Net.ToClient(t.Unknown(512)),
	Speed = Net.ToClient(t.Float(0, 100, 1 / 64, { Clamp = true })),
	Rot = Net.ToClient(t.Clamp(t.F16)),
	Any = Net.ToServer(t.AnyInstance),
	Grid = Net.ToServer(t.Wrap({ x = t.I16, y = t.I16 },
		function(v: Vector2int16) return { x = v.X, y = v.Y } end,
		function(w) return Vector2int16.new(w.x, w.y) end)),
	Pick = Net.ToServer(t.Ref(t.Instance.Tool, { Owner = "Self", Bind = false })),
	Shape = Net.Duplex(t.Variant({ Circle = { radius = t.F32 }, Square = { side = t.F32 } })),
	Mixed = Net.ToClient(t.Either(t.String(16), t.U8)),
	Tags = Net.ToServer(t.Set(t.String(16), 8), { RateLimit = { PerSecond = 5, Burst = 10 }, Cost = 2 }),
	Mode = Net.ToClient(t.Literal(1, 2, 3)),
	Model = Net.ToClient(t.Handle(t.Instance.Model)),
	Material = Net.ToServer(t.EnumItem.Material),
	Chat = Net.ToServer(t.String(200, { NoRichText = true }), { RateLimit = "Chat", OnInvalid = "Drop" }),
	Scores = Net.ToClient(t.Array(t.VarUInt, 100), { Priority = "Low", Broadcast = "Always" }),
	Stamp = Net.ToServer({ at = t.Timestamp, when = t.DateTime }),
	Look = Net.ToClient({ c = t.Color3, h = t.Color3Hdr, u = t.UDim, u2 = t.UDim2, b = t.BrickColor, r = t.NumberRange,
		v2 = t.Vector2(t.I16), n = t.NumberSequence(4), cs = t.ColorSequence(4), raw = t.Raw.F32, raw64 = t.Raw.F64,
		i = t.I8, i24 = t.I24, i32 = t.I32, u24 = t.U24, vi = t.VarInt, f24 = t.F24, buf = t.Buffer(64) }),
	Blob = Net.ToServer(t.Custom({
		Id = "Blob/1", MinSize = 1, MaxSize = 8,
		Write = function(b: buffer, offset: number, value: number): number buffer.writeu8(b, offset, value) return 1 end,
		Read = function(b: buffer, offset: number, available: number): (number, number) return buffer.readu8(b, offset), 1 end,
	}), { AllowCustom = true }),
	Upload = Net.ToServer(t.Buffer(30000), { RateLimit = "Upload", Priority = "Normal", QueueBeforeReady = true }),
	Bulk = Net.ToClient(t.Buffer(60000), { Priority = "Bulk" }),
	Burst = Net.ToClient(t.Array(t.U16, 400), { Delivery = "Unreliable", Chunk = true }),
	Keyed = Net.ToClient({ id = t.U16, pos = t.Vector3() }, { Delivery = "Latest", LatestKey = "id" }),
	Save = Net.Call({ slot = t.U8 }, t.None, { CancelOnTimeout = true, Cost = 1, AllowUnknown = false }),
	Lives = Net.Value(t.Int(0, 9), { Default = 3, OnInvalid = "Error" }),
}, { Audience = "Everyone", Lazy = false })
