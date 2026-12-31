// @rbxts/signet: the roblox-ts typings of Signet (docs/guide/roblox-ts.md).
//
// They mirror src/Types.luau with mapped and conditional types. A codec carries two
// phantom types: what a receiver gets (`Out`) and what a sender may pass (`In`,
// read-only). `Define` projects every definition onto a realm face. Tuple definitions
// take an ordinary function as their signature, so TypeScript keeps the parameter names
// as tuple labels, and every face shows them, also as `(player, ...args)` on the server.
//
// Every face member is a `this: void` property, so roblox-ts emits dot calls
// (`net.Hit.Fire(x)`). Runtime objects (Connection, Group, CancelToken, Handle) have
// methods, which compile to colon calls.

declare namespace Signet {
	//--------------------------------------------------------------------------
	// Codecs and value types
	//--------------------------------------------------------------------------

	/**
	 * A codec. `O` is the receiver's value type, `I` what a sender may pass. Never
	 * exists at runtime.
	 */
	interface Codec<O, I = O> {
		/** @hidden phantom */
		readonly __T: O;
		/** @hidden phantom */
		readonly __In: I;
	}

	/**
	 * Receiver value type of a schema (codec, struct table, `[codec]` array sugar,
	 * Instance class).
	 */
	type Infer<S> = Out<S>;
	/**
	 * Sender value type of a schema (read-only containers, optional fields may be
	 * omitted).
	 */
	type Input<S> = In<S>;

	type Out<S> = S extends Codec<infer O, unknown>
		? O
		: S extends Instance | EnumItem
			? S
			: S extends readonly [infer E]
				? Array<Out<E>>
				: S extends object
					? Optionalize<{ -readonly [K in keyof S]: Out<S[K]> }>
					: never;

	type In<S> = S extends Codec<unknown, infer I>
		? I
		: S extends Instance | EnumItem
			? S
			: S extends readonly [infer E]
				? ReadonlyArray<In<E>>
				: S extends object
					? Optionalize<{ readonly [K in keyof S]: In<S[K]> }>
					: never;

	/** `t.Optional` fields become `key?: T` rather than `key: T | undefined`. */
	type Optionalize<T> = Flatten<
		{ [K in keyof T as undefined extends T[K] ? never : K]: T[K] } & {
			[K in keyof T as undefined extends T[K] ? K : never]?: T[K];
		}
	>;
	type Flatten<T> = { [K in keyof T]: T[K] } & {};

	type VariantOut<F> = { [K in keyof F]: { Type: K; Value: Out<F[K]> } }[keyof F];
	type VariantIn<F> = { [K in keyof F]: { readonly Type: K; readonly Value: In<F[K]> } }[keyof F];

	/**
	 * The item type of a Roblox enum, e.g. `EnumItemOf<"Material">` = `Enum.Material`.
	 */
	type EnumItemOf<K extends keyof Enums> = Enums[K][Exclude<keyof Enums[K], "GetEnumItems" | "FromName" | "FromValue">];

	interface CustomCodec<T> {
		readonly Id: string;
		readonly MinSize: number;
		readonly MaxSize: number;
		readonly Write: (this: void, b: buffer, offset: number, value: T) => number;
		readonly Read: (this: void, b: buffer, offset: number, available: number) => LuaTuple<[T, number]>;
		readonly Validate?: (this: void, value: T) => boolean;
	}
	interface CFrameOptions {
		/**
		 * "Auto" (default: 1 B for axis-aligned rotations, else 7 B), "Aligned" (1 B;
		 * the sender raises on any other rotation), "Quat" (smallest-three quaternion,
		 * `Bits` per component), "Exact" (12 x f32, 48 B in all; near a rotation: each
		 * row's squared length within 0.1 of 1, each pair's dot product within 0.1 of
		 * 0, no reflection; a small scale or shear passes).
		 */
		readonly Rotation?: "Auto" | "Aligned" | "Quat" | "Exact";
		readonly Position?: Codec<number>;
		readonly Bits?: number;
	}
	interface FloatOptions {
		readonly Clamp?: boolean;
	}
	interface StringOptions {
		readonly AllowControl?: boolean;
		readonly NoRichText?: boolean;
		/**
		 * The fewest bytes (default 0), checked on both sides: `{ Min: 1 }` refuses the
		 * empty string.
		 */
		readonly Min?: number;
		/**
		 * For small messages: text of ASCII letters, digits, spaces and underscores
		 * takes a quarter fewer bytes (max at most 256).
		 */
		readonly Compact?: boolean;
	}
	/** Options of `t.Buffer`, `t.Array`, `t.Map` and `t.Set`. */
	interface LengthOptions {
		/**
		 * The fewest bytes, items, entries or keys (default 0), checked on both sides.
		 */
		readonly Min?: number;
	}
	interface RefPolicy {
		readonly Within?: Instance;
		readonly Owner?: "Self";
		readonly Bind?: boolean;
	}

	/** `Net.T` (docs alias it: `const t = Signet.T`). */
	interface Codecs {
		readonly U8: Codec<number>;
		readonly U16: Codec<number>;
		readonly U24: Codec<number>;
		readonly U32: Codec<number>;
		readonly I8: Codec<number>;
		readonly I16: Codec<number>;
		readonly I24: Codec<number>;
		readonly I32: Codec<number>;
		readonly VarUInt: Codec<number>;
		readonly VarInt: Codec<number>;
		/**
		 * A Roblox Player.UserId (64-bit; Studio's test players have -1, -2, ...):
		 * t.VarInt, 4 bytes below 134,217,728, 5 below 17,179,869,184. Not t.U32: an id
		 * above 4,294,967,295 fails its send.
		 */
		readonly UserId: Codec<number>;
		readonly F16: Codec<number>;
		readonly F24: Codec<number>;
		readonly F32: Codec<number>;
		readonly F64: Codec<number>;
		readonly Raw: { readonly F32: Codec<number>; readonly F64: Codec<number> };
		readonly Angle: Codec<number>;
		readonly Timestamp: Codec<number>;
		readonly Bool: Codec<boolean>;
		readonly None: Codec<undefined>;
		/**
		 * A UUID string in either case, with or without braces: 16 bytes. It is received
		 * as `HttpService.GenerateGUID(false)` writes one, in upper case without braces.
		 */
		readonly Uuid: Codec<string>;
		readonly Color3: Codec<Color3>;
		readonly Color3Hdr: Codec<Color3>;
		readonly UDim: Codec<UDim>;
		readonly UDim2: Codec<UDim2>;
		readonly DateTime: Codec<DateTime>;
		readonly BrickColor: Codec<BrickColor>;
		readonly NumberRange: Codec<NumberRange>;
		readonly Ray: Codec<Ray>;
		readonly Rect: Codec<Rect>;
		readonly Vector3int16: Codec<Vector3int16>;
		readonly Vector2int16: Codec<Vector2int16>;
		readonly TweenInfo: Codec<TweenInfo>;
		/**
		 * Instance classes are their own codecs: `t.Instance.BasePart` has the type
		 * `BasePart`.
		 */
		readonly Instance: { readonly [K in keyof Instances]: Instances[K] };
		readonly AnyInstance: Instance;
		readonly Player: Player;
		/** Roblox enums: `t.EnumItem.Material`. */
		readonly EnumItem: { readonly [K in Exclude<keyof Enums, "GetEnums">]: Codec<EnumItemOf<K>> };

