--!nocheck
-- Builds loopback simulations, local mocks and fuzz tests for Signet definitions.

local Net = require(script.Parent.Signet)
local Loopback = require(script.Loopback)
local Mock = require(script.Mock)
local Fuzz = require(script.Fuzz)

-- A game takes this kit from a release by hand, so its Signet can be another version.
-- The kit reads Signet's internals, and any version may change those.
local VERSION = "0.1.0"
if Net.Version ~= VERSION then
	error(
		`SignetTest: this is SignetTest {VERSION} and the Signet next to it is {Net.Version}: take SignetTest.rbxm from Signet's v{Net.Version} release (docs/guide/testing.md)`,
		0
	)
end

--- MockNet applies these conditions to simulated traffic. Loss affects unreliable
--- messages and can also delay reliable messages when Resend is positive. Only
--- unreliable messages can be duplicated or reordered.
export type Conditions = {
	--- Sets the one-way latency in seconds. The default is zero.
	read Latency: number?,
	--- Adds a uniformly random delay up to this many seconds.
	read Jitter: number?,
	--- Sets the probability of loss from 0 to 1.
	read Loss: number?,
	--- Sets the probability of duplicating an unreliable message.
	read Duplicate: number?,
	--- Sets the probability of reordering an unreliable message.
	read Reorder: number?,
	--- A lost reliable message holds up later reliable traffic for this many seconds
	--- before a resend. The default of zero limits loss to unreliable messages.
	read Resend: number?,
}
--- Configures the simulation that `SignetTest.Loopback` creates.
export type LoopbackOptions = {
	--- Creates this many clients and completes their handshakes unless Manual is set.
	--- The default is one.
	read Players: number?,
	--- Seeds the simulated clock, scheduler and random number generator. The same seed
	--- replays the same run. The default is 1.
	read Seed: number?,
	--- Sets the network conditions. By default there is no latency, loss, duplication
	--- or reordering.
	read Conditions: Conditions?,
	--- Configures the simulation's server runtime. Its settings govern the clients.
	read Config: Net.Config?,
	--- Registers additional bundles for use with `sim.ServerOf` and `sim.AsOf`.
	read Defines: { any }?,
	--- Set Manual to true to run the handshakes yourself in protocol tests.
	read Manual: boolean?,
	--- Delays each client's start by this many seconds. The default is zero.
	read LoadDelay: number?,
	--- Sets `Config.Profile.Mode`. The default is "Integrity".
	read Mode: ("Integrity" | "Off")?,
	--- Set Blake3 to false to simulate a server without EncodingService Blake3. The
	--- server logs BLAKE3_UNAVAILABLE. The default is true.
	read Blake3: boolean?,
}
--- Configures the player that `sim.AddPlayer` adds.
export type PlayerOptions = {
	--- Sets the player's UserId. It defaults to the player's number, so Player1 gets 1.
	read UserId: number?,
	--- Delays the client's start by this many seconds. The default is
	--- `LoopbackOptions.LoadDelay`.
	read LoadDelay: number?,
	--- Set Blake3 to false to simulate a client without EncodingService Blake3. The
	--- default is true.
	read Blake3: boolean?,
}
--- For a Call member, `sim.Forge` returns this handle before the reply arrives.
export type ForgedCall = {
	--- Identifies the request so the client can match the reply.
	read Corr: number,
	Settled: () -> boolean,
	--- Returns nil until the reply arrives or the deadline passes.
	Result: () -> Net.CallResult<any>?,
}

