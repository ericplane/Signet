// @rbxts/signet-guards: the roblox-ts surface of SignetGuards (guards/init.luau),
// server only.
//
// A guard is `(player, ...args) => boolean`, where `args` is what the face's Guard
// passes after the player: `[data, context]` on a struct face or a call, the arguments
// on a tuple face. A constructor infers `args` from the face it is passed to, so
// getters are typed in place; `SignetGuards.For(face)` binds them to one face up front.
// Every member is a namespace function, so roblox-ts emits dot calls
// (`SignetGuards.Cooldown(0.5)`).
//
// A guard of this package that refuses also returns a text that says why. Its type
// leaves the text out, because in TypeScript a tuple is always truthy: with it,
// `if (guard(player, data))` would compile and let every event through. A guard of the
// game's own (`Check`) may return a text with its answer.

declare namespace SignetGuards {
	/**
	 * Signet's context on struct faces: the event's full name, the server time and when
	 * this player's last event passed every guard (0 before the first). Tuple faces
	 * pass none. Valid only during the call. Guards read a value as the context only
	 * when it carries Signet's protected metatable "Signet.GuardContext".
	 */
	interface GuardContext {
		readonly Event: string;
		readonly Now: number;
		readonly LastAccepted: number;
	}
	/**
	 * What a guard may return: whether it accepts, or `$tuple(false, "stunned")` to
	 * refuse with a reason. The reason becomes `Violation.Reason` and never goes to the
	 * client. roblox-ts compiles `$tuple` only right behind `return`, so use an `if`
	 * instead of `a ? b : c`.
	 */
	type GuardAnswer = boolean | LuaTuple<[boolean, (string | undefined)?]>;
	/**
	 * A guard that this package made: true accepts. `A` is what the face passes after
	 * the player.
	 *
	 * A refused event uses up nothing. When a later guard refuses, in the same `All` or
	 * in another `.Guard(...)` of the face, a cooldown or a budget gets back what it
	 * spent, so the order of guards does not matter. A function of the game's own that
	 * calls a guard must return its answer for this to work.
	 */
	type Guard<A extends unknown[] = unknown[]> = (this: void, player: Player, ...args: A) => boolean;
	/**
	 * A guard as `All`, `Any`, `Not` and `Custom` take it: one of this package, or a
	 * function of the game's own.
	 */
	type Check<A extends unknown[] = unknown[]> = (this: void, player: Player, ...args: A) => GuardAnswer;
	/** A getter: reads what a guard checks from the player and the face's data. */
	type Get<R, A extends unknown[]> = (this: void, player: Player, ...args: A) => R;
	/**
	 * A limit: a number, or a function called for every event with the same arguments
	 * as a getter. The function may return 0, or `math.huge` for no limit; as a wait,
	 * `math.huge` never ends. When it raises or returns undefined, NaN or a negative
	 * number, the event is refused. Only the limits of `Range` and the `Start` of
	 * `Increasing` may be negative.
	 *
	 * `args` is not inferred from a limit. A limit often reads only the player, and the
	 * getters next to it would then lose the face's data.
	 */
	type Limit<A extends unknown[] = unknown[]> = NoInfer<number | Get<number | undefined, A>>;
	/**
	 * A position. A Player or a character is measured at its HumanoidRootPart, any
	 * other Model at its pivot, a BasePart at the nearest point of its box. A Player is
	 * where Configure's `PlayerPosition` says, when it is set. Non-finite positions
	 * refuse, and so do `Workspace` and `Terrain`.
	 */
	type Target = Vector3 | BasePart | Model | Player;
	/**
	 * A key of keyed state (an ability, item or entity id). Any other value refuses the
	 * event.
	 */
	type Key = string | number | boolean | Instance | EnumItem;
	/** A fixed container, or one looked up per player. */
	type Container = Instance | ((this: void, player: Player) => Instance | undefined);
	/** A server-side position source: where the player, or what they control, is. */
	type From = (this: void, player: Player) => Target | undefined;
	/**
	 * A ray test for LineOfSight: `Workspace.Raycast(origin, direction, params)` with
	 * your own params. `targetBody` is the target's character, or the Model given to
	 * `Track`: a hit on any part of it reaches the target.
	 */
	type Raycast = (
		this: void,
		origin: Vector3,
		direction: Vector3,
		player: Player,
		targetBody?: Instance,
	) => RaycastResult | undefined;
	/** The arguments a face's Guard passes after the player. */
	type FaceArgs<F> = F extends {
		readonly Guard: (this: void, guard: (this: void, player: Player, ...args: infer A) => boolean) => unknown;
	}
		? A
		: never;