		readonly Int: (this: void, min: number, max: number) => Codec<number>;
		readonly Float: (this: void, min: number, max: number, step?: number, options?: FloatOptions) => Codec<number>;
		readonly Clamp: (this: void, codec: Codec<number>) => Codec<number>;
		readonly String: (this: void, maxBytes?: number, options?: StringOptions) => Codec<string>;
		readonly Buffer: (this: void, maxBytes?: number, options?: LengthOptions) => Codec<buffer>;
		readonly Literal: <const V extends ReadonlyArray<string | number | boolean>>(this: void, ...values: V) => Codec<V[number]>;
		/**
		 * A string-literal union (`t.Enum("sword", "bow")`); Roblox enums are
		 * `t.EnumItem.<Name>`.
		 */
		readonly Enum: <const V extends ReadonlyArray<string>>(this: void, ...values: V) => Codec<V[number]>;
		readonly Vector3: (this: void, component?: Codec<number>) => Codec<Vector3>;
		readonly Vector2: (this: void, component?: Codec<number>) => Codec<Vector2>;
		readonly CFrame: (this: void, options?: CFrameOptions) => Codec<CFrame>;
		/**
		 * A CFrame's rotation alone, received at the origin: 7 bits per component in 3
		 * bytes (off by at most 2.2 degrees), 10 in 4 (the default: 0.27) or 15 in 6
		 * (0.009).
		 */
		readonly Rotation: (this: void, bits?: 7 | 10 | 15) => Codec<CFrame>;
		readonly NumberSequence: (this: void, maxKeypoints: number) => Codec<NumberSequence>;
		readonly ColorSequence: (this: void, maxKeypoints: number) => Codec<ColorSequence>;
		readonly Optional: <S>(this: void, schema: S) => Codec<Out<S> | undefined, In<S> | undefined>;
		readonly Array: <S>(this: void, item: S, maxLength?: number, options?: LengthOptions) => Codec<Array<Out<S>>, ReadonlyArray<In<S>>>;
		readonly Map: <K, V>(
			this: void,
			key: K,
			value: V,
			maxLength?: number,
			options?: LengthOptions,
		) => Codec<Map<Out<K>, Out<V>>, ReadonlyMap<In<K>, In<V>>>;
		readonly Set: <K>(this: void, key: K, maxLength?: number, options?: LengthOptions) => Codec<Set<Out<K>>, ReadonlySet<In<K>>>;
		readonly Struct: <F extends object>(this: void, fields: F) => Codec<Out<F>, In<F>>;
		readonly Variant: <F extends object>(this: void, cases: F) => Codec<VariantOut<F>, VariantIn<F>>;
		readonly Either: <A, B>(this: void, a: A, b: B) => Codec<Out<A> | Out<B>, In<A> | In<B>>;
		readonly Result: <V, E>(
			this: void,
			ok: V,
			err: E,
		) => Codec<
			{ Ok: true; Value: Out<V> } | { Ok: false; Error: Out<E> },
			{ readonly Ok: true; readonly Value: In<V> } | { readonly Ok: false; readonly Error: In<E> }
		>;
		readonly Unknown: (this: void, maxBytes?: number) => Codec<unknown>;
		readonly Custom: <T>(this: void, spec: CustomCodec<T>) => Codec<T>;
		readonly Wrap: <S, T>(
			this: void,
			inner: S,
			toWire: (this: void, value: T) => In<S>,
			fromWire: (this: void, wire: Out<S>) => T,
		) => Codec<T>;
		/**
		 * `inner` whose values must also pass `check` (a pure function of the value),
		 * on both sides; `what` names them in errors.
		 */
		readonly Refine: <S>(this: void, inner: S, check: (this: void, value: Out<S>) => boolean, what?: string) => S;
		readonly Ref: <C extends Instance>(this: void, instanceClass: C, policy?: RefPolicy) => C;
		readonly Handle: <C extends Instance>(this: void, instanceClass: C) => Codec<Handle<C>, C | InstanceHandle | Handle<C>>;
		/**
		 * An 8-byte token only `Net.Server.Issue` creates; the server redeems it before
		 * handlers run.
		 */
		readonly Ticket: (this: void, scope: string) => Codec<Ticket>;
	}

	//--------------------------------------------------------------------------
	// Runtime objects (colon calls)
	//--------------------------------------------------------------------------

	interface Connection {
		readonly Connected: boolean;
		Disconnect(): void;
		Destroy(): void;
	}
	interface Group {
		readonly Name: string;
		Add(player: Player): void;
		Remove(player: Player): void;
		Has(player: Player): boolean;
		Players(): Array<Player>;
		/** How many members it has. */
		Count(): number;
		/** Calls back when a player joins the group. */
		OnAdded(callback: (this: void, player: Player) => void): Connection;
		/**
		 * Calls back when a player leaves the group (Remove, Clear, Destroy, or leaving
		 * the game).
		 */
		OnRemoved(callback: (this: void, player: Player) => void): Connection;
		Clear(): void;
		Destroy(): void;
	}
	interface CancelToken {
		readonly Cancelled: boolean;
		Cancel(): void;
	}
	interface Handle<T> {
		Get(): T | undefined;
		Wait(timeout?: number): T | undefined;
	}
	/**
	 * A server-issued one-time token (`t.Ticket(scope)`, 8 bytes): opaque, created only
	 * by `Net.Server.Issue`, owned by one player and scope. The server redeems it
	 * before middleware, guards and handlers and drops records whose tickets do not
	 * redeem. `D` is its server-side data (`Net.Server.TicketData`).
	 */
	interface Ticket<D = unknown> {
		/** @hidden phantom */
		readonly __Ticket: "Ticket";
		/** @hidden phantom */
		readonly __Data: D;
	}
	interface TicketOptions {
		/** Seconds until it can no longer be redeemed; default 60. */
		readonly Expires?: number;
		/** Redemptions allowed; default 1 (`math.huge`: until it expires). */
		readonly Uses?: number;
	}

	//--------------------------------------------------------------------------
	// Guards, calls
	//--------------------------------------------------------------------------

