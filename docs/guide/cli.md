# The `signet` CLI

The `signet` CLI checks your defines in CI, writes a lockfile of your wire format, generates static types, converts
other networking libraries' definitions and fuzzes your handlers. It is optional: nothing in the runtime depends on
it.

It loads your **real** define modules inside a Roblox mock world under Lune, so what it checks is exactly what your
game runs.

## Install the CLI

Install the `signet` binary with [Rokit](https://github.com/rojo-rbx/rokit), at the version of your Signet package:

```sh
rokit add ericplane/signet@0.1.0
signet check    # from your game's root, next to its Rojo project
```

That adds `signet = "ericplane/signet@0.1.0"` to your `rokit.toml`. Every GitHub release carries the binary for
Windows, macOS and Linux, on x86-64 and ARM64, and each brings its own [Lune](https://lune-org.github.io/docs)
runtime, so you install nothing else. `signet version` prints the CLI's version and the Lune it runs on.

The CLI reads the internals of your Signet package, so it reads only a package of its own version: when you update
Signet in `wally.toml`, set the same version in `rokit.toml`. Against any other version, the commands that read the
package (`lock`, `check`, `types`, `fuzz` and `docs`) stop with exit code 2 and name both versions, before any of
that package's code runs.

To run the CLI from a checkout of the Signet repository instead (to try a change to it, say), install the Lune
version pinned in that checkout's `rokit.toml` and run `lune run <the checkout>/cli/signet <command>` from your
game's root, as you would run `signet`: `lock` writes and `check` reads `signet.lock.json` in the current folder.

## How the CLI finds your defines

Every command reads your game's Rojo project (`--project`, default `default.project.json`), finds the Signet
package in its tree, and loads every ModuleScript outside the Signet package and Wally dependencies that calls
`.Define(`. `--defines a,b` restricts that to specific modules, by instance path
(`ReplicatedStorage.Shared.Net.Combat`) or file path. Use it when another library's module also calls a `.Define(`
of its own (the CLI would load it, and stop if it fails to load), or when a define module reaches `Define` through
another name (`local define = Net.Define`), which the search does not see.

If the tree holds more than one Signet package (a second copy for a test place, say), the CLI reads the one at
`ReplicatedStorage.Packages.Signet`, or else the first by path. When the modules it loads all define through another
copy, it reads that copy instead; a copy none of them uses is never loaded, whatever its version. Each copy keeps its
own defines, so a run whose modules use two of them stops and names which define went where: pick one package's
modules with `--defines`.

Modules written for Roblox's Luau load even where Lune's older parser would refuse them: a token-aware pre-pass
strips explicit type instantiation (`f<<T>>()`) and rewrites `const` to `local`, keeping every line and column where
it was.

## Commands

| Command | Does |
|---|---|
| `signet lock` | writes `signet.lock.json` |
| `signet check` | recomputes the lock in both realm modes and checks it, the datagram budget and generated types; exits 1 on failure |
| `signet types --luau [dir]` | writes static aliases next to each define module, `Combat.luau` -> `Combat.types.luau` (both type solvers, no solver budget) |
| `signet types --ts [dir]` | writes a `.d.ts` per define module for roblox-ts consumers |
| `signet convert --from blink\|packet\|zap\|bytenet\|quicknet <file>` | writes a Signet define module and a migration report |
| `signet fuzz` | runs `SignetTest.Fuzz` over every client-to-server member; exits 1 when a handler breaks |
| `signet docs bytecost\|limits\|flowchart\|all` | regenerates the generated docs pages |
| `signet gen classes` | regenerates Signet's own `t.Instance` / `t.EnumItem` name tables (maintainers) |
| `signet version` | prints the CLI's version and the Lune it runs on (also `signet --version`) |

Exit codes: 0 success, 1 a failed check or command, 2 a usage error or a Signet package of another version.

An option the command does not have is a usage error, so a misspelt `--fail-on-growth` cannot pass unseen. So is an
argument it does not take: `signet convert` converts one file at a time, and refuses the several files of `net/*.zap`.
If your game's code waits for something that never happens under the CLI (a `WaitForChild` on an instance the project's
tree does not have), the command stops after 10 s with exit code 1.

## lock

The lockfile is the reviewable record of your wire format. `signet.lock.json` records, per define, its hash and, per
member, what travels: canonical ids per direction, the canonical schema text, delivery, size bounds, Instance refs,
worst-case retained heap, datagram fit, rate limit and audience. Keys are sorted and the format is stable, so the file
is byte-identical on every machine and its diff in a pull request *is* the wire diff.

A lockfile with one define looks like this:

```json
{
  "Defines": {
    "Combat": {
      "Entries": [
        {
          "Audience": "Everyone",
          "C2S": 0,
          "Delivery": "Reliable",
          "Kind": "ToServer",
          "MaxBytes": 4,
          "MaxRetained": 176,
          "MinBytes": 4,
          "Path": "Hit",
          "RateLimit": "Action",
          "Refs": 1,
          "Schema": "struct{charge:float(0,1,1/255),crit:bool,target:inst(BasePart),weapon:enum(sword,bow,staff)}"
        }
      ],
      "Hash": "a201c950f24a4b08"
    }
  },
  "LockVersion": 1,
  "Protocol": 1,
  "Signet": "0.1.0"
}
```

- `C2S` / `S2C` are canonical indices per direction (hot members first, then by path). The lockfile never records
  salted or server-allocated ids.
- `Schema` is one node for events and values, `(a,b)` for tuple payloads, and `request->response` for calls.
- `MinBytes`, `MaxBytes`, `Refs` and `MaxRetained` cover every codec the member compiles (both directions of a
  `Duplex`, request and response of a call). `MaxBytes` is absent when the payload holds `t.Unknown`.
- `DatagramFit` appears for Unreliable and Latest members; `RateLimit` for client-reachable ones.

`signet lock` refuses to overwrite a lockfile when a member's **layout** changed (schema, kind or delivery), because
such a change breaks anything you persisted or send across servers. Review the printed changes, then run
`signet lock --accept`.

Options: `--out <file>` (default `signet.lock.json`).

## check

`signet check` is the command for CI. It reports these findings:

| Finding | Severity | Why |
|---|---|---|
| `REALM_DIVERGENCE`: the server-mode lock differs from the client-mode lock | **fail** | the runtime would fail closed with `SCHEMA_MISMATCH`, typically because of an `if RunService:IsServer()` inside the definitions |
| `DATAGRAM_FIT`: an Unreliable / Latest worst case exceeds one datagram | **fail** | silent loss in production (`Chunk = true` members are exempt). `Net.Define` refuses such a member first, so `check` normally reports its module as one that failed to load |
| `LOCK_MISSING` / `LOCK_STALE` | **fail** | forces the wire diff into the pull request; run `signet lock` and commit |
| `TYPES_STALE`: a generated `*.types.luau` has another `DefineHash` | **fail** | the define module only warns in Studio; CI must catch it |
| `LAYOUT_CHANGE` (listed under a stale lock) | warn | bandwidth and precision review; breaks persisted or cross-server data |
| `SIZE_GROWTH`: `MinBytes` / `MaxBytes` grew | warn (`--fail-on-growth` to fail) | catches regressions such as "Hit 3 -> 7 B"; `--growth <bytes>` sets the threshold |
| `BUDGET_UNITS`: a define over 150 solver units | warn | type-solver slowdowns |
| `TYPES_OUTDATED`: generated types match the hash but not the current generator | warn | regenerate |
| `ENTRY_ADDED` / `ENTRY_REMOVED` / `DEFINE_ADDED` / `DEFINE_REMOVED` | info | harmless at runtime; visible in review |

Both realm modes load the define modules in fresh require scopes with the realm set, so a definition that
branches on the realm shows up as two different locks. Options: `--lock <file>`, `--types-dir <dir>` (where
generated types live when not next to their define), `--growth <bytes>`, `--fail-on-growth`.

It also warns on what the definitions show of the attack surface (`SECURITY_OPEN_INSTANCE`,
`SECURITY_ECONOMY_NOT_IDEMPOTENT`, `SECURITY_ALLOW_UNKNOWN`, `SECURITY_ALLOW_CUSTOM`, `SECURITY_DEFAULT_MAX`), and
`--json` prints one JSON document `{ Failed, Findings }` for CI.

### In CI

Add a workflow that runs the check on every pull request:

```yaml
# .github/workflows/signet.yml
name: signet
on: [pull_request]
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: CompeyDev/setup-rokit@v0.2.1 # installs the tools pinned in rokit.toml (signet among them)
      - run: wally install
      - run: signet check
      - run: signet fuzz --setup ServerScriptService.FuzzSetup # optional, see fuzz below
```

## types

Generate static types when a place stays on the old type solver, when a define is over the solver budget, or for
roblox-ts:

```sh
signet types --luau          # next to each define module: Combat.luau -> Combat.types.luau
signet types --luau types/   # or into a directory
signet types --ts            # Combat.luau -> Combat.d.ts
```

`--luau` output is a self-contained module of concrete types: one table type per face with real parameter names
(including tuple members, whose names it reads from the define's signature), named payload aliases, and
`DefineHash`. It type-checks on **both** solvers and has no solver budget.

A file is named after its define module. Where two defines would share one (two defines in one module, or two
modules of one name written into one directory), each file is named after its define instead: `Combat.types.luau`
and `CombatFx.types.luau`. `--ts` has no second name to give, since a `.d.ts` sits beside the module it declares:
it stops and asks for one define per module.

Use it from the define module:

```lua
local CombatTypes = require(script.Parent["Combat.types"]) -- generated
return Net.Define("Combat", { ... }, { Types = CombatTypes }) :: CombatTypes.Bundle
```

The first run works even though `Combat.types` does not exist yet: the CLI supplies a placeholder while it loads
the define.

`--ts` output declares the define module for a roblox-ts project (`import Combat from
"shared/Net/Combat"`) with `this: void` faces and labeled tuple parameters, referencing `@rbxts/signet` for
`Connection`, `Group` and the other shared types.

## convert

`signet convert` turns another library's definitions into a Signet define module:

```sh
signet convert --from blink net/Game.blink --scan src --out src/shared/Net
signet convert --from packet src/shared/Packets.luau --scan src --out src/shared/Net
signet convert --from zap net/net.zap --scan src --out src/shared/Net
signet convert --from bytenet src/shared/Packets.luau --scan src --out src/shared/Net
signet convert --from quicknet src/shared/Net.luau --scan src --out src/shared/Net
```

- **Blink** files are parsed (types, structs, enums, tagged enums, maps, sets, scopes, events, functions).
- **Zap** 0.6 files are parsed (`type`, `struct`, `enum` and tagged `enum`, `map`, `set`, optionals, arrays,
  `string.utf8` / `string.binary`, `buffer`, `vector`, `CFrame`, `Instance.Class`, `unknown`, `event`,
  `funct`, `opt`; `namespace` is not supported yet). Tuple parameter names come from the file itself.
  `string.utf8(..n)` counts characters and Zap checks `4n` bytes, so it becomes `t.String(4n)`.
- **ByteNet** 0.4.6 modules are *executed* with a recording shim in place of ByteNet, as Packet modules are:
  `defineNamespace` and `definePacket` record each packet and its `reliabilityType`. ByteNet packets go both
  ways, so the converter reads your sources: `.send(` only makes it a `ToServer`, `.sendTo...(` only a
  `ToClient`, both or neither a `Duplex` (a report line). A returned namespace is the define's top level;
  namespaces returned in a table keep their keys as Signet namespaces.
- **QuickNet** 0.4.0-beta modules are executed the same way: `register` records each event, and `:Response`,
  `:Unreliable`, `:SetRateLimit` and `:SetResponseTimeout` its options. The returned table's keys name the
  definitions (nested tables become namespaces); `.OnServerEvent` or `:FireServer(` only makes an event a
  `ToServer`, `.OnClientEvent` or a server `:Fire...(` only a `ToClient`, `:Response(...)` a `Call`.
- **Packet** modules are *executed* with a recording shim in place of Packet: each `Packet("Hit", Packet.NumberU16,
  ...)` call records a definition. Packet does not say which way a packet travels, so the converter reads your
  sources: `.OnServerEvent` makes it a `ToServer`, `.OnClientEvent` a `ToClient`, `:Response(...)` a call.
- Positional payloads become the curried tuple form, named after **your own handler parameters**
  (`OnServerEvent:Connect(function(player, slot, at)`); where none is found, `arg1..argN` and a report line.
  `--struct` emits struct payloads instead (1 solver unit instead of 4; call sites must then pass a table).
- Every client-reachable definition gets an explicit `RateLimit` to confirm. Where the source has no bound (Zap's
  plain `string`, `T[]`, `map`, `set`, `unknown`; every ByteNet `string`, `buff`, `array`, `map`; QuickNet's
  `StringLong`, `Buffer`, `{ T }`, `{ [K] = V }`), Signet's
  default bound is written out and named in the report; the converter lowers its own bounds (and, when a record
  could never load otherwise, the source's) until Net.Define accepts the record, one report line each.
- A Zap file with more positional events than Luau's type checker handles as tuple forms (Signet's solver budget
  of 150 units, a tuple costing 4) gets struct payloads instead, with one report line.
- Every constraint the source states carries over into the define or is a report line: number ranges (`u8(0..100)`
  becomes `t.Int(0, 100)`, `f32(0..1)` `t.Float(0, 1)`; Signet has no `f64` range, so that one is a line), Instance
  classes (`Instance.BasePart` becomes `t.Instance.BasePart`, a bare `Instance` is a line), unreliable delivery
  (Zap's `type: Unreliable`, ByteNet's `reliabilityType = "unreliable"`, QuickNet's `:Unreliable()`), QuickNet's
  fixed-point ranges (`Vector3FX16` becomes `t.Vector3(t.Float(-327.68, 327.67, 0.01))`) and every length bound.
- Only the source's own "any value" (`unknown`, Packet's and QuickNet's `Any`) is written with `AllowUnknown = true`.
  A type the converter cannot read (a ByteNet, Packet or QuickNet type the module requires from another module, a
  name the library does not define, a Packet list index, a QuickNet type `t` has no codec for) becomes `t.Unknown`
  without it, with a report line naming it: Net.Define refuses
  it in a client-sent record until you write its `t.*` codec.

### The migration report

The **migration report** (`<Name>.migration.md`) is a checklist: every lossy mapping (Packet `Any` becomes
`t.Unknown()`, unbounded Blink maps get a default max, tagged enums change value shape), every invented bound,
every rate limit to confirm, every parameter to rename. For Zap, ByteNet and QuickNet it also states each definition's
worst-case payload bytes per event in the source library and in Signet at the converted bounds (ids and framing
excluded), e.g. `3,585 B -> 3,522 B (-63 B)` for the bench's 128-entity snapshot; Signet's side is the size its
compiled codec reports (`signet lock` lists it too).

Options: `--name`, `--out`, `--scan`, `--signet <require expression>`, `--force` to overwrite. See the
[Blink](migration/blink.md), [Packet](migration/packet.md), [Zap](migration/zap.md), [ByteNet](migration/bytenet.md) and
[QuickNet](migration/quicknet.md) guides.

## fuzz

`signet fuzz` sends generated values to every handler your clients can reach:

```sh
signet fuzz --setup ServerScriptService.FuzzSetup              # every client-to-server member, 200 cases each
signet fuzz --setup ServerScriptService.FuzzSetup --cases 1000 --seed 7
signet fuzz --setup ServerScriptService.FuzzSetup --paths Shop.Buy --seed 7   # one member's run again, exactly
```

`signet fuzz` runs [`SignetTest.Fuzz`](testing.md#fuzzing-your-handlers) over every client-to-server member
(`Net.ToServer`, `Net.Duplex`, `Net.Call`) of your defines. Each member gets a fresh `SignetTest.Loopback` sim of all
your defines, with two players and the run's seed, so its run does not depend on the others: `--paths Shop.Buy`, or
`--paths Shop` for a whole define, replays it exactly. It uses your game's own SignetTest, so name a project that has
[SignetTest next to Signet](testing.md#install-signettest) with `--project`. The CLI looks for the copy whose `Signet`
sibling is the Signet copy your defines use.

### Install your handlers

The CLI loads your define modules, not your server scripts, so it has no handlers of its own. Without them, events
still take the full path (decode, validation, your guards and middleware) and calls are skipped with a line saying
so.

`--setup` names a ModuleScript of your tree, by instance path or file path, that returns a function. That
function runs on every sim before its member is fuzzed and installs your handlers. It may return `SignetTest.Fuzz`
options for every member (`Check`, `Reset`, `Instances`, `Custom`, `MaxCpu`, `Edge`, `Race`, `Cases`); `--cases`
overrides its `Cases`, and `--seed` (default 1) seeds both the sims and the values.

```lua
-- ServerScriptService/FuzzSetup.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Combat = require(ReplicatedStorage.Shared.Net.Combat)
local Shop = require(ReplicatedStorage.Shared.Net.Shop)
local CombatService = require(ServerScriptService.Services.Combat)
local ShopService = require(ServerScriptService.Services.Shop)

return function(sim: any)
	sim.ServerOf(Shop).Buy.Handle(ShopService.Buy)
	sim.ServerOf(Combat).Hit.On(CombatService.Hit)
	local target = Instance.new("Part")
	target.Parent = workspace
	return { Instances = { target } } -- Combat.Hit carries an Instance: give Fuzz some to send
end
```

A member with an Instance field needs `Instances`: without them its line reads `ERROR ... no candidate for
t.Instance BasePart` and the run exits 1.

The CLI's world is a mock of the engine, not Roblox: it has the Instances of your project file and the ones your code
makes, and no physics. A `Vector3` there is Luau's plain `vector`. Its `.X`, `.Y` and `.Z` and its arithmetic work,
but `.Magnitude`, `.Unit`, `:Dot()` and `:Lerp()` raise `attempt to index vector with 'Magnitude'`, and the run
reports that as your handler's error. Where a handler or a Guard needs one of them, compute it from the components
(`math.sqrt(dx * dx + dy * dy + dz * dz)`), as [SignetGuards](guards.md) do, or give the setup module a handler of
its own.

Each member gets one line of output. A failure adds the shrunk value as a spec to paste, and the run exits 1:

```text
Signet: fuzz Combat.Hit (ToServer): 200 case(s), 200 accepted, 0 refused.
Signet: fuzz Combat.Ready (ToServer): skipped, it carries t.None, no value to vary.
Signet: fuzz Shop.Buy (Call): FAILED on case 1 (HandlerError): ServerScriptService.Services.Shop:12: attempt to perform arithmetic (mul) on nil and number
  a spec that replays it, in the command's sim (SignetTest.Loopback(Combat, { Players = 2, Seed = 7, Defines = { Shop } }) and the --setup function run on it):
    -- SignetTest.Fuzz: Shop.Buy failed (HandlerError) on case 1 of 200, seed 7; shrunk in 1 replay.
    ...
Signet: fuzz Shop.Catalog (Call): skipped, it carries t.None, no value to vary.
Signet: fuzz FAILED: 4 member(s), 1 failed, 2 skipped (seed 7).
```

## docs

`signet docs bytecost`, `limits`, `flowchart` and `all` regenerate the [reference](index.md#reference-generated)
pages from Signet's own tables (`--dir`, default `docs/guide/reference`; `--out` for one page). `--verify` exits 1
when a codec's measured size differs from the size its contract promises, when a default lacks a documented
reason, or when a drop reason is missing from the flowchart.

## gen classes (maintainers)

`t.Instance.<Class>` and `t.EnumItem.<Enum>` are checked against tables generated from luau-lsp's Roblox
definitions: `src/Schema/ClassTypes.luau` and `EnumTypes.luau` (the types) and the `NAMES` blocks of
`Classes.luau` and `Enums.luau` (the runtime name sets). Run this in a Signet checkout after bumping `luau-lsp` in
`rokit.toml`, and commit the four files together:

```sh
lune run cli/signet gen classes            # rewrite the tables that changed
lune run cli/signet gen classes --check    # exit 1 when any of them is stale (CI)
```

The definitions file is the one in the pinned luau-lsp release (downloaded once into
`.cache/luau-lsp-<version>.globalTypes.d.luau`); `--defs <file>` or `LUAU_DEFS` uses another. A class is every
declared type whose `extends` chain reaches `Instance`; an enum is every `Enum<Name> extends EnumItem`. Names are
sorted bytewise, so a regeneration from the same definitions is byte-identical. The type modules keep their own
comment header (only the count in it is rewritten), and `Classes.luau` / `Enums.luau` change only inside their
generated `NAMES` block. `--dir` points at another
`Schema` folder. The CLI's own type gate is `lune run cli/check-types` (luau-lsp, new solver: `cli/` under Lune's
types and `cli/lib` as the test tree loads it).
