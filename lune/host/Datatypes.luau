--!nonstrict
-- Implements Roblox datatypes for the Lune test host.
local roblox = require("@lune/roblox")
local datetime = require("@lune/datetime")

return function(H)
	local DT = H.DT
	local Enum = H.Enum

	local function isVector(value): boolean
		return type(value) == "vector"
	end

	local Vector3 = {}
	function Vector3.new(x: number?, y: number?, z: number?)
		return vector.create(x or 0, y or 0, z or 0)
	end
	Vector3.zero = vector.zero
	Vector3.one = vector.one
	Vector3.xAxis = vector.create(1, 0, 0)
	Vector3.yAxis = vector.create(0, 1, 0)
	Vector3.zAxis = vector.create(0, 0, 1)
	local NORMALS = {
		Right = vector.create(1, 0, 0),
		Top = vector.create(0, 1, 0),
		Back = vector.create(0, 0, 1),
		Left = vector.create(-1, 0, 0),
		Bottom = vector.create(0, -1, 0),
		Front = vector.create(0, 0, -1),
	}
	function Vector3.FromNormalId(normalId)
		return NORMALS[normalId.Name] or error("Vector3.FromNormalId expects an Enum.NormalId item", 2)
	end
	function Vector3.FromAxis(axis)
		local name = axis.Name
		return if name == "X" then Vector3.xAxis elseif name == "Y" then Vector3.yAxis else Vector3.zAxis
	end
	H.Vector3 = Vector3

	local CFrame = {}
	local CFrameMeta = {}
	local Methods = {}

	-- Round each CFrame component through a vector's single-precision lanes to match
	-- Roblox.
	local function make(x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22)
		local p = vector.create(x, y, z)
		local c0 = vector.create(r00, r01, r02)
		local c1 = vector.create(r10, r11, r12)
		local c2 = vector.create(r20, r21, r22)
		return setmetatable({
			[DT] = "CFrame",
			p.x,
			p.y,
			p.z,
			c0.x,
			c0.y,
			c0.z,
			c1.x,
			c1.y,
			c1.z,
			c2.x,
			c2.y,
			c2.z,
		}, CFrameMeta)
	end

	local function isCFrame(value): boolean
		return type(value) == "table" and rawget(value, DT) == "CFrame"
	end
	H.IsCFrame = isCFrame

	local function translation(x, y, z)
		return make(x, y, z, 1, 0, 0, 0, 1, 0, 0, 0, 1)
	end

	local function fromQuaternion(x, y, z, qx, qy, qz, qw)
		local n = math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw)
		if n == 0 then
			return translation(x, y, z)
		end
		qx, qy, qz, qw = qx / n, qy / n, qz / n, qw / n
		return make(
			x,
			y,
			z,
			1 - 2 * (qy * qy + qz * qz),
			2 * (qx * qy - qz * qw),
			2 * (qx * qz + qy * qw),
			2 * (qx * qy + qz * qw),
			1 - 2 * (qx * qx + qz * qz),
			2 * (qy * qz - qx * qw),
			2 * (qx * qz - qy * qw),
			2 * (qy * qz + qx * qw),
			1 - 2 * (qx * qx + qy * qy)
		)
	end

	local function toQuaternion(c)
		local r00, r01, r02, r10, r11, r12, r20, r21, r22 = c[4], c[5], c[6], c[7], c[8], c[9], c[10], c[11], c[12]
		local trace = r00 + r11 + r22
		local qx, qy, qz, qw
		if trace > 0 then
			local s = math.sqrt(1 + trace) * 2
			qw = 0.25 * s
			qx = (r21 - r12) / s
			qy = (r02 - r20) / s
			qz = (r10 - r01) / s
		elseif r00 > r11 and r00 > r22 then
			local s = math.sqrt(1 + r00 - r11 - r22) * 2
			qw = (r21 - r12) / s
			qx = 0.25 * s
			qy = (r01 + r10) / s
			qz = (r02 + r20) / s
		elseif r11 > r22 then
			local s = math.sqrt(1 + r11 - r00 - r22) * 2
			qw = (r02 - r20) / s
			qx = (r01 + r10) / s
			qy = 0.25 * s
			qz = (r12 + r21) / s
		else
			local s = math.sqrt(1 + r22 - r00 - r11) * 2
			qw = (r10 - r01) / s
			qx = (r02 + r20) / s
			qy = (r12 + r21) / s
			qz = 0.25 * s
		end
		return qx, qy, qz, qw
	end

	local function fromColumns(px, py, pz, xv, yv, zv)
		return make(px, py, pz, xv.x, yv.x, zv.x, xv.y, yv.y, zv.y, xv.z, yv.z, zv.z)
	end

	local function lookAt(at, target, up)
		local look = target - at
		local m = vector.magnitude(look)
		if m < 1e-12 then
			return translation(at.x, at.y, at.z)
		end
		look /= m
		up = up or Vector3.yAxis
		local right = vector.cross(look, up)
		if vector.magnitude(right) < 1e-9 then
			right = vector.cross(look, Vector3.zAxis)
			if vector.magnitude(right) < 1e-9 then
				right = Vector3.xAxis
			end
		end
		right = vector.normalize(right)
		local up2 = vector.cross(right, look)
		return fromColumns(at.x, at.y, at.z, right, up2, -look)
	end

	local function axisRotation(axis: string, angle: number)
		local c, s = math.cos(angle), math.sin(angle)
		if axis == "X" then
			return { 1, 0, 0, 0, c, -s, 0, s, c }
		elseif axis == "Y" then
			return { c, 0, s, 0, 1, 0, -s, 0, c }
		end
		return { c, -s, 0, s, c, 0, 0, 0, 1 }
	end

	local function mul3(a, b)
		local out = table.create(9, 0)
		for row = 0, 2 do
			for col = 0, 2 do
				out[row * 3 + col + 1] = a[row * 3 + 1] * b[col + 1]
					+ a[row * 3 + 2] * b[col + 4]
					+ a[row * 3 + 3] * b[col + 7]
			end
		end
		return out
	end

	local function fromEuler(rx, ry, rz, order: string)
		local angles = { X = rx, Y = ry, Z = rz }
		local m = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
		for i = 1, 3 do
			local axis = string.sub(order, i, i)
			m = mul3(m, axisRotation(axis, angles[axis]))
		end
		return make(0, 0, 0, m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9])
	end

	function CFrame.new(...)
		local argc = select("#", ...)
		if argc == 0 then
			return translation(0, 0, 0)
		end
		local first, second = ...
		if isVector(first) then
			if argc >= 2 and isVector(second) then
				return lookAt(first, second)
			end
			return translation(first.x, first.y, first.z)
		end
		if argc >= 12 then
			local x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22 = ...
			return make(x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22)
		end
		local x, y, z, qx, qy, qz, qw = ...
		if qx ~= nil then
			return fromQuaternion(x, y, z, qx, qy, qz, qw)
		end
		return translation(x or 0, y or 0, z or 0)
	end

	function CFrame.lookAt(at, target, up)
		return lookAt(at, target, up)
	end

	function CFrame.lookAlong(at, direction, up)
		return lookAt(at, at + direction, up)
	end

	function CFrame.fromMatrix(pos, vX, vY, vZ)
		vZ = vZ or vector.normalize(vector.cross(vX, vY))
		return fromColumns(pos.x, pos.y, pos.z, vX, vY, vZ)
	end

	function CFrame.fromEulerAnglesXYZ(rx, ry, rz)
		return fromEuler(rx or 0, ry or 0, rz or 0, "XYZ")
	end
	CFrame.Angles = CFrame.fromEulerAnglesXYZ

	function CFrame.fromEulerAnglesYXZ(rx, ry, rz)
		return fromEuler(rx or 0, ry or 0, rz or 0, "YXZ")
	end
	CFrame.fromOrientation = CFrame.fromEulerAnglesYXZ

	function CFrame.fromEulerAngles(rx, ry, rz, order)
		return fromEuler(rx or 0, ry or 0, rz or 0, if order then order.Name else "XYZ")
	end

	function CFrame.fromAxisAngle(axis, angle)
		local n = vector.normalize(axis)
		local x, y, z = n.x, n.y, n.z
		local c, s = math.cos(angle), math.sin(angle)
		local t = 1 - c
		return make(
			0,
			0,
			0,
			t * x * x + c,
			t * x * y - s * z,
			t * x * z + s * y,
			t * x * y + s * z,
			t * y * y + c,
			t * y * z - s * x,
			t * x * z - s * y,
			t * y * z + s * x,
			t * z * z + c
		)
	end

	CFrame.identity = translation(0, 0, 0)

	-- CFrame operations -------------------------------------------------------

	local function compose(a, b)
		local a00, a01, a02, a10, a11, a12, a20, a21, a22 = a[4], a[5], a[6], a[7], a[8], a[9], a[10], a[11], a[12]
		local b00, b01, b02, b10, b11, b12, b20, b21, b22 = b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12]
		local bx, by, bz = b[1], b[2], b[3]
		return make(
			a00 * bx + a01 * by + a02 * bz + a[1],
			a10 * bx + a11 * by + a12 * bz + a[2],
			a20 * bx + a21 * by + a22 * bz + a[3],
			a00 * b00 + a01 * b10 + a02 * b20,
			a00 * b01 + a01 * b11 + a02 * b21,
			a00 * b02 + a01 * b12 + a02 * b22,
			a10 * b00 + a11 * b10 + a12 * b20,
			a10 * b01 + a11 * b11 + a12 * b21,
			a10 * b02 + a11 * b12 + a12 * b22,
			a20 * b00 + a21 * b10 + a22 * b20,
			a20 * b01 + a21 * b11 + a22 * b21,
			a20 * b02 + a21 * b12 + a22 * b22
		)
	end

	local function rotate(c, v)
		return vector.create(
			c[4] * v.x + c[5] * v.y + c[6] * v.z,
			c[7] * v.x + c[8] * v.y + c[9] * v.z,
			c[10] * v.x + c[11] * v.y + c[12] * v.z
		)
	end

	local function rotateInverse(c, v)
		return vector.create(
			c[4] * v.x + c[7] * v.y + c[10] * v.z,
			c[5] * v.x + c[8] * v.y + c[11] * v.z,
			c[6] * v.x + c[9] * v.y + c[12] * v.z
		)
	end

	local function inverse(c)
		local x, y, z = c[1], c[2], c[3]
		local r00, r01, r02, r10, r11, r12, r20, r21, r22 = c[4], c[5], c[6], c[7], c[8], c[9], c[10], c[11], c[12]
		return make(
			-(r00 * x + r10 * y + r20 * z),
			-(r01 * x + r11 * y + r21 * z),
			-(r02 * x + r12 * y + r22 * z),
			r00,
			r10,
			r20,
			r01,
			r11,
			r21,
			r02,
			r12,
			r22
		)
	end

	local function mapEach(fn, self, ...)
		local n = select("#", ...)
		if n <= 1 then
			return fn(self, (...))
		end
		local out = table.create(n)
		for i = 1, n do
			out[i] = fn(self, (select(i, ...)))
		end
		return table.unpack(out, 1, n)
	end

	function Methods.Inverse(self)
		return inverse(self)
	end
	function Methods.GetComponents(self)
		return table.unpack(self, 1, 12)
	end
	Methods.components = Methods.GetComponents
	function Methods.ToWorldSpace(self, ...)
		return mapEach(compose, self, ...)
	end
	function Methods.ToObjectSpace(self, ...)
		return mapEach(function(c, other)
			return compose(inverse(c), other)
		end, self, ...)
	end
	function Methods.PointToWorldSpace(self, ...)
		return mapEach(function(c, v)
			return rotate(c, v) + vector.create(c[1], c[2], c[3])
		end, self, ...)
	end
	function Methods.PointToObjectSpace(self, ...)
		return mapEach(function(c, v)
			return rotateInverse(c, v - vector.create(c[1], c[2], c[3]))
		end, self, ...)
	end
	function Methods.VectorToWorldSpace(self, ...)
		return mapEach(rotate, self, ...)
	end
	function Methods.VectorToObjectSpace(self, ...)
		return mapEach(rotateInverse, self, ...)
	end
	function Methods.ToEulerAnglesXYZ(self)
		local r02 = math.clamp(self[6], -1, 1)
		return math.atan2(-self[9], self[12]), math.asin(r02), math.atan2(-self[5], self[4])
	end
	Methods.toEulerAnglesXYZ = Methods.ToEulerAnglesXYZ
	function Methods.ToEulerAnglesYXZ(self)
		local r12 = math.clamp(self[9], -1, 1)
		return math.asin(-r12), math.atan2(self[6], self[12]), math.atan2(self[7], self[8])
	end
	Methods.ToOrientation = Methods.ToEulerAnglesYXZ
	function Methods.ToEulerAngles(self, order)
		local name = if order then order.Name else "XYZ"
		if name == "XYZ" then
			return Methods.ToEulerAnglesXYZ(self)
		elseif name == "YXZ" then
			return Methods.ToEulerAnglesYXZ(self)
		end
		error("CFrame:ToEulerAngles in the Lune host supports XYZ and YXZ orders", 2)
	end
	function Methods.ToAxisAngle(self)
		local qx, qy, qz, qw = toQuaternion(self)
		local n = math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw)
		qx, qy, qz, qw = qx / n, qy / n, qz / n, qw / n
		if qw < 0 then
			qx, qy, qz, qw = -qx, -qy, -qz, -qw
		end
		local angle = 2 * math.acos(math.clamp(qw, -1, 1))
		local s = math.sqrt(math.max(0, 1 - qw * qw))
		if s < 1e-9 then
			return Vector3.xAxis, 0
		end
		return vector.create(qx / s, qy / s, qz / s), angle
	end
	function Methods.Lerp(self, goal, alpha)
		local ax, ay, az, aw = toQuaternion(self)
		local bx, by, bz, bw = toQuaternion(goal)
		local dot = ax * bx + ay * by + az * bz + aw * bw
		if dot < 0 then
			bx, by, bz, bw, dot = -bx, -by, -bz, -bw, -dot
		end
		local wa, wb
		if dot > 0.9995 then
			wa, wb = 1 - alpha, alpha
		else
			local theta = math.acos(math.clamp(dot, -1, 1))
			local s = math.sin(theta)
			wa, wb = math.sin((1 - alpha) * theta) / s, math.sin(alpha * theta) / s
		end
		return fromQuaternion(
			self[1] + (goal[1] - self[1]) * alpha,
			self[2] + (goal[2] - self[2]) * alpha,
			self[3] + (goal[3] - self[3]) * alpha,
			ax * wa + bx * wb,
			ay * wa + by * wb,
			az * wa + bz * wb,
			aw * wa + bw * wb
		)
	end
	function Methods.Orthonormalize(self)
		local xv = vector.normalize(vector.create(self[4], self[7], self[10]))
		local yv = vector.create(self[5], self[8], self[11])
		yv = vector.normalize(yv - xv * vector.dot(xv, yv))
		local zv = vector.cross(xv, yv)
		return fromColumns(self[1], self[2], self[3], xv, yv, zv)
	end
	function Methods.FuzzyEq(self, other, epsilon)
		local eps = epsilon or 1e-5
		for i = 1, 12 do
			if math.abs(self[i] - other[i]) > eps then
				return false
			end
		end
		return true
	end

	CFrameMeta.__index = function(self, key)
		if key == "Position" or key == "p" then
			return vector.create(self[1], self[2], self[3])
		elseif key == "X" then
			return self[1]
		elseif key == "Y" then
			return self[2]
		elseif key == "Z" then
			return self[3]
		elseif key == "LookVector" or key == "lookVector" then
			return vector.create(-self[6], -self[9], -self[12])
		elseif key == "RightVector" or key == "XVector" or key == "rightVector" then
			return vector.create(self[4], self[7], self[10])
		elseif key == "UpVector" or key == "YVector" or key == "upVector" then
			return vector.create(self[5], self[8], self[11])
		elseif key == "ZVector" then
			return vector.create(self[6], self[9], self[12])
		elseif key == "Rotation" then
			return make(0, 0, 0, self[4], self[5], self[6], self[7], self[8], self[9], self[10], self[11], self[12])
		end
		local method = Methods[key]
		if method then
			return method
		end
		error(`{tostring(key)} is not a valid member of CFrame`, 2)
	end
	CFrameMeta.__newindex = function(_self, key)
		error(`{tostring(key)} cannot be assigned to`, 2)
	end
	CFrameMeta.__mul = function(a, b)
		if isCFrame(a) and isCFrame(b) then
			return compose(a, b)
		elseif isCFrame(a) and isVector(b) then
			return rotate(a, b) + vector.create(a[1], a[2], a[3])
		end
		error("invalid argument #2 to '__mul' (CFrame or Vector3 expected)", 2)
	end
	CFrameMeta.__add = function(a, b)
		if isCFrame(a) and isVector(b) then
			return make(a[1] + b.x, a[2] + b.y, a[3] + b.z, table.unpack(a, 4, 12))
		end
		error("invalid argument #2 to '__add' (Vector3 expected)", 2)
	end
	CFrameMeta.__sub = function(a, b)
		if isCFrame(a) and isVector(b) then
			return make(a[1] - b.x, a[2] - b.y, a[3] - b.z, table.unpack(a, 4, 12))
		end
		error("invalid argument #2 to '__sub' (Vector3 expected)", 2)
	end
	CFrameMeta.__eq = function(a, b)
		for i = 1, 12 do
			if a[i] ~= b[i] then
				return false
			end
		end
		return true
	end
	CFrameMeta.__tostring = function(self)
		local parts = table.create(12)
		for i = 1, 12 do
			parts[i] = tostring(self[i])
		end
		return table.concat(parts, ", ")
	end
	CFrameMeta.__metatable = "The metatable is locked"
	H.CFrame = CFrame

	local LuneVector3 = roblox.Vector3
	local LuneCFrame = roblox.CFrame

	-- Conversions for Lune ----------------------------------------------------

	function H.ToLune(value)
		if type(value) == "vector" then
			return LuneVector3.new(value.x, value.y, value.z)
		elseif isCFrame(value) then
			return LuneCFrame.new(table.unpack(value, 1, 12))
		end
		return H.ToLuneEnumItem(value)
	end

	function H.FromLune(value)
		if type(value) ~= "userdata" then
			return value
		end
		local kind = typeof(value)
		if kind == "Vector3" then
			return vector.create(value.X, value.Y, value.Z)
		elseif kind == "CFrame" then
			return make(value:GetComponents())
		elseif kind == "EnumItem" then
			return H.FromLuneEnumItem(value)
		end
		return value
	end

	local function toLuneArgs(...)
		local args = table.pack(...)
		for i = 1, args.n do
			args[i] = H.ToLune(args[i])
		end
		return table.unpack(args, 1, args.n)
	end

	-- Converts host vectors and enums at the boundary so Lune datatype constructors can
	-- use them.
	local function friendly(lib)
		local cache = {}
		return setmetatable({}, {
			__index = function(_, key)
				local hit = cache[key]
				if hit ~= nil then
					return hit
				end
				local value = lib[key]
				if type(value) == "function" then
					hit = function(...)
						return value(toLuneArgs(...))
					end
				else
					hit = value
				end
				cache[key] = hit
				return hit
			end,
		})
	end

	-- Random ------------------------------------------------------------------
	-- Roblox's Random is PCG32 with the constants of Luau's math.random. From one seed
	-- NextNumber and NextInteger draw the same numbers here and in Studio, so a random
	-- test does the same in both.
	local bxor, bor, lshift, rshift = bit32.bxor, bit32.bor, bit32.lshift, bit32.rshift
	local STEP_HIGH, STEP_LOW = 0x5851F42D, 0x4C957F2D
	local RandomMeta = {}
	local RandomMethods = {}
	local unseededCounter = 0

	-- Returns the high and the low 32 bits of the product.
	local function multiply(a: number, b: number): (number, number)
		local a1, a0 = a // 65536, a % 65536
		local b1, b0 = b // 65536, b % 65536
		local low = a0 * b0
		local middle = a0 * b1 + a1 * b0 + low // 65536
		return a1 * b1 + middle // 65536, (middle % 65536) * 65536 + low % 65536
	end

	local function nextU32(self): number
		local s = self._s
		local high, low = s[1], s[2]
		local h, l = multiply(low, STEP_LOW)
		local _, h1 = multiply(low, STEP_HIGH)
		local _, h2 = multiply(high, STEP_LOW)
		l += 105
		s[1], s[2] = (h + h1 + h2 + l // 4294967296) % 4294967296, l % 4294967296
		local x1 = bxor(rshift(high, 18), high)
		local x0 = bxor(bor(rshift(low, 18), lshift(high, 14)), low)
		return bit32.rrotate(bor(rshift(x0, 27), lshift(x1, 5)), rshift(high, 27))
	end

	local function newRandom(seed: number)
		seed = math.floor(seed)
		local s = { 0, 0 }
		local self = setmetatable({ [DT] = "Random", _s = s }, RandomMeta)
		nextU32(self)
		local low = s[2] + seed % 4294967296
		s[1] = (s[1] + (seed // 4294967296) % 4294967296 + low // 4294967296) % 4294967296
		s[2] = low % 4294967296
		nextU32(self)
		return self
	end

	local function nextUnit(self): number
		local low = nextU32(self)
		return (nextU32(self) * 4294967296 + low) / 18446744073709551616
	end

	function RandomMethods.NextNumber(self, min: number?, max: number?)
		local lo, hi = min or 0, max or 1
		return lo + (hi - lo) * nextUnit(self)
	end
	function RandomMethods.NextInteger(self, min: number, max: number)
		if max < min then
			error("invalid argument #2 to 'NextInteger' (interval is empty)", 2)
		end
		local count = max - min + 1
		if count > 4294967296 then -- how the engine does this is not known
			return min + math.floor(nextUnit(self) * count)
		end
		return min + (multiply(count, nextU32(self)))
	end
	function RandomMethods.NextUnitVector(self)
		local z = 2 * nextUnit(self) - 1
		local angle = 2 * math.pi * nextUnit(self)
		local r = math.sqrt(math.max(0, 1 - z * z))
		return vector.create(r * math.cos(angle), r * math.sin(angle), z)
	end
	function RandomMethods.Shuffle(self, list)
		for i = #list, 2, -1 do
			local j = RandomMethods.NextInteger(self, 1, i)
			list[i], list[j] = list[j], list[i]
		end
	end
	function RandomMethods.Clone(self)
		return setmetatable({ [DT] = "Random", _s = table.clone(self._s) }, RandomMeta)
	end
	RandomMeta.__index = RandomMethods
	RandomMeta.__tostring = function()
		return "Random"
	end

	H.Random = {
		new = function(seed: number?)
			if seed == nil then
				unseededCounter += 1
				seed = H.Seed * 7919 + unseededCounter
			end
			return newRandom(seed :: number)
		end,
	}

	-- DateTime ----------------------------------------------------------------
	-- Expose Roblox property names over @lune/datetime.

	local DATETIME_VALUE = {}
	local DateTimeMethods = {}
	local DateTimeMeta = {
		__index = DateTimeMethods,
		__eq = function(a, b)
			return a.UnixTimestampMillis == b.UnixTimestampMillis
		end,
		__lt = function(a, b)
			return a.UnixTimestampMillis < b.UnixTimestampMillis
		end,
		__le = function(a, b)
			return a.UnixTimestampMillis <= b.UnixTimestampMillis
		end,
		__tostring = function(self)
			return self:ToIsoDate()
		end,
	}
	local function wrapDateTime(value)
		return setmetatable({
			[DT] = "DateTime",
			[DATETIME_VALUE] = value,
			UnixTimestamp = value.unixTimestamp,
			UnixTimestampMillis = value.unixTimestampMillis,
		}, DateTimeMeta)
	end
	local function calendarFields(value)
		return {
			Year = value.year,
			Month = value.month,
			Day = value.day,
			Hour = value.hour,
			Minute = value.minute,
			Second = value.second,
			Millisecond = value.millisecond,
		}
	end
	function DateTimeMethods:ToIsoDate()
		return self[DATETIME_VALUE]:formatUniversalTime("%Y-%m-%dT%H:%M:%SZ", "en")
	end
	function DateTimeMethods:ToUniversalTime()
		return calendarFields(self[DATETIME_VALUE]:toUniversalTime())
	end
	function DateTimeMethods:ToLocalTime()
		return calendarFields(self[DATETIME_VALUE]:toLocalTime())
	end
	local function fromCalendar(constructor, year, month, day, hour, minute, second, millisecond)
		return wrapDateTime(constructor({
			year = year,
			month = month or 1,
			day = day or 1,
			hour = hour or 0,
			minute = minute or 0,
			second = second or 0,
			millisecond = millisecond or 0,
		}))
	end
	local function fromTimestampMillis(ms)
		local milliseconds = math.floor(ms)
		local seconds = math.floor(milliseconds / 1000)
		local fields = table.clone(datetime.fromUnixTimestamp(seconds):toUniversalTime())
		fields.millisecond = milliseconds - seconds * 1000
		return wrapDateTime(datetime.fromUniversalTime(fields))
	end
	H.DateTime = {
		now = function()
			return wrapDateTime(datetime.now())
		end,
		fromUnixTimestamp = function(seconds)
			return fromTimestampMillis(seconds * 1000)
		end,
		fromUnixTimestampMillis = function(ms)
			return fromTimestampMillis(ms)
		end,
		fromUniversalTime = function(...)
			return fromCalendar(datetime.fromUniversalTime, ...)
		end,
		fromLocalTime = function(...)
			return fromCalendar(datetime.fromLocalTime, ...)
		end,
		fromIsoDate = function(value)
			local ok, result = pcall(datetime.fromIsoDate, value)
			return if ok then wrapDateTime(result) else nil
		end,
	}

	-- InstanceHandle ----------------------------------------------------------
	-- A remote can carry a reference even when the receiver lacks the Instance.

	local HANDLE_TARGET = {}
	local HandleMethods = {}
	local HandleMeta = {
		__index = HandleMethods,
		__eq = function(a, b)
			return rawget(a, HANDLE_TARGET) == rawget(b, HANDLE_TARGET)
		end,
		__tostring = function()
			return "InstanceHandle"
		end,
	}
	function HandleMethods:Get()
		return rawget(self, HANDLE_TARGET)
	end
	function HandleMethods:Wait(_timeout: number?)
		return rawget(self, HANDLE_TARGET)
	end
	H.InstanceHandle = {
		new = function(target)
			if target ~= nil and not H.IsInstance(target) then
				error("InstanceHandle.new expects an Instance or nil", 2)
			end
			return setmetatable({ [DT] = "InstanceHandle", [HANDLE_TARGET] = target }, HandleMeta)
		end,
	}

	local CapabilitiesMeta = {}
	CapabilitiesMeta.__index = {
		Contains = function()
			return true
		end,
		Add = function(self)
			return self
		end,
		Remove = function(self)
			return self
		end,
	}
	CapabilitiesMeta.__tostring = function()
		return "SecurityCapabilities"
	end
	local function capabilities(list)
		return setmetatable({ [DT] = "SecurityCapabilities", _list = list }, CapabilitiesMeta)
	end
	H.SecurityCapabilities = {
		new = function(...)
			return capabilities({ ... })
		end,
		-- The host never sandboxes, so the current thread holds every capability.
		fromCurrent = function()
			return capabilities({})
		end,
	}

	local function params(typeName, defaults)
		return {
			new = function()
				local value = table.clone(defaults())
				value[DT] = typeName
				function value:AddToFilter(instances)
					if type(instances) ~= "table" then
						instances = { instances }
					end
					local list = table.clone(self.FilterDescendantsInstances)
					for _, instance in instances do
						table.insert(list, instance)
					end
					self.FilterDescendantsInstances = list
				end
				return value
			end,
		}
	end
	H.RaycastParams = params("RaycastParams", function()
		return {
			FilterDescendantsInstances = {},
			FilterType = Enum.RaycastFilterType.Exclude,
			IgnoreWater = false,
			CollisionGroup = "Default",
			RespectCanCollide = false,
			BruteForceAllSlow = false,
		}
	end)
	H.OverlapParams = params("OverlapParams", function()
		return {
			FilterDescendantsInstances = {},
			FilterType = Enum.RaycastFilterType.Exclude,
			CollisionGroup = "Default",
			RespectCanCollide = false,
			BruteForceAllSlow = false,
			MaxParts = 0,
		}
	end)
	H.TweenInfo = {
		new = function(time, easingStyle, easingDirection, repeatCount, reverses, delayTime)
			return table.freeze({
				[DT] = "TweenInfo",
				Time = time or 1,
				EasingStyle = easingStyle or Enum.EasingStyle.Quad,
				EasingDirection = easingDirection or Enum.EasingDirection.Out,
				RepeatCount = repeatCount or 0,
				Reverses = reverses or false,
				DelayTime = delayTime or 0,
			})
		end,
	}

	H.Datatypes = {
		Vector3 = Vector3,
		CFrame = CFrame,
		Random = H.Random,
		DateTime = H.DateTime,
		InstanceHandle = H.InstanceHandle,
		SecurityCapabilities = H.SecurityCapabilities,
		RaycastParams = H.RaycastParams,
		OverlapParams = H.OverlapParams,
		TweenInfo = H.TweenInfo,
		-- Use @lune/roblox directly for datatypes that already match Roblox.
		Vector2 = roblox.Vector2,
		Vector2int16 = roblox.Vector2int16,
		Vector3int16 = roblox.Vector3int16,
		Color3 = roblox.Color3,
		BrickColor = roblox.BrickColor,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Rect = roblox.Rect,
		NumberRange = roblox.NumberRange,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		PhysicalProperties = friendly(roblox.PhysicalProperties),
		Font = friendly(roblox.Font),
		Axes = friendly(roblox.Axes),
		Faces = friendly(roblox.Faces),
		Ray = friendly(roblox.Ray),
		Region3 = friendly(roblox.Region3),
		Region3int16 = roblox.Region3int16,
		Content = roblox.Content,
	}
	return H.Datatypes
end