--- A simulation runs one server and one client per player in a single Luau VM over a
--- deterministic mock network.
export type Sim<B> = {
	--- Lists the simulated players in join order.
	Players: { Player },
	--- Exposes the bundle's server face on the simulated server.
	Server: index<B, "Server">,
	--- Returns the bundle's client face for the player. Use `sim.AsOf` for a bundle in
	--- `Defines`.
	As: (player: Player) -> index<B, "Client">,
	--- Returns the server face of a registered bundle.
	ServerOf: <D>(bundle: D) -> index<D, "Server">,
	--- Returns a registered bundle's client face for the player.
	AsOf: <D>(bundle: D, player: Player) -> index<D, "Client">,
	--- Exposes the server runtime's `Net` API, including `Server`, `Use`, `Stats`,
	--- `Group` and `Debug`.
	ServerNet: typeof(Net),
	--- Returns `Net` for the player's client runtime.
	ClientNet: (player: Player) -> typeof(Net),
	--- Advances the requested number of frames and settles zero-latency deliveries. The
	--- default is one frame.
	Step: (frames: number?) -> (),
	--- Advances the simulation for the requested duration in seconds.
	Run: (seconds: number) -> (),
	--- Steps the simulation until the callback returns and passes its results to the
	--- caller. Raises after `maxFrames` frames, which defaults to 600.
	Await: <R...>(fn: () -> R..., maxFrames: number?) -> R...,
	--- Starts a callback on a simulated thread.
	Spawn: (fn: (...any) -> (), ...any) -> thread,
	--- Yields the calling simulation thread and returns the elapsed simulated seconds.
	Wait: (seconds: number?) -> number,
	--- Subscribes to subsequent player joins.
	OnPlayerAdded: (callback: (player: Player) -> ()) -> Net.Connection,
	--- Subscribes to removals while the departing player is still present.
	OnPlayerRemoving: (callback: (player: Player) -> ()) -> Net.Connection,
	--- Adds a client and completes its handshake unless Manual is set.
	AddPlayer: (options: PlayerOptions?) -> Player,
	--- Disconnects the player and stops its client runtime.
	RemovePlayer: (player: Player) -> (),
	--- Freezes the server for the given number of frames while clients keep sending.
	Stall: (frames: number) -> (),
	--- Sends a payload to a simulated member without send-side validation.
	Forge: (player: Player, path: string, ...any) -> ForgedCall?,
	--- Sends a forged call request with the supplied idempotency key.
	ForgeCall: (player: Player, path: string, key: string?, ...any) -> ForgedCall,
	--- Delivers raw remote arguments to the simulated server lane.
	Inject: (player: Player, lane: "H" | "R" | "B" | "U" | "V", frame: buffer, ...Instance) -> (),
	--- Returns the player's recorded violations in order.
	Violations: (player: Player) -> { Net.Violation },
	--- Returns the server runtime's network statistics.
	Stats: () -> Net.NetStats,
	--- Stops every runtime and detaches the simulated players.
	Destroy: () -> (),
}

