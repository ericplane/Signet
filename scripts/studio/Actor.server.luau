--!nonstrict
-- The probe's Actor runs in its own VM and reports to
-- the main VM through a BindableEvent.
local home = game:GetService("ServerScriptService"):WaitForChild("SignetCheck")
local bell = home.ActorBell
local net = require(game:GetService("ReplicatedStorage").SignetProbe.Net)
local face = net.Server.FromActor

-- Use the same test as Core/Env.InActor.
local function inActor(): boolean
	local ok, problem = pcall(task.synchronize)
	return if ok
		then debug.info(task.synchronize, "s") == "[C]"
		else string.find(tostring(problem), "yield", 1, true) ~= nil
end

local serial = inActor()
task.wait(1)
bell:Fire("clock", os.clock())
local b = buffer.fromstring("AAAA")
bell:Fire("bytes", b, { "list" })
buffer.writestring(b, 0, "BBBB")
bell:Fire("inActor", serial)

-- The parallel phase refuses Disconnect, so the handler marks its only run itself.
local asked = false
local connection = game:GetService("RunService").Heartbeat:ConnectParallel(function()
	if asked then
		return
	end
	asked = true
	local answer = pcall(task.synchronize)
	task.desynchronize()
	local refused = not pcall(require, home.Shared)
	local fired, why = pcall(face.FireAll, 77)
	task.defer(function()
		bell:Fire("parallel", answer, refused, fired, tostring(why))
	end)
end)
task.wait(1)
connection:Disconnect()
bell:Fire("dying")
task.defer(function()
	bell:Fire("afterDeath")
end)
script.Parent:Destroy()
