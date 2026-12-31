// Valid @rbxts/signet usage: must compile with zero diagnostics under `tsc --strict`
// and `rbxtsc`.
import Signet from "@rbxts/signet";

const t = Signet.T;

const Weapon = t.Enum("sword", "bow", "staff");
const Item = t.Struct({ id: t.U16, name: t.String(32), rarity: t.Enum("common", "rare", "epic") });
export type Item = Signet.Infer<typeof Item>;

export const Combat = Signet.Define("Combat", {
	Hit: Signet.ToServer(
		{ target: t.Instance.BasePart, weapon: Weapon, charge: t.Float(0, 1, 1 / 255), crit: t.Bool },
		{ RateLimit: "Action" },
	),
	Aim: Signet.ToServer(t.Vector3(t.Float(-1, 1, 1 / 1024)), { Delivery: "Latest" }),
	Ready: Signet.ToServer(t.None),
	Parry: Signet.ToServer({ at: t.Vector3() }, { Delivery: "Unordered" }),
	Damaged: Signet.ToClient({ amount: t.U16, from: t.Optional(t.Player), at: t.Vector3(t.F16) }),
	Snapshot: Signet.ToClient(
		t.Array({ id: t.U16, cframe: t.CFrame({ Rotation: "Quat", Bits: 15 }), health: t.Int(0, 100) }, 40),
		{ Delivery: "Latest", Priority: "High" },
	),
	Effect: Signet.ToClientArgs((name: string, at: Vector3) => {})(t.String(24), t.Vector3(t.F16)),
	Move: Signet.ToServerArgs((position: Vector3, speed: number, sprinting: boolean) => {}, { Delivery: "Latest" })(
		t.Vector3(),
		t.F32,
		t.Bool,
	),
	Round: Signet.Value({ phase: t.Enum("lobby", "play", "end"), endsAt: t.F64 }),
	Bag: Signet.Value(t.Map(t.U32, t.Struct({ count: t.U16 }), 64), { Delta: true }),
	Unit: Signet.ToClient({ id: t.U16, hp: t.U8 }, { Delivery: "Latest", LatestKey: "id" }),
	Ping: Signet.Duplex(t.F64, { Delivery: "Unreliable" }),
	Ability: {
		Cast: Signet.ToServer({ slot: t.Int(1, 4), aim: t.Optional(t.Vector3()) }),
		Cooldowns: Signet.ToClient(t.Map(t.Int(1, 4), t.F32, 4)),
	},
});

export const Shop = Signet.Define("Shop", {
	Buy: Signet.Call(
		{ item: t.U16, qty: t.Int(1, 99) },
		t.Result(t.Struct({ coins: t.U32, item: Item }), t.Enum("not-enough-coins", "sold-out", "unknown-item")),
		{ Timeout: 8, InFlight: 1, Idempotent: true, RateLimit: "Economy" },
	),
	Catalog: Signet.Call(t.None, t.Array(Item, 200)),
	Confirm: Signet.CallClient(t.String(80), t.Bool, { Timeout: 15 }),
	Sell: Signet.CallArgs((item: string, qty: number) => {}, { Timeout: 5 })(t.Bool, t.String(32), t.U8),
	Pick: Signet.ToServer(t.Variant({ Sword: t.U8, Bow: t.Struct({ arrows: t.U8 }) })),
	Swap: Signet.ToServer(t.EnumItem.KeyCode),
	Offer: Signet.ToClient({ item: t.U16, ticket: t.Ticket("Offer") }),
	Redeem: Signet.ToServer(t.Ticket("Offer")),
	Poll: Signet.CallClient(t.None, t.U8),
	Ask: Signet.CallClient(t.String(16), t.Unknown(256), { AllowUnknown: true }),
});

