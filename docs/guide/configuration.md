# Configuration

Every key has a default, and most games never configure anything. This page shows you where configuration lives,
which keys you can change while the game runs, and how the handshake timers behave.

Configuration is **server-authoritative and order-free**. Put a ModuleScript named `SignetConfig` in
`ServerScriptService` that returns a `Net.Config` table. Signet's server requires it itself before its engine first
starts (also when a server script sends before Signet has booted), so no script order can race it.

Clients have nothing to configure: they adopt the profile and limits from the handshake.

Here is a `SignetConfig` that sets the common keys:

```lua
--!strict
-- ServerScriptService/SignetConfig.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)

local config: Net.Config = {
	Profile = { -- server-authoritative: clients adopt it from the handshake
		Mode = "Integrity", -- "Integrity" (signed frames) | "Off"
		TagBytes = 4, -- 4 | 8
		Mac = "Hybrid", -- "Hybrid" (Blake3 on broadcasts and large frames, Poly1305 elsewhere) | "Poly1305" | "Blake3"
	},
	Server = {
		Policy = "Report", -- live; first live week of a new game, then "Quarantine" (the default)
		GuardStrike = "None", -- live; "None" | "Low"
		OutboundBytesPerSecond = 32768, -- live; per-player server-to-client budget
		HelloTimeout = 60, -- seconds; OnHandshakeFailed fires, nobody is kicked
		PlayerPosition = function(player: Player): Vector3?
			local character = player.Character
			local root = character and character.PrimaryPart
			return if root then root.Position else nil
		end, -- live; used by Net.Near
	},
	Debug = { ProfileDetail = true, SizeTable = true }, -- live; inert outside Studio
}

return config
```

Every key, its default and the reason for it are on the generated
[limits and defaults](reference/limits-and-defaults.md) page.

> [!TIP]
> **Start in Report**
> Run the first live week of a new game with `Policy = "Report"`, then switch to `"Quarantine"` (the default) once
> you have read what it reports.

## Sections

The table has four sections:

| Section | What it holds |
|---|---|
| `Profile` | `Mode` (`"Integrity"`, the default, or `"Off"`), `TagBytes`, `SaltIds`, `Mac` (`"Hybrid"`, the default, `"Poly1305"` or `"Blake3"`: which MAC signs which frames, see [Choosing the tag](security.md#choosing-the-tag)), `AllowOffLive`, `ServerToClient` (`"Unsigned"`, the default, or `"Signed"`: [server-to-client frames with a tag too](security.md#signed-server-to-client-frames-opt-in)): the wire profile, fixed once the first player handshakes. Frames are signed, never encrypted; see [Security](security.md#modes). A game in `"Off"` can ship without the package's `Security` folder ([Shipping Mode Off](security.md#shipping-mode-off-without-the-security-folder)) |
| `Server` | `Policy`, `KickMessage`, `GuardStrike`, `Limits` (the declared client rates), the outbound budget and backlog thresholds, `MemoryCeiling`, `LowMaxAge`, handshake timers (`HelloTimeout`, `ConfirmTimeout`, `KickOnTimeout`), `RotateEvery`, `PlayerPosition`, `MaxRewind`, `HandlerCpu`, `ShieldCpu`, `ClientFlush` |
| `Client` | `KeyExchange = "X25519" \| "ServerRandom"`: tests only. A live client picks per device: X25519, or ServerRandom when its projected key generation exceeds 2 s or its self-test or handshake finds X25519, the MAC or the cipher broken on that device. ServerRandom has no key agreement: the server sends the shared secret in the clear inside the Welcome, so it stops only tools that cannot read remote traffic |
| `Debug` | `ProfileDetail` (per-definition MicroProfiler labels; outside Studio Signet makes no MicroProfiler label at all), `SizeTable` (prints a size table at `Net.Define`); all inert outside Studio |

## Changing configuration later

`Net.Configure(config)` takes the same table. The `Profile` section and `Server.Limits` are fixed once the first
player has handshaken, also after that player has left; changing a key of either after that throws:

```text
Signet: profile and limits are fixed once the first player handshakes; put them in ServerScriptService.SignetConfig
```

The **live** keys are made to be tuned on a running server and take effect at once:

- `Server.Policy`
- `Server.GuardStrike`
- `Server.OutboundBytesPerSecond`
- `Server.OutboundBurst`
- `Server.PlayerPosition`
- `Server.HandlerCpu`
- `Server.ShieldCpu`
- the `Debug` keys

`Net.Configure` accepts the other `Server` keys later too, and each applies from its next use: `HelloTimeout` and
`ConfirmTimeout` to handshakes that start afterwards, the rest at once. Set those in `SignetConfig` rather than
changing them on a running server.

On the client, `Net.Configure` accepts only `Debug` (and `Client.KeyExchange` before start, for tests).

If you misspell a key, the error names the nearest valid key and lists them all:

```text
Signet: Config.Server: unknown key 'policy' (did you mean 'Policy'? valid: Policy, KickMessage, ...)
```

## Handshake timers

Every player goes through a handshake before their traffic is sealed. These timers decide what happens when one is
slow:

| Timer | Default | Behavior |
|---|---|---|
| `HelloTimeout` | 60 s from the player's session | `Net.Server.OnHandshakeFailed(player, "HelloTimeout")` once, one log line: `Info` when the client sent nothing (it is still loading: client scripts start only once the place has replicated), `Warn` with the reason when its Hellos were refused. **No kick by default**: slow phones and long loading screens are legitimate. `KickOnTimeout = true` opts in |
| `ConfirmTimeout` | 30 s after the server's reply | `OnHandshakeFailed(player, "ConfirmTimeout")`; the session is kept |
| Client retries | none | the client retries about every 10 s, forever; `Net.Client.WaitReady(timeout)` (default 30 s) returns `false, "Timeout"` instead of hanging |

Listen for both outcomes on the server:

```lua
Net.Server.OnReady(function(player, info)
	-- the session is sealed and the startup queue drained; safe for Unreliable events
	print(player, info.HandshakeSeconds, info.StartupDropped)
end)
Net.Server.OnHandshakeFailed(function(player, reason, detail)
	warn(player, reason, detail) -- "Version" | "Schema" | "HelloTimeout" | "ConfirmTimeout" | "Crypto"
end)
```

`detail` is the define's name for `"Schema"`. For `"Crypto"` it is the part that failed: `"Blake3"` (the client has no
working Blake3 and `Profile.Mac` is `"Hybrid"` or `"Blake3"`; `Mac = "Poly1305"` serves such clients), `"SelfTest"` (the
client's crypto self-test), `"Server"` (this server's, see `CRYPTO_UNAVAILABLE`) or `"Confirm"` (the client's first
sealed frame never opened). For `"HelloTimeout"` it is `"NoHello"` (the client sent none: still loading) or why its last
Hello was refused ([Diagnostics](diagnostics.md#handshake-failures-on-a-live-server) lists them).
