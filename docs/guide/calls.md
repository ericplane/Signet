# Calls

A **call** asks a question and waits for the answer: buy an item, load the shop's catalog, confirm a reset.
`Net.Call(request, response, options?)` is a typed, time-limited RemoteFunction: the client invokes, and the server
handles. `Net.CallClient` is the reverse, and is always time-limited, so a client can never hang the server.

This page builds a shop. Its define declares two calls the client makes, one the server makes, and an event:

```lua
--!strict
-- ReplicatedStorage/Shared/Net/Shop.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

local Item = t.Struct({ id = t.U16, name = t.String(32), rarity = t.Enum("common", "rare", "epic") })
export type Item = Net.Infer<typeof(Item)>

return Net.Define("Shop", {
	Buy = Net.Call(
		{ item = t.U16, qty = t.Int(1, 99) },
		t.Result({ coins = t.U32, item = Item }, t.Enum("not-enough-coins", "sold-out", "unknown-item")),
		{ Timeout = 8, InFlight = 1, Idempotent = true, RateLimit = "Economy" }
	),
	Catalog = Net.Call(t.None, t.Array(Item, 200)), -- Invoke() with no argument
	Confirm = Net.CallClient(t.String(80), t.Bool, { Timeout = 15 }),
	Stock = Net.ToClient(t.Map(t.U16, t.U16, 200)),
})
```

## Handle a call on the server

Register one handler per call. It receives the player and the validated request, and returns the declared
response:

```lua
local shop = require(ReplicatedStorage.Shared.Net.Shop).Server
shop.Buy.Handle(function(player, request) -- must return the declared response
	local item = Catalog[request.item]
	if not item then
		return { Ok = false, Error = "unknown-item" }
	end
	-- Charge and grant in ONE atomic step. Never compensate on call.Cancelled: see below.
	if not Store.TryPurchase(player, item.id, request.qty) then
		return { Ok = false, Error = "not-enough-coins" }
	end
	return Net.Ok({ coins = Wallet.Get(player), item = Store.Describe(item.id) })
end)
```

- Each call has one handler. `Handle` returns a connection: `Disconnect` it to set another handler (a round module
  that is torn down, a hot reload). Calls that arrive with no handler wait for one up to 5 s, as before the first
  `Handle`; calls already running finish.
- The handler may yield. One that returns without yielding runs on Signet's dispatch thread; one that yields keeps
  that thread, and later calls run on a new one. Its return value is validated against the response schema before
  it is sent.
- A handler whose response is `t.None` or `t.Optional(...)` needs no `return nil`.
- `Guard` works on calls too; a failed Guard replies `Rejected`. The caller does not learn why: for a refusal the player
  should understand, return a typed error from the handler. A call answered `Busy` because too many are running does not
  reach the Guards, so it uses up no cooldown.