	interface CooldownOptions<A extends unknown[] = unknown[]> {
		/**
		 * Seconds an event may come early (default 0.1, at most half of `seconds`). The
		 * next wait is longer by the same time, so nobody fires faster for long.
		 */
		readonly Slack?: number;
		/** A separate cooldown per key (an ability or item id). */
		readonly Key?: Get<Key | undefined, A>;
		/**
		 * Keys remembered per player at once (default 128): past it a new key refuses
		 * until one cools down.
		 */
		readonly MaxKeys?: number;
	}
	interface DistanceOptions {
		/** Studs added to `maxStuds` (default 2). */
		readonly Slack?: number;
		/**
		 * Studs per second either side moves during the ping (default: Configure's
		 * PingSpeed, else the faster WalkSpeed of player and target, but at least 16).
		 */
		readonly PingSpeed?: number | ((this: void, player: Player) => number | undefined);
		/**
		 * Where the player is (default: Configure's PlayerPosition, else the
		 * character's root part).
		 */
		readonly From?: From;
	}
	interface MaxSpeedOptions {
		/** Studs of the lag allowance (default 2). */
		readonly Slack?: number;
		/**
		 * The server's own position of what the claims follow (default: Configure's
		 * PlayerPosition, else the character's root part). The first claim, and the
		 * first after a pause, is judged from it.
		 */
		readonly From?: From;
		/**
		 * Seconds after which the last accepted claim is too old to judge from (default
		 * 1, which is also the least). The next claim is then judged from the position
		 * the server knows.
		 */
		readonly MaxPause?: number;
	}
	/** One of the two: with both, `Owner` raises. */
	interface OwnerOptions {
		/**
		 * An attribute holding the owner's UserId. The nearest instance or ancestor
		 * that carries it decides, so a button inside a stamped plot is the plot
		 * owner's.
		 */
		readonly Attribute?: string;
		/**
		 * Your own ownership record: the owner or their UserId, undefined for nobody.
		 */
		readonly OwnerOf?: (this: void, instance: Instance) => Player | number | undefined;
	}
	interface RateOptions<A extends unknown[] = unknown[]> {
		/** A separate limit per key instead of one per player. */
		readonly Key?: Get<Key | undefined, A>;
		/** Keys remembered per player at once (default 128). */
		readonly MaxKeys?: number;
	}
	interface BudgetOptions<A extends unknown[] = unknown[]> {
		/**
		 * The most that can be saved up and spent at once (default: `perSecond`, at
		 * least 1).
		 */
		readonly Burst?: Limit<A>;
		/** A separate budget per key instead of one per player. */
		readonly Key?: Get<Key | undefined, A>;
		/** Keys remembered per player at once (default 128). */
		readonly MaxKeys?: number;
	}
	interface UniqueOptions {
		/** Keys remembered per player at once (default 128). */
		readonly MaxKeys?: number;
	}
	interface IncreasingOptions<A extends unknown[] = unknown[]> {
		/** A separate counter per key instead of one per player. */
		readonly Key?: Get<Key | undefined, A>;
		/** Counters remembered per player (default 128; counters never expire). */
		readonly MaxKeys?: number;
		/** The most a value may exceed the last one passed (default: no limit). */
		readonly MaxStep?: Limit<A>;
		/**
		 * What the counter stood at before the first event, also negative: a counter
		 * that begins at 0 needs -1. The default is 0 with `MaxStep`; without it any
		 * first value passes.
		 */
		readonly Start?: Limit<A>;
	}
	interface LineOfSightOptions {
		/**
		 * Where the ray starts (default: Configure's PlayerPosition, else the Head).
		 */
		readonly From?: From;
		/**
		 * Studs between the ray's hit and the target that still count as reaching it
		 * (default 1).
		 */
		readonly Slack?: number;
		/**
		 * Your ray test (default: Workspace.Raycast, which ignores water, parts that do
		 * not collide, the player's character and an Instance `From`).
		 */
		readonly Raycast?: Raycast;
	}
	interface HitAtOptions<A extends unknown[] = unknown[]> {
		/**
		 * Studs from the target's recorded position where a hit may land (default 3).
		 */
		readonly Radius?: Limit<A>;
		/** Studs added to `Radius` (default 1). */
		readonly Slack?: number;
		/**
		 * Seconds the client may show the target behind what it received: interpolation
		 * plus a frame (default 0.2). `Interp + Band` is at most 1.
		 */
		readonly Interp?: number;
		/**
		 * Seconds of jitter and frame time beyond the player's ping (default 0.1): a
		 * stamp may be `ping + Band` old.
		 */
		readonly Band?: number;
	}
	/**
	 * Configure's settings: defaults for every guard. Omitted keys return to their
	 * default.
	 */
	interface Settings {
		/**
		 * Where a player is when a guard has no `From`: the function you give Signet's
		 * Config.Server.PlayerPosition.
		 */
		readonly PlayerPosition?: (this: void, player: Player) => Vector3 | undefined;
		/** Distance's default PingSpeed. */
		readonly PingSpeed?: number | ((this: void, player: Player) => number | undefined);
	}
	/**
	 * A server-side membership test for OneOf: a Set or Map (read live) or a predicate.
	 */
	type Allowed<V> = ReadonlySet<V> | ReadonlyMap<V, boolean> | ((this: void, player: Player, value: V) => boolean);