	interface GuardContext {
		readonly Event: string;
		readonly Now: number;
		readonly LastAccepted: number;
	}
	/**
	 * What a guard returns: whether it accepts, or `$tuple(false, "stunned")` to refuse
	 * with a text. The text is the reason of the violation (`Violation.Reason`) and never
	 * goes to the client. roblox-ts compiles `$tuple` only right behind `return`, so use
	 * an `if` instead of `a ? b : c`.
	 */
	type GuardAnswer = boolean | LuaTuple<[boolean, (string | undefined)?]>;
	/**
	 * Returns true to accept the record. Must not yield: a yield is the guard's error,
	 * raised at the yield; the record is refused and the error logged.
	 */
	type Guard<O> = (this: void, player: Player, data: O, context: GuardContext) => GuardAnswer;
	interface InvokeOptions {
		readonly Timeout?: number;
		readonly Cancel?: CancelToken;
		readonly Key?: string;
	}
	interface CallContext {
		readonly Deadline: number;
		readonly Cancelled: boolean;
		/**
		 * The `InvokeOptions.Key` of an `Idempotent` call: save it with a purchase. The
		 * client chose it.
		 */
		readonly Key?: string;
	}
	type CallError =
		| "Timeout"
		| "RateLimited"
		| "Busy"
		| "Rejected"
		| "NoHandler"
		| "HandlerError"
		| "Disconnected"
		| "BadResponse"
		| "Cancelled";
	type CallResult<R> = { readonly Ok: true; readonly Value: R } | { readonly Ok: false; readonly Error: CallError };
	/**
	 * What `Signet.Decode` returns: the value, or why the bytes do not decode as the
	 * schema.
	 */
	type DecodeResult<T> = { readonly Ok: true; readonly Value: T } | { readonly Ok: false; readonly Error: string };
	interface CallFailure {
		readonly Error: CallError;
		readonly Call: string;
		readonly Detail?: string;
	}
	/**
	 * A handler may end without `return` when the response admits `undefined` (t.None /
	 * t.Optional).
	 */
	type HandlerReturn<RI> = undefined extends RI ? RI | void : RI;
	/**
	 * A t.None request reaches the handler as `undefined`; the call context is always
	 * the last argument.
	 */
	type ServerHandler<QO, RI> = (this: void, player: Player, request: QO, call: CallContext) => HandlerReturn<RI>;
	type ClientHandler<QO, RI> = (this: void, request: QO, call: CallContext) => HandlerReturn<RI>;
	/**
	 * A payload a sender may omit when it admits `undefined` (t.None, t.Optional):
	 * `Ready.Fire()`.
	 */
	type Data<I> = undefined extends I ? [data?: I] : [data: I];
	type Request<QI> = undefined extends QI ? [request?: QI, options?: InvokeOptions] : [request: QI, options?: InvokeOptions];

	//--------------------------------------------------------------------------
	// Faces: struct / single payloads
	//--------------------------------------------------------------------------

	interface ServerListener<O> {
		readonly On: (this: void, callback: (this: void, player: Player, data: O) => void) => Connection;
		readonly Once: (this: void, callback: (this: void, player: Player, data: O) => void) => Connection;
		readonly Wait: (this: void) => LuaTuple<[Player, O]>;
		readonly Guard: (this: void, guard: Guard<O>) => Connection;
	}
	interface ClientFirer<I> {
		readonly Fire: (this: void, ...data: Data<I>) => void;
	}
	interface ServerFirer<I> {
		readonly Fire: (this: void, player: Player, ...data: Data<I>) => void;
		readonly FireAll: (this: void, ...data: Data<I>) => void;
		/**
		 * `FireAll` for each value of a list, in order: a snapshot of keyed Latest
		 * entities in one call.
		 */
		readonly FireAllEach: (this: void, values: ReadonlyArray<I>) => void;
		readonly FireList: (this: void, players: ReadonlyArray<Player>, ...data: Data<I>) => void;
		readonly FireExcept: (this: void, except: Player | ReadonlyArray<Player>, ...data: Data<I>) => void;
		readonly FireFilter: (this: void, predicate: (this: void, player: Player) => boolean, ...data: Data<I>) => void;
		readonly FireGroup: (this: void, group: Group, ...data: Data<I>) => void;
	}
	interface ClientListener<O> {
		readonly On: (this: void, callback: (this: void, data: O) => void) => Connection;
		readonly Once: (this: void, callback: (this: void, data: O) => void) => Connection;
		readonly Wait: (this: void) => O;
	}
	interface ServerDuplex<I, O> extends ServerFirer<I>, ServerListener<O> {}
	interface ClientDuplex<I, O> extends ClientFirer<I>, ClientListener<O> {}
	interface ServerResponder<QO, RI> {
		/**
		 * Sets the handler (one per call; disconnect it to set another): `(player,
		 * request, call)`, the request `undefined` for t.None.
		 */
		readonly Handle: (this: void, handler: ServerHandler<QO, RI>) => Connection;
		readonly Guard: (this: void, guard: Guard<QO>) => Connection;
	}
	interface ClientRequester<QI, RO> {
		/** Yields. Raises a CallFailure on a transport failure (Timeout, Busy, ...). */
		readonly Invoke: (this: void, ...request: Request<QI>) => RO;
		/** Yields. Transport failures come back as data. */
		readonly Try: (this: void, ...request: Request<QI>) => CallResult<RO>;
	}
	interface ServerRequester<QI, RO> {
		readonly Invoke: (this: void, player: Player, ...request: Request<QI>) => RO;
		readonly Try: (this: void, player: Player, ...request: Request<QI>) => CallResult<RO>;
	}
	interface ClientResponder<QO, RI> {
		/**
		 * Sets the handler (one per call): `(request, call)`, the request `undefined`
		 * for t.None.
		 */
		readonly Handle: (this: void, handler: ClientHandler<QO, RI>) => Connection;
	}
	interface ServerValue<I, O> {
		readonly Set: (this: void, value: I) => void;
		/**
		 * A `Delta = true` map only: sets the entries of `changes` and removes the keys
		 * listed in `removed`.
		 */
		readonly Patch: I extends ReadonlyMap<infer K, unknown>
			? (this: void, changes: I, removed?: ReadonlyArray<K>) => void
			: never;
		readonly SetFor: (this: void, player: Player, value: I) => void;
		/**
		 * `Patch` on that player's override, made from the value it sees now if it has
		 * none.
		 */
		readonly PatchFor: I extends ReadonlyMap<infer K, unknown>
			? (this: void, player: Player, changes: I, removed?: ReadonlyArray<K>) => void
			: never;
		readonly ClearFor: (this: void, player: Player) => void;
		readonly SetForGroup: (this: void, group: Group, value: I) => void;
		/**
		 * `Patch` on the group's override, made from everyone's value if it has none.
		 */
		readonly PatchForGroup: I extends ReadonlyMap<infer K, unknown>
			? (this: void, group: Group, changes: I, removed?: ReadonlyArray<K>) => void
			: never;
		readonly ClearForGroup: (this: void, group: Group) => void;
		readonly Get: (this: void) => O;
		readonly GetFor: (this: void, player: Player) => O;
	}
	interface ClientValue<O> {
		readonly Get: (this: void) => O;
		/**
		 * Called now with the current value, then on every change with the value it
		 * replaced (`previous`, undefined on the first call). A change's call that
		 * yields goes on in a thread of its own; the other observers get the value at
		 * once. `changed` lists the keys a `Delta` map's update inserted, changed or
		 * removed, and is undefined when the whole map came (the first call, a
		 * keyframe) and for every other value.
		 */
		readonly Observe: (
			this: void,
			callback: (
				this: void,
				value: O,
				previous: O | undefined,
				changed: (O extends ReadonlyMap<infer K, unknown> ? ReadonlyArray<K> : never) | undefined,
			) => void,
		) => Connection;
	}

	//--------------------------------------------------------------------------
	// Faces: tuple form. A is a labeled tuple taken from the signature's parameters.
	//--------------------------------------------------------------------------

	type ReadonlyArgs<A extends unknown[]> = { readonly [K in keyof A]: A[K] };

