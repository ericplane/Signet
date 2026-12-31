--!strict
-- The probe waits for the handshake from the client's side of the connection.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

return function(args: any): any
	local ok, Net = pcall(require, ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Signet"))
	if not ok then
		return { Ready = false, Error = tostring(Net) }
	end
	local net: any = Net
	local result: { [string]: any } = { Ready = false, Version = net.Version }
	local client = net.Client
	if client == nil or client.WaitReady == nil then
		result.Error = "Net.Client.WaitReady is not available"
		return result
	end
	local called, ready, failure = pcall(client.WaitReady, (args and args.Timeout) or 15)
	if not called then
		result.Error = tostring(ready)
		return result
	end
	result.Ready = ready == true
	result.Failure = failure
	return result
end