// Min options and t.Refine keep the inner schema's type.
const Nickname = t.Refine(t.String(20, { Min: 3 }), (name) => name.lower() !== "admin", "a name other than admin");
export const Lobby = Signet.Define("Lobby", {
	Rename: Signet.ToServer(Nickname),
	Pick: Signet.ToServer(t.Array(t.U8, 4, { Min: 1 })),
	Tags: Signet.ToClient(t.Map(t.String(8), t.U8, 8, { Min: 1 })),
	Party: Signet.ToClient(t.Set(t.U32, 4, { Min: 1 })),
	Proof: Signet.ToServer(t.Buffer(32, { Min: 32 })),
	Spawn: Signet.ToServer(t.Refine({ x: t.I16, y: t.I16 }, (at) => math.abs(at.x) < 1000, "a point on the map")),
});

export const Build = Signet.Define("Build", {
	Place: Signet.ToServer({ id: t.Uuid, cell: t.Vector3int16, facing: t.Rotation(7) }),
	Show: Signet.ToClient({ area: t.Rect, beam: t.Ray, tween: t.TweenInfo, pixel: t.Vector2int16, turn: t.Rotation() }),
});

// Calls whose first request argument is a Player: client->server functions all the
// same.
export const Moderation = Signet.Define("Moderation", {
	Report: Signet.Call(t.Player, t.Bool),
	Kick: Signet.CallArgs((target: Player, reason: string) => {})(t.Bool, t.Player, t.String(16)),
	Vouch: Signet.CallClient(t.Player, t.Bool),
});