	interface ServerListenerArgs<A extends unknown[]> {
		readonly On: (this: void, callback: (this: void, player: Player, ...args: A) => void) => Connection;
		readonly Once: (this: void, callback: (this: void, player: Player, ...args: A) => void) => Connection;
		readonly Wait: (this: void) => LuaTuple<[Player, ...A]>;
		/**
		 * Tuple guards receive no context argument (use a struct payload for
		 * `LastAccepted`).
		 */
		readonly Guard: (this: void, guard: (this: void, player: Player, ...args: A) => GuardAnswer) => Connection;
	}
	interface ClientFirerArgs<A extends unknown[]> {
		readonly Fire: (this: void, ...args: ReadonlyArgs<A>) => void;
	}
	interface ServerFirerArgs<A extends unknown[]> {
		readonly Fire: (this: void, player: Player, ...args: ReadonlyArgs<A>) => void;
		readonly FireAll: (this: void, ...args: ReadonlyArgs<A>) => void;
		readonly FireList: (this: void, players: ReadonlyArray<Player>, ...args: ReadonlyArgs<A>) => void;
		readonly FireExcept: (this: void, except: Player | ReadonlyArray<Player>, ...args: ReadonlyArgs<A>) => void;
		readonly FireFilter: (this: void, predicate: (this: void, player: Player) => boolean, ...args: ReadonlyArgs<A>) => void;
		readonly FireGroup: (this: void, group: Group, ...args: ReadonlyArgs<A>) => void;
	}
	interface ClientListenerArgs<A extends unknown[]> {
		readonly On: (this: void, callback: (this: void, ...args: A) => void) => Connection;
		readonly Once: (this: void, callback: (this: void, ...args: A) => void) => Connection;
		readonly Wait: (this: void) => LuaTuple<A>;
	}
	interface ServerResponderArgs<A extends unknown[], RI> {
		readonly Handle: (this: void, handler: (this: void, player: Player, ...args: A) => HandlerReturn<RI>) => Connection;
		readonly Guard: (this: void, guard: (this: void, player: Player, ...args: A) => GuardAnswer) => Connection;
	}
	interface ClientRequesterArgs<A extends unknown[], RO> {
		readonly Invoke: (this: void, ...args: ReadonlyArgs<A>) => RO;
		readonly Try: (this: void, ...args: ReadonlyArgs<A>) => CallResult<RO>;
	}

	/**
	 * One codec per signature parameter: a codec of that type, or the Instance class /
	 * enum itself.
	 */
	type ArgCodecs<A extends unknown[]> = {
		[K in keyof A]: Codec<A[K], unknown> | Extract<A[K], Instance | EnumItem>;
	};

	//--------------------------------------------------------------------------
	// Definitions and bundles
	//--------------------------------------------------------------------------

	interface Definition<S, C> {
		/** @hidden phantom */
		readonly __server: S;
		/** @hidden phantom */
		readonly __client: C;
	}
	type Side<D, K extends "__server" | "__client"> =
		D extends Definition<infer S, infer C> ? (K extends "__server" ? S : C) : { readonly [P in keyof D]: Side<D[P], K> };
	interface Bundle<D> {
		/** The server face; reading it on a client throws the realm error. */
		readonly Server: Side<D, "__server">;
		/** The client face; reading it on the server throws the realm error. */
		readonly Client: Side<D, "__client">;
	}

	//--------------------------------------------------------------------------
	// Options
	//--------------------------------------------------------------------------

	interface RateLimit {
		readonly PerSecond: number;
		readonly Burst?: number;
	}
	/**
	 * Handler CPU seconds per player: PerSecond sustained, Burst (default 25 x
	 * PerSecond) at once.
	 */
	interface CpuBudget {
		readonly PerSecond: number;
		readonly Burst?: number;
	}
	type RatePreset = "Default" | "Input" | "Action" | "Economy" | "Chat" | "Upload" | "Rpc";
	type Delivery = "Reliable" | "Unreliable" | "Latest" | "Unordered";
	type Priority = "High" | "Normal" | "Low" | "Bulk";
	interface EventOptions {
		readonly Delivery?: Delivery;
		readonly LatestKey?: string;
		/**
		 * Server-sent "Latest" only: seconds (0.1 to 3600) after which a key that has
		 * not gone out is sent again; a byte-identical refire within it is not sent.
		 */
		readonly Refresh?: number;
		readonly Priority?: Priority;
		readonly RateLimit?: RateLimit | RatePreset;
		readonly Cost?: number;
		readonly QueueBeforeReady?: boolean;
		readonly Hot?: boolean;
		readonly Broadcast?: "Auto" | "Always" | "Never";
		readonly Chunk?: boolean;
		readonly OnInvalid?: "Error" | "Drop";
		readonly AllowUnknown?: boolean;
		readonly AllowCustom?: boolean;
		/**
		 * Client-sent events: their own per-player handler budget (else
		 * Server.HandlerCpu).
		 */
		readonly HandlerCpu?: CpuBudget;
		/**
		 * Client-sent events: "Handler" says the listener checks what the client sends,
		 * "Middleware" that an inbound Net.Use hook does; either clears the event's
		 * NoGuard finding in Net.Debug.Audit. It enforces nothing and is not part of
		 * the define hash.
		 */
		readonly Validated?: "Handler" | "Middleware";
	}
	interface CallOptions {
		readonly Timeout?: number;
		/** Net.Call only: admission limits for client-initiated requests. */
		readonly RateLimit?: RateLimit | RatePreset;
		readonly InFlight?: number;
		readonly Idempotent?: boolean;
		readonly CancelOnTimeout?: boolean;
		/** Net.Call only: request admission cost. */
		readonly Cost?: number;
		/** Opt in for C2S requests (Call) or responses (CallClient). */
		readonly AllowUnknown?: boolean;
		readonly AllowCustom?: boolean;
		/**
		 * Net.Call only: its own per-player handler budget (else Server.HandlerCpu).
		 */
		readonly HandlerCpu?: CpuBudget;
		/**
		 * Net.Call only: "Handler" says the handler checks the request, "Middleware"
		 * that an inbound Net.Use hook does; either clears the call's NoGuard finding
		 * in Net.Debug.Audit. It enforces nothing and is not part of the define hash.
		 */
		readonly Validated?: "Handler" | "Middleware";
	}
	interface ValueOptions<V = unknown> {
		readonly Default?: V;
		readonly OnInvalid?: "Error" | "Drop";
		/**
		 * Send only what changed: after a keyframe, each update carries the changed
		 * top-level fields (of the struct, or of each array element or map entry) as
		 * lossless deltas against the version the client holds; a map (`t.Map(K,
		 * struct)`) also sends its inserted and removed keys. For a struct, array or
		 * map value without Instance references or `t.Unknown`, map keys being numbers,
		 * strings, enums or Bools; part of the define hash. The client's value is
		 * read-only, and an element that did not change is the same table as before.
		 */
		readonly Delta?: boolean;
	}
	interface DefineOptions {
		readonly Audience?: "Everyone" | "Granted";
		readonly Lazy?: boolean;
		/**
		 * A generated `<Define>.types` module (signet types --luau); a stale one warns
		 * TYPES_STALE in Studio.
		 */
		readonly Types?: { readonly DefineHash: string };
	}
	interface IterOptions {
		readonly Max?: number;
	}
	interface OnLogOptions {
		/**
		 * While this sink is connected, Signet's own output (its warn lines, and print
		 * in Studio) is off: the sink owns every record.
		 */
		readonly Replace?: boolean;
	}

