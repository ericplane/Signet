# Using roblox-ts

Signet works from TypeScript through `@rbxts/signet`. This page shows you how to install it, write a define in
TypeScript, and use define modules written in Luau.

## Install

Install the package from npm:

```sh
npm i @rbxts/signet
```

The package ships the Luau sources with their own `default.project.json`, so nothing extra goes in your Rojo
project. The usual `node_modules/@rbxts` mount syncs it as the `Signet` ModuleScript (its Boot scripts keep their
run context), and roblox-ts compiles `import Signet from "@rbxts/signet"` to that same instance.

`@rbxts/signet` expresses the same design with mapped and conditional types:

- Every face member is a `this: void` property, so roblox-ts emits dot calls (`net.Hit.Fire(x)`).
- Runtime objects (`Connection`, `Group`, `CancelToken`, `Handle`) are methods and compile to colon calls.

## Defining in TypeScript

A define module in TypeScript looks like its Luau twin:

```ts
import Signet from "@rbxts/signet";

const t = Signet.T;

export = Signet.Define("Game", {
	Hit: Signet.ToServer({ target: t.Instance.BasePart, weapon: t.Enum("sword", "bow") }, { RateLimit: "Action" }),
	Score: Signet.ToClient(t.U32),
	GetCoins: Signet.Call(t.None, t.U32),
	Move: Signet.ToServerArgs((position: Vector3, speed: number) => {}, { Delivery: "Latest" })(t.Vector3(), t.F32),
});
```

The server listens and handles:

```ts
import Game from "shared/Net/Game";

const net = Game.Server;
// hit: { target: BasePart; weapon: "sword" | "bow" }
net.Hit.On((player, hit) => net.Score.Fire(player, hit.weapon === "bow" ? 5 : 10));
net.GetCoins.Handle(() => 100);
net.Move.On((player, position, speed) => print(position, speed)); // names come from the signature
```

The client calls:

```ts
const net = Game.Client;
const reply = net.GetCoins.Try(); // a t.None request may be omitted
if (reply.Ok) print(reply.Value);
else warn(reply.Error);
```

Tuple definitions keep **names on every face**, including `(player, ...args)` on the server: TypeScript infers
the signature's parameters as a labeled tuple.

Optional struct fields (`t.Optional`) become `key?: T`. Sender
types are read-only (`ReadonlyArray`, `readonly` fields), receiver types mutable, exactly like `Net.Input` and
`Net.Infer` in Luau (`Signet.Input<S>`, `Signet.Infer<S>`).

## Calls as Promises

`Try` yields until the response is there. This function makes a `Promise` from it:

```ts
function asPromise<R>(call: (cancel: Signet.CancelToken) => Signet.CallResult<R>) {
	return new Promise<R>((resolve, reject, onCancel) => {
		const token = Signet.CancelToken();
		onCancel(() => token.Cancel());
		const result = call(token);
		if (result.Ok) resolve(result.Value);
		else reject(result.Error);
	});
}

const coins = asPromise((cancel) => net.GetCoins.Try(undefined, { Timeout: 5, Cancel: cancel }));
coins.andThen((amount) => print(amount)).catch(warn);
```

It resolves with the response and rejects with the `CallError`. Cancelling the promise cancels the call
([calls](calls.md#calls-as-promises)).

## Consuming Luau define modules

A TypeScript project that imports a define module written in Luau needs a declaration next to it. Generate one per
define module with the CLI:

```sh
signet types --ts
```

It writes `Combat.d.ts` beside `Combat.luau`, declaring the bundle with concrete faces and importing the shared
types from `@rbxts/signet`.

## Notes

- `Signet.Iter(event)` returns an `IterableFunction`, so `for (const [index, player, hit] of Signet.Iter(...))`
  works.
- `Signet.Client.WaitReady(timeout)` returns a `LuaTuple<[boolean, failure]>`; destructure it.
- Flamework: Signet does not depend on it; use Signet's faces directly from Flamework services and controllers.
- The declarations are gated in CI with `tsc` (valid fixtures clean, every invalid fixture an error) and with
  `rbxtsc`, which must emit dot calls for faces and colon calls for objects (`types/test`).
