# Migrating from RemoteEvents

This page shows you how to move a game from plain `RemoteEvent`s and `RemoteFunction`s to Signet. The two work side by
side, so you can move one remote at a time.

## One remote, before and after

With a remote, the server checks every argument itself:

```lua
-- server
Remotes.BuyItem.OnServerEvent:Connect(function(player, itemId, quantity)
	if type(itemId) ~= "number" or type(quantity) ~= "number" or quantity % 1 ~= 0 or quantity < 1 or quantity > 99 then
		return
	end
	if Store.TryPurchase(player, itemId, quantity) then
		Remotes.CoinsChanged:FireClient(player, Wallet.Get(player))
	end
end)

-- client
Remotes.BuyItem:FireServer(12, 1)
Remotes.CoinsChanged.OnClientEvent:Connect(function(coins)
	CoinsLabel.Text = tostring(coins)
end)
```

With Signet, one module takes the place of the two Instances:

```lua
-- ReplicatedStorage/Shared/Net/Store.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Store", {
	BuyItem = Net.ToServer({ item = t.U16, quantity = t.Int(1, 99) }, { RateLimit = "Action" }),
	CoinsChanged = Net.ToClient(t.U32),
})
```

```lua
-- server
local store = require(ReplicatedStorage.Shared.Net.Store).Server
store.BuyItem.On(function(player, buy)
	-- buy.quantity is a whole number from 1 to 99: anything else never gets here
	if Store.TryPurchase(player, buy.item, buy.quantity) then
		store.CoinsChanged.Fire(player, Wallet.Get(player))
	end
end)
```

```lua
-- client
local store = require(ReplicatedStorage.Shared.Net.Store).Client
store.BuyItem.Fire({ item = 12, quantity = 1 })
store.CoinsChanged.On(function(coins)
	CoinsLabel.Text = tostring(coins)
end)
```

What the values mean is still yours to check, such as whether the player can pay. Do it in the listener, as here, or in
a [Guard](../concepts.md#guards-semantic-validation).

The fields have names now. To keep `(player, itemId, quantity)`, use the [tuple form](../concepts.md#tuple-form).

## What each line becomes

| With remotes | With Signet |
|---|---|
| `Remote:FireServer(a, b)` | `net.Event.Fire({ a = a, b = b })` |
| `Remote.OnServerEvent:Connect(function(player, a, b) end)` | `net.Event.On(function(player, data) end)` |
| `Remote:FireClient(player, a)` | `net.Event.Fire(player, a)` |
| `Remote:FireAllClients(a)` | `net.Event.FireAll(a)` |
| `Remote:FireClient(...)` in a loop over some players | `net.Event.FireList(players, a)`, `FireExcept`, `FireFilter` or `FireGroup` |
| `Remote.OnClientEvent:Connect(function(a) end)` | `net.Event.On(function(a) end)` |
| `Remote.OnClientEvent:Once(...)`, `Remote.OnClientEvent:Wait()` | `net.Event.Once(...)`, `net.Event.Wait()` |
| `Function:InvokeServer(a)` | `net.Call.Invoke(a)`, which raises when the call fails, or `net.Call.Try(a)` |
| `Function.OnServerInvoke = function(player, a) end` | `net.Call.Handle(function(player, a) end)` on a [`Net.Call`](../calls.md) |
| `Function:InvokeClient(player, a)` | `net.Ask.Try(player, a)` on a `Net.CallClient` |
| an `UnreliableRemoteEvent` | an event with `Delivery = "Unreliable"`, or `"Latest"` when only the newest value counts ([Delivery](../delivery.md)) |
| a ValueObject or an attribute for clients to read | a [`Net.Value`](../values.md) |

Every verb is a dot call: `net.Event.Fire(...)`, not `net.Event:Fire(...)`.

## What is different

- **A listener outlives its script.** A remote's connection ends when the script that made it is destroyed. Signet's
  stays until you disconnect it. A script that starts over after a respawn, such as one in a `ResetOnSpawn` GUI, would
  add a second listener ([Faces](../concepts.md#faces)).
- **Every value has a type.** A remote does not check what it carries. Here an event with a value outside its type
  raises on your line in Studio and is dropped on a live server; a call raises on both. A field that may be `nil` is
  `t.Optional(...)`, and a table with fields that vary from one call to the next is a [`t.Variant`](../types.md).
- **Texts and lists have a longest length.** Unless you give one, such as `t.String(1000)`, it is 256 bytes for a
  string, 256 items for an array and 64 entries for a map.
- **Clients have a rate limit.** A client can fire each event about 60 times a second and 120 times at once, and make
  each call 20 times a second and 40 times at once, unless you set another
  [`RateLimit`](../concepts.md#rate-limits). What is over it never leaves the client.
- **An Instance the receiver does not have drops the event.** A remote would hand you `nil`. Write
  `t.Optional(t.Instance.Model)` to get the event with `nil` here as well.
- **A call always ends.** After its `Timeout`, 10 seconds by default and a little more on a slow connection, the caller
  gets `"Timeout"`. `InvokeClient` waits for as long as the client likes, and your server script with it.

## One at a time

1. Pick a remote and write its line in a define. Remotes that belong together, such as those of a shop, go into one.
2. Change its listeners and its callers.
3. Delete the remote. A cheater can fire it for as long as something listens to it.

Remotes and Signet do not wait for each other: a remote can overtake a Signet event you fired before it. Move two
remotes together when one has to arrive before the other.

When you are done, run [`Net.Debug.Audit()`](../security.md#audit-the-attack-surface) on the server in Studio. It lists
what clients can still send without a check of yours.