	//--------------------------------------------------------------------------
	// Lifecycle, violations, stats, logs
	//--------------------------------------------------------------------------

	type Realm = "Server" | "Client";
	type Severity = "Info" | "Low" | "High" | "Critical";
	type ViolationKind =
		| "Hello"
		| "PreHandshake"
		| "Oversize"
		| "FrameRate"
		| "HandshakeBudget"
		| "EventRate"
		| "RpcDuplicate"
		| "RpcRate"
		| "InstancePolicy"
		| "DecodeBudget"
		| "RefMismatch"
		| "Guard"
		| "Shape"
		| "Short"
		| "Replay"
		| "Mac"
		| "BadKey"
		| "DecoyKey"
		| "Decoy"
		| "NoConfirm"
		| "Malformed"
		| "UnknownId"
		| "Direction"
		| "Channel"
		| "TooManyEvents"
		| "Frag"
		| "BadControl"
		| "NonFinite"
		| "Range"
		| "String"
		| "InstanceType"
		| "Tripwire"
		| "Game"
		| "Ticket"
		| "TicketReused"
		| "RateBypass"
		| "SeqGap"
		| "HandlerCpu";
	interface Violation {
		readonly Kind: ViolationKind;
		readonly Severity: Severity;
		readonly Event?: string;
		readonly Count: number;
		readonly Score: number;
		readonly Quarantined: boolean;
		/**
		 * For Kind "Game": the reason given to `Net.Server.Flag`. For "Guard": the text
		 * the guard returned with its refusal, if any. For a "Malformed" frame whose
		 * `t.Custom` Read threw: that error. The last two are cut at 200 bytes.
		 */
		readonly Reason?: string;
	}
	interface ReadyInfo {
		readonly StartupDropped: number;
		readonly Rekeyed: boolean;
		readonly InboundLost: number;
		readonly HandshakeSeconds: number;
	}
	interface ClientReadyInfo {
		readonly Rekeyed: boolean;
		readonly HandshakeSeconds: number;
	}
	type HandshakeFailure = "Version" | "Schema" | "HelloTimeout" | "ConfirmTimeout" | "Crypto";
	type RejectReason = "Version" | "Closing" | "Crypto";
	type WaitReadyFailure = "Version" | "Closing" | "Timeout" | "Crypto";
	interface PlayerQueues {
		readonly Startup: number;
		readonly Hold: number;
		readonly PreListener: number;
		readonly Iter: number;
		readonly BacklogBytes: number;
		readonly InboundBacklog: number;
	}
	interface PlayerStats {
		readonly BytesInPerSecond: number;
		readonly BytesOutPerSecond: number;
		readonly Score: number;
		readonly Strikes: { readonly [K in ViolationKind]?: number };
		readonly Quarantined: boolean;
		readonly Queues: PlayerQueues;
		readonly MemoryBytes: number;
		readonly RpcInFlight: number;
		readonly Zombies: number;
		readonly SuspendedListeners: number;
		readonly Rekeys: number;
		readonly InboundLost: number;
		readonly StartupDroppedByDefinition: { readonly [definition: string]: number };
		/**
		 * Where their session stands: "Joining" (no Hello accepted yet), "Confirming"
		 * (the Welcome sent, not yet confirmed), "Ready", "Quarantined", or "None" (no
		 * session).
		 */
		readonly Session: "Joining" | "Confirming" | "Ready" | "Quarantined" | "None";
		/** Hellos their client has sent. */
		readonly Hellos: number;
		/**
		 * Why their last refused Hello was refused ("Version", "Cooldown", "Crypto,
		 * Blake3", ...).
		 */
		readonly LastRefusal?: string;
	}
	interface DroppedStats {
		readonly Rate: number;
		readonly Invalid: number;
		readonly Guard: number;
		readonly Shed: number;
		readonly Late: number;
		readonly InstanceMissing: number;
		readonly InstanceGone: number;
		readonly RefMismatch: number;
		readonly EnumSkew: number;
		readonly PreListener: number;
		readonly Iter: number;
		readonly Held: number;
		readonly HoldExpired: number;
		/**
		 * A define that player is not granted (Audience "Granted": never granted, or
		 * revoked).
		 */
		readonly NotGranted: number;
		readonly Suspended: number;
		readonly Startup: number;
		/** A `t.Ticket` that did not redeem (forged, used up, expired or voided). */
		readonly Ticket: number;
	}
	interface RpcStats {
		readonly Ok: number;
		readonly Err: number;
		readonly Timeout: number;
		readonly Busy: number;
		readonly Rejected: number;
		readonly NoHandler: number;
		readonly Disconnected: number;
	}
	interface DefinitionStats {
		/**
		 * Records accepted for sending (encoded and queued; a refused send is not
		 * counted). One dropped later on its way out (HoldExpired, LowShed,
		 * BacklogDesync, ...) stays in Sent and is also counted in Dropped.
		 */
		readonly Sent: number;
		readonly Received: number;
		/** With the values of a call's answers, as BytesIn. */
		readonly BytesOut: number;
		readonly BytesIn: number;
		readonly Dropped: DroppedStats;
		/** The same drops by their exact reason, as Net.Debug.Why names them. */
		readonly DroppedByReason: { readonly [reason: string]: number };
		readonly Rpc: RpcStats;
	}
	interface FrameStats {
		readonly FlushP50: number;
		readonly FlushP95: number;
		readonly FlushP99: number;
		readonly DecodeP50: number;
		readonly DecodeP95: number;
		readonly GcP99: number;
	}
	interface LaneStats {
		readonly FramesIn: number;
		readonly FramesOut: number;
		readonly BytesIn: number;
		readonly BytesOut: number;
	}
	/**
	 * One counter per lane: H handshake, R reliable, B broadcast, U unreliable, V
	 * unreliable broadcast.
	 */
	interface LaneCounts {
		readonly H: number;
		readonly R: number;
		readonly B: number;
		readonly U: number;
		readonly V: number;
	}
	interface DecodeFailureCounts {
		readonly Structural: number;
		readonly Budget: number;
		readonly Value: number;
		readonly Race: number;
		readonly Policy: number;
	}
	/** `t.Ticket` outcomes. */
	interface TicketCounts {
		readonly Issued: number;
		readonly Redeemed: number;
		readonly Invalid: number;
		readonly Reused: number;
		readonly Expired: number;
		readonly Evicted: number;
	}
	/** Info suspicion signals raised. */
	interface SignalCounts {
		readonly RateBypass: number;
		readonly SeqGap: number;
		readonly HandlerCpu: number;
	}
	/**
	 * The server-wide breaker (Server.ShieldCpu): times it engaged, frames deferred,
	 * datagrams shed.
	 */
	interface ShieldCounts {
		readonly Engaged: number;
		readonly Deferred: number;
		readonly Shed: number;
	}
	/**
	 * Re-handshakes a client asked for when a server-to-client reliable lane stopped
	 * opening: `Sent` on the client, `Honoured` (free, at most one per player per 60 s
	 * with the server's own REHELLOs) and `Throttled` on the server.
	 */
	interface ResyncCounts {
		readonly Sent: number;
		readonly Honoured: number;
		readonly Throttled: number;
	}
	/**
	 * Security counters of a runtime (`NetStats.Security`), totals since it started.
	 */
	interface SecurityStats {
		readonly FramesIn: number;
		readonly GateDrops: LaneCounts;
		readonly InboundDeferred: number;
		readonly InboundLost: number;
		readonly Replays: number;
		readonly MacFailures: LaneCounts;
		readonly DecodeFailures: DecodeFailureCounts;
		readonly Quarantines: number;
		readonly X25519Ops: number;
		readonly HelloShed: number;
		readonly HelloCooldown: number;
		/** Players with no accepted Hello HelloTimeout seconds after joining. */
		readonly HelloTimeouts: number;
		/** Those of them that became ready afterwards (a slow load, not a failure). */
		readonly HelloLate: number;
		/**
		 * Players who did not confirm the Welcome ConfirmTimeout seconds after it was
		 * sent.
		 */
		readonly ConfirmTimeouts: number;
		readonly WelcomeResent: number;
		readonly StartupOverflow: number;
		readonly HoldOverflow: number;
		readonly HoldExpired: number;
		readonly PreReadyDrops: number;
		readonly StaleEpoch: number;
		readonly RehandshakeDropped: number;
		readonly RpcBusy: number;
		readonly RpcTimeouts: number;
		readonly RpcRejected: number;
		readonly LowShed: number;
		readonly DgramShed: number;
		readonly BcastShed: number;
		readonly FragAbandoned: number;
		readonly MemoryCeilingHits: number;
		/** Failed client crypto self-tests (or missing required Blake3 support). */
		readonly CryptoSelfTestFailed: number;
		/** Client: the MAC kernel was switched after a canary or Welcome check. */
		readonly MacKernelSwitch: number;
		/** Client frames whose tag verified under the decoy key (struck DecoyKey). */
		readonly DecoyKeys: number;
		/** Client records of a decoy member (struck Decoy). */
		readonly Decoys: number;
		readonly Tickets: TicketCounts;
		readonly Signals: SignalCounts;
		readonly Shield: ShieldCounts;
		readonly Resync: ResyncCounts;
	}
	/**
	 * What a client's `ClientFlush = "Phase"` decided, totals since the runtime
	 * started. They count while the server has told the client that it may ask: from
	 * its first word after the handshake, and again from the first after each re-key.
	 * Each such Heartbeat counts once, by its decision, in Idle, Wait, Flush, Late,
	 * Probe, Second, Sparse, Stale or Slow; a decision to send can end with no frame
	 * sent, or several.
	 */
	interface PhaseStats {
		readonly Idle: number;
		readonly Wait: number;
		readonly Flush: number;
		readonly Late: number;
		readonly Probe: number;
		readonly Second: number;
		readonly Sparse: number;
		readonly Stale: number;
		readonly Slow: number;
		readonly Asks: number;
		readonly Answers: number;
		readonly Misses: number;
		/**
		 * The estimate's lead: how long before the server's receive step a flush aims
		 * to leave, in ms; undefined until the first sample since the last re-key.
		 */
		readonly AimMs?: number;
		/**
		 * The lead at or under which, by the estimate, a frame misses that step, in ms
		 * (it can be negative); undefined with AimMs.
		 */
		readonly LoMs?: number;
	}
	interface NetStats {
		readonly Realm: Realm;
		/**
		 * The MAC suite of this runtime's signed frames: "Blake3" (the hybrid suite),
		 * "Blake3All" (Profile.Mac "Blake3": every frame), "Poly1305" (every frame),
		 * "None" (Mode Off). A server reads "Poly1305" until it starts, a client "None"
		 * until its handshake; with ServerToClient "Unsigned" (the default) only
		 * client-to-server frames are signed.
		 */
		readonly Kernel: "Blake3" | "Blake3All" | "Poly1305" | "None";
		readonly Definitions: { readonly [definition: string]: DefinitionStats };
		readonly Frames: FrameStats;
		readonly Security: SecurityStats;
		readonly Lanes: { readonly [lane: string]: LaneStats };
		/**
		 * What the client's phase flush decided (`Server.ClientFlush`); undefined on
		 * the server.
		 */
		readonly Phase?: PhaseStats;
	}
	interface UseContext {
		readonly Event: string;
		readonly Direction: "In" | "Out";
		readonly Player?: Player;
		readonly Bytes: number;
	}
	/**
	 * Observe-and-veto hooks for events, and for the call requests a side receives;
	 * they do not see Value updates, the calls a side makes or answers. Return false to
	 * veto; any other result (or none) lets the record through. A hook must not yield:
	 * in an inbound hook a yield is its error, raised at the yield and logged, and the
	 * record goes on.
	 */
	interface Middleware {
		readonly Name: string;
		readonly Inbound?: (this: void, context: UseContext, data: unknown) => boolean | void;
		readonly Outbound?: (this: void, context: UseContext, data: unknown) => boolean | void;
	}
	type LogLevel = "Info" | "Warn" | "Error";
	type LogCode =
		| "SANDBOXED_REMOTE"
		| "SECOND_COPY"
		| "ACTOR_BRIDGE_MISSING"
		| "ACTOR_BRIDGE_REFUSED"
		| "ACTOR_BRIDGE_HOOKS"
		| "NO_BOOT"
		| "OWNER_DESTROYED"
		| "INCOMPLETE_REPLICATION"
		| "HANDSHAKE_TIMEOUT"
		| "SCHEMA_MISMATCH"
		| "DEFINE_NOT_REGISTERED"
		| "DEFINE_NOT_REQUIRED_BY_CLIENT"
		| "DEFINE_AUDIENCE_UNKNOWN"
		| "DEFINE_BUDGET"
		| "DEFINE_DEFAULT_MAX"
		| "DEFINE_ADVISORY"
		| "RATE_DROPPED_LOCAL"
		| "SEND_INVALID"
		| "HOT_POOL_EXHAUSTED"
		| "BACKLOG"
		| "BROADCAST_OVER_BUDGET"
		| "FANOUT_USE_FIREALL"
		| "FIREALL_UNICAST_RATE"
		| "INBOUND_OVERFLOW"
		| "FLUSH_ERROR"
		| "NATIVE_UNAVAILABLE"
		| "OFF_MODE_PUBLISHED"
		| "LISTENER_ERROR"
		| "HANDLER_ERROR"
		| "GUARD_NOT_BOOLEAN"
		| "STARTUP_OVERFLOW"
		| "PRELISTENER_OVERFLOW"
		| "RESIMULATION_DROP"
		| "TYPES_STALE"
		| "DEBUG_HOOK_ERROR"
		| "VIOLATION"
		| "CRYPTO_UNAVAILABLE"
		| "BLAKE3_UNAVAILABLE"
		| "TICKET_CAP"
		| "TICKET_FOREIGN"
		| "SHIELD_ON"
		| "SHIELD_OFF"
		| "HANDLER_CPU"
		| "ATTACK_SURFACE"
		| "LISTENERS_PILE_UP";
	interface LogRecord {
		readonly Code: LogCode;
		readonly Level: LogLevel;
		readonly Message: string;
		readonly Event?: string;
		readonly Player?: Player;
		readonly Realm?: Realm;
		readonly At: number;
	}