export function server(player: Player) {
	const combat = Combat.Server;
	combat.Hit.Guard((p, hit, ctx) => ctx.Now - ctx.LastAccepted >= 0.08 && hit.target.Parent !== undefined);
	// A guard may refuse with a reason, which becomes the violation's Reason.
	combat.Hit.Guard((p, hit) => {
		if (p.GetAttribute("Stunned") === true) return $tuple(false, "stunned");
		return hit.charge <= 1;
	});
	combat.Move.Guard((_, position, speed) => {
		if (speed > 32) return $tuple(false, `speed ${speed}`);
		return $tuple(position.Y > 0);
	});
	Moderation.Server.Report.Guard((p, target) => {
		if (p === target) return $tuple(false, "reported themselves");
		return true;
	});
	const calm: Signet.Guard<unknown> = (p): Signet.GuardAnswer => p.GetAttribute("Muted") !== true;
	Moderation.Server.Report.Guard(calm);
	const connection = combat.Hit.On((p, hit) => {
		const charge: number = hit.charge;
		const weapon: "sword" | "bow" | "staff" = hit.weapon;
		const amount = hit.crit ? 40 : 20;
		combat.Damaged.Fire(p, { amount, at: hit.target.Position });
		combat.Effect.FireFilter(Signet.Near(hit.target.Position, 120), "spark", hit.target.Position);
		print(charge, weapon);
	});
	connection.Disconnect();
	combat.Move.On((p, position, speed, sprinting) => {
		const s: number = speed;
		print(p, position, s, sprinting);
	});
	combat.Snapshot.FireAll([{ id: 1, cframe: new CFrame(), health: 100 }]);
	combat.Ping.On((p, sentAt) => combat.Ping.Fire(p, sentAt));
	combat.Round.Set({ phase: "play", endsAt: 0 });
	combat.Unit.FireAllEach([
		{ id: 1, hp: 2 },
		{ id: 2, hp: 3 },
	]);
	combat.Bag.Patch(new Map([[7, { count: 2 }]]), [9]);
	combat.Bag.PatchFor(player, new Map([[7, { count: 3 }]]));
	combat.Bag.PatchForGroup(Signet.Group("Red"), new Map(), [7]);
	combat.Ability.Cooldowns.Fire(player, new Map([[1, 2.5]]));

	const shop = Shop.Server;
	shop.Buy.Handle((p, request, call) => {
		const key: string | undefined = call.Key;
		print(key);
		if (request.qty > 10) {
			return { Ok: false, Error: "sold-out" };
		}
		return Signet.Ok({ coins: 5, item: { id: request.item, name: "Sword", rarity: "rare" } });
	});
	shop.Catalog.Handle(() => []);
	shop.Catalog.Handle((p, request, call) => (call.Cancelled || call.Deadline < Signet.Now() ? [] : []));
	const asked = shop.Ask.Try(player, "favourite colour?");
	if (asked.Ok) {
		const value: unknown = asked.Value;
		print(value);
	}
	const security = Signet.Stats().Security;
	const counted: number =
		security.Tickets.Redeemed + security.Shield.Engaged + security.Signals.HandlerCpu + security.MacFailures.R;
	print(counted, Signet.Server.StatsFor(player).Strikes.HandlerCpu);
	const phase = Signet.Stats().Phase;
	if (phase !== undefined) {
		print(phase.Flush + phase.Wait + phase.Slow + phase.Misses, phase.AimMs ?? 0);
	}
	Signet.Configure({ Server: { HandlerCpu: { PerSecond: 0.004, Burst: 0.1 }, ShieldCpu: 0.01 } });
	Signet.Configure({ Profile: { Mac: "Blake3" } });
	const kernel: "Blake3" | "Blake3All" | "Poly1305" | "None" = Signet.Stats().Kernel;
	print(kernel);
	Signet.ToServer(t.U8, { Validated: "Handler" });
	Signet.ToServer(t.U8, { Validated: "Middleware" });
	Signet.Call(t.U8, t.Bool, { RateLimit: "Economy", Idempotent: true, Validated: "Handler" });
	for (const finding of Signet.Debug.Audit()) {
		const where: string = finding.Field !== undefined ? `${finding.Member}.${finding.Field}` : finding.Member;
		const kind: Signet.AuditKind = finding.Kind;
		const fixed: Signet.AuditFinding = finding;
		print(where, kind, fixed.Rule, fixed.Fix);
	}
	const surface: Signet.LogCode = "ATTACK_SURFACE";
	print(surface);
	const why: string = Signet.Debug.Why("Shop.Buy", player);
	print(why, Signet.Debug.Why("Shop.Buy"));
	shop.Sell.Handle((p, item, qty) => item.size() > 0 && qty > 0);
	const answer = shop.Confirm.Try(player, "Reset your house?");
	if (answer.Ok && answer.Value) {
		print("reset");
	}
	shop.Pick.On((p, pick) => {
		if (pick.Type === "Bow") {
			const arrows: number = pick.Value.arrows;
			print(arrows);
		}
	});

	const lobby = Signet.Group("lobby");
	const onGroupMember = (p: Player) => {
		print(p.Name);
	};
	lobby.OnAdded(onGroupMember).Disconnect();
	lobby.OnRemoved((p) => print(p.Name)).Disconnect();
	lobby.Add(player);
	combat.Damaged.FireGroup(lobby, { amount: 1, at: Vector3.zero });
	Signet.Server.OnViolation((p, violation) => {
		if (violation.Severity === "High" || violation.Severity === "Critical") {
			Signet.Server.Flag(p, violation.Kind, "Info");
		}
		if (violation.Kind === "Decoy" || violation.Kind === "RpcRate") {
			print(violation.Event);
		}
	});
	Signet.Server.MarkDecoy("Admin.GiveCash");
	const ticket: Signet.Ticket<{ price: number }> = Signet.Server.Issue(player, "Offer", { price: 5 }, { Expires: 30 });
	Shop.Server.Offer.Fire(player, { item: 3, ticket });
	Shop.Server.Redeem.On((p, redeemed) => {
		const offer = Signet.Server.TicketData(redeemed);
		print(offer, Signet.Server.Void(redeemed));
	});
	const price: number | undefined = Signet.Server.TicketData(ticket)?.price;
	print(price);
	Signet.Use({ Name: "analytics", Inbound: (context) => print(context.Event, context.Bytes) });
}

export function building(player: Player) {
	const build = Build.Server;
	build.Place.On((sender, place) => {
		const id: string = place.id;
		const cell: Vector3int16 = place.cell;
		const facing: CFrame = place.facing;
		print(sender, id, cell, facing);
	});
	build.Show.Fire(player, {
		area: new Rect(0, 0, 10, 20),
		beam: new Ray(Vector3.zero, new Vector3(0, -10, 0)),
		tween: new TweenInfo(2, Enum.EasingStyle.Sine),
		pixel: new Vector2int16(1, 2),
		turn: CFrame.identity,
	});
}

