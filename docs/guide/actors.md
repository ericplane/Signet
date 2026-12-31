# Actors and Parallel Luau

If your game runs NPC AI, projectiles or pathfinding in Parallel Luau, those scripts can send events too. This page
explains how, and what an Actor cannot do.

An Actor runs its scripts in its own Luau VM, with its own copy of every module it requires, Signet included.
Signet's network (remotes, sessions, keys, the Heartbeat flush) lives on the main VM only. From an Actor you can
still **send events**: `Fire`, `FireAll`, `FireAllEach`, `FireList`, `FireExcept` and `FireGroup` cross the
**Actor bridge** to the main VM, from the serial or the parallel phase.

Require the define at the top of the Actor's script, then fire from parallel code as you would anywhere else:

```lua
-- A Script inside an Actor (NPC AI, projectiles, pathfinding)
local combat = require(ReplicatedStorage.Shared.Net.Combat).Server -- at the top: the serial phase

RunService.Heartbeat:ConnectParallel(function()
	-- ... parallel work ...
	combat.Damaged.FireAll({ amount = 3, at = position })
	combat.Damaged.Fire(player, { amount = 25, at = position })
end)
```

## How it works

A send from an Actor takes three steps:

1. A send inside an Actor validates and encodes the value as a send on the main VM does (the same schema checks,
   the same errors on your line) into the Actor's outbox, and settles who it goes to: a list you change after the
   call changes nothing. Nothing leaves from the Actor itself.
2. At the end of the current resumption cycle the outbox goes to the main VM as one message over a same-realm
   `BindableEvent`, which never crosses the network. A batch that reaches 256 KB or 4,096 sends goes at once, so a
   very busy cycle posts more than one.
3. The main VM checks the message and sends each record as its own `Fire`, `FireAll` and the rest do once a value
   is encoded: the same routing, queues, lanes, rate limits, budgets and counts. Nothing is encoded again. In
   Signet's tests the frames that leave are byte for byte those of the same calls made on the main VM.

Sends from one Actor arrive in the order that Actor fired them. A batch is sent when it reaches the main VM, as a send
made there at that moment would be. One that arrives before the main VM's Heartbeat flush can leave in that frame; one
fired from an Actor's `Heartbeat` handler usually arrives after the flush: it leaves a frame later, or at once when that
Heartbeat had nothing to send.

## What differs from a send on the main VM

- **Outbound `Net.Use` hooks are the Actor's.** See the rule below.
- **Every send is validated.** The main VM does not encode a `Fire` it will not send (to a player it has no session
  for, say); an Actor cannot know that, so a wrong value raises there too.
- **What only the main VM knows is reported there.** A send it cannot make for a reason of its own is dropped on
  the main VM, and shows there: a revoked grant or a joining player's full startup queue in its drop counts, a
  define whose versions differ in its log (`SEND_INVALID`), a define or group it does not have in its log too
  (`ACTOR_BRIDGE_REFUSED`). A `Fire` to a player who has left sends nothing and says nothing, as on the main VM.
  Nothing raises on the Actor's line.
- **Counts live on the main VM.** `Net.Stats()` there counts an Actor's sends and drops. In the Actor it shows only
  what the Actor itself refused or vetoed.
- **A list keeps only its players.** What is not a player in a `FireList` or `FireExcept` list is left out when
  the Actor makes the send; Studio says so once (`SEND_INVALID`).

## Rules

Follow these rules when you send from an Actor:

- **Index your defines in the serial phase.** `require(...).Server` (or `.Client`) at the top of the Actor's script
  loads the bridge and compiles that define's codecs, and Roblox refuses `require` in a parallel phase. After that
  every send may run in parallel, the first included. A define first indexed inside a parallel callback raises a
  clear error.
