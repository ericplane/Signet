// Invalid @rbxts/signet-guards usage: every `@ts-expect-error` line must produce an error.
import Signet from "@rbxts/signet";
import SignetGuards from "@rbxts/signet-guards";

const t = Signet.T;

const Net = Signet.Define("GuardSentinels", {
	Swing: Signet.ToServer({ target: t.Instance.Model }),
	Move: Signet.ToServerArgs((to: Vector3, speed: number) => {})(t.Vector3(), t.F32),
	Buy: Signet.Call({ item: t.String(16) }, t.Bool),
});

export function sentinels(player: Player) {
	const server = Net.Server;
	// @ts-expect-error the payload has no `nope`
	server.Swing.Guard(SignetGuards.Distance((_, swing) => swing.nope, 8));
	const swing = SignetGuards.For(server.Swing);
	// @ts-expect-error the kit's getters are typed by its face
	swing.Distance((_, s) => s.nope, 8);
	// @ts-expect-error a string is not a Target
	server.Swing.Guard(swing.Distance(() => "far", 8));
	const move = SignetGuards.For(server.Move);
	// @ts-expect-error a Vector3 is not a number
	server.Move.Guard(move.Range((_, to) => to, 0, 1));
	// @ts-expect-error a kit fits only its own face
	server.Swing.Guard(move.Cooldown(1));
	const buy = SignetGuards.For(server.Buy);
	// @ts-expect-error Key getters see the face's data
	buy.Rate(5, 1, { Key: (_, request) => request.price });
	// @ts-expect-error a table is not a Key
	buy.Cooldown(1, { Key: (_, request) => [request.item] });
	// @ts-expect-error From is a function
	SignetGuards.MaxSpeed((_, at: Vector3) => at, 30, { From: 5 });
	// @ts-expect-error no such option
	SignetGuards.MaxSpeed((_, at: Vector3) => at, 30, { Anchor: () => Vector3.zero });
	// @ts-expect-error PingSpeed is a number or a getter
	SignetGuards.Configure({ PingSpeed: "fast" });
	// @ts-expect-error Teleported needs a player
	SignetGuards.Teleported();
	// @ts-expect-error there is no Reset
	SignetGuards.Reset(player);

	// @ts-expect-error a limit is a number, not a string
	SignetGuards.Cooldown("1");
	// @ts-expect-error a limit function returns a number
	swing.Distance((_, s) => s.target, () => "8");
	// @ts-expect-error a limit function sees the face's data
	server.Buy.Guard(buy.Cooldown((_, request) => request.price));
	// @ts-expect-error a limit function sees the tuple's arguments
	server.Move.Guard(move.MaxSpeed((_, to) => to, (_, to) => to));
	// @ts-expect-error the limits of options are checked too
	buy.Budget(() => 1, 10, { Burst: () => "20" });
	// @ts-expect-error Start is a number or a getter
	SignetGuards.Increasing((_, id: number) => id, { Start: "x" });
	// @ts-expect-error Radius is a number or a getter
	SignetGuards.HitAt((p) => p, () => Vector3.zero, () => 0, { Radius: "3" });
	// @ts-expect-error MaxPause is a number of seconds
	SignetGuards.MaxSpeed((_, at: Vector3) => at, 30, { MaxPause: () => 2 });
	// @ts-expect-error an owner is a Player or a UserId
	swing.Owner((_, s) => s.target, { OwnerOf: (instance) => instance.Name });
	// @ts-expect-error the target's body may be undefined
	swing.LineOfSight((_, s) => s.target, { Raycast: (_o, _d, _p, body) => print(body.Name) as undefined });

	// @ts-expect-error a reason is a string, on a struct face
	server.Swing.Guard(() => $tuple(false, 5));
	// @ts-expect-error a reason is a string, on a tuple face
	server.Move.Guard(() => $tuple(false, 5));
	// @ts-expect-error a reason is a string, on a call
	server.Buy.Guard(() => $tuple(false, 5));
	// @ts-expect-error a reason is a string, in a kit
	swing.Custom("Ready", () => $tuple(false, 5));
	// @ts-expect-error a reason alone is no answer
	swing.Custom("Ready", () => "stunned");
	// @ts-expect-error the guards inside All are built for the same face
	swing.All(move.Cooldown(1));

	// @ts-expect-error Forget needs a player
	SignetGuards.Forget(swing.Cooldown(1));
	// @ts-expect-error the guard comes first
	SignetGuards.Forget(player, swing.Cooldown(1));
	// @ts-expect-error ForgetAll takes a guard
	SignetGuards.ForgetAll(player);
	// @ts-expect-error not a face
	SignetGuards.For(Net.Server);
	print(player);
}
