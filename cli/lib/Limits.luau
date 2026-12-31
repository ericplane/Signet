--!strict
-- Builds the limits reference from the runtime defaults and their rationale.

local Limits = {}

-- Paths match Defaults. Nil-valued settings are listed separately in NilDefaults.
Limits.Basis = {
	-- Clients adopt the server's profile from the Welcome.
	["Config.Profile.Mode"] = "`Integrity` | `Off`. Integrity signs every client-to-server frame (MAC tag and sequence number: replays, forgeries and injected events are rejected), and every server-to-client frame too when `ServerToClient` is `Signed`; the payload is plaintext, so the engine's zstd compresses it. Off is for benchmarks. Frames are never encrypted: the client holds the key anyway (security.md).",
	["Config.Profile.TagBytes"] = "MAC tag length, 4 or 8. 4 B gives 2^-32 per forgery try, about 2^-30 per session with strikes on every failure.",
	["Config.Profile.SaltIds"] = "Wire ids are salted per session (Feistel bijection), so captured ids mean nothing in another session.",
	["Config.Profile.Mac"] = '`Hybrid` | `Poly1305` | `Blake3`. Hybrid tags the broadcast lanes and frames with 512 B or more of payload with EncodingService Blake3 (measured on live clients: 8-10x cheaper than interpreted Poly1305 at 1-2 KB), every other frame and the Welcome with Poly1305. A server without Blake3 runs Poly1305 everywhere (BLAKE3_UNAVAILABLE); a hybrid or Blake3 server refuses a client without it (Reject 4: `Net.Client.OnRejected("Crypto")`). `Poly1305` is the kill switch should EncodingService Blake3 ever misbehave. `Blake3` tags every signed data frame with Blake3 (the Welcome keeps Poly1305): cheaper for interpreted clients on small frames (0.86 against 3.21 us at 64 B, Studio Play Solo), dearer for the native server (1.37-1.55 against 0.62-0.67 us at 16 B, live).',
	["Config.Profile.AllowOffLive"] = "`false`: a published server (`Env.IsLive`) refuses Mode `Off` at Configure and Start, so it never runs unsigned by accident. `true` runs it unsigned on purpose; OFF_MODE_PUBLISHED still warns.",
	["Config.Profile.ServerToClient"] = "`Unsigned` | `Signed`. In Integrity, `Unsigned` sends server-to-client frames without the tag and the reliable lanes' sequence number: no server signing and no client check. `Signed` (opt-in) adds them (with 4-byte tags, 5 B per reliable frame and 4 B per datagram; a tag per frame on the server and on every client that checks it) and stops generic tools injecting fake server events into the player's own client, which only code already running on that client can do (security.md). Client-to-server frames, the decoy key and the signed Welcome are the same either way. Ignored in Mode `Off`.",
	["Config.Server.Policy"] = "Live. `Report` | `Quarantine` | `Kick`. Quarantine drops a player's inbound traffic at 32 points and never kicks; Signet never bans. Start live games on `Report` for the first week.",
	["Config.Server.KickMessage"] = "Shown only when Policy is `Kick` or KickOnTimeout is true.",
	["Config.Server.GuardStrike"] = "Live. A failed Guard is counted and reported with severity Info by default: honest laggy players fail lag-sensitive Guards. `Low` opts into low strikes, which can never quarantine on their own.",
	["Config.Server.Limits.RelFps"] = "Declared reliable frames per second. The server refills at 1.1x (clock skew), the client's own copy at 1x: its flush alone can send FlushHz of them (60 by default), and the extra frames of a backlog come out of the burst. Above 60 a fast client's steady stream (ClientFlush `Phase`) may send a second frame for the same server frame, with what it fired since the first. Those events wait a server frame less: a median of 12.7 ms at RelFps 120 against 14.0 at 60 in ClientFlush's timing model, at about 80 frames a second instead of 60. Each such frame costs about 9 B plus the engine's per-call bytes and, in Integrity, one more signature and check.",
	["Config.Server.Limits.RelFpsBurst"] = "300 covers a 5 s hitch at 60 Hz; gap credit covers five seconds more.",
	["Config.Server.Limits.RelBps"] = "Declared reliable bytes per second (32 KB/s), minimum charge 64 B per frame.",
	["Config.Server.Limits.RelBpsBurst"] = "Two seconds of RelBps; at least 64.",
	["Config.Server.Limits.UnrelFps"] = "Unreliable frames per second.",
	["Config.Server.Limits.UnrelFpsBurst"] = "Two seconds of UnrelFps.",
	["Config.Server.Limits.UnrelBps"] = "Unreliable bytes per second (16 KB/s).",
	["Config.Server.Limits.UnrelBpsBurst"] = "Two seconds of UnrelBps; at least 72.",
	["Config.Server.Limits.MaxRelFrame"] = "Largest client-to-server reliable frame; bigger records are fragmented. Server-to-client frames hold up to 64 KB (Server.OutboundBurst when smaller, never under 16 KB). At least 16 (20 with TagBytes = 8, 11 in Mode Off).",
	["Config.Server.Limits.MaxUnrel"] = "Largest datagram frame: the engine's 1000 B unreliable limit minus argument encoding and a 40 B margin. At least 7 (11 with TagBytes = 8, 3 in Mode Off).",
	["Config.Server.Limits.EventsPerFrame"] = "Records in one client-to-server frame (1 to 256): events, calls, replies, cancels and fragments, a PHASE_ASK first in the frame aside; more is structural (frame dropped).",
	["Config.Server.Limits.EventsPerSecond"] = "Per-player global event bucket, charged each event's Cost.",
	["Config.Server.Limits.EventsBurst"] = "Two seconds of EventsPerSecond.",
	["Config.Server.Limits.HeapPerSecond"] = "Retained-heap allocation rate per player (1 MB/s); covers every honest workload measured.",
	["Config.Server.Limits.HeapBurst"] = "4 MB burst for the heap bucket.",
	["Config.Server.Limits.RpcInFlightTotal"] = "Calls in flight per player across every function.",
	["Config.Server.Limits.FlushHz"] = "Client flush rate the server expects, 1 to 240: one reliable frame and at most one datagram per flush, plus up to 7 more reliable frames while a backlog waits and the client's copy of RelFps / RelFpsBurst has room (none when FlushHz is above RelFps). Above 60 only with RelFps and UnrelFps at least FlushHz and UnrelBps at least FlushHz x 64 / 0.9 (17,067 at 240; the default 16,384 covers 230), since every datagram is charged at least 64 B against the client's copy of UnrelBps, which refills at 0.9x. A steady stream from a client above 60 FPS then waits less for its flush, at the cost of a frame a flush, FlushHz frames a second per player from a steady stream, each with the server's MAC check and dispatch, a 64 B minimum charge against RelBps / UnrelBps and a slot of the 600-frame inbound backlog.",
	["Config.Server.OutboundBytesPerSecond"] = "Live. Per-player server-to-client budget: the client receive graph turns red near 50 KB/s and physics throttles above ~40 KB/s, so 32 KB/s leaves the engine room.",
	["Config.Server.OutboundBurst"] = "Live. Two seconds of the budget. A smaller burst also caps server-to-client reliable frames (64 KB at most, 16 KB at least).",
	["Config.Server.BacklogSoft"] = "Queued reliable bytes per player before OnBacklog fires and calls answer Busy.",
	["Config.Server.BacklogHard"] = "Above this the player's reliable queue is dropped and resynchronised (OnResyncNeeded).",
	["Config.Server.MemoryCeiling"] = "Per-player memory across startup and backlog queues, hold queues, inbound backlog, reassembly, idempotency replies, latest-key tables and the events waiting for a listener or a Net.Iter drain (1.5 MB). At the ceiling the next enqueue is refused.",
	["Config.Server.LowMaxAge"] = 'Seconds a Priority = "Low" record may wait before it is shed.',
	["Config.Server.HelloTimeout"] = 'Seconds from session creation until OnHandshakeFailed("HelloTimeout"). Never a kick by default: slow phones and long loading screens are legitimate.',
	["Config.Server.ConfirmTimeout"] = 'Seconds after the Welcome until OnHandshakeFailed("ConfirmTimeout"); the session is kept.',
	["Config.Server.KickOnTimeout"] = "Opt-in kick on a handshake timeout. Off by default.",
	["Config.Server.RotateEvery"] = "Seconds between broadcast group-key rotations, at least 1 (Mode Off rotates none).",
	["Config.Server.PlayerPosition"] = "Live. (player) -> Vector3? used by Net.Near; default: the character's HumanoidRootPart (cached per Heartbeat). A bandwidth tool, not access control.",
	["Config.Server.MaxRewind"] = "How far in the past a client t.Timestamp may point (seconds, at most 8,388); the future limit is Caps.TimestampFuture.",
	["Config.Server.HandlerCpu.PerSecond"] = "Live. Handler CPU seconds per second per player (middleware, guards, listeners and call handlers until their first yield). A player past it has later frames wait in its backlog (never dropped first) and an Info HandlerCpu report; one hold past 0.5 s, or a chain of shorter holds that keeps a frame waiting (or sheds datagrams) for 1 s, logs HANDLER_CPU once per budget. The default limits one player to roughly a few thousand small events per second, depending on the server's speed and on the handlers' own work (Signet's dispatch is about 0.15 µs of a small event when 20 share a frame and about 1 µs for a lone one, Lune model). A game whose clients send more raises it in SignetConfig, e.g. `Server = { HandlerCpu = { PerSecond = 0.01 } }`; an event or call can carry its own HandlerCpu.",
	["Config.Server.HandlerCpu.Burst"] = "Live. Handler CPU a player may spend at once (50 ms). A calm player's first debt holds it at most 0.5 s (one spike, such as a first require, is forgiven past that); a debt within Burst / PerSecond of the last hold is capped at one Burst, so repeated costly frames wait up to Burst / PerSecond (25 s at the defaults).",
	["Config.Server.ShieldCpu"] = "Live. Inbound seconds per Heartbeat for every player together (gate, decode, handlers): past it, reliable frames wait for a later Heartbeat and the queued players are served round-robin; datagrams are shed. SHIELD_ON after 3 such Heartbeats in a row. Never a strike.",
	["Config.Server.ClientFlush"] = "When a client's events leave. `Phase` (the default) is for a steady stream from a client with more frames than the server (about 66 FPS and up, at the default FlushHz of 60): it leaves once per server frame, on the last Heartbeat predicted to still reach that frame. The server tells the client when its frames arrive in PHASE records (7 B each, about one a PhaseEvery; the client asks for one with 2 B, 3 in Mode Off), and now and then the client sends a second frame for the same server frame to learn how late it may leave: nothing is lost if that one misses. Everything else flushes as with `Timer`: a timer earns FlushHz flushes a second, keeps up to ClientFlushBank of them while idle and fires wherever in the server's frame that falls. In a timing model (60 Hz server, 3.65 ms each way) a stream of 1,200 events a second reaches the server after a median of 14.0 ms with `Phase`, 18.6 with `Timer` and 12.1 with a flush on every Heartbeat, at 60, 60 and 239 frames a second. Live it depends on the server: two runs of November 2026 read 14.9 ms, one with each, and a server whose own frames run long takes most of the gain away.",
	["Config.Client.KeyExchange"] = "`Auto` (internal): X25519, or ServerRandom on devices whose projected keygen exceeds 2 s or whose self-test or handshake finds X25519, the MAC or the cipher broken. Users may set `X25519` or `ServerRandom`. ServerRandom has no key agreement: the server sends the shared secret in the clear inside the Welcome, so it stops only tools that cannot read remote traffic.",
	["Config.Debug.ProfileDetail"] = "Live, Studio only. Per-definition MicroProfiler labels. Outside Studio Signet makes no MicroProfiler label at all.",
	["Config.Debug.SizeTable"] = "Live, Studio only. Prints a per-definition size table at Net.Define.",
	["RatePresets.Default"] = "Anything not classified.",
	["RatePresets.Input"] = "Per-frame client input (best on Latest); the burst covers a 5 s hitch.",
	["RatePresets.Action"] = "Abilities and interactions.",
	["RatePresets.Economy"] = "Buy, sell, claim, trade.",
	["RatePresets.Chat"] = "Custom chat (filter with TextService).",
	["RatePresets.Upload"] = "Uploads and build saves; client-to-server events above 16 KB require it or stricter.",
	["RatePresets.Rpc"] = "The default for Net.Call (Scribe's 20/s command bucket).",
	["EventOptions.Delivery"] = "`Reliable` | `Unordered` | `Unreliable` | `Latest`; part of the define hash.",
	["EventOptions.Priority"] = "`High` (unreliable / latest only) | `Normal` | `Low` (may be shed, never reordered) | `Bulk` (server-sent reliable, ordered only among bulk).",
	["EventOptions.RatePreset"] = "Client-reachable events default to the Default preset (60/s, burst 120).",
	["EventOptions.Cost"] = "Weight charged against the per-player global event bucket.",
	["EventOptions.Hot"] = "Keeps a 1-byte id: members get 1-byte ids from the shared pool (a define that no longer fits whole takes the ids left), and its last 32 ids are kept for Hot members (unreliable and latest are always hot); part of the hash.",
	["EventOptions.Broadcast"] = "How FireAll travels: `Auto` sends unicast copies up to 256 B (exact order with Fire) and one sealed broadcast above.",
	["EventOptions.Chunk"] = "Net.ToClient only: an Unreliable (not Latest) top-level array may be split over datagrams instead of failing the size check.",
	["EventOptions.AllowUnknown"] = "t.Unknown inside a client-to-server schema is refused unless set.",
	["EventOptions.AllowCustom"] = "t.Custom inside a client-to-server schema is refused unless set: its reader is game code running on attacker bytes.",
	["CallOptions.Timeout"] = "Seconds a handler may take before the caller gets Timeout.",
	["CallOptions.TimeoutMax"] = "Largest Timeout accepted.",
	["CallOptions.RatePreset"] = "Calls default to the Rpc preset (20/s, burst 40).",
	["CallOptions.InFlight"] = "Calls of one function in flight per player.",
	["CallOptions.InFlightMax"] = "Largest InFlight accepted.",
	["CallOptions.Idempotent"] = "Replays the stored reply for a repeated InvokeOptions.Key (purchases).",
	["CallOptions.CancelOnTimeout"] = "task.cancel the handler thread at the deadline (not with Idempotent).",
	["CallOptions.Cost"] = "Weight charged against the per-player global event bucket.",
	["Caps.BucketRefillServer"] = "Server buckets refill 10 % faster than declared (clock skew).",
	["Caps.BucketRefillClientMirror"] = "The client's byte, heap and event mirrors refill 10 % slower (its frame mirror at the declared RelFps), so an honest client never trips the server.",
	["Caps.MinFrameCharge"] = "Bytes charged for any frame, however small.",
	["Caps.PerEventJitterSeconds"] = "Server burst allowance per event: declared burst + 1 s x rate.",
	["Caps.UnchargedSeconds"] = "Seconds of refill held by the budget for records that cost no event token: those a rate limit refuses and the second copy of an `Unordered` event (each weighs its Cost), answers and cancels of calls, chunks, acknowledgements. It refills by EventsPerSecond plus four records a reliable frame and holds both bursts as well, and each `Unordered` event, request and call of the server's adds what may follow it. What comes faster than that costs its weight in event tokens. A client of Signet's never gets there.",
	["Caps.GapCreditThreshold"] = "A stall longer than this (s) earns gap credit for the backlog that follows: refill that a player's full event, frame, byte and heap buckets threw away, as much as came in during the stall.",
	["Caps.GapCreditGrace"] = "Taken off each measured stall (s): a silence that the server interrupts earns a credit for each part, each less this.",
	["Caps.GapCreditMaxSeconds"] = "Gap credit is capped at 5 s x rate, that of several stalls together too. No refill is given back twice.",
	["Caps.GapCreditExpiry"] = "Unused gap credit expires 10 s after the last stall: a long backlog takes seconds to come through a poor connection.",
	["Caps.InboundBacklogFrames"] = "Frames buffered per player while the server is busy.",
	["Caps.InboundBacklogBytes"] = "Bytes buffered per player; overflow requests a re-handshake and reports InboundLost.",
	["Caps.RehelloCooldown"] = "At most one overflow re-handshake per 60 s (a client's RESYNC shares it).",
	["Caps.LossySeconds"] = "After a re-key, missing-state errors stay silent this long.",
	["Caps.ResyncFrames"] = "Reliable frames of one lane that fail to open in a row before a client asks for new keys.",
	["Caps.LostKeySeconds"] = "Seconds of broadcasts under a group key that never came before a client asks for new keys.",
	["Caps.ResyncClientCooldown"] = "Seconds a client waits between RESYNCs, and after a REHELLO.",
	["Caps.HandshakeCpuPerHeartbeat"] = "Seconds of X25519 work the server spends per Heartbeat (2 ms).",
	["Caps.HandshakeQueue"] = "Pending Hellos, served first come first served (one entry per session); a safety net above Roblox's 700-player cap, past it Hellos are shed and retried by the client.",
	["Caps.ClientRekeysPerPlayer"] = "Client re-keys per Player instance; with them spent, one more per RehelloCooldown (live; Studio exempt).",
	["Caps.CryptoRehellosPerPlayer"] = "Unscored CONFIRM MAC failures answered with a crypto REHELLO per Player; then the handshake fails closed (never a strike).",
	["Caps.NewKeyCooldown"] = "Seconds between new keys for one player.",
	["Caps.WelcomeRefireSeconds"] = "A lost Welcome is re-sent after this long.",
	["Caps.WelcomeFailuresPerKey"] = "Welcome re-sends before the key is retired.",
	["Caps.HelloBackoffBase"] = "First client Hello retry delay (s).",
	["Caps.HelloBackoffFactor"] = "Retry delay growth.",
	["Caps.HelloBackoffMax"] = "Retry delay cap (s); clients retry forever, about every 10 s.",
	["Caps.HelloBackoffJitter"] = "+-25 % jitter on retries.",
	["Caps.ClientWaitReadyTimeout"] = 'Default Net.Client.WaitReady timeout: returns false, "Timeout" instead of hanging.',
	["Caps.ClientKeygenSliceDesktop"] = "Client time slice per frame in play, after the first Ready (s): a re-key's X25519 work, and the codec modules and `Hot` plans a client loads one per frame after it is ready.",
	["Caps.ClientKeygenSliceLoading"] = "The join budget per frame: X25519 slices until the first Ready, and a client's module preloading (s). Only slow devices slice the X25519 work; on a slow frame a slice grows to a third of the frame (of at most 0.25 s), so a low frame rate does not stretch the handshake.",
	["Caps.ServerPreloadSliceEmpty"] = "Module loading per Heartbeat when the server starts with no player in it (s). Once a player is in, it loads in 2 ms slices.",
	["Caps.ClientExchangeSyncMaxKeygen"] = "Devices whose keygen took <= 8 ms finish the exchange synchronously.",
	["Caps.ServerRandomKeygenProjection"] = "Auto picks ServerRandom when the projected keygen exceeds 2 s.",
	["Caps.ClientStartupEvents"] = "Reliable events a client may fire before the handshake completes.",
	["Caps.ClientStartupBytes"] = "Bytes in that startup queue.",
	["Caps.ServerStartupRecords"] = "Records queued for a player before their handshake completes.",
	["Caps.ServerStartupBytes"] = "Bytes in the server startup queue.",
	["Caps.HoldRecordsPerDefine"] = "Records held for a define the client has not required yet.",
	["Caps.HoldBytesPerDefine"] = "Bytes held per define.",
	["Caps.HoldBytesPerPlayer"] = "Bytes held per player across defines.",
	["Caps.NotRequiredSeconds"] = "A define the client still has not required after 30 s is marked NotRequired; its hold queue is dropped and counted. What a client fires on a define that is not granted to it, or that no server script required, is dropped and counted after as long.",
	["Caps.PreListenerC2S"] = "Client-to-server events queued per event before a listener exists, fair per player.",
	["Caps.PreListenerC2SMinPerPlayer"] = "Each player's minimum share of that queue.",
	["Caps.PreListenerS2CEvents"] = "Server-to-client events queued on the client before a listener exists.",
	["Caps.PreListenerS2CBytes"] = "Bytes in that client queue.",
	["Caps.IterMax"] = "Default Net.Iter queue per event (Max), fair per player.",
	["Caps.IterMinPerPlayer"] = "Each player's minimum share of an Iter queue.",
	["Caps.LatestKeys"] = "Keys tracked per Latest event with LatestKey (LRU).",
	["Caps.LatestKeySeconds"] = "A LatestKey key unused for this long is forgotten at the next look; one look every so many seconds.",
	["Caps.RefreshResends"] = "Refresh resends of a Latest key after its last Fire; then it goes quiet until fired again.",
	["Caps.SuspendedListeners"] = "Yielding listener threads per player.",
	["Caps.NotRegisteredWarnSeconds"] = "Studio warns when a define the server sees is still not registered on the client after this long.",
	["Caps.LeaveReadSeconds"] = "How long `GetFor` still returns a departed player's own value, for saves made as players leave.",
	["Caps.ClientFlushHz"] = "Client flush rate: what a client earns, however many frames it draws.",
	["Caps.ClientFlushHzMax"] = "Highest Server.Limits.FlushHz: a flush on every Heartbeat of a 240 FPS client. Above ClientFlushHz only with RelFps and UnrelFps at least FlushHz and UnrelBps at least FlushHz x 64 / 0.9.",
	["Caps.ClientFlushBank"] = "Flush periods an idle client's flush timer may hold: the first records after a quiet stretch leave at once or on their own Heartbeats, up to this many in a row, and a stream of uneven gaps at up to FlushHz a second does not wait. The credit is earned at FlushHz, so the rate over time is unchanged; a flush that leaves the client's copy of RelFps / RelFpsBurst under one frame keeps none.",
	["Caps.ClientFramesPerFlush"] = "Reliable frames one client flush may send: a backlog of more than one frame's events or bytes leaves in several, each within the server's per-frame limits and every one charged to the client's copy of RelFps / RelFpsBurst. Only while FlushHz is at most RelFps: above it the flush sends one frame, since its first frames alone overrun the server's frame bucket.",
	["Caps.PhaseEvery"] = "ClientFlush Phase: seconds between two asks for a PHASE record by a client with a steady stream, once the lead its frames need is found.",
	["Caps.PhaseStampHz"] = "ClientFlush Phase: a PHASE record's receive time is in 1 / PhaseStampHz s (0.1 ms), modulo 2^24.",
	["Caps.PhaseStale"] = "ClientFlush Phase: seconds without a PHASE record after which the client's flush timer runs again.",
	["Caps.PhaseMissStep"] = "ClientFlush Phase: seconds the client aims earlier for each frame of a flush that missed its server frame, and how far its aim stays above a lead known to miss.",
	["Caps.PhaseProbeFloor"] = "ClientFlush Phase: a probe leaves only while the client's copy of RelFps / RelFpsBurst holds this share of its burst, so probes never take the frames a burst of the game's needs.",
	["Caps.PhaseAfter"] = "ClientFlush Phase: the server answers the first reliable frame of a key generation it accepts on arrival with this sequence number or later, while it has answered none, with a PHASE record the client did not ask for, which tells the client it may ask: past the join, and within about a second of a steady stream's start.",
	["Caps.ServerFramesPerFlush"] = "Reliable frames one server flush may send a ready player: a record or backlog past one frame continues in several, each within the player's outbound budget (main bucket and unicast reserve), instead of one frame per Heartbeat. The extra frames finish a fragmented record in flight and send whole records; they start no fragment and carry no datagrams.",
	["Caps.ServerExtraBytesPerFlush"] = "Bytes of reliable frames past each player's first that one server flush sends in all, across its players: when many players have large messages at once, the work is spread over several Heartbeats instead of landing in one. Each player still gets one frame per Heartbeat, and one player alone always gets all its ServerFramesPerFlush frames.",
	["Caps.DatagramsPerPlayer"] = "Unicast datagrams per player per flush.",
	["Caps.DatagramsBroadcast"] = "Broadcast datagrams per flush.",
	["Caps.DatagramsClient"] = "Datagrams a client sends per flush.",
	["Caps.UnicastReserveMin"] = "Bytes/s always reserved for unicast traffic: max(4 KB/s, 25 % of the budget).",
	["Caps.UnicastReserveFraction"] = "The 25 % in the rule above.",
	["Caps.UnicastReserveBurst"] = "Burst of the unicast reserve.",
	["Caps.BulkBytesPerPlayer"] = "The server-filled Bulk FIFO has its own 4 MB cap per player.",
	["Caps.BroadcastOverBudgetFraction"] = "BROADCAST_OVER_BUDGET warns when broadcasts use more than 75 % of the budget...",
	["Caps.BroadcastOverBudgetWindow"] = "...for this many seconds.",
	["Caps.FanoutUseFireAllFrames"] = "FANOUT_USE_FIREALL warns when a group / list / filter fire reaches every ready player this many frames in a row.",
	["Caps.FireAllUnicastWarnRate"] = "FIREALL_UNICAST_RATE warns above this many unicast-copy FireAll calls per second.",
	["Caps.StreamInitialBytes"] = "Initial per-target stream capacity.",
	["Caps.StreamShrinkWindow"] = "Streams shrink back after 10 s below their high-water mark.",
	["Caps.PayloadScratchBytes"] = "VM-wide encode scratch buffer.",
	["Caps.FragIdleSeconds"] = "A client-to-server fragmented record with no new chunk for this long is dropped silently.",
	["Caps.ManualRotateMinSeconds"] = "Net.Server.RotateGroupKey runs at most once per 5 s (in Mode Off, never).",
	["Caps.RetiredEpochSeconds"] = "The previous group key stays valid 2 s after a rotation.",

	["Caps.RpcOutstandingS2C"] = "Server-to-client calls outstanding per player.",
	["Caps.RpcZombies"] = "Handler threads still running after their deadline, per player (parked idempotent waiters count).",
	["Caps.RpcNoHandlerWait"] = "Seconds a call waits for a handler to be registered before NoHandler.",
	["Caps.RpcAllowanceMin"] = "Smallest ping allowance added to a deadline (s).",
	["Caps.RpcAllowanceMax"] = "Largest ping allowance (s).",
	["Caps.RpcAllowanceBase"] = "Base allowance added to the measured ping (s).",
	["Caps.RpcSilentAfterRefusals"] = "After this many refused calls a player's refusals stop being answered...",
	["Caps.RpcSilentQuietSeconds"] = "...until they have been quiet this long.",
	["Caps.IdempotencyKeyMaxBytes"] = "InvokeOptions.Key length limit.",
	["Caps.IdempotencyRecords"] = "Stored replies per player.",
	["Caps.IdempotencyWaiters"] = "Callers parked on a key that is still running.",
	["Caps.IdempotencyTtlMin"] = "Replies live max(120 s, 4 x Timeout)...",
	["Caps.IdempotencyTtlTimeoutFactor"] = "...the 4 in that rule.",
	["Caps.IdempotencyReplyBytes"] = "Eviction threshold per player. A larger reply can occupy the cache alone.",
	["Caps.NoBootHeartbeats"] = "When the Boot scripts never ran, Signet starts itself after two Heartbeats and logs NO_BOOT once.",
	["Caps.WatchdogEveryFires"] = "Sends between second-copy / ownership checks.",
	["Caps.PresenceSeconds"] = "Between checks that every player with a session is still in the game.",
	["Caps.OwnerStampRefresh"] = "Seconds between owner stamps on the remotes.",
	["Caps.OwnerStaleSeconds"] = "A stamp older than this means the owning copy is gone.",
	["Caps.ShutdownFlushSeconds"] = "BindToClose budget for the final flush.",
	["Caps.LogPerKeyPerSecond"] = "Logs per player per kind per second.",
	["Caps.LogGlobalPerSecond"] = "Logs per second overall; hostile traffic never logs per frame.",

	["Caps.WhyRing"] = "Drop reasons remembered per definition for Net.Debug.Why.",
	["Caps.TimestampFuture"] = "How far in the future a client t.Timestamp may point (s).",
} :: { [string]: string }