	//--------------------------------------------------------------------------
	// Configuration: ServerScriptService.SignetConfig returns one of these
	//--------------------------------------------------------------------------

	/**
	 * "Integrity" (default): every client-to-server frame signed (sequence number +
	 * MAC), and every server-to-client frame too under ServerToClient = "Signed".
	 * "Off": plain frames, benchmarks only.
	 */
	type SecurityMode = "Integrity" | "Off";
	interface Limits {
		readonly RelFps?: number;
		readonly RelFpsBurst?: number;
		readonly RelBps?: number;
		readonly RelBpsBurst?: number;
		readonly UnrelFps?: number;
		readonly UnrelFpsBurst?: number;
		readonly UnrelBps?: number;
		readonly UnrelBpsBurst?: number;
		readonly MaxRelFrame?: number;
		readonly MaxUnrel?: number;
		/**
		 * Records in one client frame (1 to 256, default 256): events, calls, replies,
		 * cancels, fragments; more is structural.
		 */
		readonly EventsPerFrame?: number;
		readonly EventsPerSecond?: number;
		readonly EventsBurst?: number;
		readonly HeapPerSecond?: number;
		readonly HeapBurst?: number;
		readonly RpcInFlightTotal?: number;
		readonly FlushHz?: number;
	}
	interface Config {
		readonly Profile?: {
			readonly Mode?: SecurityMode;
			readonly TagBytes?: number;
			readonly SaltIds?: boolean;
			/**
			 * "Hybrid" (default): Blake3 tags on the broadcast lanes and large frames,
			 * Poly1305 elsewhere. "Poly1305": every frame. "Blake3": Blake3 tags on
			 * every frame (cheaper for interpreted clients, a little dearer for the
			 * server).
			 */
			readonly Mac?: "Hybrid" | "Poly1305" | "Blake3";
			/**
			 * A published server refuses Mode "Off" unless this is true (unsigned
			 * frames on purpose).
			 */
			readonly AllowOffLive?: boolean;
			/**
			 * "Unsigned" (default) | "Signed": in Integrity, "Unsigned" sends
			 * server-to-client frames without a tag; client-to-server frames are signed
			 * either way. "Signed" tags them too, so generic tools cannot inject fake
			 * server events into the player's own client.
			 */
			readonly ServerToClient?: "Signed" | "Unsigned";
		};
		readonly Server?: {
			readonly Policy?: "Report" | "Quarantine" | "Kick";
			readonly KickMessage?: string;
			readonly GuardStrike?: "None" | "Low";
			readonly Limits?: Limits;
			readonly OutboundBytesPerSecond?: number;
			readonly OutboundBurst?: number;
			readonly BacklogSoft?: number;
			readonly BacklogHard?: number;
			readonly MemoryCeiling?: number;
			readonly LowMaxAge?: number;
			readonly HelloTimeout?: number;
			readonly ConfirmTimeout?: number;
			readonly KickOnTimeout?: boolean;
			readonly RotateEvery?: number;
			readonly PlayerPosition?: (this: void, player: Player) => Vector3 | undefined;
			readonly MaxRewind?: number;
			/** Live; per player, default 2 ms per second, burst 50 ms. */
			readonly HandlerCpu?: CpuBudget;
			/**
			 * Live; inbound seconds per Heartbeat for every player together (default
			 * 0.008).
			 */
			readonly ShieldCpu?: number;
			/**
			 * When a client's steady stream flushes: "Phase" (default; FlushHz 60,
			 * clients averaging about 66 FPS and up) once per server frame, on its last
			 * Heartbeat predicted to still reach it; "Timer" on a timer of FlushHz
			 * flushes a second, wherever in the server's frame that falls.
			 */
			readonly ClientFlush?: "Timer" | "Phase";
		};
		readonly Client?: {
			/**
			 * Default: X25519, or ServerRandom on a device too slow for it (a projected
			 * keygen over 2 s) or whose self-test or handshake finds it, the MAC or the
			 * cipher broken. ServerRandom sends the shared secret in the clear inside
			 * the Welcome: it stops only tools that cannot read remote traffic.
			 */
			readonly KeyExchange?: "X25519" | "ServerRandom";
		};
		readonly Debug?: { readonly ProfileDetail?: boolean; readonly SizeTable?: boolean };
	}