--- Any simulation from `SignetTest.Loopback` meets the requirements of
--- `SignetTest.Fuzz`.
export type FuzzSim = { read Players: { Player } }
--- Describes the completed case passed to `FuzzOptions.Check`.
export type FuzzCase = {
	--- Identifies the case. Replays during shrinking keep the original number.
	read Index: number,
	--- Identifies the sender selected by `FuzzOptions.From`.
	read Player: Player,
	--- Holds the value sent or, for a tuple member, the list of arguments.
	read Value: any,
	--- Reports whether the listeners received the event or the handler answered the
	--- call. A refusal gives false.
	read Accepted: boolean,
	--- Holds the call result, or nil for an event. Failed or refused calls include the
	--- error and set `Ok` to false.
	read Result: Net.CallResult<any>?,
	--- Identifies the simulation that ran the case.
	read Sim: any,
	--- Records copies, With sends and departures for races. Other runs leave this nil.
	read Race: FuzzInterleaving?,
}
--- Configures `FuzzOptions.Race` to test for duplication bugs with overlapping
--- requests.
export type FuzzRace = {
	--- Sends two copies by default, up to 16 within the member and server limits.
	read Copies: number?,
	--- Sends these members in path order while a case handler is suspended.
	read With: ({ string } | { [string]: { any } })?,
	--- With "MidHandler", the sender leaves while a handler is suspended and rejoins
	--- with the same UserId. When copies or `With` sends also overlap, only
	--- odd-numbered cases include a departure.
	read Leave: "MidHandler"?,
}
--- Records how one copy of a race case travelled and what happened to it.
export type FuzzCopy = {
	--- "Face" uses the client face. "Direct" bypasses the client's limiter in the same
	--- way as `sim.Forge`.
	read Sent: "Face" | "Direct",
	--- "Ran" means the listeners received the event or the handler ran. "Refused"
	--- records a refusal such as a failed Guard, `Busy` or a used ticket. "Left" means
	--- the player left while the handler was suspended.
	read Outcome: "Ran" | "Refused" | "Left",
}
--- Describes the order of a race for `FuzzFailure.Race` and `FuzzCase.Race`.
export type FuzzInterleaving = {
	--- Lists copies in send order, which is also their order on the wire.
	read Copies: { FuzzCopy },
	--- Reports the peak number of the sender's handlers suspended at once. Two or more
	--- indicate overlap.
	read Overlap: number,
	--- Records each With member's full path, value and frame number relative to the
	--- initial send.
	read With: { { read Path: string, read Value: any, read Frame: number } },
	--- Records how many frames after the send the player left and how many handlers
	--- were suspended then. The field is nil if the player stayed.
	read Leave: { read Frame: number, read Suspended: number }?,
	--- Summarises the race in one line.
	read Text: string,
}
--- Configures a `SignetTest.Fuzz` run.
export type FuzzOptions = {
	--- Generates 200 cases by default, or replays the supplied list in order.
	read Cases: (number | { any })?,
	--- The same seed generates the same values. The default is 1.
	read Seed: number?,
	--- Sets the probability of choosing a schema edge value. The default is 0.3. Zero
	--- also skips the edge sweep.
	read Edge: number?,
	--- Selects the sender. The default is `sim.Players[1]`.
	read From: Player?,
	--- Supplies instances in the game, for example under workspace, for `t.Instance.*`,
	--- `t.AnyInstance`, `t.Ref` and `t.Handle`. Fields of type `t.Player` use the
	--- simulated players.
	read Instances: { Instance }?,
	--- Supplies sample values for each `t.Custom` codec by `Id`.
	read Custom: { [string]: { any } }?,
	--- Checks an invariant after every case. Return false or raise an error with a
	--- check such as `expect` to fail the case. Any other result passes, including no
	--- return value.
	read Check: ((case: FuzzCase) -> ...any)?,
	--- Restores the game state the handlers use before every case and every replay
	--- during shrinking.
	read Reset: (() -> ())?,
	--- Limits the CPU seconds spent in any one simulated frame of a case. The default
	--- is the member's or server's HandlerCpu Burst.
	read MaxCpu: number?,
	--- Allows up to 400 replays by default to shrink a failure. Zero reports the
	--- original failing value.
	read Shrinks: number?,
	--- By default a failure raises an error. Set Raise to false to return the failure
	--- in the report.
	read Raise: boolean?,
	--- Tests for duplication bugs by sending copies together. Other members can send
	--- and the player can leave while handlers are suspended. A race run skips
	--- `MaxCpu`.
	read Race: FuzzRace?,
}
--- Describes the first failure in a fuzz run.
export type FuzzFailure = {
	--- Identifies a handler error, a failed `Check` ("Invariant"), a frame over
	--- `MaxCpu` or an unanswered call. "Race" means overlapping sends fail where the
	--- same value passes alone.
	read Kind: "HandlerError" | "Invariant" | "HandlerCpu" | "Unanswered" | "Race",
	--- Identifies the cause of a race failure. Other failures leave this nil.
	read Cause: ("HandlerError" | "Invariant" | "Unanswered")?,
	--- Records the order of events in the shrunk race. Other failures leave this nil.
	read Race: FuzzInterleaving?,
	--- Holds the first line of the error message.
	read Message: string,
	--- Identifies the failing case by number.
	read Case: number,
	--- Holds the value sent by the failing case.
	read Value: any,
	--- Holds the smallest value found that fails with the same kind of error at the
	--- same place.
	read Shrunk: any,
	--- Counts replays spent reproducing and shrinking the failure.
	read Replays: number,
	--- Shrinking starts only if a replay fails the same way. A false result can mean
	--- the failure depends on earlier cases, in which case try `Reset`. It also covers
	--- runs without a replay, such as `Shrinks = 0` or a `Cases` list.
	read Reproduced: boolean,
	--- Supplies a Luau spec that replays the shrunk value with this run's options and
	--- any shrunk `Race` options. A `Cases` list gives nil.
	read Spec: string?,
}
--- Summarises the run that `SignetTest.Fuzz` completed.
export type FuzzReport = {
	--- Gives the member's full name, such as "Shop.Buy".
	read Path: string,
	read Seed: number,
	--- Counts cases sent before the run ended.
	read Cases: number,
	--- Counts cases the listeners received or the handler answered.
	read Accepted: number,
	--- Counts refusals such as a failed Guard, a rate limit or `Busy`.
	read Refused: number,
	--- Reports the copies sent per race case after applying server limits to
	--- `Race.Copies`. Other runs leave this nil.
	read Copies: number?,
	--- Gives the first failure after shrinking, or nil if every case passed.
	read Failure: FuzzFailure?,
}

--- Tests Signet defines without a live server through loopback simulations, local mocks
--- and fuzzing.
local SignetTest = {}

--- Runs the bundle's server and client faces together in a deterministic simulation.
function SignetTest.Loopback<B>(bundle: B, options: LoopbackOptions?): Sim<B>
	return Loopback.New(Net, bundle, options)
end

--- Copies a face tree and resolves calls locally using answers keyed by member path.
function SignetTest.Mock<F>(face: F, answers: { [string]: (...any) -> ...any }): F
	return Mock.Mock(Net, face, answers)
end

--- Sends schema-valid cases from a seed and shrinks failures for replay.
function SignetTest.Fuzz(sim: FuzzSim, path: string, options: FuzzOptions?): FuzzReport
	return Fuzz.Run(Net, sim, path, options)
end

--- Delivers arguments directly to the face's local listeners. Pass the player first for
--- a server face.
function SignetTest.Emit<A...>(face: { read On: (callback: (A...) -> ()) -> Net.Connection }, ...: A...): ()
	Mock.Emit(Net, face, ...)
end

return SignetTest