-- Settings with nil defaults need separate text because a table cannot retain a nil
-- entry.
Limits.NilDefaults = {
	["Config.Server.PlayerPosition"] = "HumanoidRootPart",
} :: { [string]: string }

local SECTIONS = { "Config", "RatePresets", "EventOptions", "CallOptions", "Caps" }

--- Returns every leaf path in Defaults, sorted within each section in traversal order.
function Limits.Leaves(defaults: any): { string }
	local out: { string } = {}
	local function walk(value: any, path: string)
		if type(value) == "table" then
			local keys: { string } = {}
			for key in value do
				table.insert(keys, key)
			end
			table.sort(keys)
			for _, key in keys do
				walk(value[key], path .. "." .. key)
			end
		else
			table.insert(out, path)
		end
	end
	for _, section in SECTIONS do
		if section == "RatePresets" then
			-- A preset combines PerSecond and Burst into one setting.
			local presets = defaults.RatePresets or {}
			local names: { string } = {}
			for name in presets do
				table.insert(names, name)
			end
			table.sort(names)
			for _, name in names do
				table.insert(out, "RatePresets." .. name)
			end
		else
			walk(defaults[section], section)
		end
	end
	for path in Limits.NilDefaults do
		if not table.find(out, path) then
			table.insert(out, path)
		end
	end
	return out