	//--------------------------------------------------------------------------
	// Realm lifecycle API
	//--------------------------------------------------------------------------

	interface ServerApi {
		readonly OnReady: (this: void, callback: (this: void, player: Player, info: ReadyInfo) => void) => Connection;
		readonly IsReady: (this: void, player: Player) => boolean;
		readonly WaitReady: (this: void, player: Player, timeout?: number) => boolean;
		/**
		 * detail: the define for "Schema", what failed for "Crypto", and for
		 * "HelloTimeout" "NoHello" or why the last Hello was refused.
		 */
		readonly OnHandshakeFailed: (
			this: void,
			callback: (this: void, player: Player, reason: HandshakeFailure, detail?: string) => void,
		) => Connection;
		/**
		 * Every violation report (throttled). A handler that yields goes on in a thread
		 * of its own: the receive that struck finishes without waiting for it, so do
		 * what must come first before the first yield.
		 */
		readonly OnViolation: (this: void, callback: (this: void, player: Player, violation: Violation) => void) => Connection;
		readonly Flag: (this: void, player: Player, reason: string, severity: Severity) => void;
		readonly Score: (this: void, player: Player) => number;
		readonly IsQuarantined: (this: void, player: Player) => boolean;
		readonly Unquarantine: (this: void, player: Player) => void;
		readonly Grant: (this: void, player: Player, define: string) => void;
		readonly Revoke: (this: void, player: Player, define: string) => void;
		/**
		 * Marks a shared member ("Admin.GiveCash") as a decoy the game never fires: a
		 * client that fires it is struck `Decoy` (critical) and quarantined at once.
		 * Clients cannot tell a decoy from a real member.
		 */
		readonly MarkDecoy: (this: void, path: string) => void;
		readonly OnBacklog: (this: void, callback: (this: void, player: Player, bytes: number) => void) => Connection;
		readonly OnResyncNeeded: (this: void, callback: (this: void, player: Player) => void) => Connection;
		readonly SetBudget: (this: void, player: Player, bytesPerSecond: number) => void;
		readonly StatsFor: (this: void, player: Player) => PlayerStats;
		readonly RotateGroupKey: (this: void) => void;
		/**
		 * A ticket for one player; a `t.Ticket(scope)` field redeems it, once per use,
		 * before middleware and handlers.
		 */
		readonly Issue: <D = undefined>(this: void, player: Player, scope: string, data?: D, options?: TicketOptions) => Ticket<D>;
		/** Withdraws a ticket; true when it could still have been redeemed. */
		readonly Void: (this: void, ticket: Ticket) => boolean;
		/**
		 * The data bound to a ticket the gate has redeemed (undefined before its first
		 * redemption or once forgotten).
		 */
		readonly TicketData: <D>(this: void, ticket: Ticket<D>) => D | undefined;
	}
	interface ClientApi {
		readonly OnReady: (this: void, callback: (this: void, info: ClientReadyInfo) => void) => Connection;
		readonly IsReady: (this: void) => boolean;
		/** Yields up to `timeout` (default 30 s). */
		readonly WaitReady: (this: void, timeout?: number) => LuaTuple<[boolean, WaitReadyFailure | undefined]>;
		readonly OnRejected: (this: void, callback: (this: void, reason: RejectReason) => void) => Connection;
		readonly OnQuarantined: (this: void, callback: (this: void) => void) => Connection;
	}
	/**
	 * The first five are what a definition alone shows (signet check reports them too);
	 * the rest what the running server shows: missing guards and handlers, and the
	 * published place's configuration.
	 */
	type AuditKind =
		| "OpenInstance"
		| "EconomyNotIdempotent"
		| "AllowUnknown"
		| "AllowCustom"
		| "DefaultMax"
		| "NoGuard"
		| "NoListener"
		| "PolicyReport"
		| "ModeOff";
	/**
	 * One Net.Debug.Audit finding: Member is the definition ("Shop.Buy") or the config
	 * key, Field the payload field when one is to blame, Rule the guide section, Fix
	 * what to change.
	 */
	interface AuditFinding {
		Member: string;
		Kind: AuditKind;
		Field?: string;
		Rule: string;
		Fix: string;
	}
	interface DebugApi {
		/**
		 * Explains why events of a definition ("Shop.Buy") were dropped, with a
		 * suggested fix per reason: prints the text and returns it, on live servers
		 * too. On the server, `player` asks what was dropped for that player since they
		 * joined, instead of the last 32 drops of anybody. A client explains what it
		 * dropped itself.
		 */
		readonly Why: (this: void, path: string, player?: Player) => string;
		/**
		 * Studio only: prints decoded events whose full name matches the pattern
		 * ("Combat.*").
		 */
		readonly Trace: (this: void, pattern: string) => Connection;
		/**
		 * Server, Studio: what clients can reach that no server check covers (an empty
		 * array on a client and outside Studio). It reads the definitions and what the
		 * game attached, and changes nothing.
		 */
		readonly Audit: (this: void) => AuditFinding[];
	}
	/**
	 * What `Net` does on one runtime; `Net` itself has it, and so has a simulated
	 * runtime's (SignetTest's sim.ServerNet).
	 */
	interface RealmApi {
		readonly Server: ServerApi;
		readonly Client: ClientApi;
		readonly Debug: DebugApi;
		readonly Use: (this: void, middleware: Middleware) => Connection;
		readonly Configure: (this: void, config: Config) => void;
		readonly Stats: (this: void) => NetStats;
		readonly Flush: (this: void) => void;
		readonly Now: (this: void) => number;
		readonly Ping: (this: void, player?: Player) => number;
		readonly Group: (this: void, name: string) => Group;
		readonly Near: (this: void, origin: Vector3, radius: number, exclude?: Player) => (this: void, player: Player) => boolean;
	}

