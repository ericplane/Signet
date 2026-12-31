# Security policy

## Supported versions

| Version | Supported |
|---|---|
| 0.1.x | yes |

Security fixes go into the newest 0.1.x release. Update to it; there are no backports to older patch versions.

## Reporting a vulnerability

Report it privately through GitHub's private vulnerability reporting:
[ericplane/Signet → Security → Report a vulnerability](https://github.com/ericplane/Signet/security/advisories/new).
Do not open a public issue, pull request or discussion for it.

Include what you can of:

- the Signet version (`Net.Version`) and the place's mode (`Integrity` or `Off`);
- what an attacker sends or does, and what happens: a crash, a freeze, memory growth, a forged or replayed
  frame that is accepted, a value that reaches a listener without passing its schema, and so on;
- a reproduction, ideally a `SignetTest.Loopback` spec using `sim.Forge` or `sim.Inject`.

You get an acknowledgement as soon as the report is read, then a fix, a patch release and an advisory that credits
you unless you ask otherwise.

## Scope

In scope: anything that breaks a guarantee in the [security guide](docs/guide/security.md#guarantees). For example,
client bytes that crash, freeze or exhaust the server through Signet, per-player memory or CPU beyond the
documented bounds, a sealed frame forged or replayed without the session key, an Instance swap that goes
undetected on a `t.Instance` field (other than between Instances that share ClassName, Name and the parent's
Name or whose 16-bit tags collide, which the guide documents), or a value that reaches a handler without passing
its schema. Which Instance a player may name is for `t.Ref`'s `Owner` or `Within`, or a Guard, not the tag.

Out of scope: what the guide lists as **not provided** or **out of scope**. That includes an exploiter reading
their own traffic or sending well-formed messages from their own client (T2 and T3), engine-level floods, and game
code that runs on attacker input (`t.Custom` readers, listeners, Guards). The decoy key catches a key copied out of
Signet's client state, and `Net._Internal` is `nil` on live clients, but finding the real keys elsewhere in a
client's memory, or reaching the runtime by requiring Signet's modules directly, is expected
([keys on the client](docs/guide/security.md#keys-on-the-client)) and not a vulnerability. So is an attacker who
works out which members are [decoys](docs/guide/security.md#decoy-members) and leaves them alone.

## Releases

Security fixes ship as patch releases on every channel: Wally, npm and the GitHub release. They are marked **security**
in [CHANGELOG.md](CHANGELOG.md).
