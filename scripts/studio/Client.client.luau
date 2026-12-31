--!nonstrict
-- Runs the client half of the engine probe and displays the result on screen.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local localPlayer = Players.LocalPlayer ~= nil
local folder = ReplicatedStorage:WaitForChild("SignetProbe")
local mark = folder:GetAttribute("SetAtStart")
local on, report, noise = {}, folder:WaitForChild("Report"), require(folder:WaitForChild("Noise"))

local gui = Instance.new("ScreenGui")
gui.Name, gui.AutoLocalize, gui.ResetOnSpawn, gui.DisplayOrder = "SignetCheck", false, false, 100
gui.Parent = (Players.LocalPlayer :: any):WaitForChild("PlayerGui")
local box = Instance.new("TextBox")
box.Size, box.Position = UDim2.new(1, -40, 1, -80), UDim2.fromOffset(20, 60)
box.MultiLine, box.ClearTextOnFocus, box.TextEditable, box.TextWrapped = true, false, false, true
box.TextXAlignment, box.TextYAlignment = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top
box.Font, box.TextSize = Enum.Font.Code, 13
box.BackgroundColor3, box.TextColor3 = Color3.fromRGB(20, 22, 28), Color3.fromRGB(230, 232, 238)
box.Text = "Signet check: running, please wait."
box.TextScaled = true -- the whole result fits the window
local most = Instance.new("UITextSizeConstraint")
most.MaxTextSize = 14
most.Parent = box
box.Parent = gui
box.Focused:Connect(function() -- select the whole result on focus
	task.wait()
	box.CursorPosition = #box.Text + 1
	box.SelectionStart = 1
end)

local function shape(...)
	local kinds = {}
	for i = 2, select("#", ...) do
		kinds[i - 1] = typeof((select(i, ...)))
	end
	return `{select("#", ...)}: {table.concat(kinds, " ")}`
end

local nextDown, wrong, arrived = 1, 0, 0
local function order(i)
	arrived += 1
	wrong += if i == nextDown then 0 else 1
	nextDown = i + 1
end

local sizes, looseShape = {}, nil
folder:WaitForChild("Loose").OnClientEvent:Connect(function(first, ...)
	if first == "bytes" then
		report:FireServer("bytes", buffer.tostring((...)))
	elseif typeof(first) == "buffer" then
		sizes[buffer.len(first)] = true
		if buffer.len(first) == 576 then
			local seen = 0
			for i = 1, select("#", ...) do
				seen += if typeof((select(i, ...))) == "Instance" then 1 else 0
			end
			looseShape = `{seen} beside 576`
		end
	end
end)
folder:WaitForChild("Two").OnClientEvent:Connect(function(what, i, ...)
	if what == "order" then
		order(i)
	else
		on[what](i, ...)
	end
end)

on.order = order
function on.orderEnd()
	report:FireServer("order", `{arrived} arrived, {wrong} out of order`)
end
function on.shape(...)
	report:FireServer("shape", shape(...))
end
function on.many(b, ...)
	local seen = 0
	for i = 1, select("#", ...) do
		seen += if typeof((select(i, ...))) == "Instance" then 1 else 0
	end
	report:FireServer("many", buffer.len(b), seen)
end
function on.bytes(b)
	report:FireServer("bytes", buffer.tostring(b))
end
function on.sizes()
	report:FireServer("sizes", sizes[960] == true, sizes[1100] == true, looseShape, sizes[640] == true)
end
function on.handle(handle, part)
	local ok, same = pcall(function()
		return handle:Get() == part
	end)
	report:FireServer("handle", typeof(handle), ok and same)
end
local yielded = {}
function on.yields(i)
	table.insert(yielded, `start{i}`)
	if i == 1 then
		task.wait(0.3)
	end
	table.insert(yielded, `end{i}`)
	if i == 1 then
		report:FireServer("yields", table.concat(yielded, " "))
	end
end
function on.up()
	local mine = Instance.new("Folder")
	mine.Parent = folder
	local b = buffer.fromstring("AAAA")
	folder.Up:FireServer(b, mine)
	buffer.writestring(b, 0, "BBBB")
	folder.Up:FireServer(b, folder, mine, mine)
	for _ = 1, 5 do
		folder.UpLoose:FireServer(b, mine)
		folder.UpLoose:FireServer(noise(960))
	end
	local list = folder:WaitForChild("Many"):GetChildren()
	folder.Up:FireServer(noise(16384), table.unpack(list, 1, 64))
	folder.Up:FireServer("handle", InstanceHandle.new(folder), folder)
	for i = 1, 100 do
		folder.Up:FireServer("order", 2 * i - 1)
		folder.Up2:FireServer("order", 2 * i)
	end
	report:FireServer("upDone")
