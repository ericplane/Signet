# The code on the home page

`docs-site/src/pages/index.astro` shows these blocks around a frame that is sealed and checked the same way. They live
here so that they are checked like the guide's examples (`gloss check`). The lines that start with `--#` are hidden on the
page. When you change them, change `docs-site/src/scripts/seal.mjs` with them and record again (`docgen/record-home.luau`).

The module that both sides share:

```lua
-- ReplicatedStorage/Shared/Net/Home.luau
--# local Net = require(game:GetService("ReplicatedStorage").Packages.Signet)
--# local t = Net.T
return Net.Define("Combat", {
	Hit = Net.ToServer({
		target = t.U16,
		weapon = t.Enum("sword", "bow", "staff"),
		charge = t.Float(0, 1, 1 / 255),
	}),
})
```

The server's script:

```lua
--# local combat = require(game:GetService("ReplicatedStorage").Shared.Net.Home).Server
--# local function hurt(player: Player, target: number, weapon: "sword" | "bow" | "staff", charge: number) end
combat.Hit.On(function(player, hit)
	hurt(player, hit.target, hit.weapon, hit.charge)
end)
```

What the client fires, one after the other:

```lua
--# local combat = require(game:GetService("ReplicatedStorage").Shared.Net.Home).Client
combat.Hit.Fire({ target = 7, weapon = "bow", charge = 0.8 })
combat.Hit.Fire({ target = 12, weapon = "sword", charge = 1 })
combat.Hit.Fire({ target = 7, weapon = "staff", charge = 0.2 })
combat.Hit.Fire({ target = 260, weapon = "bow", charge = 0.4 })
```

The line under the network conditions, with the numbers that the page starts with:

```lua
--# local ReplicatedStorage = game:GetService("ReplicatedStorage")
--# local SignetTest = require(ReplicatedStorage.Packages.SignetTest)
--# local Combat = require(ReplicatedStorage.Shared.Net.Home)
local sim = SignetTest.Loopback(Combat, {
	Seed = 13,
	Conditions = { Latency = 0.1, Jitter = 0.05, Loss = 0.1, Resend = 0.3 },
})
--# sim.Destroy()
```