end

--- Lists settings in Defaults that have no explanation in Limits.Basis.
function Limits.Missing(defaults: any): { string }
	local missing: { string } = {}
	for _, path in Limits.Leaves(defaults) do
		if Limits.Basis[path] == nil then
			table.insert(missing, path)
		end
	end
	return missing
end

--- Finds documented limits missing from Defaults.
function Limits.Unknown(defaults: any): { string }
	local present: { [string]: boolean } = {}
	for _, path in Limits.Leaves(defaults) do
		present[path] = true
	end
	local unknown: { string } = {}
	for path in Limits.Basis do
		if not present[path] then
			table.insert(unknown, path)
		end
	end
	table.sort(unknown)
	return unknown
end

local function get(defaults: any, path: string): any
	local value = defaults
	for segment in string.gmatch(path, "[^%.]+") do
		if type(value) ~= "table" then
			return nil
		end
		value = value[segment]
	end
	return value
end

-- Groups digits in thousands, as in "32,768".
local function grouped(n: number): string
	local text = if n % 1 == 0 then string.format("%d", n) else tostring(n)
	local sign, digits, rest = string.match(text, "^(%-?)(%d+)(.*)$")
	if not digits then
		return text
	end
	local out = string.reverse((string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")))
	if string.sub(out, 1, 1) == "," then
		out = string.sub(out, 2)
	end
	return (sign :: string) .. out .. (rest :: string)
end

local function show(value: any, path: string): string
	if value == nil then
		return Limits.NilDefaults[path] or "nil"
	elseif type(value) == "number" then
		return grouped(value)
	elseif type(value) == "string" then
		return `\`"{value}"\``
	end
	return `\`{tostring(value)}\``
end

local function escape(text: string): string
	return (string.gsub(text, "|", "\\|"))
end

export type Options = { Defaults: any, LiveKeys: { [string]: boolean }? }

-- If a live key names a table such as Server.HandlerCpu, all its leaves are live.
local function liveKey(live: { [string]: boolean }, key: string): boolean
	local at: string? = key
	while at ~= nil do
		if live[at] then
			return true
		end
		at = string.match(at, "^(.*)%.[^%.]+$")
	end
	return false
end

--- Returns the complete Markdown page.
function Limits.Generate(options: Options): string
	local defaults = options.Defaults
	local live = options.LiveKeys or defaults.LiveKeys or {}
	local leaves = Limits.Leaves(defaults)
	local lines: { string } = {
		"<!-- Generated by `signet docs limits` from Core/Defaults. Do not edit by hand. -->",
		"# Limits and defaults",
		"",
		"Every knob Signet has, its default, and why. Configuration is server-authoritative: put overrides in a",
		"ModuleScript `ServerScriptService.SignetConfig` that returns a `Net.Config` table. Signet requires it",
		"itself before the first handshake, so no script order can race it. Keys marked **live** are made to change",
		"later through `Net.Configure`; `Profile` and `Server.Limits` are fixed once the first player handshakes.",
		"Studio runs the same limits as live servers, with louder diagnostics.",
		"",
		"## Configuration (`SignetConfig`)",
		"",
		"| Key | Default | Live | Why |",
		"|---|---|---|---|",
	}
	local function section(prefix: string): { string }
		local out: { string } = {}
		for _, path in leaves do
			if string.sub(path, 1, #prefix + 1) == prefix .. "." then
				table.insert(out, path)
			end
		end
		table.sort(out)
		return out
	end
	for _, path in section("Config") do
		local key = string.sub(path, 8) -- without "Config."
		local isLive = if liveKey(live, key) then "live" else ""
		table.insert(
			lines,
			`| \`{key}\` | {show(get(defaults, path), path)} | {isLive} | {escape(Limits.Basis[path] or "")} |`
		)
	end
	table.insert(lines, "")
	table.insert(lines, "## Rate-limit presets")
	table.insert(lines, "")
	table.insert(
		lines,
		'Per player, per definition; the client mirrors the same bucket. Set with `RateLimit = "Action"` or `RateLimit = { PerSecond = 5, Burst = 10 }`.'
			.. " `PerSecond` is at most the server's `Server.Limits.EventsPerSecond`"
			.. ` ({grouped(get(defaults, "Config.Server.Limits.EventsPerSecond"))} by default), since every event also`
			.. " takes the player's global events budget. `Net.Define` accepts up to 65,535 (the most that limit can"
			.. " be: a client never knows the server's config), and the server refuses a definition whose own"
			.. " `PerSecond` is above its configured value when it starts, when the definition registers later, or"
			.. " when a `Net.Configure` after the start would lower the limit under it (a preset is not refused:"
			.. " under a lowered limit the global budget binds first). `Burst` (default max(1, 2 x PerSecond)) is not"
			.. " capped, so a definition that must absorb spikes above that rate raises `Burst`."
	)
	table.insert(lines, "")
	table.insert(lines, "| Preset | Per second | Burst | For |")
	table.insert(lines, "|---|---|---|---|")
	for _, path in section("RatePresets") do
		local preset = get(defaults, path) or {}
		table.insert(
			lines,
			`| \`"{string.sub(path, 13)}"\` | {grouped(preset.PerSecond or 0)} | {grouped(preset.Burst or 0)} | {escape(
				Limits.Basis[path] or ""
			)} |`
		)
	end
	for _, block in
		{
			{
				"EventOptions",
				"Event option defaults",
				'Applied by `Net.ToServer` / `ToClient` / `Duplex` (and their `*Args` forms) when a key is omitted. `OnInvalid` defaults to `"Error"` in Studio and `"Drop"` live; `QueueBeforeReady` defaults to true except for Priority `"Low"`.',
			},
			{ "CallOptions", "Call option defaults", "Applied by `Net.Call` / `Net.CallClient` / `Net.CallArgs`." },
			{ "Caps", "Internal caps", "Not configurable; listed so every bound Signet enforces is documented." },
		}
	do
		table.insert(lines, "")
		table.insert(lines, "## " .. block[2])
		table.insert(lines, "")
		table.insert(lines, block[3])
		table.insert(lines, "")
		table.insert(lines, "| Key | Value | Why |")
		table.insert(lines, "|---|---|---|")
		for _, path in section(block[1]) do
			table.insert(
				lines,
				`| \`{string.sub(path, #block[1] + 2)}\` | {show(get(defaults, path), path)} | {escape(
					Limits.Basis[path] or ""
				)} |`
			)
		end
	end
	table.insert(lines, "")
	return table.concat(lines, "\n")
end

return Limits
