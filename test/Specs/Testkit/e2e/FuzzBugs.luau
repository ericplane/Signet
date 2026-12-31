--!nonstrict
-- Planted bugs and clean controls share one definition so
-- the fuzzer can distinguish them.

local FuzzBugs = {}

FuzzBugs.Bugs = { "Split", "Refund", "Stack", "Rename", "Pet", "Plot", "Equip", "Sell", "Shoot", "Attack" }
FuzzBugs.Clean = { "Move", "Chat", "Trade" }
FuzzBugs.Kinds = {
	Split = "Invariant",
	Refund = "Invariant",
	Stack = "HandlerCpu",
	Rename = "HandlerError",
	Pet = "HandlerError",
	Plot = "HandlerError",
	Equip = "Invariant",
	Sell = "Invariant",
	Shoot = "HandlerError",
	Attack = "HandlerError",
}

local START = 1000
local bundle = nil

function FuzzBugs.Define(Net)
	if bundle ~= nil then
		return bundle
	end
	local t = Net.T
	bundle = Net.Define("TestkitFuzzBugs", {
		Split = Net.ToServer({ gold = t.U16, ways = t.Int(0, 100) }),
		Refund = Net.ToServer({ qty = t.Int(-100, 100) }),
		Stack = Net.ToServer({ items = t.Array(t.U8, 256) }),
		Rename = Net.ToServer({ name = t.String(32) }),
		Pet = Net.ToServer({ pet = t.Optional({ name = t.String(16), age = t.U8 }) }),
		Plot = Net.ToServer({ w = t.Int(1, 64), h = t.Int(1, 64) }),
		Equip = Net.ToServer({ tool = t.Instance.Tool }),
		Sell = Net.ToServer({ ids = t.Array(t.Int(1, 50), 16) }),
		Shoot = Net.ToServer({ at = t.Timestamp }),
		Attack = Net.ToServer({
			weapon = t.Enum("sword", "bow", "staff", "wand", "axe"),
			power = t.Float(0, 1, 1 / 100),
		}),
		Move = Net.ToServer({ dir = t.Vector3(t.Float(-1, 1, 1 / 128)), sprint = t.Bool }),
		Chat = Net.ToServer({ text = t.String(64), channel = t.Enum("all", "team") }),
		Trade = Net.Call({ offer = t.Map(t.Int(1, 50), t.U8, 8) }, t.Bool),
	})
	return bundle
end

function FuzzBugs.Install(sim)
	local server = sim.Server
	local players = sim.Players
	local coins, equipped, sold, said = {}, {}, {}, {}
	local function reset()
		for _, player in players do
			coins[player] = START
			equipped[player] = nil
			sold[player] = nil
		end
	end
	reset()

	local folder = Instance.new("Folder")
	folder.Name = "TestkitFuzzBugs"
	folder.Parent = game:GetService("Workspace")
	local tools = {}
	for i, player in players do
		local character = Instance.new("Model")
		character.Name = player.Name
		character.Parent = folder
		local tool = Instance.new("Tool")
		tool.Name = "Tool" .. i
		tool.Parent = character
		player.Character = character
		table.insert(tools, tool)
	end
	local ground = Instance.new("Tool")
	ground.Name = "GroundTool"
	ground.Parent = folder
	table.insert(tools, ground)

	server.Split.On(function(player, data)
		-- Zero ways pays infinity, or NaN for 0 // 0.
		coins[player] += data.gold // data.ways
	end)
	server.Refund.On(function(player, data)
		-- The schema accepts negative quantities, so subtracting
		-- the price can add coins.
		coins[player] -= data.qty * 5
	end)
	server.Stack.On(function(_, data)
		if #data.items == 256 then
			-- A full stack triggers a slow sort of the whole inventory.
			local started = os.clock()
			while os.clock() - started < 0.08 do
				table.sort(table.clone(data.items))
			end
		end
	end)
	server.Rename.On(function(player, data)
		-- An empty string has no first byte.
		local initial = string.byte(data.name) - 64
		said[player] = initial
	end)
	server.Pet.On(function(player, data)
		-- The optional pet can be absent.
		said[player] = data.pet.name .. " the pet"
	end)
	-- A 64 x 64 grid needs 4,096 cells, one more than the buffer holds.
	local cells = buffer.create(4095)
	server.Plot.On(function(_, data)
		buffer.writeu8(cells, data.w * data.h - 1, 1)
	end)
	server.Equip.On(function(player, data)
		-- The handler never checks whether the tool belongs to the player.
		equipped[player] = data.tool
	end)
	server.Sell.On(function(player, data)
		local paid, distinct = 0, {}
		for _, id in data.ids do
			-- An id listed twice gets paid twice.
			paid += 10
			distinct[id] = true
		end
		local count = 0
		for _ in distinct do
			count += 1
		end
		coins[player] += paid
		sold[player] = { Paid = paid, Distinct = count }
	end)
	-- The aim history holds 59 frames, about 0.98 s.
	local history = table.create(59, Vector3.zero)
	server.Shoot.On(function(player, data)
		local age = math.max(0, sim.ServerNet.Now() - data.at)
		-- At the 1 s rewind limit, 60 elapsed frames give index
		-- 61 in a 59-entry history.
		local aim = history[math.floor(age * 60) + 1]
		said[player] = aim.X
	end)
	-- The weapon list includes "staff" but the damage table omits it.
	local DAMAGE = { sword = 10, bow = 8, wand = 6, axe = 12 }
	server.Attack.On(function(player, data)
		said[player] = DAMAGE[data.weapon] * data.power
	end)
	server.Move.On(function(player, data)
		local d = data.dir
		local length = math.sqrt(d.X * d.X + d.Y * d.Y + d.Z * d.Z)
		said[player] = if length > 0 then (if data.sprint then 2 else 1) / length else 0
	end)
	server.Chat.On(function(player, data)
		if #data.text > 0 then
			said[player] = `[{data.channel}] {data.text}`
		end
	end)
	server.Trade.Handle(function(_, request)
		local total = 0
		for _, count in request.offer do
			total += count
		end
		return total <= 100
	end)

	local function finite(case)
		local c = coins[case.Player]
		return c == c and c < math.huge and c > -math.huge
	end
	local options = {
		Split = { Check = finite, Reset = reset },
		Refund = {
			Check = function(case)
				return coins[case.Player] <= START
			end,
			Reset = reset,
		},
		Equip = {
			Check = function(case)
				local tool = equipped[case.Player]
				return tool == nil or tool:IsDescendantOf(case.Player.Character)
			end,
			Reset = reset,
			Instances = tools,
		},
		Sell = {
			Check = function(case)
				local sale = sold[case.Player]
				return sale == nil or sale.Paid <= 10 * sale.Distinct
			end,
			Reset = reset,
		},
	}
	for _, name in table.move(FuzzBugs.Clean, 1, #FuzzBugs.Clean, #FuzzBugs.Bugs + 1, table.clone(FuzzBugs.Bugs)) do
		options[name] = options[name] or { Reset = reset }
	end
	return { Options = options, Folder = folder, Coins = coins }
end

return FuzzBugs