// The function of the guide on roblox-ts.
export function asPromise<R>(call: (cancel: Signet.CancelToken) => Signet.CallResult<R>) {
	return new Promise<R>((resolve, reject, onCancel) => {
		const token = Signet.CancelToken();
		onCancel(() => token.Cancel());
		const result = call(token);
		if (result.Ok) resolve(result.Value);
		else reject(result.Error);
	});
}

export function promises(player: Player) {
	const shop = Shop.Client;
	const loading = asPromise((cancel) => shop.Catalog.Try(undefined, { Timeout: 5, Cancel: cancel }));
	loading.andThen((items) => print(items.size())).catch(warn);
	loading.cancel();
	const sold: Promise<boolean> = asPromise(() => shop.Sell.Try("sword", 2));
	const asked: Promise<boolean> = asPromise((cancel) => Shop.Server.Confirm.Try(player, "Trade?", { Cancel: cancel }));
	return [sold, asked];
}

export function client(head: BasePart) {
	const combat = Combat.Client;
	combat.Damaged.On((hit) => print(hit.amount, hit.from, hit.at));
	combat.Effect.On((name, at) => print(name, at));
	combat.Round.Observe((round, previous) => print(round.phase, round.endsAt, previous?.phase));
	combat.Hit.Fire({ target: head, weapon: "sword", charge: 0.5, crit: false });
	combat.Aim.Fire(Vector3.zAxis);
	combat.Move.Fire(Vector3.zero, 16, true);
	combat.Ready.Fire();
	combat.Ability.Cast.Fire({ slot: 2 });
	Lobby.Client.Rename.Fire("guest");
	Lobby.Client.Spawn.Fire({ x: 10, y: -4 });

	const shop = Shop.Client;
	const purchase = shop.Buy.Invoke({ item: 12, qty: 1 }, { Key: "guid" });
	if (purchase.Ok) {
		print("coins left", purchase.Value.coins);
	} else {
		warn("shop said", purchase.Error);
	}
	const reply = shop.Catalog.Try();
	if (!reply.Ok) {
		warn("catalog unavailable:", reply.Error);
	} else {
		print(reply.Value.size());
	}
	const sold: boolean = shop.Sell.Invoke("sword", 2);
	shop.Confirm.Handle((question) => question.size() > 0);
	shop.Poll.Handle((request, call) => (call.Cancelled ? 0 : 1));
	shop.Ask.Handle((question) => [question, question.size()]);
	const [ready, failure] = Signet.Client.WaitReady(5);
	print(sold, ready, failure);

	for (const [index, position, speed] of Signet.Iter(Combat.Server.Move, { Max: 1024 })) {
		print(index, position, speed);
	}

	const Save = t.Struct({ coins: t.U32, items: t.Map(t.U16, t.U8, 512) });
	const bytes: buffer = Signet.Encode(Save, { coins: 40, items: new Map([[7, 2]]) });
	const loaded = Signet.Decode(Save, bytes);
	if (loaded.Ok) {
		const coins: number = loaded.Value.coins;
		print(coins, loaded.Value.items.get(7));
	} else {
		warn(loaded.Error);
	}
}

// A received handle can be forwarded. Collections accept the same sender-side keys as
// the scalar codec.
export function forwardSelection(player: Player, model: Model, received: Signet.Handle<Model>) {
	const handle = t.Handle(t.Instance.Model);
	const selection = Signet.Define("Selection", {
		Choose: Signet.ToClient(handle),
		Batch: Signet.ToClient(t.Set(handle, 4)),
		Counts: Signet.ToClient(t.Map(handle, t.U8, 4)),
	});
	selection.Server.Choose.Fire(player, received);
	selection.Server.Batch.Fire(player, new Set<Model>([model]));
	selection.Server.Counts.Fire(player, new Map<Model, number>([[model, 1]]));
}
