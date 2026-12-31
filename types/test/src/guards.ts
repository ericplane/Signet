// Valid @rbxts/signet-guards usage: must compile with zero diagnostics under `tsc
// --strict` and `rbxtsc`.
import Signet from "@rbxts/signet";
import SignetGuards from "@rbxts/signet-guards";

const t = Signet.T;
const Players = game.GetService("Players");
const Workspace = game.GetService("Workspace");

export const Arena = Signet.Define("GuardsArena", {
	Swing: Signet.ToServer({ target: t.Instance.Model }, { RateLimit: "Action" }),
	Cast: Signet.ToServer({ spell: t.String(16), at: t.Vector3(), shot: t.U32 }),
	Move: Signet.ToServerArgs((to: Vector3, sprinting: boolean) => {})(t.Vector3(), t.Bool),
	Emote: Signet.ToServerArgs((id: number) => {})(t.U8),
	Buy: Signet.Call({ item: t.String(16), count: t.U8 }, t.Bool),
	Shoot: Signet.ToServer({ part: t.Instance.BasePart, at: t.Vector3(), when: t.Timestamp }),
});

export function guards(
	player: Player,
	vehicles: Map<Player, Model>,
	unlocked: Set<string>,
	plots: Map<Instance, number>,
) {
	const arena = Arena.Server;
	// a constructor infers the face's data from where it is passed
	arena.Swing.Guard(
		SignetGuards.All(
			SignetGuards.Distance((_, swing) => swing.target, 8, { From: (p) => vehicles.get(p) }),
			SignetGuards.Cooldown(0.5),
		),
	);
	arena.Move.Guard(SignetGuards.MaxSpeed((_, to) => to, 24));
	arena.Emote.Guard(SignetGuards.Cooldown(2, { Key: (_, id) => id }));

	// For(face): every getter typed by that face
	const cast = SignetGuards.For(arena.Cast);
	arena.Cast.Guard(
		cast.All(
			cast.LineOfSight((_, c) => c.at, { Slack: 2 }),
			cast.Not(cast.Custom("Silenced", (p) => p.GetAttribute("Silenced") === true)),
			cast.Cooldown(1, { Key: (_, c) => c.spell }),
			cast.Unique((_, c) => c.shot, 10),
			cast.Increasing((_, c) => c.shot, { MaxStep: 4 }),
		),
	);
	const move = SignetGuards.For(arena.Move);
	arena.Move.Guard(move.Range((_, _to, sprinting) => (sprinting ? 1 : 0), 0, 1));
	const buy = SignetGuards.For(arena.Buy);
	arena.Buy.Guard(
		buy.All(
			buy.OneOf((_, request) => request.item, unlocked),
			buy.Matches(
				(_, request) => request.count,
				() => 1,
				0,
			),
			buy.Rate(5, 1, { Key: (_, request) => request.item }),
			buy.Budget((_, request) => request.count, 10, { Burst: 20 }),
		),
	);

	// lag-compensated hits on a tracked target
	const dummy = new Instance("Model");
	SignetGuards.Track(dummy);
	arena.Shoot.Guard(
		SignetGuards.HitAt(
			(_, shot) => shot.part,
			(_, shot) => shot.at,
			(_, shot) => shot.when,
			{ Radius: 3, Interp: 0.25 },
		),
	);
	const shoot = SignetGuards.For(arena.Shoot);
	arena.Shoot.Guard(shoot.HitAt((_, s) => s.part, (_, s) => s.at, (_, s) => s.when));
	const where: Vector3 | undefined = SignetGuards.PositionAt(dummy, 10);
	SignetGuards.Sample(where ? 11 : undefined);
	SignetGuards.Teleported(dummy);
	SignetGuards.Untrack(dummy);

	// a limit is a number or a function of the player and the face's data
	const rank = (p: Player) => p.GetAttribute("Rank") as number | undefined;
	const reach: SignetGuards.Limit = (p) => rank(p) ?? 8;
	arena.Swing.Guard(SignetGuards.Distance((_, s) => s.target, (p, s) => (s.target === p.Character ? 0 : rank(p))));
	arena.Swing.Guard(SignetGuards.Distance((_, s) => s.target, reach));
	arena.Swing.Guard(SignetGuards.Cooldown((p, s) => (s.target.Name === "Dummy" ? 0 : rank(p)), { Slack: 0.2 }));
	arena.Emote.Guard(SignetGuards.Rate(rank, (_, id) => id, { Key: (_, id) => id }));
	arena.Move.Guard(SignetGuards.MaxSpeed((_, to) => to, rank, { MaxPause: 2 }));
	arena.Move.Guard(move.MaxSpeed((_, to) => to, (_, _to, sprinting) => (sprinting ? 32 : 16)));
	arena.Cast.Guard(
		cast.All(
			cast.Range((_, c) => c.shot, -math.huge, (_, c) => c.spell.size()),
			cast.Unique((_, c) => c.spell, (_, c) => c.shot),
			cast.Increasing((_, c) => c.shot, { Start: -1, MaxStep: (_, c) => c.spell.size() }),
			cast.Increasing((_, c) => c.shot, { Start: (p, c) => (c.spell === "Heal" ? rank(p) : 0) }),
			cast.Matches(
				(_, c) => c.at,
				(p) => p.Character?.GetPivot().Position,
				(_, c) => c.shot,
			),
			cast.Budget((_, c) => c.shot, rank, { Burst: (_, c) => c.spell.size() }),
		),
	);
	arena.Shoot.Guard(
		shoot.HitAt((_, s) => s.part, (_, s) => s.at, (_, s) => s.when, { Radius: (_, s) => s.part.Size.Magnitude }),
	);

	// a player is a target, and an owner is a Player or a UserId
	const target: SignetGuards.Target = player;
	arena.Swing.Guard(SignetGuards.Distance((_, s) => Players.GetPlayerFromCharacter(s.target) ?? target, 8));
	const victim = (part: BasePart) => Players.GetPlayerFromCharacter(part.Parent);
	arena.Shoot.Guard(shoot.HitAt((_, s) => victim(s.part), (_, s) => s.at, (_, s) => s.when));
	arena.Swing.Guard(SignetGuards.Owner((_, s) => s.target, { OwnerOf: (instance) => plots.get(instance) }));
	arena.Swing.Guard(SignetGuards.Owner((_, s) => s.target, { OwnerOf: (i) => Players.GetPlayerFromCharacter(i) }));
	arena.Shoot.Guard(
		shoot.LineOfSight((_, s) => s.at, {
			Raycast: (origin, direction, shooter, body) => {
				const hit = Workspace.Raycast(origin, direction);
				const reached = hit !== undefined && body !== undefined && hit.Instance.IsDescendantOf(body);
				return reached || shooter.Character === undefined ? undefined : hit;
			},
		}),
	);

	// a guard of the game's own answers with a boolean, or with a reason
	const stunned: SignetGuards.Check = (p) => {
		if (p.GetAttribute("Stunned") === true) return $tuple(false, "stunned");
		return true;
	};
	arena.Swing.Guard(stunned);
	arena.Move.Guard(stunned);
	arena.Buy.Guard(stunned);
	arena.Swing.Guard(SignetGuards.All(stunned, SignetGuards.Cooldown(0.5)));
	const swing = SignetGuards.For(arena.Swing);
	arena.Swing.Guard(swing.All(stunned, swing.Cooldown(0.5), (_, s) => s.target.Parent !== undefined));
	arena.Buy.Guard(
		buy.Any(
			buy.Not(stunned),
			buy.Custom("InStock", (_, request) => {
				if (request.count > 5) return $tuple(false, `only 5 of ${request.item}`);
				return $tuple(true);
			}),
		),
	);

	// a guard answers a plain boolean, and a wrapper passes its answer on
	const speed = move.MaxSpeed((_, to) => to, 24);
	arena.Move.Guard((p, to, sprinting) => speed(p, to, sprinting));
	const emotes = SignetGuards.Cooldown<[id: number]>(2);
	if (emotes(player, 1)) print("allowed");

	SignetGuards.Forget(speed, player);
	SignetGuards.Forget(SignetGuards.All(emotes, SignetGuards.Rate(5, 10)), player);
	SignetGuards.ForgetAll(speed);

	SignetGuards.Configure({ PlayerPosition: (p) => p.Character?.GetPivot().Position, PingSpeed: 20 });
	SignetGuards.Teleported(player);
	SignetGuards.Teleported(player, Vector3.zero);
}