end
function on.fillServer()
	for i = 1, 300 do
		folder.UnheardUp:FireServer(i)
	end
	report:FireServer("filled")
end
function on.listen()
	local count, first, last, loose, ordered = 0, nil, nil, 0, true
	folder.Unheard.OnClientEvent:Connect(function(i)
		count += 1
		ordered = ordered and i == count
		first = first or i
		last = i
	end)
	folder.UnheardLoose.OnClientEvent:Connect(function()
		loose += 1
	end)
	task.wait(0.7)
	report:FireServer("listen", `{count}: {first} to {last}{if ordered then "" else " out of order"}`, loose)
end
function on.flood()
	for i = 1, 1200 do
		folder.Flood:FireServer(i)
	end
end
function on.clocks(stamp)
	local apart = workspace:GetServerTimeNow() - stamp
	local back, last = 0, workspace:GetServerTimeNow()
	for _ = 1, 60 do
		RunService.Heartbeat:Wait()
		local now = workspace:GetServerTimeNow()
		back += if now < last then 1 else 0
		last = now
	end
	folder:SetAttribute("FromClient", "x")
	local long = folder:GetAttribute("Long")
	report:FireServer("clocks", apart, back, (Players.LocalPlayer :: any):GetNetworkPing(), if long then #long else 0)
end
function on.host()
	local okResim, resim = pcall(function()
		return (RunService :: any):IsResimulating()
	end)
	report:FireServer("host", localPlayer, mark == "yes", okResim and resim == false)
end
function on.answers(...)
	report:FireServer(...)
end

-- These checks send through Signet over the engine's remotes.
local signet = {}
function on.signetGo()
	local Net = require(ReplicatedStorage:WaitForChild("Signet")) :: any
	local face = (require(folder:WaitForChild("Net")) :: any).Client
	local count, bad, big, actor, lossy, things = 0, 0, nil, nil, 0, {}
	face.Down.On(function(i)
		count += 1
		bad += if i == count then 0 else 1
		signet.Last = i
	end)
	face.Newest.On(function(i)
		signet.Newest = i
	end)
	face.Lossy.On(function()
		lossy += 1
	end)
	face.Big.On(function(b)
		big = `{buffer.len(b)} {buffer.readu8(b, 0)} {buffer.readu8(b, buffer.len(b) - 1)}`
	end)
	face.Thing.On(function(v)
		table.insert(things, v.N)
	end)
	face.FromActor.On(function(i)
		actor = i
	end)
	face.AskClient.Handle(function(v)
		return v + 1
	end)
	local ready = Net.Client.WaitReady(15)
	report:FireServer("signetReady", ready)
	signet.Tell = function()
		report:FireServer("signetDown", `{count} arrived, {bad} out of order`, signet.Newest, lossy, big, actor, things)
	end
	signet.Send = function()
		for i = 1, 200 do
			face.Up.Fire(i)
		end
		for i = 1, 10 do
			face.UpLossy.Fire(i)
			task.wait()
		end
		local b = buffer.create(12000)
		buffer.fill(b, 0, 7)
		face.UpBig.Fire(b)
		local reply = face.Double.Try(21)
		report:FireServer("signetUp", if reply.Ok then reply.Value else reply.Error)
	end
	-- One event a frame, through Signet and beside it, while the server hangs.
	signet.Stream = function()
		local sent, stop = 0, os.clock() + 16
		local connection
		connection = RunService.Heartbeat:Connect(function()
			if os.clock() > stop then
				connection:Disconnect()
				report:FireServer("streamed", sent)
				return
			end
			sent += 1
			face.Up.Fire(sent)
			folder.Up:FireServer("stream", sent)
		end)
	end
end
function on.signetStream()
	signet.Stream()
end
function on.signetLast()
	report:FireServer("signetLast", signet.Last)
end
function on.signetSend()
	signet.Send()
end
function on.signetTell()
	signet.Tell()
end

function on.show(text)
	box.Text = text
end

folder:WaitForChild("One").OnClientEvent:Connect(function(what, ...)
	on[what](...)
end)
for _, name in { "Up", "Up2", "UpLoose", "Unheard", "UnheardLoose", "UnheardUp", "Flood" } do
	folder:WaitForChild(name)
end
report:FireServer("hello")