- The third argument is the call context: `call.Deadline` (server time), `call.Cancelled` and, for an `Idempotent`
  call, [`call.Key`](#idempotency-keys-purchases).

## Invoke a call: Invoke or Try

The client has two ways to call. `Invoke` raises on a transport failure; `Try` returns it as data. Use whichever
reads better where you call:

```lua
local shop = require(ReplicatedStorage.Shared.Net.Shop).Client

-- Raising style: transport failures raise a CallFailure; domain errors are data.
local purchase = shop.Buy.Invoke({ item = 12, qty = 1 }, { Key = HttpService:GenerateGUID(false) })
if purchase.Ok then
	print("coins left", purchase.Value.coins)
else
	warn("shop said", purchase.Error) -- "not-enough-coins" | "sold-out" | "unknown-item"
end

-- Result style: transport failures are returned, never raised.
local reply = shop.Catalog.Try()
if not reply.Ok then
	warn("catalog unavailable:", reply.Error) -- "Timeout" | "Busy" | "RateLimited" | ...
else
	ShopUI.Render(reply.Value)
end
```

Both yield. A call whose request is `t.None` takes `nil` in the request's place when it has options:
`shop.Catalog.Try(nil, { Timeout = 5 })`.

- `Invoke` returns the response or raises a `CallFailure` (`{ Error, Call, Detail }`, recognised by
  `Net.IsCallFailure(err)`, printed as `Signet: Shop.Buy failed: Timeout`).
- `Try` returns `{ Ok = true, Value = response }` or `{ Ok = false, Error = callError }`.

An invalid **request** still throws in both: that is a bug in your code, not a transport failure.

A failed call reports one of these errors:

| `CallError` | Meaning |
|---|---|
| `Timeout` | no reply before the deadline |
| `RateLimited` | the caller exceeded the call's RateLimit |
| `Busy` | too many calls in flight (`InFlight`, 4 per function by default), or the player's backlog is full |
| `Rejected` | a Guard returned false, or the other side could not read the request: an Instance it does not have (destroyed, or not streamed in), a value its converter refuses. Also what a server gets for a call to a player its `Audience = "Granted"` define is not granted to |
| `NoHandler` | no `Handle` was registered within `min(Timeout, 5 s)` (calls made before the server script ran simply wait that long). Also what a client gets for a call of an `Audience = "Granted"` define it was never granted: check `Net.Server.Grant` and its define name before you look for a missing `Handle` |
| `HandlerError` | the handler threw, or its reply failed the response schema (logged as `HANDLER_ERROR`; a thrown error's message reaches `CallFailure.Detail` in Studio only) |
| `Disconnected` | the player left, the session re-keyed, or the server is shutting down |
| `BadResponse` | the reply that arrived failed to decode or validate on the caller's side |
| `Cancelled` | the caller cancelled with a `Net.CancelToken()` |

## Timeouts follow ping

`Timeout` (default 10 s, at most 60) is the handler's budget. The caller's deadline adds an allowance for that
player's measured round trip, so a slow phone does not time out a handler that answered in time.

`CancelOnTimeout = true` cancels the handler thread at the deadline. It is not allowed with `Idempotent`.

## Cancellation is attacker-controlled

A caller can give up on a call with a `Net.CancelToken()`:

```lua
local token = Net.CancelToken()
task.delay(2, function() token:Cancel() end)
local r = shop.Catalog.Try(nil, { Cancel = token })
```

If the request is still unsent, cancelling removes it from the queue. Otherwise Signet sends a cancellation
to the server. An active handler can check `call.Cancelled`. The caller gets `"Cancelled"` in either case.

> [!CAUTION]
> **The client controls `call.Cancelled`**
> Use it only to skip side-effect-free work. Never refund or compensate because `Cancelled` became true: an
> exploiter would send `Buy`, cancel while your handler yields, and keep whatever the handler granted.

## Idempotency keys (purchases)

A purchase must not run twice because a player retried after a timeout. With `Idempotent = true`, the caller passes
`{ Key = "..." }` (1 to 64 bytes, typically a GUID).

- A repeated key, for example a retry after a timeout, gets the **stored reply** of the first call instead of
  running the handler again, also when the server can no longer read the retry's arguments (an Instance that has gone
  since).
- A retry while the first call is still running waits for it, also with `InFlight = 1`.
- A handler that threw left no reply: the caller gets `HandlerError`, and a retry runs the handler again.
- The key names one attempt, not the player or the item. A key used again with a **different** request still gets
  the first call's stored reply, and the handler does not run: a constant key (`Key = "buy"`, the UserId) makes
  every purchase after the first look like a success that bought nothing. Make a new GUID per attempt and reuse
  it only to retry that attempt.
- Replies expire after `max(120 s, 4 x Timeout)`. They can disappear sooner when the player leaves or
  the cache needs space. Calls share 64 keys per player. Above 256 KiB of replies, Signet evicts other
  completed replies until the cache fits or only this reply remains. A retry after eviction can run the
  handler again.

For a purchase, save the key as well: then a retry is recognised for as long as you keep it, on any server. The
handler reads it as `call.Key`. This one takes the place of the handler above:

```lua
local shop = require(ReplicatedStorage.Shared.Net.Shop).Server
shop.Buy.Handle(function(player, request, call)
	local item = Catalog[request.item]
	if not item then
		return { Ok = false, Error = "unknown-item" }
	end
	local data = PlayerData.Get(player) -- the table your data module saves
	local key = call.Key :: string
	if not table.find(data.Bought, key) then -- else a retry: it was charged and granted before
		local price = item.price * request.qty
		if data.Coins < price then
			return { Ok = false, Error = "not-enough-coins" }
		end
		data.Coins -= price
		local id = tostring(item.id) -- as text: a DataStore does not keep number keys
		data.Items[id] = (data.Items[id] or 0) + request.qty
		table.insert(data.Bought, key)
		if #data.Bought > 50 then
			table.remove(data.Bought, 1) -- the oldest: only the last 50 purchases are recognised
		end
	end
	return Net.Ok({ coins = data.Coins, item = Store.Describe(item.id) })
end)
```

The purchase and its key change the same table in one step, so they are saved together or not at all. The client
chooses the key: look for it only among that player's own purchases. Signet refuses a key that is not valid UTF-8,
so a DataStore can hold every key you see.

Tuple calls cannot be idempotent, because they take no options per invoke.

## Ask a client: server-to-client calls

`Net.CallClient` lets the server ask one player a question. The server calls with `Try`, usually from its own
thread:

```lua
task.spawn(function()
	local answer = shop.Confirm.Try(somePlayer, "Reset your house?")
	if answer.Ok and answer.Value then
		resetHouse(somePlayer)
	end
end)
```

The client answers in its handler:

```lua
shop.Confirm.Handle(function(question)
	return ConfirmDialog.Ask(question) -- may yield; bounded by the server's 15 s timeout
end)
```

> [!WARNING]
> **The answer is untrusted input**
> It came from the client. Check it as you would any client-to-server event.

`CallClient` response schemas are capped at 16,384 encoded bytes. A response using `t.Unknown` or `t.Custom`
needs `AllowUnknown = true` or `AllowCustom = true` on the call definition, just like other client-to-server
payloads. `RateLimit` and `Cost` apply only to client-initiated calls (`Net.Call`). They are not options for
`CallClient`, whose requests are issued by your server.

## Tuple calls

A call can take positional arguments instead of one request table, which helps when you port RemoteFunction code:

```lua
--!strict
-- ReplicatedStorage/Shared/Net/Market.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("Market", {
	Sell = Net.CallArgs(function(item: string, qty: number) end, { Timeout = 5 })(t.Bool, t.String(32), t.U8),
})
```

```lua
-- client
local market = require(ReplicatedStorage.Shared.Net.Market).Client
local sold = market.Sell.Invoke("sword", 2) -- boolean, typed from the t.Bool response codec
```

```lua
-- server
local market = require(ReplicatedStorage.Shared.Net.Market).Server
market.Sell.Handle(function(player, item, qty) -- item: string, qty: number
	return Inventory.Sell(player, item, qty) -- your game's inventory module
end)
```

A tuple call takes no InvokeOptions: its timeout is the definition's `Timeout`, and it cannot be cancelled.

## Calls as Promises

`Invoke` and `Try` wait for the response. If your game uses [Promises](https://eryn.io/roblox-lua-promise/) instead,
this function makes one from any call:

```lua
local function asPromise(call)
	return Promise.new(function(resolve, reject, onCancel)
		local token = Net.CancelToken()
		onCancel(function()
			token:Cancel()
		end)
		local result = call(token)
		if result.Ok then
			resolve(result.Value)
		else
			reject(result.Error)
		end
	end)
end
```

Give it a function that makes the call with the token it is handed:

```lua
local shop = require(ReplicatedStorage.Shared.Net.Shop).Client

local loading = asPromise(function(cancel)
	return shop.Catalog.Try(nil, { Timeout = 5, Cancel = cancel })
end):andThen(ShopUI.Render):catch(warn)
-- the player closed the shop
loading:cancel()
```

- The promise resolves with the response and rejects with the `CallError`, or with Signet's error when the schema
  refuses the request.
- Cancelling it cancels the call, so the handler's `call.Cancelled` turns true. A [tuple call](#tuple-calls) takes no
  options: there the promise only stops waiting, and the call runs on until its response or its `Timeout`.
- It works for a `Net.CallClient` on the server too.

[roblox-ts](roblox-ts.md#calls-as-promises) has the same function in TypeScript.