	//--------------------------------------------------------------------------
	// The module
	//--------------------------------------------------------------------------

	const T: Codecs;
	const Version: string;

	function Define<D>(name: string, defs: D, options?: DefineOptions): Bundle<D>;

	function ToServer<S>(schema: S, options?: EventOptions): Definition<ServerListener<Out<S>>, ClientFirer<In<S>>>;
	function ToClient<S>(schema: S, options?: EventOptions): Definition<ServerFirer<In<S>>, ClientListener<Out<S>>>;
	function Duplex<S>(schema: S, options?: EventOptions): Definition<ServerDuplex<In<S>, Out<S>>, ClientDuplex<In<S>, Out<S>>>;
	function Call<Q, R>(
		request: Q,
		response: R,
		options?: CallOptions,
	): Definition<ServerResponder<Out<Q>, In<R>>, ClientRequester<In<Q>, Out<R>>>;
	function CallClient<Q, R>(
		request: Q,
		response: R,
		options?: CallOptions,
	): Definition<ServerRequester<In<Q>, Out<R>>, ClientResponder<Out<Q>, In<R>>>;
	function Value<S>(schema: S, options?: ValueOptions<In<S>>): Definition<ServerValue<In<S>, Out<S>>, ClientValue<Out<S>>>;

	/**
	 * Tuple form: the signature is an ordinary function whose body never runs; its
	 * parameter names label every face. `Signet.ToServerArgs((position: Vector3, speed:
	 * number) => {})(t.Vector3(), t.F32)`.
	 */
	function ToServerArgs<A extends unknown[]>(
		signature: (this: void, ...args: A) => void,
		options?: EventOptions,
	): (this: void, ...codecs: ArgCodecs<A>) => Definition<ServerListenerArgs<A>, ClientFirerArgs<A>>;
	function ToClientArgs<A extends unknown[]>(
		signature: (this: void, ...args: A) => void,
		options?: EventOptions,
	): (this: void, ...codecs: ArgCodecs<A>) => Definition<ServerFirerArgs<A>, ClientListenerArgs<A>>;
	/**
	 * Calls take the response codec first: `Signet.CallArgs((item: string, qty: number)
	 * => {})(t.Bool, t.String(32), t.U8)`.
	 */
	function CallArgs<A extends unknown[]>(
		signature: (this: void, ...args: A) => void,
		options?: CallOptions,
	): <R>(this: void, response: R, ...codecs: ArgCodecs<A>) => Definition<ServerResponderArgs<A, In<R>>, ClientRequesterArgs<A, Out<R>>>;

	/**
	 * Polling for ECS: the first call subscribes the event, later calls drain its
	 * queue.
	 */
	function Iter<A extends unknown[]>(
		event: { readonly On: (this: void, callback: (this: void, ...args: A) => void) => Connection },
		options?: IterOptions,
	): IterableFunction<LuaTuple<[number, ...A]>>;
	/** A Use of the same Name replaces it; Disconnect removes it. */
	function Use(middleware: Middleware): Connection;
	function Configure(config: Config): void;
	function Stats(): NetStats;
	/**
	 * A sink that yields goes on in a thread of its own; the work that logged finishes
	 * without waiting for it.
	 */
	function OnLog(sink: (this: void, record: LogRecord) => void, options?: OnLogOptions): Connection;
	function Flush(): void;
	function Stop(): void;
	function Now(): number;
	function Ping(player?: Player): number;
	/**
	 * A spatial predicate for FireFilter. A bandwidth tool, not access control. Server
	 * only.
	 */
	function Near(origin: Vector3, radius: number, exclude?: Player): (this: void, player: Player) => boolean;
	/** Server only; the same name returns the same group. */
	function Group(name: string): Group;
	function Ok<V>(value: V): { Ok: true; Value: V };
	function Err<E>(error: E): { Ok: false; Error: E };
	/**
	 * The bytes of `value` as `schema` encodes it, for what travels outside Signet's
	 * remotes (a DataStore entry, a MessagingService message, a MemoryStore item, an
	 * Actor message): a 5-byte header (the format and the schema's digest), then the
	 * value. Throws on a value the schema refuses. Instances, tickets and `t.Timestamp`
	 * have no bytes.
	 */
	function Encode<S>(schema: S, value: In<S>): buffer;
	/**
	 * The value `Encode` wrote with this schema, or why the bytes do not decode as it.
	 * Never throws on bytes.
	 */
	function Decode<S>(schema: S, bytes: buffer): DecodeResult<Out<S>>;
	function CancelToken(): CancelToken;
	function IsCallFailure(value: unknown): value is CallFailure;

	const Debug: DebugApi;
	const Server: ServerApi;
	const Client: ClientApi;
}

export = Signet;
