// Invalid @rbxts/signet usage: every `@ts-expect-error` line must produce an error (tsc
// fails on an unused directive), so these are line-precise sentinels like
// test/TypeFixtures/Invalid/Sentinels.luau.
import Signet from "@rbxts/signet";

const t = Signet.T;

const Net = Signet.Define("Sentinels", {
	Hit: Signet.ToServer({ target: t.Instance.BasePart, damage: t.U16 }),
	Score: Signet.ToClient(t.U32),
	Move: Signet.ToServerArgs((position: Vector3, speed: number) => {})(t.Vector3(), t.F32),
	Buy: Signet.Call({ item: t.U16 }, t.Bool),
	Ask: Signet.CallClient(t.String(16), t.Bool),
	Flag: Signet.Value(t.Bool),
	Bag: Signet.Value(t.Map(t.U32, t.Struct({ count: t.U16 }), 64), { Delta: true }),
	Redeem: Signet.ToServer(t.Ticket("Offer")),
	Ping: Signet.Call(t.None, t.Bool),
	Poll: Signet.CallClient(t.None, t.U8),
	AskAny: Signet.CallClient(t.String(16), t.Unknown(), { AllowUnknown: true }),
	Report: Signet.Call(t.Player, t.Bool),
	Vouch: Signet.CallClient(t.Player, t.Bool),
});

export function sentinels(player: Player, part: BasePart) {
	// @ts-expect-error a client cannot make a ticket out of a string
	Net.Client.Redeem.Fire("12345678");
	// @ts-expect-error the server cannot Fire a client-to-server event
	Net.Server.Hit.Fire(player, { target: part, damage: 1 });
	// @ts-expect-error the client cannot listen to a client-to-server event
	Net.Client.Hit.On(() => {});
	// @ts-expect-error a field has the wrong type
	Net.Client.Hit.Fire({ target: part, damage: "1" });
	// @ts-expect-error FireAllEach takes a list of values
	Net.Server.Score.FireAllEach(5);
	// @ts-expect-error Patch is for a map; Flag is a boolean
	Net.Server.Flag.Patch(true);
	// @ts-expect-error a removed key has the map's key type
	Net.Server.Bag.Patch(new Map(), ["nine"]);
	// @ts-expect-error a required field is missing
	Net.Client.Hit.Fire({ target: part });
	// @ts-expect-error the server's Fire needs a player first
	Net.Server.Score.Fire(10);
	// @ts-expect-error tuple arguments are typed in order
	Net.Client.Move.Fire(16, Vector3.zero);
	// @ts-expect-error the response is a boolean
	const coins: number = Net.Client.Buy.Invoke({ item: 1 });
	// @ts-expect-error a handler must return the declared response
	Net.Server.Buy.Handle(() => "yes");
	// @ts-expect-error values are set on the server only
	Net.Client.Flag.Set(true);
	// @ts-expect-error option values are PascalCase
	Signet.ToServer(t.U8, { Delivery: "reliable" });
	// @ts-expect-error option keys are PascalCase
	Signet.ToServer(t.U8, { delivery: "Reliable" });
	// @ts-expect-error a codec is not a definition
	Signet.Define("Bad", { Hit: t.U8 }).Server.Hit.On(() => {});
	// @ts-expect-error a tuple signature needs one codec per parameter
	Signet.ToServerArgs((a: number, b: string) => {})(t.U8);
	// @ts-expect-error a codec of the wrong type for its parameter
	Signet.ToServerArgs((a: number) => {})(t.String());
	// @ts-expect-error there is no Decoy: a decoy is a shared member marked with
	// Signet.Server.MarkDecoy(path)
	Signet.Server.Decoy();
	// @ts-expect-error MarkDecoy takes the member's full name ("Admin.GiveCash"), not
	// its face
	Signet.Server.MarkDecoy(Net.Server.Buy);
	print(coins);
}

export function additionSentinels(player: Player) {
	// @ts-expect-error a ticket is not a look-alike object
	const forged: Signet.Ticket = { __Ticket: "12345678" };
	// @ts-expect-error a t.None request still takes its slot: the handler is (player,
	// request, call)
	Net.Server.Ping.Handle((p: Player, call: Signet.CallContext) => call.Cancelled);
	// @ts-expect-error a t.None request still takes its slot: the handler is (request,
	// call)
	Net.Client.Poll.Handle((call: Signet.CallContext) => (call.Cancelled ? 0 : 1));
	// @ts-expect-error a CallClient reply under AllowUnknown is unknown
	const forced: number = Net.Server.AskAny.Invoke(player, "q");
	// @ts-expect-error AllowUnknown is a boolean
	Signet.CallClient(t.String(16), t.Unknown(), { AllowUnknown: "yes" });
	const security = Signet.Stats().Security;
	// @ts-expect-error no such ticket outcome
	print(security.Tickets.Forged);
	// @ts-expect-error no such lane
	print(security.MacFailures.X);
	// @ts-expect-error the drop counter is Ticket
	print(Signet.Stats().Definitions["Sentinels.Redeem"].Dropped.Tickets);
	// @ts-expect-error Phase is undefined on the server
	print(Signet.Stats().Phase.Flush);
	// @ts-expect-error no such MAC suite
	Signet.Configure({ Profile: { Mac: "Sha256" } });
	// @ts-expect-error ShieldCpu is seconds per Heartbeat
	Signet.Configure({ Server: { ShieldCpu: "fast" } });
	// @ts-expect-error HandlerCpu needs PerSecond
	Signet.Configure({ Server: { HandlerCpu: { Burst: 0.05 } } });
	// @ts-expect-error Validated is the PascalCase "Handler"
	Signet.ToServer(t.U8, { Validated: "handler" });
	// @ts-expect-error Validated is a string, not a boolean
	Signet.Call(t.U8, t.Bool, { Validated: true });
	// @ts-expect-error "Handler" and "Middleware" are the only acknowledgements
	Signet.Call(t.U8, t.Bool, { Validated: "Guard" });
	// @ts-expect-error a guard's reason is a string
	Net.Server.Hit.Guard(() => $tuple(false, 5));
	// @ts-expect-error a tuple guard's reason is a string
	Net.Server.Move.Guard(() => $tuple(false, 5));
	// @ts-expect-error a call guard's reason is a string
	Net.Server.Buy.Guard(() => $tuple(false, 5));
	// @ts-expect-error a reason alone is no answer
	Net.Server.Move.Guard(() => "too fast");
	// @ts-expect-error Audit returns a list of findings
	const findings: number = Signet.Debug.Audit();
	// @ts-expect-error not an audit kind
	const auditKind: Signet.AuditKind = "Unguarded";
	print(findings, auditKind);
	// @ts-expect-error AllowOffLive is a boolean
	Signet.Configure({ Profile: { AllowOffLive: "yes" } });
	// @ts-expect-error not a ViolationKind
	const kind: Signet.ViolationKind = "Cpu";
	// @ts-expect-error not a LogCode
	const code: Signet.LogCode = "SHIELD";
	print(forged, forced, kind, code);
}
