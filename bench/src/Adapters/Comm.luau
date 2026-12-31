--!nonstrict
-- The bench uses Comm 1.0.1 from sleitnick's RbxUtil, the networking layer under Knit.
-- Setting a RemoteProperty resends its entire value, so keyed updates use a signal.

local Shared = script.Parent.Parent.Shared
local Validate = require(Shared.Validate)
local Payloads = require(Shared.Payloads)
local Kit = require(Shared.AdapterKit)

local SIGNALS = { "Entities", "Bools", "MixedDown", "MixedUp", "Small", "Inventory", "Upload", "Targets", "Hit" }

local function manySignals(get, count: number)
	local signals = table.create(count)
	for i = 1, count do
		signals[i] = get(Payloads.ManyName(i))
	end
	return signals
end

return {
	Name = "Comm",
	Version = "1.0.1",
	Kind = "Wrapper",
	Source = "https://github.com/Sleitnick/RbxUtil (modules/comm)",
	Remotes = "ReplicatedStorage.Bench.Remotes_Comm.__comm__.Bench.* (ServerComm.new)",
	Notes = "Plain RemoteEvents/RemoteFunction with middleware hooks; RPC = RemoteFunction.",

	Server = function(ctx)
		local Comm = require(ctx.Vendor.Comm.Comm)
		local comm = Comm.ServerComm.new(ctx.Folder, "Bench")
		local s = {}
		for _, name in SIGNALS do
			s[name] = comm:CreateSignal(name)
		end
		local many = manySignals(function(name)
			return comm:CreateSignal(name)
		end, ctx.Config.ManyEvents)
		local crowd, records = comm:CreateSignal("Crowd", true), comm:CreateSignal("Records")
		return {
			SendEntities = function(list)
				s.Entities:FireAll(list)
			end,
			SendBools = function(list)
				s.Bools:FireAll(list)
			end,
			SendMixed = function(value)
				s.MixedDown:FireAll(value)
			end,
			OnSmall = function(cb)
				s.Small:Connect(function(player, code, value)
					if Validate.Small(code, value) then
						cb(player, code, value)
					end
				end)
			end,
			OnMixed = function(cb)
				s.MixedUp:Connect(function(player, value)
					if Validate.Mixed(value) then
						cb(player, value)
					end
				end)
			end,
			HandleEcho = function(handler)
				comm:BindFunction("Echo", function(player, n)
					if not Validate.Echo(n) then
						return nil
					end
					return handler(player, n)
				end)
			end,
			SendInventory = function(value)
				s.Inventory:FireAll(value)
			end,
			OnUpload = function(cb)
				s.Upload:Connect(function(player, value)
					if Validate.Upload(value) then
						cb(player, value)
					end
				end)
			end,
			SendTargets = function(list)
				s.Targets:FireAll(list)
			end,
			OnHit = function(cb)
				s.Hit:Connect(function(player, target, pos, normal, weapon)
					if Validate.Hit(target, pos, normal, weapon) then
						cb(player, target, pos, normal, weapon)
					end
				end)
			end,
			SendMany = function(index, a, b)
				many[index]:FireAll(a, b)
			end,
			OnMany = function(cb)
				for index, signal in many do
					signal:Connect(function(player, a, b)
						if Validate.Many(a, b) then
							cb(player, index, a, b)
						end
					end)
				end
			end,
			SendCrowd = function(list)
				for i = 1, #list do
					local st = list[i]
					crowd:FireAll(st.id, st.seq, st.pos, st.yaw)
				end
			end,
			SendRecords = function(changes)
				records:FireAll(changes)
			end,
			JoinRecords = function(player, all)
				records:Fire(player, all)
			end,
		}
	end,

	Client = function(ctx)
		local Comm = require(ctx.Vendor.Comm.Comm)
		local comm = Comm.ClientComm.new(ctx.Folder, false, "Bench")
		local s = {}
		for _, name in SIGNALS do
			s[name] = comm:GetSignal(name)
		end
		local many = manySignals(function(name)
			return comm:GetSignal(name)
		end, ctx.Config.ManyEvents)
		local crowd, records = comm:GetSignal("Crowd"), comm:GetSignal("Records")
		local echoFn = nil
		return {
			OnEntities = function(cb)
				s.Entities:Connect(cb)
			end,
			OnBools = function(cb)
				s.Bools:Connect(cb)
			end,
			OnMixed = function(cb)
				s.MixedDown:Connect(cb)
			end,
			SendSmall = function(code, value)
				s.Small:Fire(code, value)
			end,
			SendMixed = function(value)
				s.MixedUp:Fire(value)
			end,
			Echo = function(n)
				-- The server creates the RemoteFunction when it binds the handler after
				-- client setup.
				if not echoFn then
					echoFn = comm:GetFunction("Echo")
				end
				local ok, reply = pcall(echoFn, n)
				return ok and reply ~= nil, reply
			end,
			OnInventory = function(cb)
				s.Inventory:Connect(cb)
			end,
			SendUpload = function(value)
				s.Upload:Fire(value)
			end,
			OnTargets = function(cb)
				s.Targets:Connect(cb)
			end,
			SendHit = function(target, pos, normal, weapon)
				s.Hit:Fire(target, pos, normal, weapon)
			end,
			OnMany = function(cb)
				for index, signal in many do
					signal:Connect(function(a, b)
						cb(index, a, b)
					end)
				end
			end,
			SendMany = function(index, a, b)
				many[index]:Fire(a, b)
			end,
			OnCrowd = function(cb)
				crowd:Connect(Kit.StateOf(cb))
			end,
			OnRecords = function(cb)
				records:Connect(Kit.EachRecord(cb))
			end,
		}
	end,
}