	/** The constructors bound to one face (`SignetGuards.For(face)`). */
	interface Kit<A extends unknown[]> {
		readonly Cooldown: (this: void, seconds: Limit<A>, options?: CooldownOptions<A>) => Guard<A>;
		readonly Distance: (
			this: void,
			getTarget: Get<Target | undefined, A>,
			maxStuds: Limit<A>,
			options?: DistanceOptions,
		) => Guard<A>;
		readonly MaxSpeed: (
			this: void,
			getPosition: Get<Vector3 | undefined, A>,
			studsPerSecond: Limit<A>,
			options?: MaxSpeedOptions,
		) => Guard<A>;
		readonly Range: (this: void, getValue: Get<number | undefined, A>, min: Limit<A>, max: Limit<A>) => Guard<A>;
		readonly Owner: (this: void, getInstance: Get<Instance | undefined, A>, options?: OwnerOptions) => Guard<A>;
		readonly Within: (this: void, getInstance: Get<Instance | undefined, A>, container: Container) => Guard<A>;
		readonly Rate: (this: void, count: Limit<A>, seconds: Limit<A>, options?: RateOptions<A>) => Guard<A>;
		readonly Budget: (
			this: void,
			getCost: Get<number | undefined, A>,
			perSecond: Limit<A>,
			options?: BudgetOptions<A>,
		) => Guard<A>;
		readonly Unique: (
			this: void,
			getKey: Get<Key | undefined, A>,
			seconds: Limit<A>,
			options?: UniqueOptions,
		) => Guard<A>;
		readonly Increasing: (this: void, getValue: Get<number | undefined, A>, options?: IncreasingOptions<A>) => Guard<A>;
		readonly Matches: <T>(
			this: void,
			getClaim: Get<T | undefined, A>,
			getTruth: Get<T | undefined, A>,
			tolerance?: Limit<A>,
		) => Guard<A>;
		readonly OneOf: <V>(this: void, getValue: Get<V | undefined, A>, allowed: Allowed<V>) => Guard<A>;
		readonly LineOfSight: (this: void, getTarget: Get<Target | undefined, A>, options?: LineOfSightOptions) => Guard<A>;
		readonly HitAt: (
			this: void,
			getTarget: Get<Instance | undefined, A>,
			getPoint: Get<Vector3 | undefined, A>,
			getStamp: Get<number | undefined, A>,
			options?: HitAtOptions<A>,
		) => Guard<A>;
		readonly Custom: (this: void, name: string, check: Check<A>) => Guard<A>;
		readonly Not: (this: void, guard: Check<A>) => Guard<A>;
		readonly All: (this: void, ...guards: Array<Check<A>>) => Guard<A>;
		readonly Any: (this: void, ...guards: Array<Check<A>>) => Guard<A>;
	}

