--!strict
-- The BenchLib attribute groups remotes by library in Pyseph's Packet Profiler plugin
-- (https://github.com/Pyseph/PacketProfiler).

return function(remote: Instance, _firstArgument: any): string
	local lib = remote:GetAttribute("BenchLib")
	if type(lib) == "string" then
		return `[{lib}] {remote.Name}`
	end
	return remote:GetFullName()
end