- **Require every define on the main VM too.** The main VM sends an Actor's records under its own copy of the
  define, so one that only Actors require is refused there (`ACTOR_BRIDGE_REFUSED`: "never required on the main
  VM"). A `require` from any script of the main VM is enough.
- **Only event sends cross.** Listeners, guards, calls, `Net.Value` and the functions of `Net.Server` and
  `Net.Client` belong to the main VM: use them there, and pass results to your Actors with `Actor:SendMessage`. In an
  Actor each of them raises a clear error, and so do `FireFilter`, an event with `Chunk = true` and a `t.Handle`
  value. A module that registers listeners when it loads is therefore not one for an Actor to require.
- **`FireGroup` goes by name.** In the Actor, `Net.Group("Red")` gives a handle with that name; the main VM sends
  to the members of its own `"Red"` group. A name the main VM has not made is dropped and logged once.
- **`Net.Use` outbound hooks run in the VM that makes the send.** A hook registered in an Actor runs there, at the
  send, and can veto it. The main VM's hooks are **not** shown an Actor's sends: the values stay in the Actor and
  only encoded records cross. A hook that must see every send (an audit log, a filter) has to be registered in
  each Actor's script as well; the main VM warns once (`ACTOR_BRIDGE_HOOKS`) when it has outbound hooks and takes
  an Actor's sends. A debug tap on the main VM is told of each of them (the event, the player, the lane, the
  bytes) without its values.

  ```lua
  -- Shared/Audit.luau: required by your main scripts and at the top of each Actor's script
  Net.Use({
  	Name = "Audit",
  	Outbound = function(context, value)
  		record(context.Event, value)
  		return true
  	end,
  })
  ```

  On a client, an Actor's hooks also run before the rate limit's local mirror (which is on the main VM): a send the
  mirror then drops was already shown to them, and a send they veto spends no token. On the main VM it is the other
  way round.
- **Let an Actor live a frame longer than its last send.** What it fired goes to the main VM at the end of that
  resumption cycle; an Actor you destroy in the same breath may take its last sends with it.
- **Signet must also run on the main VM** (its Boot scripts start it). An Actor's sends wait up to 30 s for the main
  VM to listen (its start can take seconds), then are dropped with `ACTOR_BRIDGE_MISSING`. While they wait, a send
  that would bring the held batch past 16,384 sends or 768 KB is dropped and logged the same way.
- **Each installed copy of Signet has a bridge of its own.** Two packages in one place (each with its own `Remotes`
  folder) each take the sends of the Actors that required them, and neither sees the other's.

## When something is refused

A value the schema refuses raises on your line in Studio, and is dropped and logged on a live server
(`SEND_INVALID`), as on the main VM. The main VM also checks every bridge message before it sends anything, and logs
`ACTOR_BRIDGE_REFUSED` once per reason:

| Reason | What happened |
|---|---|
| the define was never required on the main VM | Only Actors require it: require it from a script of the main VM as well. Its records are skipped. |
| the define differs | The Actor's copy of a define is not the main VM's (a stale copy after a hot reload): its records are skipped. |
| not an event this realm sends | The member does not exist on the main VM, or is not an event sent from this side: its records are skipped. |
| a group the main VM has not made | `FireGroup` named a group that only the Actor created: that send is skipped. |
| a malformed batch | A truncated or foreign message: nothing of it is sent. |
| another Signet version | The Actor runs a different copy of Signet than the main VM: nothing of the message is sent. |
| a record could not be sent | Sending one record failed inside Signet: that record is skipped and the rest of the batch is sent. Please report it. |

## Security

The bridge is a `BindableEvent` in the same realm. A server's sits in `ServerStorage`, so it never replicates and
only your server scripts can fire it.

A client's bridge can be fired by an exploiter, which gives them nothing beyond calling `Fire` on their own client.
Those records take the client's own rate mirror and seal, and the server's gate checks them like any other client
traffic. The main VM's checks keep a stale or foreign copy out of its streams; they are not a trust boundary, and
nothing about the gate changes.

## What a game without Actors pays

Nothing per frame. The main VM makes one `BindableEvent` and one connection when it starts, and loads the module
that takes an Actor's sends only when the first batch arrives. The sending side loads in an Actor's VM only, with
the first define that Actor indexes.

## Limits

- A copy of Signet replaced while the game runs without `Net.Stop` (a Studio hot-reload tool) leaves its bridge
  behind for up to 5 s: sends an Actor makes in that window can go to it and be lost. `Net.Stop` removes the
  bridge at once, and the Actor's sends then wait for the next copy.
- `Net.Stop` on the main VM takes its bridge away at once. Sends an Actor handed over in that same frame are
  lost with it; later ones wait for the next start.
- The bridge has been tested in Studio, not yet on a live server: a server Actor's `Fire`, `FireAll`, `FireAllEach`,
  `FireList`, `FireExcept` and `FireGroup` from the serial and the parallel phase, and a client Actor's sends made
  before its main VM had started, all arrived and in order.