	/**
	 * At least `seconds` between two events of a player (or of a key), forgiving
	 * `Slack` of jitter. A guard given to two events is one cooldown for both.
	 */
	function Cooldown<A extends unknown[] = unknown[]>(seconds: Limit<A>, options?: CooldownOptions<A>): Guard<A>;
	/** The player is within `maxStuds + Slack + PingSpeed x ping` of the target. */
	function Distance<A extends unknown[]>(
		getTarget: Get<Target | undefined, A>,
		maxStuds: Limit<A>,
		options?: DistanceOptions,
	): Guard<A>;
	/**
	 * For a stream of positions that the client claims: each is at most
	 * `studsPerSecond x elapsed` plus a carried lag allowance from the last accepted
	 * one. The first claim, and the first after a pause of `MaxPause`, a respawn or
	 * `Teleported`, is at most `studsPerSecond x 1 s + Slack` from the position the
	 * server knows. A refused client must be told where it is.
	 */
	function MaxSpeed<A extends unknown[]>(
		getPosition: Get<Vector3 | undefined, A>,
		studsPerSecond: Limit<A>,
		options?: MaxSpeedOptions,
	): Guard<A>;
	/** A finite number in `[min, max]`. The limits may be negative or infinite. */
	function Range<A extends unknown[]>(getValue: Get<number | undefined, A>, min: Limit<A>, max: Limit<A>): Guard<A>;
	/**
	 * The instance is (in) the player's Character or Backpack. With an option that
	 * option decides alone: `Attribute` holds their UserId, or `OwnerOf` names them.
	 */
	function Owner<A extends unknown[]>(getInstance: Get<Instance | undefined, A>, options?: OwnerOptions): Guard<A>;
	/** The instance is a descendant of `container`. */
	function Within<A extends unknown[]>(getInstance: Get<Instance | undefined, A>, container: Container): Guard<A>;
	/**
	 * Fewer than `count` events passed this guard in the last `seconds` (per player, or
	 * per key).
	 */
	function Rate<A extends unknown[] = unknown[]>(
		count: Limit<A>,
		seconds: Limit<A>,
		options?: RateOptions<A>,
	): Guard<A>;
	/**
	 * A token bucket over a cost you supply: up to `perSecond` a second, at most
	 * `Burst` saved up.
	 */
	function Budget<A extends unknown[]>(
		getCost: Get<number | undefined, A>,
		perSecond: Limit<A>,
		options?: BudgetOptions<A>,
	): Guard<A>;
	/**
	 * The key did not pass this guard for this player in the last `seconds`
	 * (`math.huge`: the session).
	 */
	function Unique<A extends unknown[]>(
		getKey: Get<Key | undefined, A>,
		seconds: Limit<A>,
		options?: UniqueOptions,
	): Guard<A>;
	/** A finite value strictly above the last one passed, at most `MaxStep` above. */
	function Increasing<A extends unknown[]>(getValue: Get<number | undefined, A>, options?: IncreasingOptions<A>): Guard<A>;
	/**
	 * The client's claim equals the server's truth (numbers and Vector3s within
	 * `tolerance`).
	 */
	function Matches<T, A extends unknown[]>(
		getClaim: Get<T | undefined, A>,
		getTruth: Get<T | undefined, A>,
		tolerance?: Limit<A>,
	): Guard<A>;
	/** The value is in a server-side set or map, or a predicate accepts it. */
	function OneOf<V, A extends unknown[]>(getValue: Get<V | undefined, A>, allowed: Allowed<V>): Guard<A>;
	/**
	 * Nothing blocks a ray from the player's Head (or `From`) to the target. It tests
	 * the present: next to `HitAt`, aim it at the claimed point.
	 */
	function LineOfSight<A extends unknown[]>(getTarget: Get<Target | undefined, A>, options?: LineOfSightOptions): Guard<A>;
	/**
	 * Lag-compensated hit check: the claimed point is within `Radius + Slack` of where
	 * the target was between `stamp - (ping + Interp)` and `stamp + 0.05` (at most
	 * `now`; never before `now - (ping + Interp + Band)`); a stamp more than `ping +
	 * Band` old, or more than 0.05 s ahead of the server clock, refuses. A target
	 * without a recent recorded position refuses. A pass proves that the shot reached
	 * the character, not which limb.
	 */
	function HitAt<A extends unknown[]>(
		getTarget: Get<Instance | undefined, A>,
		getPoint: Get<Vector3 | undefined, A>,
		getStamp: Get<number | undefined, A>,
		options?: HitAtOptions<A>,
	): Guard<A>;
	/**
	 * Records where `instance` (an NPC, a vehicle) is every Heartbeat while it is in
	 * Workspace; player characters are tracked already. A Model needs a
	 * HumanoidRootPart or a PrimaryPart: physics moves its parts but not its pivot.
	 */
	function Track(instance: Model | BasePart): void;
	/** Stops recording `instance` and forgets its history. */
	function Untrack(instance: Model | BasePart): void;
	/**
	 * With a `time`, records every tracked position at that time of your own clock and
	 * stops the Heartbeat from recording. Without one, records one more sample on the
	 * server's clock and the Heartbeat records too. A change of clock clears the
	 * history.
	 */
	function Sample(time?: number): void;
	/**
	 * Where a tracked target (a Model, a BasePart, a part inside one, a Player's
	 * character) was at `time`, or undefined when nothing was recorded within 1 s of
	 * it.
	 */
	function PositionAt(target: Instance, time: number): Vector3 | undefined;
	/**
	 * Your own rule as a named guard: `name` starts the reason of a refusal, and errors
	 * and non-boolean answers refuse and warn once with it.
	 */
	function Custom<A extends unknown[]>(name: string, check: Check<A>): Guard<A>;
	/** Passes when `guard` refuses a readable event; unreadable input stays refused. */
	function Not<A extends unknown[]>(guard: Check<A>): Guard<A>;
	/** Every guard passes, in order, stopping at the first refusal. */
	function All<A extends unknown[]>(...guards: Array<Check<A>>): Guard<A>;
	/** At least one guard passes, in order, stopping at the first pass. */
	function Any<A extends unknown[]>(...guards: Array<Check<A>>): Guard<A>;
	/** The constructors typed for one Signet server face. */
	function For<A extends unknown[]>(face: {
		readonly Guard: (this: void, guard: (this: void, player: Player, ...args: A) => boolean) => unknown;
	}): Kit<A>;
	/** Sets every guard's defaults; omitted keys return to their default. */
	function Configure(settings: Settings): void;
	/**
	 * Call it after you move a player on the server: every MaxSpeed judges their next
	 * claim from `position`, or without one from the position the server knows, and
	 * their character's position history restarts. A player's character, or a part of
	 * it, counts as the player. A tracked Model or BasePart restarts only its history.
	 */
	function Teleported(player: Player | Model | BasePart, position?: Vector3): void;
	/**
	 * Makes a guard forget one player: a new round, or a reward that may be claimed
	 * again. It reaches the guards inside `All`, `Any`, `Not` and `Custom`, and raises
	 * for a function this package did not make.
	 */
	function Forget<A extends unknown[]>(guard: Guard<A>, player: Player): void;
	/** Makes a guard forget every player, as `Forget` does for one. */
	function ForgetAll<A extends unknown[]>(guard: Guard<A>): void;
}

export = SignetGuards;
