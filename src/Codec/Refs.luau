--!native
--!optimize 2
--!strict
-- Instance references carry client binding tags and follow the receiver's reference
-- policy.

local Const = require(script.Parent.Parent.Core.Const)
local Shapes = require(script.Parent.Parent.Core.Shapes)

local Status = Const.Status

local Refs = {}

-- Streams created with Writer.NewStream(0) share an empty reference list until they
-- grow or take their first reference.
local NONE: { any } = table.freeze({}) :: any
Refs.None = NONE

function Refs.Of(s: Shapes.Stream): { any }
	local refs = s.Refs
	if refs == NONE then
		refs = {}
		s.Refs = refs
	end
	return refs
end

Refs.FakePlayers = setmetatable({}, { __mode = "k" }) :: { [any]: true }
local fakes = Refs.FakePlayers

local bxor = bit32.bxor
local band = bit32.band
local lshift = bit32.lshift
local rshift = bit32.rshift
local byte = string.byte

local function fnvBytes(h: number, s: string): number
	for i = 1, #s do
		h = bxor(h, byte(s, i))
		h = band(lshift(h, 24) + h * 403, 0xFFFFFFFF)
	end
	return h
end

-- Hash ClassName, Name and ParentName with zero bytes between them. Fold the two halves
-- of the FNV-1a hash into a 16-bit tag.
local function tagOf(className: string, name: string, parentName: string): number
	local h = fnvBytes(2166136261, className)
	h = band(lshift(h, 24) + h * 403, 0xFFFFFFFF) -- zero separator since h xor 0 equals h
	h = fnvBytes(h, name)
	h = band(lshift(h, 24) + h * 403, 0xFFFFFFFF) -- zero-byte separator
	h = fnvBytes(h, parentName)
	return bxor(rshift(h, 16), band(h, 0xFFFF))
end
Refs.TagOf = tagOf

function Refs.BindTag(instance: Instance): number
	local v = instance :: any
	if typeof(v) ~= "Instance" and fakes[v] then
		return tagOf("Player", tostring(v.Name), "Players")
	end
	local parent = v.Parent
	return tagOf(v.ClassName, v.Name, if parent then parent.Name else "")
end

--- AnyInstance needs no class lookup. Simulated players have a separate check.
--- CheckInbound rejects services, so clients refuse to send them.
function Refs.CheckClass(value: any, className: string, c2s: boolean?): boolean
	if typeof(value) == "Instance" then
		if className ~= "Instance" and not (value :: Instance):IsA(className) then
			return false
		elseif c2s then
			local parent = (value :: Instance).Parent
			return parent == nil or parent.Parent ~= nil or not parent:IsA("DataModel")
		end
		return true
	end
	return fakes[value] == true and (className == "Player" or className == "Instance")
end

function Refs.CheckInbound(
	r: Shapes.Reader,
	value: any,
	className: string,
	bind: boolean,
	tag: number?,
	policy: Shapes.RefPolicySpec?
): number
	if value == nil then
		return Status.InstanceMissing
	end
	local isInst = typeof(value) == "Instance"
	if isInst then
		local inst: Instance = value
		if className ~= "Instance" and not inst:IsA(className) then
			return Status.InstanceType
		end
		if r.Direction ~= "C2S" then
			return Status.Ok
		end
		local parent = inst.Parent
		if parent ~= nil and parent:IsA("DataModel") then
			return Status.InstanceType
		end
		if parent == nil then
			-- Removed in flight. Its tag bound the parent it no longer has, so look at
			-- the parent before the tag.
			return Status.InstanceGone
		elseif bind and tag ~= nil and tagOf(inst.ClassName, inst.Name, parent.Name) ~= tag then
			return Status.RefMismatch
		end
		if inst:FindFirstAncestorWhichIsA("DataModel") == nil then
			return Status.InstanceGone
		end
		if policy then
			local within = policy.Within
			if within ~= nil and not inst:IsDescendantOf(within) then
				return Status.InstancePolicy
			end
			if policy.Owner == "Self" then
				local host = r.Host
				if host == nil or r.Sender == nil or not host.OwnsInstance(r.Sender, value) then
					return Status.InstancePolicy
				end
			end
		end
		return Status.Ok
	end
	if not (fakes[value] == true and (className == "Player" or className == "Instance")) then
		return Status.InstanceType
	end
	if r.Direction ~= "C2S" then
		return Status.Ok
	end
	if bind and tag ~= nil and tagOf("Player", tostring(value.Name), "Players") ~= tag then
		return Status.RefMismatch
	end
	if value.Parent == nil then
		return Status.InstanceGone
	end
	if policy then
		if policy.Within ~= nil then
			return Status.InstancePolicy
		end
		if policy.Owner == "Self" then
			local host = r.Host
			if host == nil or r.Sender == nil or not host.OwnsInstance(r.Sender, value) then
				return Status.InstancePolicy
			end
		end
	end
	return Status.Ok
end

-- Both methods check the target class. Get never yields and Wait delegates to
-- InstanceHandle.
local HandleMethods = {}
local HandleMeta = { __index = HandleMethods, __metatable = "Signet.Handle" }

function HandleMethods.Get(self: any): any
	local target = self._Handle:Get()
	if target ~= nil and Refs.CheckClass(target, self._Class) then
		return target
	end
	return nil
end

function HandleMethods.Wait(self: any, timeout: number?): any
	local target = self._Handle:Wait(timeout)
	if target ~= nil and Refs.CheckClass(target, self._Class) then
		return target
	end
	return nil
end

function Refs.NewHandle(handle: any, className: string): any
	return setmetatable({ _Handle = handle, _Class = className }, HandleMeta)
end

--- Accept Instances, InstanceHandles and received wrappers. Unwrap received handles so
--- the caller can forward them.
function Refs.ToHandle(value: any, className: string): any
	local kind = typeof(value)
	if kind == "InstanceHandle" then
		return value
	elseif kind == "Instance" then
		if not (value :: Instance):IsA(className) then
			return nil
		end
		-- selene: allow(undefined_variable)
		return InstanceHandle.new(value)
	elseif getmetatable(value) == "Signet.Handle" then
		return value._Handle
	end
	return nil
end

return Refs
