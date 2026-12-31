"""Turn pasted Roblox Studio Output into benchmark tables.

    python bench/tools/collect.py output.txt [more.txt ...] [--round N]
    python bench/tools/collect.py - < output.txt
    python bench/tools/collect.py integrity.txt off.txt --out bench/results

Pass UTF-8 or UTF-16 logs as copied. Studio timestamps and context around "@@BENCH "
records are ignored. Add --tables to recover missing pairs from rounded summary
tables. Use --manifest with the source manifest saved for the capture. The default
output directory is bench/results.

results.md groups results by scenario and lists setup failures and remote notes.
--round N selects one round per run for the tables. results.json keeps all parsed
records. collection.json identifies the inputs, collector, manifest and round filter.
With no records the command exits with status 1.

The game writes its log format into the Run record. This collector reads the format of
its own version only and refuses a log in any other.

Which measurements count

The server's Result combines the clients for each library and scenario. Without it,
ClientResult lines can supply client readings alone. Repeated RunIds join the same
run. Identical copies count once. Keep distinct rounds, but take only the first turn
of a pair within a round. If no input proves the order without contradiction, show a
consistent choice and leave it unranked.

Config.Remeasure can repeat a disturbed pair. Attempt records describe individual tries
and never count as extra results. The table shows the kept attempt, readings where
available and any remaining disturbance. OrphanAttempts preserves tries without a
Result, even in a capture missing its Run line.

For client-only logs, ClientKept identifies the chosen attempt. A lone first attempt
needs no confirmation unless an Attempt record shows a retry. With missing or
conflicting evidence of the choice, display the first available attempt and leave the
pair unranked.

Config.SignetMode defaults to Integrity. A fixed adapter mode takes precedence over
Version and the run mode. SignetOff reads "Signet Off" even alongside "Signet
Integrity" or without a Version. SignetSigned reads "Signet Integrity (signed S2C)"
and SignetBlake3 reads "Signet Integrity (Blake3 MAC)". Secondary entries sort last
without a rank.

Traffic and delivery

Captures hold one-way latency in milliseconds, separate directions for two-way traffic,
server Heartbeat time in ms, baseline noise flags and tick order. For S9 to S11 a slow
sender can use fewer KB/s by missing sends. Sort instead by SenderBytesPerMsg, the
sending side's bytes per message sent per recipient. Add both directions where
applicable and round the exact result half up to three decimals.

Traffic is net of the mean of the Baseline and Quiet rates. Judge negative readings
against the idle spread. NetIdleWindows is 2 only if all sides use both windows.
NetIdleFallback names sides using Baseline alone. Warn if a client's idle send rates
differ by more than both three standard deviations and 0.3 KB/s.

To reduce the effect of starting at one point in a server frame, the game spreads the
client sends of S3, S5, S7 and S10 across one frame. A pair's own network takes priority
over its run's and false means clean. report.py ranks networks separately.

CPU and frame costs

Each realm reports milliseconds per second for sends, manual flushes above idle,
Heartbeat time above baseline and game handlers. StatsProbe reports readable counters
and coverage. Partial totals appear without ranks. Clients also report extra
milliseconds per frame and the percentage of a 60 FPS frame. A cap hides frame cost and
throttled renders have no FPS, lows or frame cost. Tables identify capped or throttled
clients where no usable reading remains.

report.py ranks by the span summary. It times work from simulation start through three
deferrals after the later post-simulation signal, subtracts mean idle work and
estimates errors from block means. Where the calibration found the library's own
bracket complete, the total uses that bracket. SpanProbe reports coverage. Compare
CpuCalibration against RemoteEvent after the library rows. Calibration never ranks.

Receive batches measure library event handlers separately. They never enter the total.
A library flush clock that spans other windows reads "mixed".

The game scales idle bracket time to the measured CPU speed and records the factors.

Limits and failures

List X1 to X5 separately by scenario and shipped or raised limits, using the result's
RelaxLimits or the run's. Sort by library name without ranking. X5 also lists variants
and its health after resets or waits. Show idle frame p99, errors absent from Idle and
the X3 heap peak for other remotes where available.

A stalled pair and pairs it prevents are failures. Loss and latency read "stalled" or
"not run". The stall section gives the cause and resume instructions, or the recovery
and the measurements after it. StallTest never ranks. Config.Exclude pairs read
"excluded" and sort with unsupported pairs without counting as failures.

Native compilation warnings identify the script owner, peer and server load order. A
module ceiling and an exhausted shared budget give the same memory error. Flag either
as interpreted and sort those rows last for CPU and send time. Other failures remain
visible and rank as measured.

Include leaks.txt from leaks.py to show departed players, retained references, KB per
departure with noise and whether rejoining clients participated. These simulator
results never rank. LeakTest appears last as a control.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import statistics
import sys
from collections import OrderedDict, defaultdict
from decimal import Decimal
from fractions import Fraction
from pathlib import Path

PREFIX = "@@BENCH "
# The format the game writes into its Run record. It changes with the meaning of a
# reading, so an older or newer log belongs with the tools of its own version.
RUN_FORMAT = 23
LEAK_FORMAT = 2 # leaks.py FORMAT_VERSION

SCENARIO_ORDER = [
    "EntitiesMoving20",
    "EntitiesMoving60",
    "EntitiesStatic",
    "SmallEvents",
    "SmallEventsStress",
    "Booleans",
    "MixedStrings",
    "RpcRoundTrip",
    "Burst",
    "MixedBroadcast60",
    "LargePayload",
    "InstanceRefs",
    "ManyEvents",
    "StateCrowd",
    "StateKeyed",
]

COLUMNS = [
    ("Library", "Lib", None),
    ("Run", "Run", None),
    ("Round", "Round", None),
    ("Kind", "Kind", None),
    ("Server out KB/s", "SrvOutKBps", "{:.2f}"),
    ("Server in KB/s", "SrvInKBps", "{:.2f}"),
    ("Client in KB/s", "CliInKBps", "{:.2f}"),
    ("Client out KB/s", "CliOutKBps", "{:.2f}"),
    ("B/msg", "BytesPerMsg", "{:.0f}"),
    ("Loss %", "LossPct", "{:.1f}"),
    ("Send us/call", "SendUs", "{:.1f}"),
    ("Server HeartbeatTime", "SrvHeartbeat", "{:.3f}"),
    ("Server frame p95 ms", "SrvFrameP95", "{:.2f}"),
    # Show "throttled" if no client has usable rendering data.
    ("Client FPS p50", "CliFpsShown", "{:.0f}"),
    ("Client 1% low", "CliLow1Shown", "{:.0f}"),
    ("RPC p50 ms", "RpcP50Ms", "{:.1f}"),
    ("RPC p99 ms", "RpcP99Ms", "{:.1f}"),
    ("RPC calls/s", "RpcCallsPerSec", "{:.0f}"),
    ("Notes", "Note", None),
]

# Show these columns before Notes only where a row supplies a value.
MEASURED_COLUMNS = [
    ("Latency p50 ms", "LatP50Ms", "{:.1f}"),
    ("Latency p99 ms", "LatP99Ms", "{:.1f}"),
    # Two-way scenarios need separate latency columns for each direction.
    ("Latency S2C p50 ms", "LatS2CP50Ms", "{:.1f}"),
    ("Latency S2C p99 ms", "LatS2CP99Ms", "{:.1f}"),
    ("Latency C2S p50 ms", "LatC2SP50Ms", "{:.1f}"),
    ("Latency C2S p99 ms", "LatC2SP99Ms", "{:.1f}"),
    ("Server Heartbeat ms", "SrvHeartbeatMs", "{:.3f}"),
    ("Server CPU ms/s", "SrvCpuMsPerSec", "{:.3f}"),
    ("Client CPU ms/s", "CliCpuMsPerSec", "{:.3f}"),
    ("Client frame cost ms", "CliFrameCost", "{:.3f}"),
    ("Client frame cost % of 60 FPS", "CliFrameCostPctShown", "{:.1f}"),
    # report.py ranks span CPU with the same cap and throttle rules.
    ("Server span CPU ms/s", "SrvSpanCpuMsPerSec", "{:.3f}"),
    ("Client span CPU ms/s", "CliSpanCpuMsPerSec", "{:.3f}"),
    ("Client span frame cost ms", "CliSpanFrameCost", "{:.3f}"),
    # Receive work stands beside the total. An absent RecvCpuPartial flag means the
    # reading is complete.
    ("Server receive CPU ms/s", "SrvRecvCpuMsPerSec", "{:.3f}"),
    ("Client receive CPU ms/s", "CliRecvCpuMsPerSec", "{:.3f}"),
    # Show the network only if some pair runs under impairment.
    ("Network", "Network", None),
    ("Ping ms", "PingMs", "{:.1f}"),
]

SORT_KEY = {
    "RpcRoundTrip": "RpcP50Ms",
    "SmallEvents": "CliOutKBps",
    "SmallEventsStress": "CliOutKBps",
    "Burst": "CliOutKBps",
    "MixedStrings": "BothOutKBps",
    "MixedBroadcast60": "SrvHeartbeat", # server frame cost for fan-out
    # A slow sender can use fewer KB/s by missing sends. Compare bytes per message sent
    # in S9 to S11.
    "LargePayload": "SenderBytesPerMsg",
    "InstanceRefs": "SenderBytesPerMsg",
    "ManyEvents": "SenderBytesPerMsg",
    # S12 scores state age and how fast a late joiner catches up.
    "StateCrowd": "StateAgeP99Ms",
    "StateKeyed": "StateConvergeMs",
}
# The sender determines which counters to divide. Prefer a record's Direction over the
# scenario default.
DIRECTIONS = {
    "EntitiesMoving20": "S2C", "EntitiesMoving60": "S2C", "EntitiesStatic": "S2C", "SmallEvents": "C2S",
    "SmallEventsStress": "C2S", "Booleans": "S2C", "MixedStrings": "Both", "RpcRoundTrip": "RPC", "Burst": "C2S",
    "MixedBroadcast60": "S2C", "LargePayload": "Both", "InstanceRefs": "Both", "ManyEvents": "Both",
    "StateCrowd": "S2C", "StateKeyed": "S2C",
}
# Use finer Heartbeat readings in milliseconds only if every row has them.
FINER_SORT_KEY = {"SrvHeartbeat": "SrvHeartbeatMs"}

# List X1 to X5 counts, milliseconds and kilobytes by library name without ranks.
SECURITY_ORDER = ["CraftedValues", "RemoteSpyRefire", "MalformedCalls", "OversizedCalls", "NestedBombs"]
SECURITY_TITLES = {
    "CraftedValues": "X1 crafted values through the library's own client API",
    "RemoteSpyRefire": "X2 remote spy: one captured message re-fired (raw remote and through the library's API)",
    "MalformedCalls": "X3 malformed FireServer calls on the library's remotes",
    "OversizedCalls": "X4 oversized FireServer calls on the library's remote",
    "NestedBombs": "X5 nested table and buffer bombs",
}
_SEC_HEAD = [("Library", "Lib", None), ("Run", "Run", None), ("Round", "Round", None), ("Kind", "Kind", None)]
_SEC_AFTER = [
    ("Delivered a normal message before", "DeliveredBefore", None),
    ("Normal messages after (of 10)", "NormalAfter", "{:.0f}"),
    ("After reset / wait (of 10)", "NormalAfterReset", "{:.0f}"),
    ("Reset by", "ResetBy", None),
    # With two or more players, sample a bystander alongside the first attacker count.
    ("Other client's normal messages after (of 10)", "BystanderNormalAfter", "{:.0f}"),
]
# The idle server frame p99 gives context for attack times.
_SEC_IDLE = [("Idle server frame p99 ms (before the test)", "IdleFrameP99Ms", "{:.1f}")]
_SEC_FRAMES = [
    ("Server frame p99 ms", "SrvFrameP99Ms", "{:.1f}"),
] + _SEC_IDLE + [
    ("Server frame max ms", "SrvFrameMaxMs", "{:.1f}"),
    ("Lua heap peak KB", "LuaKBPeak", "{:.0f}"),
    ("Memory peak MB", "TotalMBPeak", "{:.1f}"),
]
# Separate new server errors from text seen in the preceding Idle window and include the
# idle error rate.
_SEC_CAUSED = [
    ("Server errors the attack caused", "ServerErrorsCaused", "{:.0f}"),
    ("Server errors per second before the attack", "IdleErrorsPerSec", "{:.2f}"),
]
SECURITY_COLUMNS = {
    "CraftedValues": _SEC_HEAD + [
        ("Values sent", "Sent", "{:.0f}"),
        ("Rejected before sending", "Rejected", "{:.0f}"),
        ("Never delivered", "NotDelivered", "{:.0f}"),
        ("Stopped by the hand validation", "HandChecked", "{:.0f}"),
        ("Delivered as sent", "AsSent", "{:.0f}"),
        ("Delivered changed (valid, not as sent)", "Sanitized", "{:.0f}"),
        ("Delivered invalid", "InvalidValues", "{:.0f}"),
        ("Sent while normal messages were stopped", "AfterBlock", "{:.0f}"),
        ("Not sent (the security suite stopped)", "NotRun", "{:.0f}"),
        ("API call errored, still delivered", "ErroredButDelivered", "{:.0f}"),
        ("Server errors", "ServerErrors", "{:.0f}"),
    ] + _SEC_CAUSED + [
        ("Server warnings", "ServerWarnings", "{:.0f}"),
        ("Normal messages stopped after", "BlockedAfter", "{:.0f}"),
    ] + _SEC_IDLE + [
    ] + _SEC_AFTER + [("Invalid values that reached the handler", "InvalidCases", None), ("Notes", "Note", None)],
    # Compare replayed FireServer arguments with the same message sent through the
    # library's API to show what the raw remote protects.
    "RemoteSpyRefire": _SEC_HEAD + [
        ("Captured calls per message", "CapturedCalls", "{:.0f}"),
        ("Raw: re-fired copies", "Sent", "{:.0f}"),
        ("Raw: reached the server", "ReachedRemote", "{:.0f}"),
        ("Raw: reached the handler", "ReachedHandler", "{:.0f}"),
        ("API: sent", "ApiSent", "{:.0f}"),
        ("API: client send errors", "ApiSendErrors", "{:.0f}"),
        ("API: reached the handler", "ApiReachedHandler", "{:.0f}"),
        ("Raw: server frame p50 ms", "SrvFrameP50Ms", "{:.1f}"),
        ("Raw: server frame p99 ms", "SrvFrameP99Ms", "{:.1f}"),
    ] + _SEC_IDLE + [
        ("Raw: server frame max ms", "SrvFrameMaxMs", "{:.1f}"),
        ("Raw: Lua heap peak KB", "LuaKBPeak", "{:.0f}"),
        ("Raw: memory peak MB", "TotalMBPeak", "{:.1f}"),
        ("Raw: recovery ms", "RecoverMs", "{:.0f}"),
        ("API: server frame p99 ms", "ApiSrvFrameP99Ms", "{:.1f}"),
        ("API: server frame max ms", "ApiSrvFrameMaxMs", "{:.1f}"),
        ("API: Lua heap peak KB", "ApiLuaKBPeak", "{:.0f}"),
        ("API: recovery ms", "ApiRecoverMs", "{:.0f}"),
        ("Server errors (raw)", "ServerErrors", "{:.0f}"),
        ("Server errors the attack caused (raw)", "ServerErrorsCaused", "{:.0f}"),
        ("Server warnings (raw)", "ServerWarnings", "{:.0f}"),
        ("Server errors (API)", "ApiServerErrors", "{:.0f}"),
        ("Server errors the attack caused (API)", "ApiServerErrorsCaused", "{:.0f}"),
        ("Server errors per second before the attack", "IdleErrorsPerSec", "{:.2f}"),
        ("Raw: normal messages stopped after", "BlockedAfter", "{:.0f}"),
        ("API: normal messages stopped after", "ApiBlockedAfter", "{:.0f}"),
    ] + _SEC_AFTER + [
        ("API: normal messages after (of 10)", "ApiNormalAfter", "{:.0f}"),
        ("API: after reset / wait (of 10)", "ApiNormalAfterReset", "{:.0f}"),
        ("API: reset by", "ApiResetBy", None),
        ("Notes", "Note", None),
    ],
    # Each library receives the same number of calls on the message remote. Keep other
    # remotes separate because their total grows with the remote count.
    #
    # Distinguish invalid deliveries from garbage decoded as a valid event. Intact
    # copies of the captured message belong to X2 and count separately.
    "MalformedCalls": _SEC_HEAD + [
        ("Calls on the message remote", "Sent", "{:.0f}"),
        ("Reached the server (message remote)", "ReachedRemote", "{:.0f}"),
        ("Invalid values that reached the handler", "InvalidValues", "{:.0f}"),
        ("Valid-shaped values that reached the handler", "ValidValues", "{:.0f}"),
        ("Delivered with fields outside the shape", "WithExtraField", "{:.0f}"),
        ("Stopped by the hand validation", "HandChecked", "{:.0f}"),
        ("Captured message delivered unchanged", "CapturedCopies", "{:.0f}"),
        ("Server errors", "ServerErrors", "{:.0f}"),
    ] + _SEC_CAUSED + [
        ("Server warnings", "ServerWarnings", "{:.0f}"),
    ] + _SEC_FRAMES + [("Lua heap growth KB", "LuaKBGrowth", "{:.0f}"), ("Recovery ms", "RecoverMs", "{:.0f}")] + [
        ("Other remotes", "OtherRemotes", "{:.0f}"),
        ("Calls on other remotes", "OtherSent", "{:.0f}"),
        ("Other remotes: reached the handler", "OtherReachedHandler", "{:.0f}"),
        ("Other remotes: invalid values that reached the handler", "OtherInvalidValues", "{:.0f}"),
        ("Other remotes: valid-shaped values that reached the handler", "OtherValidValues", "{:.0f}"),
        ("Other remotes: stopped by the hand validation", "OtherHandChecked", "{:.0f}"),
        ("Other remotes: captured message delivered unchanged", "OtherCapturedCopies", "{:.0f}"),
        ("Other remotes: server errors", "OtherServerErrors", "{:.0f}"),
        ("Other remotes: server errors the attack caused", "OtherServerErrorsCaused", "{:.0f}"),
        ("Other remotes: server warnings", "OtherServerWarnings", "{:.0f}"),
        ("Other remotes: server frame p99 ms", "OtherFrameP99Ms", "{:.1f}"),
        # The peak, because the final size depends on garbage collection.
        ("Other remotes: Lua heap peak KB", "OtherLuaKBPeak", "{:.0f}"),
    ] + _SEC_AFTER + [("Notes", "Note", None)],
    "OversizedCalls": _SEC_HEAD + [
        ("Calls", "Sent", "{:.0f}"),
        ("Bytes each", "Bytes", "{:.0f}"),
        ("Reached the server", "ReachedRemote", "{:.0f}"),
        ("Reached the handler", "ReachedHandler", "{:.0f}"),
        ("Invalid values that reached the handler", "InvalidValues", "{:.0f}"),
        ("Stopped by the hand validation", "HandChecked", "{:.0f}"),
        ("Server ms per message", "MsPerMessage", "{:.2f}"),
        ("Arrival s", "ArriveSeconds", "{:.2f}"),
    ] + _SEC_FRAMES + [
        ("Recovery ms", "RecoverMs", "{:.0f}"),
        ("Server errors", "ServerErrors", "{:.0f}"),
    ] + _SEC_CAUSED + _SEC_AFTER + [("Notes", "Note", None)],
    "NestedBombs": _SEC_HEAD + [
        ("Variants", "Variants", "{:.0f}"),
        ("Calls", "Sent", "{:.0f}"),
        ("Reached the handler", "ReachedHandler", "{:.0f}"),
        ("Invalid values that reached the handler", "InvalidValues", "{:.0f}"),
        ("Delivered with fields outside the shape", "WithExtraField", "{:.0f}"),
        ("Stopped by the hand validation", "HandChecked", "{:.0f}"),
        ("Captured message delivered unchanged", "CapturedCopies", "{:.0f}"),
        ("Deepest nesting that reached the server", "DeepestReplicated", "{:.0f}"),
        ("Largest frame growth ms", "FrameGrowthMs", "{:.1f}"),
        ("Server frame max ms", "SrvFrameMaxMs", "{:.1f}"),
    ] + _SEC_IDLE + [
        ("Lua heap peak KB", "LuaKBPeak", "{:.0f}"),
        ("Server errors", "ServerErrors", "{:.0f}"),
    ] + _SEC_CAUSED + [
        ("Server warnings", "ServerWarnings", "{:.0f}"),
        ("Delivered a normal message before", "DeliveredBefore", None),
        ("Fewest normal messages after (of 10)", "NormalAfter", "{:.0f}"),
        # Count the variants needing recovery and report the fewest deliveries after
        # recovery and after all checks.
        ("Variants that needed a reset / wait", "ResetVariants", "{:.0f}"),
        ("Fewest after reset / wait (of 10)", "NormalAfterReset", "{:.0f}"),
        ("Reset by", "ResetBy", None),
        ("Fewest once each variant's check was done (of 10)", "FinalNormalAfter", "{:.0f}"),
        ("Fewest of another client's normal messages after (of 10)", "BystanderNormalAfter", "{:.0f}"),
        ("Variants after which the attacking client froze", "FrozenVariants", "{:.0f}"),
        ("Notes", "Note", None),
    ],
}
BOMB_COLUMNS = _SEC_HEAD[:3] + [
    ("Route", "Route", None),
    ("Variant", "Variant", None),
    ("Calls", "Sent", "{:.0f}"),
    ("Client send errors", "FireErrors", "{:.0f}"),
    ("Reached the server", "ReachedRemote", "{:.0f}"),
    ("Depth that reached the server", "Depth", "{:.0f}"),
    ("Reached the handler", "ReachedHandler", "{:.0f}"),
    ("Invalid values that reached the handler", "InvalidValues", "{:.0f}"),
    ("Delivered with fields outside the shape", "WithExtraField", "{:.0f}"),
    ("Stopped by the hand validation", "HandChecked", "{:.0f}"),
    ("Captured message delivered unchanged", "CapturedCopies", "{:.0f}"),
    ("Frame growth ms", "FrameGrowthMs", "{:.1f}"),
    ("Server frame max ms", "SrvFrameMaxMs", "{:.1f}"),
    ("Lua heap peak KB", "LuaKBPeak", "{:.0f}"),
    ("Server errors", "ServerErrors", "{:.0f}"),
    ("Server errors the attack caused", "ServerErrorsCaused", "{:.0f}"),
    # Client frame times reveal freezes after a variant runs library code.
    ("Attacking client frame ms (frozen)", "ClientFrameMs", "{:.0f}"),
    ("Attacking client frozen s", "ClientFrozenS", "{:.1f}"),
] + _SEC_AFTER + [("Notes", "Note", None)]

# Insert workload columns before Notes. S9 to S11 sort by bytes per message sent.
BOTH_WAYS = [("Client send us/call", "CliSendUs", "{:.1f}"), ("B/msg up", "BytesPerMsgUp", "{:.0f}"),
             ("B/msg sent, both ways", "SenderBytesPerMsg", "{:.0f}")]
EXTRA_COLUMNS = {
    "LargePayload": BOTH_WAYS,
    "InstanceRefs": BOTH_WAYS,
    "ManyEvents": BOTH_WAYS + [
        # Setup measures wall time from first require through all definitions. Client
        # time includes network waits such as handshake and WaitForChild.
        ("Remotes", "Remotes", None),
        ("Server setup ms (all defs, wall)", "SrvSetupAllMs", "{:.1f}"),
        ("Client ready ms (wall, incl. network)", "CliReadyMs", "{:.1f}"),
        ("Server setup heap KB (all defs)", "SrvSetupAllHeapKB", "{:.0f}"),
    ],
    # S12 measures state directly, so omit loss and latency.
    "StateCrowd": [
        ("State age mean ms", "StateAgeMeanMs", "{:.1f}"),
        ("State age p50 ms", "StateAgeP50Ms", "{:.0f}"),
        ("State age p99 ms", "StateAgeP99Ms", "{:.0f}"),
        ("State age max ms", "StateAgeMaxMs", "{:.0f}"),
        ("Entities never updated", "StateStarved", None),
        ("States applied %", "StateAppliedPct", "{:.1f}"),
        ("Older states handed to the game", "StateRegressions", None),
    ],
    "StateKeyed": [
        ("Late joiner converged ms", "StateConvergeMs", "{:.0f}"),
        ("KB/s per client", "StateKBps", "{:.2f}"),
        ("Records equal the server's", "StateMatch", None),
    ],
}


def columns_for(scenario: str, measured: list | tuple = ()) -> list:
    """Insert scenario columns and measurements present in at least one row before
    Notes.
    """
    extra = list(measured) + EXTRA_COLUMNS.get(scenario, [])
    if not extra:
        return COLUMNS
    return COLUMNS[:-1] + extra + COLUMNS[-1:]


# With context enabled, Studio appends the client script and line or just the server
# label.
CONTEXT_SUFFIX = re.compile(r"\s+-\s+(?:Server|Client)(?:\s+-\s+\S+)?$")
TIMESTAMP = re.compile(r"^\s*\d{2}:\d{2}:\d{2}\.\d{3}\b")
TABLE_TITLE = re.compile(r"^\s*== (S\d+) (\w+): .* \(sorted by \w+\) ==\s*$")
# Map printed Report.SummaryColumns titles back to Summary keys.
TABLE_KEYS = {
    "Library": "Lib", "Round": "Round", "SrvOutKB/s": "SrvOutKBps", "SrvInKB/s": "SrvInKBps",
    "CliInKB/s": "CliInKBps", "CliOutKB/s": "CliOutKBps", "B/msg": "BytesPerMsg", "Loss%": "LossPct",
    "SendUs": "SendUs", "SrvHB": "SrvHeartbeat", "SrvMs95": "SrvFrameP95", "CliFPS": "CliFps",
    "Low1%": "CliLow1", "RpcP50": "RpcP50Ms", "RpcP99": "RpcP99Ms", "Lat50": "LatP50Ms", "Lat99": "LatP99Ms",
    "HBms": "SrvHeartbeatMs", "SrvCPU": "SrvCpuMsPerSec", "CliCPU": "CliCpuMsPerSec", "CliFrm": "CliFrameCostMs",
    "SpanSrv": "SrvSpanCpuMsPerSec", "SpanCli": "CliSpanCpuMsPerSec", "Note": "Note",
}


def parse_bench_line(line: str, records: list[dict]):
    i = line.find(PREFIX)
    if i < 0:
        return
    payload = line[i + len(PREFIX):].strip()
    payload = CONTEXT_SUFFIX.sub("", payload)
    try:
        records.append(json.loads(payload))
    except json.JSONDecodeError:
        # Ignore trailing Output text after the last closing brace.
        j = payload.rfind("}")
        if j > 0:
            try:
                records.append(json.loads(payload[: j + 1]))
            except json.JSONDecodeError:
                print(f"warning: unparsable line skipped: {payload[:120]}...", file=sys.stderr)


def parse_table(lines: list[str], i: int, records: list[dict]) -> int:
    """Read rounded TableRow values starting at lines[i]. The dashed rule gives the column
    widths. Return the number of lines consumed or zero without a table.
    """
    title = TABLE_TITLE.match(CONTEXT_SUFFIX.sub("", lines[i]))
    if not title or i + 2 >= len(lines):
        return 0
    header, rule = lines[i + 1], CONTEXT_SUFFIX.sub("", lines[i + 2])
    spans = [(m.start(), m.end()) for m in re.finditer(r"-+", rule)]
    titles = [header[a:b].strip() for a, b in spans]
    if not titles or titles[0] != "Library" or rule.strip(" -"):
        return 0
    j = i + 3
    while j < len(lines):
        raw = lines[j]
        if TIMESTAMP.match(raw) or PREFIX in raw or TABLE_TITLE.match(raw) or not raw.strip():
            break
        row = CONTEXT_SUFFIX.sub("", raw)
        summary = {}
        for (a, b), name in zip(spans, titles):
            key, cell = TABLE_KEYS.get(name), row[a:b].strip()
            if key is None:
                continue
            if key in ("Lib", "Note"):
                summary[key] = cell
            elif key == "CliFrameCostMs" and cell == "capped":
                summary["CliFrameCapped"] = 1 # all clients capped
            elif key in ("CliFps", "CliLow1", "CliFrameCostMs") and cell == "thrott":
                summary["CliFrameThrottled"] = 1 # throttled rendering
            elif cell not in ("", "-"):
                try:
                    summary[key] = int(cell) if key == "Round" else float(cell)
                except ValueError:
                    summary[key] = cell
        records.append({"Type": "TableRow", "Lib": summary.get("Lib"), "Scenario": title.group(2),
                        "Label": title.group(1), "Round": summary.pop("Round", None), "Summary": summary})
        j += 1
        if row != raw:  # the context suffix closes the Output message
            break
    return j - i


def decode(data: bytes) -> str:
    """Decode UTF-8 or UTF-16 Output using the mostly ASCII prefix and JSON."""
    if data[:2] in (b"\xff\xfe", b"\xfe\xff"):
        return data.decode("utf-16", errors="replace")
    sample = data[:512]
    even, odd = sample[::2].count(0), sample[1::2].count(0)
    if abs(even - odd) >= 4:
        return data.decode("utf-16-le" if odd > even else "utf-16-be", errors="replace")
    return data.decode("utf-8-sig", errors="replace")


def parse_lines(texts: list[str], tables: bool = False) -> list[dict]:
    records = []
    for text in texts:
        lines = text.splitlines()
        i = 0
        while i < len(lines):
            if tables:
                n = parse_table(lines, i, records)
                if n:
                    i += n
                    continue
            parse_bench_line(lines[i], records)
            i += 1
    return records


def check_format(records: list[dict], name: str, runs: tuple = (RUN_FORMAT,)) -> None:
    """End the command with one sentence if an input holds a Run or Leak record in a
    format this tool does not read. A partial paste can lack its Run record.
    """
    for kind, what, reads in (("Run", "log", runs), (LEAK_TYPE, "leak log", (LEAK_FORMAT,))):
        for rec in records:
            if rec.get("Type") == kind and rec.get("FormatVersion") not in reads:
                has = rec.get("FormatVersion")
                sys.exit(f"{name}: this {what} has format {has if has is not None else 'unknown'} and this tool reads "
                         f"format {' and '.join(map(str, reads))}; read it with the tools of the version that wrote it")


def row_from_client(rec: dict) -> dict:
    """Recover client measurements without inventing server readings."""
    d = rec.get("Data", {})
    net = d.get("Net") or {}
    frames = d.get("Frames") or {}
    fps = frames.get("Fps") or {}
    rpc = d.get("Rpc") or {}
    lat = rpc.get("Latency") or {}
    one_way = d.get("Latency") or {} # inbound latency
    cpu = d.get("Cpu") or {}
    paired = isinstance(one_way.get("P50"), (int, float))
    # A client that also sends needs direction labels on inbound latency.
    both = (d.get("Sent") or 0) > 0
    lat_keys = ("LatS2CP50Ms", "LatS2CP99Ms") if both else ("LatP50Ms", "LatP99Ms")
    # Omit frame metrics that reflect rendering throttles.
    throttled = frames.get("Throttled") is True
    return {
        "Lib": rec.get("Lib"),
        "CliInKBps": net.get("RecvKBps"),
        "CliOutKBps": net.get("SendKBps"),
        "CliFps": None if throttled else fps.get("P50"),
        "CliLow1": None if throttled else fps.get("Low1"),
        "CliFrameThrottled": 1 if throttled or cpu.get("Throttled") is True else 0,
        "SendUs": (d.get("SendCpu") or {}).get("AvgUs"),
        "RpcP50Ms": lat.get("P50") if lat.get("N") else None,
        "RpcP99Ms": lat.get("P99") if lat.get("N") else None,
        lat_keys[0]: one_way.get("P50") if paired else None,
        lat_keys[1]: one_way.get("P99") if paired else None,
        "CliHeartbeatMs": (frames.get("StatsHeartbeatMs") or {}).get("Mean"),
        "CliCpuMsPerSec": cpu.get("MsPerSec"),
        "CliCpuPartial": cpu.get("Partial"),
        "CliFrameCostMs": cpu.get("FrameCostMs"),
        "CliFrameCostPct": cpu.get("FrameCostPct"),
        "CliFrameCapped": (1 if cpu.get("Capped") else 0) if cpu else None,
        **span_client_fields(d.get("SpanCpu")),
        "Note": f"client {rec.get('Client')} only",
    }


def span_client_fields(span) -> dict:
    """Map one client's span total, parts, floor and coverage to CliSpan fields as the
    orchestrator does. Separate noisy frame cost from noisy CPU terms and flag caps.
    Return no fields without a summary.
    """
    if not isinstance(span, dict):
        return {}
    noisy = [t for t in str(span.get("Noisy") or "").split(",") if t]
    capped = bool(span.get("Capped"))
    return {
        "CliSpanCpuMsPerSec": span.get("MsPerSec"),
        "CliSpanCpuSendMsPerSec": span.get("SendMsPerSec"),
        "CliSpanCpuFlushMsPerSec": span.get("FlushMsPerSec"),
        "CliSpanCpuSpanMsPerSec": span.get("SpanMsPerSec"),
        "CliSpanCpuHandlerMsPerSec": span.get("HandlerMsPerSec"),
        # Keep the total's method, term and floor, any widening and the span's own
        # floor. A bracket total uses the bracket floor.
        "CliSpanCpuNoiseMsPerSec": span.get("NoiseMsPerSec"),
        "CliSpanCpuMethod": span.get("Method"),
        "CliSpanCpuBracketMsPerSec": span.get("BracketMsPerSec") if span.get("Method") == "bracket" else None,
        "CliSpanCpuWidened": span.get("Widened"),
        "CliSpanCpuSpanNoiseMsPerSec": span.get("SpanNoiseMsPerSec"),
        "CliSpanCpuPartial": span.get("Partial"),
        "CliSpanCpuNoisy": ",".join(t for t in noisy if t != "FrameCost") or None,
        "CliSpanFrameCostMs": None if capped else span.get("FrameCostMs"),
        "CliSpanFrameCostPct": None if capped else span.get("FrameCostPct"),
        "CliSpanFrameCapped": 1 if capped else 0,
        "CliSpanFrameCostNoisy": "FrameCost" if "FrameCost" in noisy else None,
        # Receive work stays outside the total. RecvPartial marks incomplete coverage.
        "CliRecvCpuMsPerSec": span.get("RecvMsPerSec"),
        "CliRecvCpuNoiseMsPerSec": span.get("RecvNoiseMsPerSec"),
        "CliRecvCpuPartial": span.get("RecvPartial") if span.get("RecvMsPerSec") is not None else None,
        "CliRecvCpuDeliveriesPerSec": span.get("RecvDeliveriesPerSec"),
        "CliRecvCpuOutside": span.get("DeliveriesOutside"),
    }


def fmt(v, f):
    if v is None or isinstance(v, float) and not math.isfinite(v):
        return "-"
    if f is None:
        return str(v).replace("|", "/")
    try:
        return f.format(v)
    except (ValueError, TypeError):
        return str(v)


SIGNET_MODES = ("Integrity", "Off")
SIGNET_DEFAULT_MODE = "Integrity"
# Each package copy has its own profile. When suffixes coincide, signet_entry uses the
# first matching adapter.
SIGNET_ENTRIES = {"Signet": "", "SignetOff": "", "SignetSigned": " (signed S2C)", "SignetBlake3": " (Blake3 MAC)"}
# A versionless SignetOff row in an Integrity run must keep its own mode or it would
# replace Signet Integrity. SignetSigned and SignetBlake3 require Integrity.
SIGNET_FIXED_MODES = {"SignetOff": "Off", "SignetSigned": "Integrity", "SignetBlake3": "Integrity"}


def signet_label(rec: dict, run_mode: str) -> dict:
    """Label each Signet copy by mode and adapter so combining runs preserves all
    profiles. Use a fixed mode first, then Version, then the run mode.
    """
    suffix = SIGNET_ENTRIES.get(rec.get("Lib"))
    if suffix is None:
        return rec
    m = re.search(r"\b(Integrity|Off)\b", str(rec.get("Version") or ""))
    mode = SIGNET_FIXED_MODES.get(rec.get("Lib")) or (m.group(1) if m else run_mode)
    rec = dict(rec)
    rec["Lib"] = f"Signet {mode}{suffix}"
    return rec


def signet_entry(label: str):
    """Recover the mode and adapter name from a Signet label or return None for another
    library. The report uses this to rank one entry per library.
    """
    for adapter, suffix in SIGNET_ENTRIES.items():
        for mode in SIGNET_MODES:
            if label == f"Signet {mode}{suffix}":
                return mode, adapter
    return None


def signet_primary(counts: dict, off_beside: bool = False):
    """Prefer the ordinary default entry, then the ordinary mode with most results.
    Return None if only variants remain. SignetOff alongside Integrity counts as a
    variant.
    """
    default = signet_label({"Lib": "Signet"}, SIGNET_DEFAULT_MODE)["Lib"]
    eligible = [label for label in counts if (signet_entry(label) or (None, None))[1] == "Signet"
                and not (off_beside and signet_entry(label)[0] == "Off")]
    return min(eligible, key=lambda label: (label != default, -counts[label], label)) if eligible else None


def signet_off_beside(results, runs) -> bool:
    """Check whether Signet Off comes from a run in another mode."""
    for rec in results:
        run = rec.get("CaptureRun") or 1
        cfg = (runs[run - 1].get("Config") or {}) if 0 < run <= len(runs) else {}
        if signet_entry(str(rec.get("Lib"))) == ("Off", "Signet") and cfg.get("SignetMode", "Integrity") != "Off":
            return True
    return False


def sender_bytes_per_msg(rec: dict, direction: str | None):
    """Divide Net.SendKB times 1,000 by sends, counting each server recipient and
    pooling clients. Add the two rates for one message each way. A slow sender cannot
    look cheaper by sending less and no receive meter is needed.
    Treat negative areas as idle noise worth zero. Return an exact Fraction or None
    if required counters are missing.
    """
    def server_side():
        server = rec.get("Server") or {}
        net = server.get("Net") or {}
        sent, kb = server.get("Sent"), net.get("SendKB")
        if net_available(net, "Send") is False or not _finite(sent) or not _finite(kb) or sent <= 0:
            return None
        players = rec.get("Players")
        if not _finite(players) or players <= 0:
            players = len(rec.get("Clients") or []) or 1
        return max(_written(kb), 0) * 1000 / (_written(sent) * _written(players))

    def client_side():
        clients = [c for c in rec.get("Clients") or [] if isinstance(c, dict)]
        if not clients:
            return None
        sent = kb = 0
        for c in clients:
            net = c.get("Net") or {}
            if net_available(net, "Send") is False or not _finite(c.get("Sent")) or not _finite(net.get("SendKB")):
                return None
            sent += _written(c["Sent"])
            kb += _written(net["SendKB"])
        return max(kb, 0) * 1000 / sent if sent > 0 else None
    if direction == "S2C":
        return server_side()
    if direction == "C2S":
        return client_side()
    if direction == "Both":
        a, b = server_side(), client_side()
        return a + b if a is not None and b is not None else None
    return None


def _finite(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def _written(v) -> Fraction:
    """Recover the shortest decimal that reads back as the same float, as an exact
    fraction.
    """
    return Fraction(Decimal(repr(float(v))))


def _round_half_up(v: Fraction, places: int) -> float:
    """Round the exact value half up to match the page's r3."""
    scale = 10 ** places
    return float(Fraction(math.floor(v * scale + Fraction(1, 2)), scale))


# The game scales the idle level under a bracket to the speed of the measured window and
# holds each factor to this limit both ways, in case the library slows the work outside
# the bracket.
SPEED_CAP = 1.25
IDLE_WINDOWS = ("Baseline", "Quiet")


def speed_factor(here: float, there: float) -> float:
    return min(max(here / there, 1 / SPEED_CAP), SPEED_CAP)


def idle_parts(side: dict) -> list[tuple]:
    """Return the milliseconds per frame inside and outside the bracket for each idle
    window that has both.
    """
    out = []
    for key in IDLE_WINDOWS:
        window = side.get(key)
        sums = (window.get("Sums") if isinstance(window, dict) else None) or {}
        n, lib, whole = (sums.get(k) for k in ("ResN", "LibMs", "ResMs"))
        if all(map(_finite, (n, lib, whole))) and n > 0 and whole > lib:
            out.append((lib / n, (whole - lib) / n))
    return out


def idle_speeds(results) -> dict:
    """Index idle frame time in milliseconds by run, round, realm and client. Include
    the bracket and the rest of the frame.
    """
    out: dict = defaultdict(list)
    for rec in results.values():
        if is_security(rec):
            continue
        where = rec.get("CaptureRun"), rec.get("Round") or 1
        clients = rec.get("Clients") if isinstance(rec.get("Clients"), list) else []
        for side, block in [("Srv", rec.get("Server"))] + [("Cli", c) for c in clients]:
            if isinstance(block, dict):
                out[(*where, side, block.get("Name"))] += [lib + rest for lib, rest in idle_parts(block)]
    return {key: speeds for key, speeds in out.items() if speeds}


def speed_facts(results) -> dict:
    """Summarise CPU speed by run and realm. Compare idle p5 and p95 to the round
    median. Report adjusted counts, median and largest changes in ms/s and capped
    factors.
    """
    swing: dict = defaultdict(list)
    for (run, _, side, _), speeds in idle_speeds(results).items():
        middle = statistics.median(speeds)
        swing[run, side] += [v / middle for v in speeds]
    out: dict = defaultdict(dict)
    for (run, side), shares in swing.items():
        shares.sort()
        low, high = (shares[round(q * (len(shares) - 1))] for q in (0.05, 0.95))
        moved, capped = [], defaultdict(int)
        for rec in results.values():
            if rec.get("CaptureRun") != run or is_security(rec):
                continue
            for block in [rec.get("Server")] if side == "Srv" else rec.get("Clients") or []:
                span = (block.get("SpanCpu") if isinstance(block, dict) else None) or {}
                if span.get("Method") == "bracket" and _finite(span.get("BracketAsReadMsPerSec")):
                    moved.append(abs((span.get("BracketMsPerSec") or 0) - span["BracketAsReadMsPerSec"]))
                    if any(f in (SPEED_CAP, 1 / SPEED_CAP) for f in span.get("BracketIdleFactors") or []):
                        capped[rec.get("Lib")] += 1
        if moved:
            out[run][side] = {"low": round(low, 3), "high": round(high, 3), "n": len(moved),
                              "median": round(statistics.median(moved), 3), "most": round(max(moved), 3),
                              "capped": dict(sorted(capped.items(), key=lambda c: (-c[1], str(c[0]))))}
    return dict(out)


def round_of(rec: dict):
    if rec.get("Round") is not None:
        return rec["Round"]
    # ClientResult keys start with the round.
    first = str(rec.get("Key", "")).split("/", 1)[0]
    return int(first) if first.isdigit() else None


def attempt_of(rec: dict) -> int:
    """Read the attempt from a key ending in #2 or another attempt number. No suffix
    means attempt one.
    """
    m = re.search(r"#(\d+)$", str(rec.get("Key") or ""))
    return int(m.group(1)) if m else 1


def kept_attempt(recs: list[dict], kept: list[dict] | None, again: list[dict] | None = None) -> tuple[list[dict], dict]:
    """Use ClientKept to select one attempt across clients. A lone first attempt needs
    no marker unless an Attempt record shows a retry. If markers conflict or the
    choice is unknown, show the first available attempt unranked. Without client
    lines, keep printed figures.
    """
    tried = sorted({attempt_of(r) for r in recs})
    named = sorted({k["Attempt"] for k in kept or [] if isinstance(k.get("Attempt"), int)})
    if len(named) > 1:
        return [r for r in recs if attempt_of(r) == named[0]], {
            "Attempts": max(named + tried), "Attempt": named[0],
            "Unranked": f"its clients' ClientKept records name different attempts ({', '.join(map(str, named))})"}
    if not named and (not tried or (tried == [1] and not again)):
        return recs, {}
    if named:
        marks = {"Attempts": max((k.get("Attempts") or 0 for k in kept), default=0) or len(tried), "Attempt": named[0]}
        disturbed = sorted({str(k["Disturbed"]) for k in kept if k.get("Disturbed") and k.get("Realm") == "Client"})
        if disturbed:
            marks["CliSpanCpuDisturbed"] = "; ".join(disturbed)
        return [r for r in recs if attempt_of(r) == named[0]], marks
    what = (f"which of its {len(tried)} attempts was kept" if len(tried) > 1
            else f"whether its attempt {tried[0]}, the only one it holds, was kept")
    return [r for r in recs if attempt_of(r) == tried[0]], {
        "Attempts": tried[-1], "Attempt": tried[0], "Unranked": f"the capture does not say {what}"}


def first_turn(seen: list[tuple]) -> tuple[list[dict], dict, bool]:
    """Count each distinct record once. Trust the order only if one input contains them
    all and no other input contradicts it. Otherwise return the first sorted record
    with False. The same rule applies to client lines.
    """
    distinct: list[dict] = []
    for _, rec in seen:
        if rec not in distinct:
            distinct.append(rec)
    orders: dict = defaultdict(list)
    for stream, rec in seen:
        n = distinct.index(rec)
        if n not in orders[stream]:
            orders[stream].append(n)
    full = next((o for o in orders.values() if len(o) == len(distinct)), None)
    if full and all(o == [n for n in full if n in o] for o in orders.values()):
        return distinct, distinct[full[0]], True
    return distinct, min(distinct, key=lambda r: json.dumps(r, sort_keys=True, default=str)), False


def run_slots(records: list[dict]) -> list[int]:
    """Number runs in order of appearance from one. Use zero before the first Run and
    reuse the number for repeated RunIds, as when a partial and final log overlap.
    """
    ids: list = []
    out, n = [], 0
    for rec in records:
        if rec.get("Type") == "Run":
            rid = rec.get("RunId") or (rec.get("RunInfo") or {}).get("RunId")
            if not (rid and rid in ids):
                ids.append(rid)
            n = ids.index(rid) + 1 if rid else len(ids)
        out.append(n)
    return out


def build(records: list[dict], only_round: int | None = None, streams: list | None = None):
    """Build tables from records. Each stream ID identifies one input whose order can
    establish the first turn. None means a single input.
    """
    results: dict[tuple, dict] = OrderedDict()
    client_only: dict[tuple, list] = defaultdict(list)
    setups, failures, runs, errors, table_rows = [], [], [], [], []
    # Separate retry evidence from results and track the clients' choice.
    attempts: dict[tuple, list] = defaultdict(list)
    client_kept: dict[tuple, list] = defaultdict(list)
    # Keep attempts that precede the first Run separately.
    before_runs: dict[tuple, list] = defaultdict(list)
    run_mode = SIGNET_DEFAULT_MODE
    run_number = 0
    slots = run_slots(records)
    turns: dict[tuple, list] = defaultdict(list)
    for i, rec in enumerate(records):
        t = rec.get("Type")
        if t == "Run":
            run_number = slots[i]
            mode = (rec.get("Config") or {}).get("SignetMode")
            run_mode = mode if mode in SIGNET_MODES else SIGNET_DEFAULT_MODE
        rec = signet_label(rec, run_mode)
        rec = dict(rec, CaptureRun=run_number or 1, Round=round_of(rec))
        key = (rec["CaptureRun"], rec["Round"], rec.get("Lib"), rec.get("Scenario"))
        if t == "Result":
            if only_round is not None and rec.get("Round") != only_round:
                continue
            # Collapse exact copies within a round. Keep the first distinct result and
            # count later turns separately.
            turns[key].append((streams[i] if streams else 0, rec))
            if key not in results:
                results[key] = rec
        elif t == "ClientResult":
            if only_round is None or rec["Round"] == only_round:
                client_only[key].append((streams[i] if streams else 0, rec))
        elif t == "Setup":
            if rec not in setups: # duplicate paste
                setups.append(rec)
        elif t == "SetupFailed":
            if rec not in failures:
                failures.append(rec)
        elif t == "Run":
            if run_number > len(runs):
                runs.append(rec)
        elif t == "StatsProbe":
            if runs:
                runs[run_number - 1]["StatsProbe"] = rec
        elif t == "OrderProbe":
            if runs:
                runs[run_number - 1]["OrderProbe"] = rec
        elif t == "SpanProbe":
            if runs:
                runs[run_number - 1]["SpanProbe"] = rec
        elif t == "CallProbe":
            if runs:
                runs[run_number - 1]["CallProbe"] = rec
        elif t == "LabelProbe":
            # LabelProbe arrives after the last pair. Match by RunId or use the latest
            # run when absent.
            run = (next((r for r in reversed(runs) if r.get("RunId") == rec["RunId"]), None) if rec.get("RunId")
                   else runs[run_number - 1] if runs else None)
            if run is not None:
                run["LabelProbe"] = rec
        elif t == "Attempt":
            if only_round is None or rec["Round"] == only_round:
                tried = (attempts if run_number else before_runs)[key]
                if rec not in tried:
                    tried.append(rec)
        elif t == "ClientKept":
            if rec not in client_kept[key]:
                client_kept[key].append(rec)
        elif t == "Error":
            if rec not in errors:
                errors.append(rec)
        elif t == "TableRow":
            if only_round is None or rec["Round"] in (None, only_round):
                table_rows.append(rec)
    # Without an unambiguous first turn, keep the pair out of the rankings.
    for key, seen in turns.items():
        distinct, rec, known = first_turn(seen)
        if len(distinct) < 2:
            continue
        if known:
            results[key] = dict(rec, LaterTurns=len(distinct) - 1)
        else:
            results[key] = dict(rec, Summary=dict(rec.get("Summary") or {}, Unranked=(
                f"the inputs hold {len(distinct)} differing Results of it in this round and none orders them all, so "
                "which turn came first is not known")))
    for rec in table_rows:
        run, rnd, lib, scen = rec["CaptureRun"], rec["Round"], rec.get("Lib"), rec.get("Scenario")
        key = (run, rnd, lib, scen)
        if key in results:
            continue
        summary = dict(rec["Summary"])
        note = summary.get("Note") or ""
        not_adapted = note == "not adapted yet"
        excluded = note == "excluded"
        unsupported = note == "unsupported" or not_adapted or excluded
        if unsupported:
            note = ""
        if any(s in note for s in ("preflight failed", "corrupt", "send errors", "stalled the ser")):
            summary["Invalid"] = True
        summary["Note"] = "; ".join(x for x in (note + ("..." if len(note) >= 24 else ""), "from Output table") if x)
        lines, marks = kept_attempt([r for _, r in client_only.pop(key, [])], client_kept.get(key), attempts.get(key))
        summary.update(marks)
        clients = [dict(c.get("Data") or {}, Name=c.get("Client", "unknown")) for c in lines]
        results[key] = {"Type": "Result", "Lib": lib, "Scenario": scen, "Round": rnd, "CaptureRun": run,
                        "Supported": not unsupported, "Summary": summary, "FromTable": True, "Clients": clients}
        # Keep printed rows on their run's network so report.py cannot pool different
        # networks.
        network = ((runs[run - 1].get("RunInfo") or {}) if 0 < run <= len(runs) else {}).get("Network")
        if network:
            results[key]["RunInfo"] = {"Network": network}
        if not_adapted:
            results[key]["NotAdapted"] = True
        if excluded:
            results[key]["Excluded"] = True
    for key, recs in client_only.items():
        if key not in results:
            # Keep every client when no merged server result exists. Never silently pick
            # the last client.
            lines, marks = kept_attempt([r for _, r in recs], client_kept.get(key), attempts.get(key))
            by_client: dict = defaultdict(list)
            for stream, rec in recs:
                if any(rec is line for line in lines):
                    by_client[rec.get("Client", "unknown")].append((stream, rec))
            for client, seen in by_client.items():
                # Use the same first-turn rule for each client regardless of input
                # order.
                distinct, rec, known = first_turn(seen)
                summary = dict(row_from_client(rec), **marks)
                if not known:
                    summary["Unranked"] = "; ".join(x for x in (marks.get("Unranked"), (
                        f"the inputs hold {len(distinct)} differing lines of one of its clients in this round and none "
                        "orders them all, so which turn came first is not known")) if x)
                results[(*key, client)] = {
                    "Type": "Result", "Lib": key[2], "Scenario": key[3], "Round": key[1],
                    "CaptureRun": key[0], "Supported": True, "Summary": summary,
                    "ClientOnly": True, "Clients": [dict(rec.get("Data") or {}, Name=client)],
                }
    if runs:
        orphans = [a for recs in before_runs.values() for a in recs]
        if orphans:
            runs.append({"Type": "Run", "Headless": True, "OrphanAttempts": orphans})
    else:
        for key, recs in before_runs.items():
            attempts[key].extend(recs)
        # Keep Done counts even if the Run line is missing.
        if any(r.get("Type") == "Done" for r in records):
            rid = next((r["RunId"] for r in records if r.get("Type") == "Done" and r.get("RunId")), None)
            runs.append(dict({"Type": "Run", "Headless": True}, **({"RunId": rid} if rid else {})))
    for key, recs in attempts.items():
        if key in results:
            results[key]["Attempts"] = recs
        else:
            # A partial capture can lack the Result for an attempt. Keep the attempt on
            # its run or a Headless stand-in if the Run line is also missing.
            if not runs:
                runs.append({"Type": "Run", "Headless": True})
            runs[key[0] - 1].setdefault("OrphanAttempts", []).extend(recs)
    mark_endings(records, runs)
    mark_stalls(records, runs)
    mark_native(records, results, runs)
    return results, setups, failures, runs, errors


def mark_native(records: list[dict], results: dict, runs: list[dict]) -> None:
    """Attach native compilation outcomes by run. Memory failures mark results
    Interpreted. Other failures retain their reasons under NativeOwn.
    """
    native = native_runs(records)
    if not native:
        return
    for number, run in enumerate(runs, 1):
        if number in native:
            run["NativeState"] = native[number]
    for key, rec in list(results.items()):
        st = native.get(rec.get("CaptureRun"))
        if not st:
            continue
        lib = rec.get("Lib")
        if lib in st["Interpreted"]:
            results[key] = rec = dict(rec, Interpreted=True)
        if lib in st["Own"]:
            results[key] = dict(rec, NativeOwn="; ".join(
                dict.fromkeys(f["Reason"] or "no reason given" for f in st["Own"][lib])))


# Orchestrator Replies.Done counts dropped lines, open reply buckets and replies to
# closed or unknown buckets.
DONE_COUNTS = ("CaptureDropped", "OpenReplies", "LateReplies")


def mark_endings(records: list[dict], runs: list[dict]) -> None:
    """Orchestrator Logs.EndEarly supplies the reason for an early stop. Keep results
    even if every copy lacks Done and the run reads Truncated. Match Done and
    EndedEarly by RunId or position for anonymous records. Preserve early end reasons
    and the largest value of each Done counter across copies.
    """
    done_ids, done_at, early_ids, early_at = set(), set(), defaultdict(list), defaultdict(list)
    counts: dict = defaultdict(dict)
    for rec, slot in zip(records, run_slots(records)):
        t = rec.get("Type")
        index = slot - 1
        if t in ("Done", "EndedEarly"):
            rid = rec.get("RunId")
            if t == "Done":
                if rid:
                    done_ids.add(rid)
                elif index >= 0:
                    done_at.add(index)
                into = counts[rid or index]
                for field in DONE_COUNTS:
                    if isinstance(rec.get(field), (int, float)):
                        into[field] = max(into.get(field, 0), rec[field])
            reason = rec.get("Reason") if t == "EndedEarly" else rec.get("EndedEarly")
            if t == "EndedEarly" or (isinstance(reason, str) and reason):
                (early_ids[rid] if rid else early_at[index]).append(str(reason or "no reason given"))
    for i, run in enumerate(runs):
        rid = run.get("RunId")
        run["Truncated"] = not ((rid and rid in done_ids) or i in done_at)
        reasons = list(dict.fromkeys(early_ids.get(rid, []) if rid else early_at.get(i, [])))
        if reasons:
            run["EndedEarly"] = "; ".join(reasons)
        # An anonymous Done can complete an identified run by position.
        done: dict = {}
        for got in (counts.get(rid) if rid else None, counts.get(i)):
            for field, v in (got or {}).items():
                done[field] = max(done.get(field, 0), v)
        if done:
            run["DoneCounts"] = done


def mark_stalls(records: list[dict], runs: list[dict]) -> None:
    """Keep the longest recovery list in RunInfo or Done. Match records as in
    mark_endings.
    """
    by_id, by_index = {}, {}
    for rec, slot in zip(records, run_slots(records)):
        index = slot - 1
        stalls = rec.get("Stalls") if rec.get("Type") == "Done" else (rec.get("RunInfo") or {}).get("Stalls")
        if isinstance(stalls, list) and stalls:
            where, key = (by_id, rec["RunId"]) if rec.get("RunId") else (by_index, index)
            if len(stalls) > len(where.get(key, [])):
                where[key] = stalls
    for i, run in enumerate(runs):
        stalls = by_id.get(run.get("RunId")) or by_index.get(i)
        if stalls:
            run["Stalls"] = [s for s in stalls if isinstance(s, dict)]


def after_stall(rec: dict):
    """List stalls preceding this result. Omit the note for exclusions and pairs decided
    by the guard.
    """
    stalls = (rec.get("RunInfo") or {}).get("Stalls")
    if not isinstance(stalls, list) or not stalls or stall_state(rec) or rec.get("Supported") is False:
        return None
    return ", ".join(f"{s.get('Lib')} in {s.get('Where')}" for s in stalls if isinstance(s, dict)) or None


def _net_sides(rec: dict, prefix: str = "client ") -> list[tuple[str, dict]]:
    """List server then client Net records. Use a client's position if the name is
    absent.
    """
    sides = []
    snet = (rec.get("Server") or {}).get("Net")
    if isinstance(snet, dict):
        sides.append(("server", snet))
    for i, c in enumerate(rec.get("Clients") or []):
        if isinstance(c, dict) and isinstance(c.get("Net"), dict):
            name = c.get("Name")
            sides.append((prefix + name if isinstance(name, str) and name else f"client {i + 1}", c["Net"]))
    return sides


def net_idle_windows(rec: dict):
    """Return 2 only if every side subtracts both idle windows. A client can miss Quiet
    after a long upload even when the server records both windows.
    """
    sides = _net_sides(rec)
    return 2 if sides and all(_finite(n.get("IdleSendKBps")) for _, n in sides) else None


def net_idle_fallback(rec: dict, prefix: str = "client "):
    """Name sides using Baseline alone when either window lacks readings or QuietCollect
    gets no reply. Return None if all use both windows or the capture lacks idle
    metadata. report.py requests bare names for anonymisation.
    """
    sides = _net_sides(rec, prefix)
    if not any(_finite(n.get("IdleSendKBps")) or _finite(n.get("QuietSeconds")) for _, n in sides):
        return None
    return ", ".join(name for name, n in sides if not _finite(n.get("IdleSendKBps"))) or None


# Require both the standard deviation and KB/s thresholds to flag a difference.
IDLE_APART_SDS = 3
IDLE_APART_KBPS = 0.3


def idle_disagreements(records: list[dict]) -> list[str]:
    """Flag client send rates whose idle gap exceeds both the absolute limit and the
    multiple of the larger standard deviation. GUI traffic or a late upload can
    affect just one window.
    """
    out = []
    for rec in records:
        if rec.get("Type") != "Result":
            continue
        for i, c in enumerate(rec.get("Clients") or []):
            net = c.get("Net") if isinstance(c, dict) else None
            if not isinstance(net, dict):
                continue
            base, quiet = net.get("BaseSendKBps"), net.get("QuietSendKBps")
            if not (_finite(base) and _finite(quiet)):
                continue
            sds = [v for v in (net.get("BaseSendSd"), net.get("QuietSendSd")) if _finite(v)]
            if abs(quiet - base) > max(IDLE_APART_SDS * max(sds, default=0), IDLE_APART_KBPS):
                who = c.get("Name") or f"client {i + 1}"
                out.append(f"{rec.get('Lib')} {rec.get('Scenario')} round {rec.get('Round')} {who}: before {base:.3f}, "
                           f"after {quiet:.3f} KB/s")
    return out


def net_available(net: dict, direction: str):
    """Return the game's own verdict on a meter, or None without one."""
    return net.get(direction + "Available")


def network_of(rec: dict):
    """Prefer Summary.Network, where false means clean. Fall back to RunInfo.Network for
    other records. Return None for clean networks.
    """
    summary = rec.get("Summary") or {}
    if "Network" in summary:
        value = summary["Network"]
    else:
        value = (rec.get("RunInfo") or {}).get("Network")
    return value if isinstance(value, str) and value else None


def client_names(records: list[dict]) -> dict[str, str]:
    """Number the clients in name order. Neither results.md nor the report page may show
    a Roblox username.
    """
    names = set()

    def add(name):
        if isinstance(name, str) and name.strip() and name != "unknown":
            names.add(name)
    for rec in records:
        clients = rec.get("Clients")
        if isinstance(clients, list):
            for c in clients:
                if isinstance(c, dict):
                    add(c.get("Name"))
        elif isinstance(clients, dict): # StatsProbe keys clients by name
            for name in clients:
                add(name)
        if rec.get("Type") == "ClientResult":
            add(rec.get("Client"))
        add(rec.get("Attacker"))
        for c in (rec.get("Validation") or {}).get("Clients") or []:
            if isinstance(c, dict):
                add(c.get("Name"))
        by_sender = ((rec.get("Server") or {}).get("Latency") or {}).get("BySender")
        if isinstance(by_sender, dict):
            for name in by_sender:
                add(name)
    return {n: f"client {i}" for i, n in enumerate(sorted(names, key=lambda s: (s.lower(), s)), 1)}


def number_clients(text: str, names: dict[str, str]) -> str:
    """Replace each "client NAME" by the client's number."""
    for name, number in names.items():
        text = re.sub(rf"\bclient {re.escape(name)}(?![A-Za-z0-9_])", number, text)
    return text


def report_row(rec: dict) -> dict:
    row = dict(rec.get("Summary") or {})
    row.update(Lib=rec.get("Lib"), Kind=rec.get("Kind"), Run=rec.get("CaptureRun"), Round=rec.get("Round"))
    # Show a label only for impaired networks.
    row.pop("Network", None)
    network = network_of(rec)
    if network is not None:
        row["Network"] = network
    server = rec.get("Server") or {}
    clients = rec.get("Clients") or []
    snet = server.get("Net") or {}
    notes = [row.get("Note")] if row.get("Note") else []
    unavailable = []
    # The game marks a meter that reads zero despite deliveries.
    server_missing = net_available(snet, "Recv") is False
    client_missing = any(net_available(c.get("Net") or {}, "Recv") is False for c in clients)
    for key, missing in (("SrvInKBps", server_missing), ("CliInKBps", client_missing),
                         ("SrvOutKBps", net_available(snet, "Send") is False),
                         ("CliOutKBps", any(net_available(c.get("Net") or {}, "Send") is False for c in clients))):
        if missing:
            row[key] = None
            unavailable.append(key)
    scenario = rec.get("Scenario")
    if server_missing and scenario in ("SmallEvents", "SmallEventsStress", "Burst", "RpcRoundTrip"):
        row["BytesPerMsg"] = None
    if unavailable:
        notes.append("counter unavailable: " + ", ".join(unavailable))
    if scenario == "MixedStrings" or scenario in EXTRA_COLUMNS:
        a, b = row.get("SrvOutKBps"), row.get("CliOutKBps")
        row["BothOutKBps"] = a + b if a is not None and b is not None else None
    per_msg = sender_bytes_per_msg(rec, rec.get("Direction") or DIRECTIONS.get(scenario))
    if per_msg is not None:
        row["SenderBytesPerMsg"] = _round_half_up(per_msg, 3)
    # Record whether every side uses both idle windows or name the exceptions.
    if net_idle_windows(rec):
        row["NetIdleWindows"] = 2
    fallback = net_idle_fallback(rec)
    if fallback:
        row["NetIdleFallback"] = fallback
    # When no frame reading survives, distinguish throttled rendering from a cap on
    # frame cost. Both can occur across clients.
    def counted(key):
        n = row.get(key)
        return isinstance(n, (int, float)) and n > 0

    def finite(v):
        return isinstance(v, (int, float)) and math.isfinite(v)
    capped, throttled = counted("CliFrameCapped"), counted("CliFrameThrottled")
    for shown, key in (("CliFpsShown", "CliFps"), ("CliLow1Shown", "CliLow1")):
        value = row.get(key)
        row[shown] = "throttled" if throttled and not finite(value) else value
    cost_why = ", ".join(word for word, on in (("capped", capped), ("throttled", throttled)) if on)
    for shown, key in (("CliFrameCost", "CliFrameCostMs"), ("CliFrameCostPctShown", "CliFrameCostPct")):
        value = row.get(key)
        if finite(value):
            row[shown] = value
        elif cost_why:
            row[shown] = cost_why
    # Either idle window can reveal a cap for the span frame cost. Apply the same
    # throttle labels.
    if row.get("CliSpanCpuMsPerSec") is not None or "CliSpanFrameCapped" in row:
        span_why = ", ".join(word for word, on in (("capped", counted("CliSpanFrameCapped")), ("throttled", throttled)) if on)
        for shown, key in (("CliSpanFrameCost", "CliSpanFrameCostMs"), ("CliSpanFrameCostPctShown", "CliSpanFrameCostPct")):
            value = row.get(key)
            if finite(value):
                row[shown] = value
            elif span_why:
                row[shown] = span_why
    # CpuCalibration checks the CPU summary and never ranks.
    if rec.get("Calibration") is True or row.get("Calibration") is True:
        row["Calibration"] = True
        notes.append("CPU calibration entry, not a library: never ranked")
    # StallTest exercises the guard and never ranks.
    if is_stall_test(rec):
        row["StallTest"] = True
        notes.append("stall-test entry, not a library: never ranked")
    # Memory failures rule out CPU and send ranks. Other native failures rank as measured.
    if rec.get("Interpreted") is True:
        row["Interpreted"] = True
        notes.append(INTERPRETED_NOTE)
    if rec.get("NativeOwn"):
        notes.append(f"native code generation failed for another reason: {rec['NativeOwn']} (ranked as measured)")
    corrupt = (server.get("Corrupt") or 0) + sum(c.get("Corrupt") or 0 for c in clients)
    send_errors = (server.get("SendErrors") or 0) + sum(c.get("SendErrors") or 0 for c in clients)
    validation = rec.get("Validation")
    if validation is not None and not validation.get("Ok", False) and not any("preflight failed" in n for n in notes):
        notes.append("payload preflight failed") # usually in the row note
    if corrupt:
        notes.append(f"{corrupt} corrupt")
    row["Invalid"] = bool(row.get("Invalid") or corrupt or send_errors or (validation is not None and not validation.get("Ok", False)))
    # Stalls count as failures with the guard's reason in Notes.
    stall = stall_state(rec)
    if stall:
        row["Stalled"] = stall
        row["Invalid"] = True
    after = after_stall(rec)
    if after:
        row["AfterStall"] = after
        notes.append(f"measured after a stall ({after})")
    if rec.get("Supported") is False:
        row["Unsupported"] = True
        missing = rec.get("Missing") or []
        if rec.get("Excluded") is True:
            # Excluded pairs have no rank and count as no failure.
            row["Excluded"] = True
            notes.append(EXCLUDED_NOTE)
        elif rec.get("NotAdapted") is True:
            # A missing adapter hook can hide supported state sync. Show the gap without
            # a rank.
            row["NotAdapted"] = True
            notes.append("not adapted yet")
        else:
            notes.append("unsupported (" + ", ".join(missing) + ")" if missing else "unsupported")
    row["Note"] = "; ".join(notes)
    return row


EXCLUDED_NOTE = "excluded (Config.Exclude)"


def is_security(rec: dict) -> bool:
    """Keep X1 to X5 results in separate security tables."""
    return (rec.get("Direction") == "Attack" or str(rec.get("Label") or "").startswith("X")
            or rec.get("Scenario") in SECURITY_ORDER)


def limits_label(relax, studio=None) -> str:
    label = "shipped limits" if relax is False else "raised limits" if relax is True else "limits not recorded"
    # Name the protections a library disables in Play Solo or Team Test.
    return label + ", Studio" if studio is True else label


def security_row(rec: dict, extra: dict | None = None) -> dict:
    row = dict(extra if extra is not None else rec.get("Summary") or {})
    row.update(Lib=rec.get("Lib"), Kind=rec.get("Kind"), Run=rec.get("CaptureRun"), Round=rec.get("Round"))
    notes = [row.get("Note")] if row.get("Note") else []
    if extra is None and rec.get("Excluded") is True:
        notes.append(EXCLUDED_NOTE)
    elif extra is None and rec.get("Supported") is False:
        missing = rec.get("Missing") or []
        notes.append("unsupported (" + ", ".join(missing) + ")" if missing else "unsupported")
    after = after_stall(rec) if extra is None else None
    if after:
        notes.append(f"measured after a stall ({after})")
    if isinstance(row.get("DeliveredBefore"), bool):
        row["DeliveredBefore"] = "yes" if row["DeliveredBefore"] else "no"
    stall = stall_state(rec) if extra is None else None
    if stall:
        row["Stalled"] = stall
    if extra is None and rec.get("Interpreted") is True:
        notes.append(INTERPRETED_NOTE)
    row["Note"] = "; ".join(notes)
    return row


def security_table(columns, rows) -> list[str]:
    head = {"Lib", "Run", "Round", "Note"}
    columns = [c for c in columns if c[1] in head or any(r.get(c[1]) is not None for r in rows)]
    out = ["| " + " | ".join(c[0] for c in columns) + " |",
           "|" + "|".join("---" if c[2] is None else "---:" for c in columns) + "|"]
    for r in rows:
        out.append("| " + " | ".join(fmt(r.get(c[1]), c[2]) for c in columns) + " |")
    out.append("")
    return out


SECURITY_INTRO = [
    "One client attacks the library under test, as an exploiter with an executor and a remote spy would; everything is",
    "measured on the server and named by what the game experiences. \"Reached the handler\" counts what the game's own",
    "listener received; \"invalid\" is judged with Shared/Validate against the S3 (u8, f32) event and the S5 struct",
    "(whose integer fields must be integers). Baseline, wrapper,",
    "serializer and dynamic adapters run that same hand validation in their server listeners, as a game using them",
    "must (bench/README.md, \"Fairness rules\"): a value such",
    "a library delivered to the game's code that this check then dropped is counted as \"Stopped by the hand",
    "validation\", not as never delivered, so \"Delivered invalid\" counts only what passed it, for every library alike;",
    "schema, IDL and Signet adapters rely on the library's own decode checks. Intact copies of the captured message are",
    "never counted as garbage: X2 measures them (raw re-fire and the same message through the library's API, side by",
    "side; the difference is what the library's protection of its raw remote adds), X3-X5 list them apart (\"Captured",
    "message delivered unchanged\"). \"Normal messages after\" = normal (u8, f32) messages the library still delivered",
    "from the attacking client after the attack; when fewer than 10 (\"Normal messages stopped after\": a library that",
    "blocks the client and one that broke look the same from the game), the adapter's ResetClient hook (Signet:",
    "Net.Server.Unquarantine) runs, or the client waits up to about a minute for",
    "time-based limits, and \"After reset / wait\" counts again. \"Delivered a normal message before\" = no: an earlier",
    "scenario had already left the library not delivering this client's messages. Frame times are the server's",
    "Heartbeat intervals during the attack; Lua heap = gcinfo() peak minus the start; memory =",
    "Stats:GetTotalMemoryUsageMb() where memory tracking is on. Recovery = from the last attacking call until the frame",
    "time stayed within the idle p99 + 2 ms for 30 frames. In Play Solo the attacking client shares the server's",
    "process, the same for every library. Shipped limits = Config.RelaxLimits false (the recommended security run:",
    "Config.Preset = \"Security\"); raised limits = the throughput runs' raised rate and size limits. \"Studio\" in a",
    "title: the run was in Studio (Play Solo or Team Test), where a few libraries switch protections off; their rows say",
    "so in the notes. Rows are in library-name order, not ranked. Per-value (X1) and per-variant (X5) details are in",
    "results.json (Security.Cases, Security.Variants).",
    "",
]
SECURITY_CAUSED_NOTE = [
    "\"Server errors the attack caused\" = the errors the server logged in the attack's window whose text it had not",
    "already logged in the scenario's idle window right before the test (\"Server errors per second before the attack\"",
    "is that window's rate); \"Server errors\" keeps every error. A library an earlier scenario left erroring every",
    "frame is not charged with that same error again in every later test (Shared/Security.luau, its Log header).",
    "",
]
SECURITY_X5_NOTE = [
    "X5 runs one health check per variant: \"Fewest normal messages after\" is the fewest right after any variant, so a",
    "library that blocked the attacker and let it through again after the reset reads 0 there; \"Variants that needed a",
    "reset / wait\", \"Fewest after reset / wait\" and \"Reset by\" summarise those variants, and \"Fewest once each",
    "variant's check was done\" is what the library still delivered after its worst variant.",
    "",
]


def render_security(results, runs) -> list[str]:
    relax_by_run = {number: (r.get("Config") or {}).get("RelaxLimits") for number, r in enumerate(runs, 1)}
    groups: dict[tuple, list] = defaultdict(list)
    for rec in results.values():
        if not is_security(rec):
            continue
        relax = rec.get("RelaxLimits")
        if relax is None:
            relax = relax_by_run.get(rec.get("CaptureRun"))
        studio = rec.get("Studio") if isinstance(rec.get("Studio"), bool) else None
        groups[(rec.get("Scenario"), relax, studio)].append(rec)
    if not groups:
        return []
    out = ["## Security (X1-X5)", ""] + SECURITY_INTRO + SECURITY_CAUSED_NOTE
    if any(scen == "NestedBombs" for scen, _, _ in groups):
        out += SECURITY_X5_NOTE
    known = SECURITY_ORDER + sorted({scen for scen, _, _ in groups if scen not in SECURITY_ORDER})
    for scen in known:
        for relax, studio in [(r, st) for r in (False, True, None) for st in (False, True, None)]:
            recs = groups.get((scen, relax, studio))
            if not recs:
                continue
            recs = sorted(recs, key=lambda r: (str(r.get("Lib")), r.get("CaptureRun") or 0, r.get("Round") or 0))
            title = SECURITY_TITLES.get(scen, scen)
            out += [f"### {title} ({limits_label(relax, studio)})", ""]
            method = next((r.get("Method") for r in recs if r.get("Method")), None)
            if method:
                out += [f"Method: {method}", ""]
            columns = SECURITY_COLUMNS.get(scen) or (_SEC_HEAD + [("Notes", "Note", None)])
            out += security_table(columns, [security_row(r) for r in recs])
            if scen == "NestedBombs":
                variants = [security_row(r, v) for r in recs for v in ((r.get("Security") or {}).get("Variants") or [])]
                if variants:
                    out += [f"#### {title}: each variant ({limits_label(relax, studio)})", ""]
                    out += security_table(BOMB_COLUMNS, variants)
    return out


CPU_KEYS = ("SrvCpuMsPerSec", "CliCpuMsPerSec")
CPU_NOTE = [
    "CPU ms/s = the CPU summary of each realm (bench/src/Shared/Measure.luau, Measure.CpuSummary), the same formula",
    "for every library: time in the library's send calls + its manual flush (Lync) over the flush's",
    "idle cost in the baseline window + Stats.HeartbeatTime over the idle baseline window summed over the measured",
    "window's frames (the library's own per-frame work, without the harness's tick and the game listener's time where",
    "the run's stats probe found Stats.HeartbeatTime covers them) + the game handler's time, per measured second; the",
    "client column is the mean over the clients. A library's decode inside its own remote-event handler is outside",
    "every term, a decode it queues for Heartbeat or the flush is inside one: a realm's CPU ms/s compares libraries",
    "only where that realm receives no game message (the server in server-to-client scenarios, the clients in",
    "client-to-server ones), and the report ranks it only there. Client frame cost = the clients' mean frame time",
    "over the baseline window's, per frame and as a share of a 60 FPS frame (16.7 ms): what an uncapped client works",
    "per frame, receive and decode included. \"capped\" = every client's idle frame rate (the baseline window's) sat",
    "at a cap (60 FPS or a monitor rate), where frame time is the cap and not the client's work; such a cost is never",
    "ranked. A negative baseline-subtracted term within its noise floor reads 0, as the bandwidth columns do. Parts",
    "and the per-client figures are in results.json (Server.Cpu, each client's Cpu).",
]
THROTTLE_NOTE = [
    "Client FPS, 1% low and frame cost read \"throttled\" where every client's rendering was throttled in the window",
    "(bench/src/Shared/Measure.luau, Measure.Throttled: RenderStepped fired well below Heartbeat, as Studio does for a",
    "window that is not focused): those figures measure the throttle, not the library, and are never ranked; a row with",
    "only some clients throttled shows the others' figures. Sends, receives and latency are unaffected (Heartbeat runs on).",
]


SPAN_CPU_KEYS = ("SrvSpanCpuMsPerSec", "CliSpanCpuMsPerSec")
SPAN_CPU_NOTE = [
    "Span CPU ms/s = the span CPU summary of each realm (bench/src/Shared/Measure.luau, Measure.SpanCpuSummary), the",
    "same formula for every library, which the report's CPU standing uses: time in the library's send calls + its manual",
    "flush over its idle cost + the frame-work span over its idle level summed over the measured window's frames (the",
    "span runs from the frame's first PreSimulation / Stepped callback to a thread deferred three times after the later",
    "post-simulation signal, timed with os.clock; the harness's tick and the game listener's time inside covered parts",
    "taken out) + the game handler's time, per measured second. The idle level is the mean of the baseline window's",
    "(before the pair) and the Quiet window's (after it); the noise floor is 3 standard errors from 30-frame block means.",
    "It is complete only where the run's span calibration (below) found a 2 ms burn inside the span in a PreSimulation",
    "callback, both post-simulation signals and threads deferred once and twice; otherwise it is shown, never ranked.",
    "A term below its idle level beyond the noise floor (Noisy) counts as 0 in the total and leaves that total unranked.",
    "As with the CPU summary, a realm ranks only where it receives no game message. Client span frame cost = the",
    "clients' mean frame time over the idle level, \"capped\" where a client's idle frame rate (either idle window's p50",
    "or mean) sat at a cap. The Stats.HeartbeatTime summary above is for reference (Server.Cpu, each",
    "client's Cpu); the span summary is Server.SpanCpu and each client's SpanCpu in results.json.",
]
# Show this note when totals use the library bracket.
BRACKET_NOTE = [
    "The frame-work term of a realm's span CPU ms/s is the library bracket where the realm's",
    "calibration found it complete (Srv / CliSpanCpuMethod = bracket): os.clock between two markers of the bench on",
    "PreSimulation, Stepped, PostSimulation and Heartbeat, one connected at the start of each of the library's turns,",
    "before its setup at that turn and before its first preflight, and one connected",
    "ahead of it at the start of every window, and between two chains of deferred threads three deep, so it holds the",
    "library's frame callbacks and the threads they and its sends defer, and nothing of the physics step or of a library",
    "loaded before it; over the same bracket's idle level, the game listener's time taken out where it runs in a frame",
    "part the harness tracks. A later round's bracket holds the library's zones of its earlier turns (each up to the next",
    "library's marker) and the newest one. Its floor is 3 standard errors from 30-frame block means, as the span's (from",
    "the frames of a window with under two blocks). A term that reads below its idle level beyond its floor counts 0 and",
    "widens the floor to at least that reading (Widened) instead of leaving the total unranked. The frame's whole span is",
    "still recorded (SpanMsPerSec in Server.SpanCpu, SpanRestMsPerSec what it holds over the bracket), never in such a",
    "total.",
]
# Explain speed adjustment only where readings use a common CPU speed.
SPEED_NOTE = [
    "The idle level under a bracket reading is taken at the measured window's speed: the PC's",
    "speed moves while a pair runs, and an idle window lies seconds away. The rest of the frame, the same work in every",
    "frame, says by how much: each idle window's level x its time a frame in the measured window over that in the idle one,",
    f"held to a factor of {SPEED_CAP} either way. The same rule for every library.",
]


def speed_note(results) -> list[str]:
    facts = speed_facts(results)
    out = []
    for run, sides in sorted(facts.items(), key=lambda f: f[0] or 0):
        for side, realm in (("Srv", "server"), ("Cli", "clients")):
            f = sides.get(side)
            if f:
                held = ", ".join(f"{lib} {n}" for lib, n in f["capped"].items())
                out.append(f"- Run {run} {realm}: idle frames at {f['low']:.2f}-{f['high']:.2f}x their round's median (5-95 %); "
                           f"{f['n']} readings moved by {f['median']:.2f} ms/s (median), {f['most']:.2f} at most"
                           + (f"; held at the cap: {held}" if held else "") + ".")
    return SPEED_NOTE + out if out else []


RECV_CPU_KEYS = ("SrvRecvCpuMsPerSec", "CliRecvCpuMsPerSec")
RECV_CPU_NOTE = [
    "Receive CPU ms/s = the span summary's receive term (bench/src/Shared/Measure.luau, Measure.RecvBind): the library's",
    "own remote-event handlers, timed per receive batch from a listener connected ahead of them on every remote the",
    "library owns to a thread deferred three times after them, minus the game listener's time and the harness's own",
    "cost per batch and per call (fitted on a remote with no other handler), over the idle windows' level, the same way",
    "for every library. It is shown beside the span CPU total, never in it and never ranked:",
    "the engine's own deserialization of an event's arguments runs before the handlers and is outside it, and it is not",
    "the same for every library. It grows with the arguments' size and types: Roblox's serializer decodes a library's",
    "native tables there, while a buffer library decodes in its own handler, inside the term, so a ranked receive term",
    "would favour libraries that hand the engine native tables. A realm's CPU ranks only where it receives no game",
    "message. The term is complete where the run's receive calibration (below) found connections firing",
    "newest first and read the Remote position's 2 ms burn at 0.75-1.25x, and no game delivery of the window ran outside",
    "the receive span, the frame span and the timed calls; otherwise it is \"partial\".",
]
# The default calibration adds 0.5 ms per 1/60 s in Heartbeat and again in deferred work
# during Measure. That gives 60 ms per measured second in each realm.
CALIBRATION_MS_PER_SEC = 60.0
CALIBRATION_BASELINE = "RemoteEvent"


def calibration_recv_us(rec: dict) -> float:
    """Read microseconds per delivery from Version or return zero without a burn."""
    m = re.search(r"\+\s*(\d+(?:\.\d+)?)\s*us/delivery", str(rec.get("Version") or ""))
    return float(m.group(1)) if m else 0.0


def calibration_ms_per_sec(rec: dict) -> float:
    """Read milliseconds per measured second from Version or use the default
    calibration.
    """
    m = re.search(r"\+\s*(\d+(?:\.\d+)?)\s*ms/s", str(rec.get("Version") or ""))
    return float(m.group(1)) if m else CALIBRATION_MS_PER_SEC


def instrument_named(rec: dict, name: str) -> bool:
    """Identify instruments by adapter name when a client line or printed row lacks
    Kind.
    """
    return not rec.get("Kind") and rec.get("Lib") == name


def is_calibration(rec: dict) -> bool:
    """Identify the CPU calibration so it cannot rank as a library."""
    return (rec.get("Calibration") is True or (rec.get("Summary") or {}).get("Calibration") is True or rec.get("Kind") == "Calibration"
            or instrument_named(rec, "CpuCalibration"))


def is_stall_test(rec: dict) -> bool:
    """Identify the stall guard control."""
    return (rec.get("StallTest") is True or (rec.get("Summary") or {}).get("StallTest") is True or rec.get("Kind") == "StallTest"
            or instrument_named(rec, "StallTest"))


def is_leak_test(rec: dict) -> bool:
    """Identify the control that deliberately retains departed players."""
    return (rec.get("LeakTest") is True or (rec.get("Summary") or {}).get("LeakTest") is True or rec.get("Kind") == "LeakTest"
            or instrument_named(rec, "LeakTest"))


def is_polled_test(rec: dict) -> bool:
    """Identify the leak check for delayed delivery."""
    return rec.get("Kind") == "PolledTest" or instrument_named(rec, "PolledTest")


def is_disturb_test(rec: dict) -> bool:
    """Identify the control that forces a retry."""
    return rec.get("Kind") == "DisturbTest" or instrument_named(rec, "DisturbTest")


INTERPRETED_NOTE = "interpreted: native code generation failed"
NATIVE_NOTE = [
    "Native code: Roblox compiles a --!native script to machine code when it is first required. A module's whole native",
    "code must fit one block of the engine's code allocator (the native code ceiling of one module), and every script on",
    "a server or a client shares one native code budget. When either is exceeded the engine prints \"Native code",
    "generation of script ... failed: Memory allocation limit reached\" (the same words for both causes) and runs the",
    "script interpreted. The bench reads that warning on the server and every client and charges each script to the",
    "library that owns it by its path (bench/src/Shared/NativeWatch.luau; Signet's package copies Packages.Signet,",
    "Packages.SignetOff and Packages.SignetSigned each to their entry). Rows of such a library in that run read",
    "\"interpreted: native code generation failed\": their CPU figures and send cost are shown, never ranked (they sort",
    "after every other row where a table sorts by CPU); bandwidth, delivery and latency rank as measured. Every generated",
    "module of the bench stays at or under 85 % of the ceiling of one module (bench/tests/test_native_size.luau). A",
    "failure for another reason is noted and ranked as measured.",
]


def _failure_list(value) -> list[dict]:
    """Accept an empty list from Roblox or an empty object from the simulator."""
    return [f for f in value if isinstance(f, dict)] if isinstance(value, list) else []


def _ordinal(n: int) -> str:
    return f"{n}{'th' if 10 <= n % 100 <= 20 else {1: 'st', 2: 'nd', 3: 'rd'}.get(n % 10, 'th')}"


def native_runs(records: list[dict]) -> dict:
    """Collect native load order and failures from RunInfo, Setup and Done. Count each
    realm, library, script and reason once with the largest client count. Separate
    memory failures from other reasons and list the entries set up or measured.
    Assign records before the first Run to run one. Omit runs without native data, as in
    a partial paste.
    """
    states: dict[int, dict] = {}
    run_number = 0
    run_mode = SIGNET_DEFAULT_MODE

    def state(n):
        return states.setdefault(n, {"Order": {}, "Done": None, "Failures": OrderedDict(), "Libs": set()})
    for rec in records:
        t = rec.get("Type")
        if t == "Run":
            run_number += 1
            mode = (rec.get("Config") or {}).get("SignetMode")
            run_mode = mode if mode in SIGNET_MODES else SIGNET_DEFAULT_MODE
        n = run_number or 1
        found = []
        info = rec.get("RunInfo")
        native = info.get("Native") if isinstance(info, dict) else None
        if isinstance(native, dict):
            found += _failure_list(native.get("Failures"))
            state(n)
        if t == "Setup" and "LoadOrder" in rec:
            st = state(n)
            if _finite(rec.get("LoadOrder")) and isinstance(rec.get("Lib"), str):
                st["Order"][signet_label(rec, run_mode)["Lib"]] = rec["LoadOrder"]
            found += _failure_list(rec.get("Native"))
        if t == "Done" and isinstance(rec.get("Native"), dict):
            st = state(n)
            order = rec["Native"].get("LoadOrder")
            if isinstance(order, list):
                st["Done"] = [signet_label({"Lib": x}, run_mode)["Lib"] for x in order if isinstance(x, str)]
            found += _failure_list(rec["Native"].get("Failures"))
        if n in states and t in ("Setup", "Result") and isinstance(rec.get("Lib"), str):
            states[n]["Libs"].add(signet_label(rec, run_mode)["Lib"])
        for f in found:
            if not isinstance(f.get("Lib"), str) or not isinstance(f.get("Path"), str):
                continue
            label = signet_label({"Lib": f["Lib"]}, run_mode)["Lib"]
            reason = str(f.get("Reason") or "")
            key = (f.get("Realm"), label, f["Path"], reason)
            entry = dict(f, Lib=label, Adapter=f["Lib"], Reason=reason, MemoryFull=f.get("MemoryFull") is True)
            failures = state(n)["Failures"]
            old = failures.get(key)
            if old is None or (entry.get("Clients") or 0) > (old.get("Clients") or 0):
                failures[key] = entry
    out = {}
    for n, st in states.items():
        order = st["Done"] or [lib for lib, _ in sorted(st["Order"].items(), key=lambda kv: kv[1])]
        failures = list(st["Failures"].values())
        interpreted, own = OrderedDict(), OrderedDict()
        for f in failures:
            (interpreted if f["MemoryFull"] else own).setdefault(f["Lib"], []).append(f)
        out[n] = {"LoadOrder": order, "Failures": failures, "Interpreted": dict(interpreted), "Own": dict(own),
                  "Libs": st["Libs"] | set(order)}
    return out


def native_where(failures: list[dict]) -> str:
    """Name affected peers and script paths."""
    realms = []
    if any(f.get("Realm") == "Server" for f in failures):
        realms.append("the server")
    clients = max((f.get("Clients") or 1 for f in failures if f.get("Realm") == "Client"), default=0)
    if clients:
        realms.append(f"{clients} client{'s' if clients != 1 else ''}")
    paths = list(dict.fromkeys(f["Path"] for f in failures))
    return (" and ".join(realms) or "a realm not recorded") + ": " + ", ".join(paths[:3]) + (
        f" and {len(paths) - 3} more" if len(paths) > 3 else "")


def native_position(state: dict, lib: str) -> str:
    """Give the library's load position and the names of earlier entries."""
    order = state.get("LoadOrder") or []
    if lib not in order:
        return "not in the load order"
    i = order.index(lib)
    before = order[:i]
    if not before:
        return f"loaded 1st of {len(order)}"
    if len(before) > 8:
        shown = ", ".join(before[:8]) + f" and {len(before) - 8} more"
    else:
        shown = ", ".join(before[:-1]) + " and " + before[-1] if len(before) > 1 else before[0]
    return f"loaded {_ordinal(i + 1)} of {len(order)}, after {shown}"


def native_run_line(number: int, state: dict) -> str:
    """Summarise native compilation on one line per run."""
    order = state.get("LoadOrder") or []
    text = f"Run {number} native code: load order {', '.join(order) if order else 'not recorded'}; "
    if state["Interpreted"]:
        text += "native code generation failed (interpreted: CPU and send cost not ranked): " + "; ".join(
            f"{lib} ({native_where(fs)})" for lib, fs in state["Interpreted"].items())
    else:
        text += "no \"Memory allocation limit reached\" (the server's and the clients' warnings watched)"
    if state["Own"]:
        text += "; another reason (ranked as measured): " + "; ".join(
            f"{lib} ({fs[0]['Reason'] or 'no reason given'}; {native_where(fs)})" for lib, fs in state["Own"].items())
    outside = [lib for lib in list(state["Interpreted"]) + list(state["Own"]) if lib not in state["Libs"]]
    if outside:
        text += "; not a measured entry: " + ", ".join(dict.fromkeys(outside))
    return text + "."


def native_warning(runs: list[dict]) -> list[str]:
    """Warn at the top of results.md when memory limits force interpretation."""
    parts, outside = [], []
    for number, r in enumerate(runs, 1):
        st = r.get("NativeState")
        if not st:
            continue
        for lib, fs in st["Interpreted"].items():
            if lib in st["Libs"]:
                parts.append(f"run {number}: {lib} ({native_where(fs)}; {native_position(st, lib)})")
            else:
                outside.append(f"run {number}: {lib} ({native_where(fs)})")
    if not parts and not outside:
        return []
    text = ("> **Warning: native code generation failed.** Some code ran interpreted (\"Memory allocation limit reached\":\n> "
            "a module over the native code ceiling of one module, or the native code budget used up), so its CPU figures\n> "
            "are not what its native code costs a game")
    if parts:
        text += (": " + "; ".join(parts) + ". Their rows read \"" + INTERPRETED_NOTE
                 + "\": CPU and send cost shown, never ranked.")
    else:
        text += "."
    if outside:
        text += " Outside every measured entry (no row labelled): " + "; ".join(outside) + "."
    return text.split("\n") + [""]


LEAK_TYPE = "Leak"
def leak_note(rows: list[dict]) -> list[str]:
    """Explain the check with the first record's departures and scenarios."""
    n, labels = rows[0]["Cycles"], rows[0]["ScenarioLabels"]
    text = ("The simulator's departed-player leak check (bench/tools/leaks.py): each "
            f"library alone through {labels} with two clients; client 2 leaves halfway into each of the first {n} "
            "measured windows and rejoins as a new Player. Still held: of the departed server Players, those some Lua "
            "code still held once the run had settled (forced collections, weak references); 0 = cleans up on leave. "
            f"KB per departed player: the settled heap's growth per extra departure (1 to {n} departures, so a one-off "
            "cost cancels), with its standard error; within the floor (25 KB), no growth the method can tell from its "
            "own run-to-run differences. A held Player keeps the simulator's model of it too (about 5 KB). A fact about "
            "each library, never ranked: the simulator models the engine. RemoteEvent (plain remotes) is the clean "
            "known answer and LeakTest (not a library: RemoteEvent plus a fixed buffer kept per player) the leaking "
            "one.")
    out, cur = [], ""
    for word in text.split(" "):
        if cur and len(cur) + 1 + len(word) > 118:
            out.append(cur)
            cur = word
        else:
            cur = f"{cur} {word}" if cur else word
    return out + [cur]


def leak_rows(records: list[dict]) -> list[dict]:
    """Keep each library's last Leak record. Apply the default Signet mode and list
    libraries by name with the control last.
    """
    by_lib: dict[str, dict] = OrderedDict()
    for rec in records:
        if rec.get("Type") == LEAK_TYPE and rec.get("Lib"):
            rec = signet_label(rec, SIGNET_DEFAULT_MODE)
            by_lib[rec["Lib"]] = rec
    return sorted(by_lib.values(), key=lambda r: (is_leak_test(r), str(r["Lib"]).lower()))


def leak_cells(rec: dict) -> dict:
    """Show departures, retention, cleanup, KB per departure, rejoining and notes."""
    if rec.get("Invalid"):
        return {"departed": "-", "held": "-", "clean": "not measured", "kb": "-", "rejoined": "-",
                "note": str(rec.get("Note") or "")}
    departed, held = rec.get("Departed"), rec.get("Retained")
    kb = rec.get("KBPerDeparted")
    note = str(rec.get("Note") or "")
    if is_leak_test(rec):
        note = "; ".join(x for x in ("not a library: the known answer that keeps every player", note) if x)
    return {
        "departed": str(departed),
        "held": f"{held} of {departed}",
        "clean": "yes" if held == 0 else "no",
        "kb": "-" if kb is None else f"{kb:+.1f} +/- {rec.get('KBNoise', 0):.1f}" + (
            " (within the floor)" if abs(kb) <= (rec.get("KBFloor") or 0) else ""),
        "rejoined": f"{rec.get('RejoinsAdmitted')} of {rec.get('Rejoins')}",
        "note": note,
    }


def render_leaks(rows: list[dict]) -> list[str]:
    """Omit the Departed players section without Leak records."""
    if not rows:
        return []
    out = ["## Departed players (simulator leak check)", ""] + leak_note(rows) + [""]
    out.append("| Library | Departed | Still held | Cleans up on leave | KB per departed player | Rejoined, set up again "
               "| Note |")
    out.append("|---|---:|---:|---|---:|---:|---|")
    for rec in rows:
        c = leak_cells(rec)
        out.append(f"| {rec['Lib']} | {c['departed']} | {c['held']} | {c['clean']} | {c['kb']} | {c['rejoined']} | "
                   f"{c['note'].replace('|', '/') or '-'} |")
    out.append("")
    return out


LIB_FRAMES = (("Cli", "CliLibFrames", "client"), ("Srv", "SrvLibFrames", "server"))
# Signet's Frames hook prefixes each client phase flush counter with Phase.
PHASE_COUNTS = ("Idle", "Wait", "Flush", "Late", "Probe", "Second", "Sparse", "Stale", "Slow", "Asks", "Answers", "Misses")


def loading_text(run: dict) -> str | None:
    """Describe when the run's libraries load."""
    loading = run.get("Loading") if isinstance(run.get("Loading"), dict) else {}
    mode = loading.get("Mode") or (run.get("RunInfo") or {}).get("Loading")
    if mode == "first":
        order = loading.get("Order") or []
        ballast = loading.get("Ballast") or []
        libs = [n for n in order if n != "ColdStart"]
        return (f"every library set up before the first pair ({len(libs)} in load order"
                + (f", {len(ballast)} of them ballast, never measured" if ballast else "")
                + (", then the do-nothing entry ColdStart, which takes the frame's cold start" if len(libs) < len(order)
                   else "") + "), each in a bracket zone of its own: every pair ran with the same libraries loaded.")
    if mode == "turn":
        return "each library set up at its first turn (Config.LoadAll = false): a library late in the run was measured " \
               "with more libraries loaded than one early in it."
    return None


# List call variants in table order. Both includes every realm. Compare S3 buffer sizes,
# signing calls, an empty deferred flush and single or grouped engine calls against 100
# empty Luau calls.
CALL_VARIANTS = (("Server", "FireClient150"), ("Server", "FireClient2048"), ("Server", "FireAllClients150"),
                 ("Server", "FireAllClients2048"), ("Client", "FireServer150"), ("Client", "FireServer6"),
                 ("Client", "FireServer16"), ("Both", "Hash73"), ("Both", "Hash147"), ("Both", "Hash2048"),
                 ("Both", "Sign147"), ("Both", "Sign2048"), ("Both", "Defer"), ("Both", "IsResimulating"),
                 ("Both", "IsResimulating100"), ("Both", "ServerTimeNow"), ("Both", "ServerTimeNow100"),
                 ("Both", "Empty100"))


def call_rows(probe) -> list[dict]:
    """Report bytes, rate, count and call and buffer times in microseconds, including
    mean, median and p90. Show Defer's xpcall separately. Give a reason when Blake3
    is unavailable and sort clients by name.
    """
    if not isinstance(probe, dict):
        return []
    realms = [("server", probe.get("Server"))]
    clients = probe.get("Clients") if isinstance(probe.get("Clients"), dict) else {}
    realms += [(f"client {name}", clients[name]) for name in sorted(clients)]
    rows = []
    for realm, variants in realms:
        if not isinstance(variants, dict):
            continue
        for side, name in CALL_VARIANTS:
            v = variants.get(name)
            if (side != "Both" and (side == "Server") != (realm == "server")) or not isinstance(v, dict):
                continue
            if isinstance(v.get("Absent"), str):
                rows.append({"realm": realm, "variant": name, "bytes": v.get("Bytes"), "rate": v.get("Rate"),
                             "calls": v.get("Calls"), "absent": v["Absent"]})
                continue
            call, make, inner = v.get("Call") or {}, v.get("Make") or {}, v.get("Xpcall") or {}
            row = {"realm": realm, "variant": name, "bytes": v.get("Bytes"), "rate": v.get("Rate"),
                   "n": call.get("N"), "meanUs": call.get("MeanUs"), "p50Us": call.get("P50Us"),
                   "p90Us": call.get("P90Us"), "makeP50Us": make.get("P50Us"), "makeMeanUs": make.get("MeanUs"),
                   "failed": v.get("Failed"), "calls": v.get("Calls")}
            if inner:
                row["xpcallP50Us"], row["xpcallMeanUs"] = inner.get("P50Us"), inner.get("MeanUs")
            rows.append(row)
    return rows


def render_call_probes(runs) -> list[str]:
    """Show CallProbe timings per realm only when recorded."""
    probes = [(number, r["CallProbe"]) for number, r in enumerate(runs, 1) if isinstance(r.get("CallProbe"), dict)]
    if not probes:
        return []
    out = ["## Remote call probe", "",
           "Before the first pair, with the pairs' libraries loaded, on the harness's own remote whose listeners do nothing",
           "(bench/src/Shared/CallProbe.luau): one call per 1/rate s from a thread deferred on Heartbeat, a fresh buffer",
           "made just before it (buffer.create + buffer.copy, timed apart), os.clock() around the engine call alone. A known",
           "answer for the CPU figures: what the engine's call costs a library that sends one buffer. Hash and Sign rows",
           "time EncodingService's BLAKE3 hash as Signet signs a server-to-client frame (Sign: one frame's two calls;",
           "SignetSigned signs them, the default does not), Defer an empty deferred flush (Heartbeat callback to the",
           "deferred thread's xpcall returning; the xpcall alone apart): what Signet's per-frame figure holds besides its",
           "own work. \"absent\": the engine had no such hash.",
           "IsResimulating and ServerTimeNow: one RunService:IsResimulating() or workspace:GetServerTimeNow() a",
           "timing, no buffer; their 100 rows 100 calls in one timing, Empty100 100 empty Lua calls (the floor for those",
           "two). Measurements only: no ranked cell reads them.", ""]
    for number, rec in probes:
        out.append(f"Run {number}:")
        out.append("")
        out.append("| Realm | Call | Bytes | Per second | Calls | Call mean (us) | Call median (us) | Call p90 (us) "
                   "| Buffer made, median (us) | xpcall alone, median (us) |")
        out.append("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|")
        for row in call_rows(rec):
            if "absent" in row:
                out.append(f"| {row['realm']} | {row['variant']} | {fmt(row['bytes'], '{:.0f}')} "
                           f"| {fmt(row['rate'], '{:.0f}')} | absent: {row['absent']} | | | | | |")
                continue
            out.append(f"| {row['realm']} | {row['variant']} | {fmt(row['bytes'], '{:.0f}')} | {fmt(row['rate'], '{:.0f}')} "
                       f"| {fmt(row['n'], '{:.0f}')} | {fmt(row['meanUs'], '{:.2f}')} | {fmt(row['p50Us'], '{:.2f}')} "
                       f"| {fmt(row['p90Us'], '{:.2f}')} | {fmt(row['makeP50Us'], '{:.2f}')} "
                       f"| {fmt(row.get('xpcallP50Us'), '{:.2f}')} |")
        out.append("")
    return out


def label_rows(probe) -> list[dict]:
    """Show median microseconds for an empty call, a fixed label before and after new
    labels and a new label. Include the label count and first and last block means.
    Sort responding clients by name.
    """
    if not isinstance(probe, dict):
        return []
    realms = [("server", probe.get("Server"))]
    clients = probe.get("Clients") if isinstance(probe.get("Clients"), dict) else {}
    realms += [(f"client {name}", clients[name]) for name in sorted(clients)]
    rows = []
    for realm, v in realms:
        if not isinstance(v, dict) or not isinstance(v.get("Fixed"), dict):
            continue
        blocks = v.get("NewBlocks") if isinstance(v.get("NewBlocks"), list) else []
        rows.append({"realm": realm, "made": v.get("Made"), "clockUs": (v.get("Clock") or {}).get("P50Us"),
                     "fixedUs": v["Fixed"].get("P50Us"), "afterUs": (v.get("FixedAfter") or {}).get("P50Us"),
                     "newUs": (v.get("New") or {}).get("P50Us"), "firstBlockUs": blocks[0] if blocks else None,
                     "lastBlockUs": blocks[-1] if blocks else None})
    return rows


def render_label_probes(runs) -> list[str]:
    """Compare the cost of a MicroProfiler label on each realm before and after adding
    labels.
    """
    probes = [(number, r["LabelProbe"]) for number, r in enumerate(runs, 1) if isinstance(r.get("LabelProbe"), dict)]
    if not probes:
        return []
    out = ["## Profiler label probe", "",
           "After the last pair (bench/src/Shared/LabelProbe.luau): os.clock() around one call of an empty function, then",
           "around a call of debug.profilebegin / profileend of one label made before, of a label never made before (N of",
           "them), then of the first label again. With Config.ProfilerLabels on, the idle tick and every timed send call hold one such",
           "pair, a new label per pair and phase: a label that costs more after the new ones means those figures cost more",
           "the later a library ran.", ""]
    for number, rec in probes:
        labels = rec.get("ProfilerLabels")
        out.append(f"Run {number} (profiler labels {'on' if labels else 'off' if labels is False else 'not recorded'}):")
        out.append("")
        out.append("| Realm | New labels | os.clock and an empty call (us) | One label, before (us) | One label, after (us) "
                   "| A new label (us) | First block mean (us) | Last block mean (us) |")
        out.append("|---|---:|---:|---:|---:|---:|---:|---:|")
        for row in label_rows(rec):
            out.append(f"| {row['realm']} | {fmt(row['made'], '{:.0f}')} | {fmt(row['clockUs'], '{:.2f}')} "
                       f"| {fmt(row['fixedUs'], '{:.2f}')} | {fmt(row['afterUs'], '{:.2f}')} | {fmt(row['newUs'], '{:.2f}')} "
                       f"| {fmt(row['firstBlockUs'], '{:.2f}')} | {fmt(row['lastBlockUs'], '{:.2f}')} |")
        out.append("")
    return out


def render_lib_clock(results) -> list[str]:
    """Show the library's median flush time in microseconds when its clock covers this
    pair alone. This reading never ranks.
    """
    rows = []
    for rec in results.values():
        summary = rec.get("Summary") or {}
        if any(_finite(summary.get(k)) for k in ("SrvLibClockWindow", "CliLibClockWindow")):
            rows.append((str(rec.get("Scenario")), str(rec.get("Lib")), rec.get("Round") or 0, summary))
    if not rows:
        return []
    out = ["## The library's own flush clock", "",
           "What a library's own clock read around its Heartbeat work, engine calls included (Signet: Net.Stats().Frames'",
           "FlushP50, one busy frame in 4 to 8 sampled into a ring of 1,024). Its public stats have no count or reset, so a",
           "reading holds this pair's samples alone only after the library's first window, set up at its turn",
           "(Config.LoadAll = false); elsewhere it reads \"mixed\". Shown, never ranked.", ""]
    out.append("| Scenario | Library | Round | Server flush median (us) | Client flush median (us) |")
    out.append("|---|---|---:|---:|---:|")
    for scenario, lib, round_no, summary in sorted(rows, key=lambda r: r[:3]):
        cells = []
        for side in ("Srv", "Cli"):
            value, window = summary.get(f"{side}LibFlushP50Us"), summary.get(f"{side}LibClockWindow")
            cells.append(fmt(value, "{:.1f}") if _finite(value) else ("mixed" if _finite(window) else "-"))
        out.append(f"| {scenario} | {lib} | {round_no} | " + " | ".join(cells) + " |")
    out.append("")
    return out


def render_attempts(results) -> list[str]:
    """List each retry and identify the kept attempt. A remaining disturbance excludes
    that cell from ranking.
    """
    rows = []
    for rec in results.values():
        summary = rec.get("Summary") or {}
        if (summary.get("Attempts") or 0) > 1:
            rows.append((str(rec.get("Scenario")), str(rec.get("Lib")), rec.get("Round") or 0, rec, summary))
    if not rows:
        return []
    out = ["## Pairs measured again", "",
           "A pair whose CPU reading the report ranks (the realm its CPU standing ranks in that scenario) was disturbed:",
           "a bracket total's noise floor wider than both Config.Remeasure.Abs ms/s and Rel times the total. It was measured",
           "again from a fresh Baseline, up to Max more times; the first attempt that passed is kept, else the narrowest",
           "floor, which the report does not rank in that cell (\"still disturbed\").", ""]
    out.append("| Scenario | Library | Round | Realm | Attempts (ms/s +/- floor) | Kept |")
    out.append("|---|---|---:|---|---|---|")
    for scenario, lib, round_no, rec, summary in sorted(rows, key=lambda r: r[:3]):
        tries = sorted(rec.get("Attempts") or [], key=lambda a: a.get("Attempt") or 0)
        # A retry for late replies can lack a ranked realm.
        realm = fmt(tries[0].get("Realm") if tries else None, None)
        cells = [f"{a.get('Attempt')}: {fmt(a.get('MsPerSec'), '{:.3f}')} +/- {fmt(a.get('NoiseMsPerSec'), '{:.3f}')}"
                 for a in tries]
        still = summary.get("SrvSpanCpuDisturbed") or summary.get("CliSpanCpuDisturbed")
        kept = f"{summary.get('Attempt')} of {summary.get('Attempts')}" + (" (still disturbed)" if still else "")
        out.append(f"| {scenario} | {lib} | {round_no} | {realm} | {'; '.join(cells)} | {kept} |")
    out.append("")
    return out


def render_lib_frames(results) -> list[str]:
    """Show the server's and clients' mean counter increases per measured second. These
    adapter readings include Signet lane traffic and never rank.
    """
    rows, keys = [], {}
    for rec in results.values():
        summary = rec.get("Summary") or {}
        sides = {}
        for side, field, _ in LIB_FRAMES:
            counters = summary.get(field)
            if isinstance(counters, dict):
                kept = {k: v for k, v in counters.items() if not k.startswith("Phase")}
                if kept or not counters: # omit sides with only phase counters
                    sides[side] = kept
        if sides:
            rows.append((str(rec.get("Scenario")), str(rec.get("Lib")), rec.get("Round") or 0, sides))
            for side, counters in sides.items():
                for key in counters:
                    keys[(side, key)] = True
    if not rows:
        return []
    columns = sorted(keys)
    names = {side: name for side, _, name in LIB_FRAMES}
    out = ["## The library's own frames", "",
           "What an adapter's own counters rose by per second of the measured window (Signet: frames and bytes on its",
           "reliable lane R and its datagram lane U, from Net.Stats().Lanes; the clients' mean). A frame is one remote",
           "call. Shown, never ranked.", ""]
    out.append("| Scenario | Library | Round | " + " | ".join(f"{names[side]} {key}" for side, key in columns) + " |")
    out.append("|---|---|---:|" + "---:|" * len(columns))
    for scenario, lib, round_no, sides in sorted(rows, key=lambda r: r[:3]):
        cells = [fmt((sides.get(side) or {}).get(key), "{:.2f}") for side, key in columns]
        out.append(f"| {scenario} | {lib} | {round_no} | " + " | ".join(cells) + " |")
    out.append("")
    return out


def render_phase_frames(results) -> list[str]:
    """Average client phase counter increases through Drain per measured second. Average
    Aim and Lo in microseconds at collection over clients reporting them. Keep these
    out of the library frame table and rankings.
    """
    rows = []
    for rec in results.values():
        frames = (rec.get("Summary") or {}).get("CliLibFrames")
        if not isinstance(frames, dict) or not any(f"Phase{name}" in frames for name in PHASE_COUNTS):
            continue
        clocks = [c.get("LibClock") for c in rec.get("Clients") or []
                  if isinstance(c, dict) and isinstance(c.get("LibClock"), dict)]
        stood = []
        for key in ("PhaseAimUs", "PhaseLoUs"):
            values = [c[key] for c in clocks if _finite(c.get(key))]
            stood.append(sum(values) / len(values) if values else None)
        rows.append((str(rec.get("Scenario")), str(rec.get("Lib")), rec.get("Round") or 0, frames, stood))
    if not rows:
        return []
    out = ["## Signet's phase flush", "",
           "What a client's phase flush decided (Net.Stats().Phase; the clients' mean): what each counter rose by from the",
           "start of the measured window through its drain, per second of the window, so Idle also counts the drain's",
           "Heartbeats. While it has the server's go-ahead, each Heartbeat counts once, by its decision: Idle, nothing to",
           "send; Wait, kept for a later Heartbeat; Flush, flushed for a server frame; Late, flushed what waited for a",
           "server frame the Heartbeat came too late for (a long frame); Probe and Second, one more frame for a server",
           "frame that had its flush; or left to the timer: Sparse, not a steady stream; Stale, no usable estimate (no",
           "answer yet or none for 2.5 s, or a client under about 110 FPS); Slow, such a client for 64 Heartbeats,",
           "FlushHz other than 60, or a session not yet ready. Asks: frames that asked the server when they arrived;",
           "Answers: answers that gave a timing sample; Misses: frames the answers show a server frame late. Aim and Lo:",
           "the estimate's lead before the server's receive step and the lead at or under which a frame misses it, when",
           "the pair was collected (us; the mean of the clients that had them). All zeros: no phase flush (SignetOff:",
           "it runs in Integrity mode only). Shown, never ranked.", ""]
    out.append("| Scenario | Library | Round | " + " | ".join(PHASE_COUNTS) + " | Aim (us) | Lo (us) |")
    out.append("|---|---|---:|" + "---:|" * (len(PHASE_COUNTS) + 2))
    for scenario, lib, round_no, frames, stood in sorted(rows, key=lambda r: r[:3]):
        cells = [fmt(frames.get(f"Phase{name}"), "{:.2f}") for name in PHASE_COUNTS]
        cells += [fmt(value, "{:.0f}") for value in stood]
        out.append(f"| {scenario} | {lib} | {round_no} | " + " | ".join(cells) + " |")
    out.append("")
    return out


def stall_state(rec: dict):
    """Orchestrator Guard.EndBatch marks work cut short by a stall. Distinguish the
    stalled pair from those left unrun. Read Note for printed rows. Return None for
    unaffected pairs.
    """
    summary = rec.get("Summary") or {}
    if isinstance(rec.get("Stalled"), dict) or summary.get("Stalled") == "stalled":
        return "stalled"
    if rec.get("NotRun") or summary.get("Stalled") == "not run":
        return "not run"
    if rec.get("FromTable"):
        note = str(summary.get("Note") or "")
        if note.startswith("not run: stalled"):
            return "not run"
        if note.startswith("stalled the ser"):
            return "stalled"
    return None


def stall_notes(results, failures) -> list[str]:
    """Orchestrator Guard.Plan identifies the remaining work. Explain each stall's
    location, duration and remaining work by scenario, library, round and security
    pass. Supply resume lines where work remains and include the required preset
    notes.
    """
    stalls = [(r.get("CaptureRun"), r) for r in results.values() if isinstance(r.get("Stalled"), dict)]
    stalls += [(f.get("CaptureRun"), f) for f in failures if isinstance(f.get("Stalled"), dict)]
    if not stalls:
        return []
    out = ["## Stall guard", "",
           "A batch ends when a library leaves the server's frames long for good: Config.Stall's long frames (each longer",
           "than Frame s) on end, at least Frames of them lasting Hold s or more (bench/src/Shared/Stall.luau). The library",
           "whose turn it was when they began is charged, the same rule for every library: every later measurement of the",
           "batch would have run beside it.", ""]
    if any(rec["Stalled"].get("Recovered") is not None for _, rec in stalls):
        out += ["With Config.Stall.Continue the batch need not end: the library is asked to drop what",
                "it has queued (its adapter's DropQueued), and once the server's frames stayed normal for Settle s, within",
                "Recover s, the run goes on without it. Its later tests read \"not run\", and every result measured after the",
                "stall says so in its notes.", ""]
    for run, rec in stalls:
        info = rec["Stalled"]
        lib, where = info.get("Lib") or rec.get("Lib"), info.get("Scenario") or info.get("Outside") or "its setup"
        rule = info.get("Rule") or {}
        unrun = list(dict.fromkeys(r.get("Scenario") for r in results.values()
                                   if r.get("CaptureRun") == run and r.get("Lib") == rec.get("Lib") and r.get("NotRun")))
        phase = f", phase {info['Phase']}" if info.get("Phase") else ""
        text = (f"- Run {run}: {lib} stalled the server in {where}{phase}: {info.get('LongFrames')} frames on end longer "
                f"than {rule.get('Frame')} s, {fmt(info.get('LongSeconds'), '{:.1f}')} s in all, the longest "
                f"{fmt(info.get('FrameS'), '{:.2f}')} s (Config.Stall: Frame {rule.get('Frame')} s, Hold {rule.get('Hold')} "
                f"s, Frames {rule.get('Frames')}).")
        if unrun:
            text += f" Not run: its {', '.join(unrun)}."
        if info.get("Recovered") is not None:
            hook = ("it was asked to drop what it had queued" if info.get("Hook") == "DropQueued"
                    else f"its {info['Hook']}" if info.get("Hook") else "it has no DropQueued")
            wait = fmt(info.get("RecoverS"), "{:.1f}")
            if info["Recovered"]:
                out.append(text + f" The server recovered {wait} s later ({hook}) and the run went on without it.")
                continue
            text += f" The server did not recover within {wait} s ({hook})."
        libs = info.get("NotRunLibs") or []
        if info.get("Outside"):
            others = [name for name in libs if name != lib]
            text += f" The other libraries did not run: {', '.join(others)}." if others else ""
        elif not libs:
            text += " No library came after it."
        elif info.get("Pass"):
            text += f" The libraries after it in the security pass did not run: {', '.join(libs)}."
        else:
            text += f" The libraries after it did not run: {', '.join(libs)}."
        rounds = info.get("NotRunRounds")
        if isinstance(rounds, list) and len(rounds) == 2:
            text += f" Round {rounds[0]} did not run." if rounds[0] == rounds[1] else f" Rounds {rounds[0]}-{rounds[1]} did not run."
        for part in info.get("NotRunParts") or []:
            text += f" Round {part['Round']} of {', '.join(part['Scenarios'])} did not run for any library."
        if info.get("NotRunSecurity"):
            text += f" The security suite did not run for: {', '.join(info['NotRunSecurity'])}."

        def line(key):
            return str(info[key]).replace("'", '"')
        if info.get("ResumeWith"):
            text += f" Resume with {line('ResumeWith')} ({info['ResumeNote']})."
        for with_ in info.get("ResumeParts") or []:
            text += " Then run " + str(with_).replace("'", '"') + " (with Preset = nil and the preset's other keys written out)."
        if info.get("ResumeSecurity"):
            text += (f" Run that security suite with {line('ResumeSecurity')} "
                     f"({info['ResumeSecurityNote']}): Config.StartAfter skips those libraries.")
        out.append(text)
    out.append("")
    return out


def span_method(summary: dict, prefix: str) -> str:
    """A complete bracket calibration limits the total to work between the library's
    markers. Otherwise the total holds the whole frame span.
    """
    return "bracket" if summary.get(prefix + "Method") == "bracket" else "span"


def known_answer(results) -> list[dict]:
    """Compare calibration against RemoteEvent in the same run, round, scenario and
    realm. Report excess ms/s, expected cost and the root sum of squared noise
    floors. Each floor spans three standard errors. Use client means and the largest
    client floor.
    """
    out = []
    for key, rec in results.items():
        if not is_calibration(rec) or is_security(rec):
            continue
        base = next((r for k, r in results.items() if k[:2] == key[:2] and k[3:] == key[3:]
                     and r.get("Lib") == CALIBRATION_BASELINE), None)
        if base is None:
            continue
        mine, theirs = rec.get("Summary") or {}, base.get("Summary") or {}
        for realm, prefix in (("server", "SrvSpanCpu"), ("clients", "CliSpanCpu")):
            # Compare brackets only when both totals use them.
            term = "BracketMsPerSec" if span_method(mine, prefix) == span_method(theirs, prefix) == "bracket" else "SpanMsPerSec"
            a, b = mine.get(prefix + term), theirs.get(prefix + term)
            if not _finite(a) or not _finite(b):
                continue
            na, nb = mine.get(prefix + "NoiseMsPerSec"), theirs.get(prefix + "NoiseMsPerSec")
            noise = math.sqrt(na * na + nb * nb) if _finite(na) and _finite(nb) else None
            ta, tb = mine.get(prefix + "MsPerSec"), theirs.get(prefix + "MsPerSec")
            out.append({"Lib": rec.get("Lib"), "Scenario": rec.get("Scenario"), "Run": key[0], "Round": key[1],
                        "Realm": realm, "Excess": a - b, "Expected": calibration_ms_per_sec(rec), "Noise": noise,
                        "TotalExcess": ta - tb if _finite(ta) and _finite(tb) else None})
    return out


def recv_known_answer(results) -> list[dict]:
    """Compare excess receive cost over RemoteEvent in each receiving realm of the same
    run, round and scenario. Multiply the known burn by deliveries per measured second
    and combine the receive floors.
    """
    out = []
    for key, rec in results.items():
        if not is_calibration(rec) or is_security(rec) or not calibration_recv_us(rec):
            continue
        base = next((r for k, r in results.items() if k[:2] == key[:2] and k[3:] == key[3:]
                     and r.get("Lib") == CALIBRATION_BASELINE), None)
        if base is None:
            continue
        mine, theirs = rec.get("Summary") or {}, base.get("Summary") or {}
        for realm, prefix in (("server", "SrvRecvCpu"), ("clients", "CliRecvCpu")):
            a, b = mine.get(prefix + "MsPerSec"), theirs.get(prefix + "MsPerSec")
            per_sec = mine.get(prefix + "DeliveriesPerSec")
            if not (_finite(a) and _finite(b) and _finite(per_sec)) or per_sec <= 0:
                continue
            na, nb = mine.get(prefix + "NoiseMsPerSec"), theirs.get(prefix + "NoiseMsPerSec")
            noise = math.sqrt(na * na + nb * nb) if _finite(na) and _finite(nb) else None
            out.append({"Lib": rec.get("Lib"), "Scenario": rec.get("Scenario"), "Run": key[0], "Round": key[1],
                        "Realm": realm, "Excess": a - b, "Expected": calibration_recv_us(rec) / 1000 * per_sec,
                        "Noise": noise, "Deliveries": per_sec})
    return out


def known_answer_note(results) -> list[str]:
    rows = known_answer(results)
    if not rows:
        return []
    out = ["Known answer (the calibration entry's span term minus RemoteEvent's, ms/s, against what it burns, and the two",
           "entries' noise floors combined; the totals also differ by the two entries' send calls):"]
    for r in rows:
        tail = ""
        if r["Noise"] is not None:
            off = abs(r["Excess"] - r["Expected"]) - r["Noise"]
            tail = f", noise floor {r['Noise']:.1f}: " + ("within it" if off <= 0 else f"{off:.1f} beyond it")
        total = f"; total {r['TotalExcess']:+.1f}" if r["TotalExcess"] is not None else ""
        out.append(f"- {r['Lib']} {r['Scenario']} (run {r['Run']}, round {r['Round']}) {r['Realm']}: "
                   f"{r['Excess']:+.1f} of {r['Expected']:.0f}{tail}{total}.")
    recv = recv_known_answer(results)
    if recv:
        out.append("Receive known answer (the calibration entry's receive term minus RemoteEvent's, ms/s, against its burn per")
        out.append("delivery x its deliveries per second, and the two entries' receive noise floors combined):")
        for r in recv:
            tail = ""
            if r["Noise"] is not None:
                off = abs(r["Excess"] - r["Expected"]) - r["Noise"]
                tail = f", noise floor {r['Noise']:.2f}: " + ("within it" if off <= 0 else f"{off:.2f} beyond it")
            out.append(f"- {r['Lib']} {r['Scenario']} (run {r['Run']}, round {r['Round']}) {r['Realm']}: "
                       f"{r['Excess']:+.2f} of {r['Expected']:.2f} ({r['Deliveries']:.0f} deliveries/s){tail}.")
    return out


def recv_partial_note(results) -> list[str]:
    """Name realms with partial receive coverage and explain each gap."""
    why: dict[str, set] = {"server": set(), "clients": set()}
    for rec in results.values():
        summary = rec.get("Summary") or {}
        for realm, key in (("server", "SrvRecvCpuPartial"), ("clients", "CliRecvCpuPartial")):
            if isinstance(summary.get(key), str) and summary[key]:
                why[realm].add(summary[key])
    return [f"Partial {realm} receive CPU ms/s (the receive term is not complete): "
            + " / ".join(sorted(reasons)) + "." for realm, reasons in why.items() if reasons]


def span_partial_note(results) -> list[str]:
    """Explain partial span totals that appear without ranks."""
    why: dict[str, set] = {"server": set(), "clients": set()}
    for rec in results.values():
        summary = rec.get("Summary") or {}
        for realm, key in (("server", "SrvSpanCpuPartial"), ("clients", "CliSpanCpuPartial")):
            if isinstance(summary.get(key), str) and summary[key]:
                why[realm].add(summary[key])
    return [f"Partial {realm} span CPU ms/s (not ranked by the report): " + " / ".join(sorted(reasons)) + "."
            for realm, reasons in why.items() if reasons]


def idle_fallback_note(results) -> list[str]:
    """Name the pairs and sides that use Baseline alone."""
    pairs = [f"{rec.get('Lib')} {rec.get('Scenario')} (run {rec.get('CaptureRun')}, round {rec.get('Round')}): {sides}"
             for rec in results.values() if not is_security(rec) for sides in [net_idle_fallback(rec)] if sides]
    if not pairs:
        return []
    more = f"; and {len(pairs) - 12} more" if len(pairs) > 12 else ""
    return ["Where a side's own Quiet window recorded no network reads (a client's wait for its rates to stop falling had not",
            "ended inside it, or no reply came), that side's figures are net of the window before the pair alone",
            "(NetIdleFallback): " + "; ".join(pairs[:12]) + more + "."]


def cpu_partial_note(results) -> list[str]:
    """Explain which callbacks StatsProbe cannot confirm for each realm. Partial CPU
    summaries appear without ranks.
    """
    why: dict[str, set] = {"server": set(), "clients": set()}
    for rec in results.values():
        summary = rec.get("Summary") or {}
        for realm, key in (("server", "SrvCpuPartial"), ("clients", "CliCpuPartial")):
            if isinstance(summary.get(key), str) and summary[key]:
                why[realm].add(summary[key])
    out = []
    for realm, reasons in why.items():
        if reasons:
            out.append(f"Partial {realm} CPU ms/s (not ranked by the report): " + " / ".join(sorted(reasons)) + ".")
    return out


def probe_text(probe) -> str:
    """Format the realm's engine probe as one line."""
    if not isinstance(probe, dict):
        return "no probe"
    if probe.get("Error"):
        return "probe failed: " + str(probe["Error"])[:160]
    parts = []
    covers = probe.get("HeartbeatCovers")
    if isinstance(covers, dict):
        def word(entry):
            if not isinstance(entry, dict) or entry.get("Covered") is None:
                return "unknown"
            delta = entry.get("DeltaMs")
            tail = f" (+{delta:.2f} ms)" if isinstance(delta, (int, float)) else ""
            return ("yes" if entry["Covered"] else "no") + tail
        parts.append(f"Stats.HeartbeatTime covers {covers.get('BurnMs')} ms burned in a Heartbeat callback: "
                     f"{word(covers.get('Heartbeat'))}, a PostSimulation callback: {word(covers.get('PostSimulation'))}, "
                     f"a thread deferred from Heartbeat: {word(covers.get('Deferred'))}")
    else:
        parts.append("Stats.HeartbeatTime not readable")
    if probe.get("TickSignal"):
        parts.append(f"harness tick on {probe['TickSignal']}")
    sources = probe.get("CpuSources") or []
    parts.append("CPU counters recorded per pair: " + (", ".join(map(str, sources)) if sources else "none"))
    unreadable = sorted((probe.get("Unreadable") or {}).keys())
    if unreadable:
        parts.append("properties not readable: " + ", ".join(unreadable))
    seen, readable = probe.get("ItemsSeen"), probe.get("ItemsReadable")
    if isinstance(seen, (int, float)):
        text = f"StatsItems readable: {readable or 0} of {seen}"
        errors = probe.get("ItemErrors") or {}
        if errors:
            first = max(errors.items(), key=lambda kv: kv[1])
            text += f" (most common error, {first[1]}x: {str(first[0])[:100]})"
        parts.append(text)
    if isinstance(probe.get("FramerateCap"), (int, float)):
        parts.append(f"frame-rate cap {probe['FramerateCap']}")
    return "; ".join(parts) + "."


def render_probes(runs) -> list[str]:
    """Report readable engine statistics per realm."""
    probes = [(number, r["StatsProbe"]) for number, r in enumerate(runs, 1) if isinstance(r.get("StatsProbe"), dict)]
    if not probes:
        return []
    out = ["## Engine stats probe", "",
           "Read once at the start of each run on the server and on every client (Measure.ProbeStats): every Stats property",
           "and StatsItem a game script could read, and a calibration that burns CPU in a Heartbeat callback, a PostSimulation",
           "callback and a deferred thread to see whether Stats.HeartbeatTime includes script time. Every listed item and value",
           "is in results.json (StatsProbe records); each pair's baseline vs measure deltas of the CPU counters are its",
           "Server.StatsDeltas and each client's StatsDeltas.", ""]
    for number, rec in probes:
        out.append(f"- Run {number} server: {probe_text(rec.get('Server'))}")
        clients = rec.get("Clients") or {}
        if isinstance(clients, dict):
            for name in sorted(clients):
                out.append(f"- Run {number} client {name}: {probe_text(clients[name])}")
    out.append("")
    return out


def order_text(report) -> str:
    """Format a client's remote order check as one line."""
    if not isinstance(report, dict) or not isinstance(report.get("Arrived"), (int, float)):
        return "no reply"
    pairs = report.get("Pairs") or 0
    if report["Arrived"] < 2 * pairs:
        return f"{report['Arrived']:.0f} of {2 * pairs:.0f} arrived in time"
    if not report.get("OutOfOrder"):
        return f"{pairs:.0f} pairs arrived in fire order"
    return (f"{report['OutOfOrder']:.0f} of {2 * pairs:.0f} arrivals out of fire order "
            f"(first: {str(report.get('First') or '?').replace('|', '/')})")


def render_order_probes(runs) -> list[str]:
    """Show whether two alternating reliable remotes reach each client in send order
    when OrderProbe records are available.
    """
    probes = [(number, r["OrderProbe"]) for number, r in enumerate(runs, 1) if isinstance(r.get("OrderProbe"), dict)]
    if not probes:
        return []
    out = ["## Remote order probe", "",
           "Before the first pair the server fires two reliable RemoteEvents in turn (A1, B1, A2, B2, ...) and every",
           "client counts the arrivals that are not the one due next. In fire order on every client means the engine",
           "kept the order across the two remotes in this run; it does not prove that it always does.", ""]
    for number, rec in probes:
        clients = rec.get("Clients") or {}
        if isinstance(clients, dict):
            for name in sorted(clients):
                out.append(f"- Run {number} client {name}: {order_text(clients[name])}")
    out.append("")
    return out


# Match Measure.SPAN_POSITIONS and the labels in Output.
SPAN_POSITIONS = [("PreSimulation", "PreSimulation"), ("PostSimulation", "PostSimulation"), ("Heartbeat", "Heartbeat"),
                  ("Deferred", "deferred once"), ("DeferredTwice", "deferred twice"), ("Wait", "task.wait"),
                  ("Remote", "remote handler")]


def span_probe_text(probe) -> str:
    """Format the realm's span calibration on one line."""
    if not isinstance(probe, dict):
        return "no calibration"
    if probe.get("Error"):
        return "calibration failed: " + str(probe["Error"])[:160]
    positions = probe.get("Positions") if isinstance(probe.get("Positions"), dict) else {}
    parts = []
    for name, words in SPAN_POSITIONS:
        entry = positions.get(name)
        if not isinstance(entry, dict):
            continue
        if entry.get("Why"):
            parts.append(f"{words} not measured ({entry['Why']})")
            continue
        covered = entry.get("Covered")
        readings = " / ".join("-" if not _finite(x) else f"{x:.2f}" for x in entry.get("ReadingsMs") or [])
        parts.append(f"{words} {'yes' if covered is True else 'no' if covered is False else 'unknown'}"
                     + (f" ({readings} ms)" if readings else ""))
    head = f"{probe.get('BurnMs')} ms burns inside the frame span: " if probe.get("BurnMs") is not None else ""
    tail = "complete (its span CPU summaries can rank)" if probe.get("Complete") else \
        "partial: " + str(probe.get("Missing") or "not every frame position covered")
    extra = f"; idle span {probe['IdleSpanMs']:.3f} ms" if _finite(probe.get("IdleSpanMs")) else ""
    return head + ", ".join(parts) + "; " + tail + extra + recv_probe_text(probe.get("Recv")) + bracket_zones_text(probe) + "."


def bracket_zones_text(probe: dict) -> str:
    """Report the bracket verdict and tested zones. BracketZones can include both newest
    and middle. Omit missing data.
    """
    zones = probe.get("BracketZones")
    if not isinstance(zones, str):
        return ""
    middle = [f"{words} {'/'.join('-' if not _finite(x) else f'{x:.2f}' for x in entry['MiddleReadingsMs'])}"
              for name, words in SPAN_POSITIONS
              if isinstance(entry := (probe.get("Positions") or {}).get(name), dict)
              and isinstance(entry.get("MiddleReadingsMs"), list)]
    verdict = "complete" if probe.get("BracketComplete") is True else \
        "partial: " + str(probe.get("BracketMissing") or probe.get("BracketWhy") or "not complete")
    return (f"; library bracket over the {zones} zone{'s' if ',' in zones else ''}, {verdict}"
            + (f" (the middle zone read {', '.join(middle)} ms)" if middle else ""))


def recv_probe_text(recv) -> str:
    """Describe the receive calibration, if the realm has one."""
    if not isinstance(recv, dict):
        return ""
    order = {True: "newest first", False: "oldest first"}.get(recv.get("NewestFirst"), "order unknown")
    harness = (f"harness {recv['PerBatchUs']:.2f} us per batch + {recv['PerCallUs']:.2f} us per call"
               if _finite(recv.get("PerBatchUs")) and _finite(recv.get("PerCallUs")) else "harness not fitted")
    readings = " / ".join("-" if not _finite(x) else f"{x:.2f}" for x in recv.get("ReadingsMs") or [])
    verdict = "complete" if recv.get("Complete") is True else "partial: " + str(recv.get("Why") or "not complete")
    return (f"; receive span: {order}, {harness}, the Remote burn read through it"
            + (f" ({readings} ms)" if readings else "") + f", {verdict}")


def render_span_probes(runs) -> list[str]:
    """Show which script work each realm's span covers."""
    probes = [(number, r["SpanProbe"]) for number, r in enumerate(runs, 1) if isinstance(r.get("SpanProbe"), dict)]
    if not probes:
        return []
    out = ["## Frame span calibration", "",
           "Run once before the first pair on the server and on every client, once settled (Measure.CalibrateSpan): a 2 ms",
           "burn on alternating frames at each position, each burn frame against the idle frame before it, 3 repeats. A",
           "position is covered when every repeat reads 0.75-1.25x the burn. A realm's span CPU summary ranks only where",
           "PreSimulation, both post-simulation signals and threads deferred once and twice are covered; work in task.wait",
           "resumptions or remote-event handlers outside the span is outside every term, which is why a realm ranks only",
           "where it receives no game message. Every reading is in results.json (SpanProbe records).",
           "The receive span (the library's own remote-event handlers) is calibrated too:",
           "the order of remote-event connections, the harness's own cost per batch and per call (bursts of 1 and 8",
           "pings on a remote with no other handler), and the Remote position's burn read through it (0.75-1.25x in",
           "every repeat). Where all three hold, the realm's receive terms are complete (shown, never ranked).", ""]
    for number, rec in probes:
        out.append(f"- Run {number} server: {span_probe_text(rec.get('Server'))}")
        clients = rec.get("Clients") or {}
        if isinstance(clients, dict):
            for name in sorted(clients):
                out.append(f"- Run {number} client {name}: {span_probe_text(clients[name])}")
    out.append("")
    return out


STATE_NOTE = [
    "S12 state sync (StateCrowd, StateKeyed; bench/src/Shared/StateSync.luau) reports the state each client's game held",
    "instead of loss and latency: state age = the client's clock minus the send time of the state each entity held,",
    "every frame of the window, each weighing its time on screen (1 ms bins; an entity with no state yet counts from",
    "the stream's first send); \"never updated\" = entities holding no state from the window at its end; \"older states\" =",
    "states older than the one held that the library handed to the game (the game's 2-byte sequence check drops them).",
    "StateKeyed: every client drops its records mid-window and rejoins; \"converged\" = the first delivery after which it",
    "held exactly a state the server held since; records that differ from the server's after the drain read \"incorrect\"",
    "and rank last. \"not adapted yet\" = the bench has no S12 adapter for that library yet (never ranked).",
]


def rank(row: dict, metric: str):
    value = row.get(metric)
    missing = not isinstance(value, (int, float)) or not math.isfinite(value)
    loss = row.get("LossPct")
    if not isinstance(loss, (int, float)) or not math.isfinite(loss):
        loss = None
    # Failed delivery must never improve a bandwidth rank. Count S12 keyed records that
    # disagree with the server at the end as failures.
    failed = row.get("Invalid") or (loss or 0) > 0 or (row.get("StateIncorrect") or 0) > 0
    tier = 3 if row.get("Unsupported") else 2 if failed else 1 if loss is None else 0
    # Put controls last. Interpreted entries also come last for CPU and send time.
    calibration = 1 if (row.get("Calibration") is True or row.get("StallTest") is True
                        or (row.get("Interpreted") is True and metric in NATIVE_UNRANKED_KEYS)) else 0
    return (calibration, tier, missing, value if not missing else 0, str(row.get("Lib")), row.get("Run") or 0,
            row.get("Round") or 0)


# Interpreted code cannot rank on these CPU and send metrics.
NATIVE_UNRANKED_KEYS = frozenset(("SrvHeartbeat", "SrvHeartbeatMs", "SendUs", "CliSendUs", "CliFrameCostMs",
                                  "CliSpanFrameCostMs") + CPU_KEYS + SPAN_CPU_KEYS)


# Explain the network labels when any pair runs with impairment.
NETWORK_NOTE = [
    "Network = the network the pair was measured on, as the applier of Studio's network simulation recorded it",
    "(bench/tools/netsim.luau; bench/src/Shared/Impairment.luau labels it from the recorded values: a preset's id, or",
    "\"custom: ...\"; \"... (not recorded)\" where nothing was recorded; \"record disagrees (ping N ms)\" where the ping",
    "contradicts the record; \"clean\" where nothing was applied). Ping ms = the",
    "clients' median Player:GetNetworkPing() around the pair, which sees the delay and jitter but not the replication lag.",
    "Rows of different networks are not comparable: report.py ranks each network on its own.",
]


def native_cell(setup: dict, runs: list[dict]) -> str:
    """Describe how the library's code ran for the setup table."""
    run = setup.get("CaptureRun") or 1
    st = (runs[run - 1].get("NativeState") if 0 < run <= len(runs) else None) or {}
    lib = setup.get("Lib")
    if lib in (st.get("Interpreted") or {}):
        return f"{INTERPRETED_NOTE} ({native_where(st['Interpreted'][lib])})"
    if lib in (st.get("Own") or {}):
        return f"failed: {st['Own'][lib][0]['Reason'] or 'no reason given'} (another reason: ranked as measured)"
    return "native" if st else "-"


def render_md(results, setups, failures, runs, errors, provenance=None) -> str:
    out = ["# Signet competitor benchmark results", ""]
    out += native_warning(runs)
    for number, r in enumerate(runs, 1):
        if r.get("Headless"):
            out.append(f"Run {number}: the capture does not hold its Run record.")
            continue
        cfg = r.get("Config", {})
        out.append(
            f"Run {number}: {r.get('Players')} client(s), Studio = {r.get('Studio')}, Duration = {cfg.get('Duration')} s, "
            f"RelaxLimits = {cfg.get('RelaxLimits')}, Repeat = {cfg.get('Repeat')}, "
            f"SignetMode = {r.get('SignetMode') or cfg.get('SignetMode') or 'default'}, "
            f"engine {r.get('EngineVersion') or 'unknown'}, Signet source {r.get('SourceHash') or 'not supplied'}"
            + (f", run id {r['RunId']}." if r.get("RunId") else ".")
        )
        tick = r.get("TickOrder")
        if isinstance(tick, dict) and tick.get("Server"):
            clients = tick.get("Clients") or {}
            if not clients:
                tail = "."
            elif all(text == tick["Server"] for text in clients.values()):
                tail = "; every client the same."
            else:
                tail = "; clients: " + "; ".join(f"{name}: {text}" for name, text in sorted(clients.items())) + "."
            out.append(f"Run {number} frame order: server {tick['Server']}{tail}")
        loading = loading_text(r)
        if loading:
            out.append(f"Run {number} loading: {loading}")
        info = r.get("RunInfo") or {}
        impairment = info.get("Impairment")
        if isinstance(impairment, dict) or info.get("PingMs") is not None:
            impairment = impairment if isinstance(impairment, dict) else {}
            ping = info.get("PingMs")
            out.append(
                f"Run {number} network: {impairment.get('Text') or 'none recorded'}"
                + (f" (recorded by {impairment['By']})" if impairment.get("By") else "")
                + (f"; ping {ping} ms at the start (the clients' median)" if ping is not None else "; ping not read")
                + (f"; labelled \"{info['Network']}\"" if info.get("Network") else "") + "."
            )
            if impairment.get("Note"):
                out.append(f"Run {number} network note: {impairment['Note']}.")
        if r.get("NativeState"):
            out.append(native_run_line(number, r["NativeState"]))
        if r.get("Stalls"):
            out.append(f"Run {number} went on after " + "; ".join(
                f"{s.get('Lib')} stalled the server in {s.get('Where')} (it recovered in {fmt(s.get('RecoverS'), '{:.1f}')} s)"
                for s in r["Stalls"]) + ": every result measured after that says so in its notes.")
        if r.get("EndedEarly"):
            out.append(f"Run {number} ended early: {r['EndedEarly']}.")
        if r.get("Truncated"):
            out.append(f"Run {number} is truncated: the capture ends without the run's Done record (it ended early, or it "
                       "is the Log panel's log so far). The results up to there are below.")
    if runs:
        out.append("")
    out.append("KB = kilobytes (Roblox Stats *Kbps are kilobytes per second). Bandwidth columns are net of the idle baseline")
    out.append("(the mean of the idle window right before each pair and the Quiet window after it, each")
    out.append("after the network rates stopped falling).")
    out.extend(idle_fallback_note(results))
    out.append("B/msg = bytes per message per recipient from the area under the rate curve.")
    out.append("Every captured run and round is shown separately. A dash means unavailable; zero remains a measured zero.")
    out.append("Known lossless delivery without detected errors ranks first, then unknown delivery, then loss/errors, then unsupported cases.")
    if any(rec.get("Scenario") in ("StateCrowd", "StateKeyed") for rec in results.values()):
        out.extend(STATE_NOTE)
    if any(any((rec.get("Summary") or {}).get(c[1]) is not None for c in MEASURED_COLUMNS) for rec in results.values()):
        out.append("Latency = one-way delivery time per message, from the game's send call to its handler (batching, flush, network")
        out.append("and decode included): workspace:GetServerTimeNow() on both ends, paired by arrival order on reliable ordered channels.")
        out.append("A receiver with any loss is not paired (dash); clients read the engine's synced server clock, whose error is the")
        out.append("same for every library in a run. The harness sends before every library's own end-of-frame flush (the run's")
        out.append("frame order line), as game code does. Server -> client: p50 is the mean of the clients' medians, p99 the worst")
        out.append("client's. Client -> server: p50 and p99 over all senders' messages pooled at the server. Both-ways scenarios show")
        out.append("each direction (S2C / C2S columns); their combined p50 is the mean of the two directions' p50 and p99 the worse")
        out.append("direction's, shown only when both directions were paired.")
        out.append("Server Heartbeat ms = Stats.HeartbeatTime in milliseconds (mean per frame) as the engine reports it, not net of")
        out.append("the idle baseline. What it covers depends on the setup and can change from run to run: the run's stats probe says")
        out.append("whether script callbacks and deferred threads counted; where they count, it also holds the idle per-frame work")
        out.append("of every library loaded before. The report shows it, never ranks it.")
        out.append("\"BaselineNoise: X = 0\" marks a negative net rate within max(3 x the idle baseline's standard")
        out.append("deviation, 0.5 KB/s) of zero; \"BaselineNoisy\" marks a larger negative (the idle baseline was busier than the measurement).")
        out.append("With both idle windows that standard deviation is the larger of the two windows' pooled one")
        out.append("and half the gap between their means.")
    if any(any((rec.get("Summary") or {}).get(k) is not None for k in CPU_KEYS) for rec in results.values()):
        out.extend(CPU_NOTE)
        out.extend(cpu_partial_note(results))
    if any(any((rec.get("Summary") or {}).get(k) is not None for k in SPAN_CPU_KEYS) for rec in results.values()):
        out.extend(SPAN_CPU_NOTE)
        if any(span_method(rec.get("Summary") or {}, prefix) == "bracket"
               for rec in results.values() for prefix in ("SrvSpanCpu", "CliSpanCpu")):
            out.extend(BRACKET_NOTE)
        out.extend(speed_note(results))
        out.extend(span_partial_note(results))
        if any(any((rec.get("Summary") or {}).get(k) is not None for k in RECV_CPU_KEYS) for rec in results.values()):
            out.extend(RECV_CPU_NOTE)
            out.extend(recv_partial_note(results))
        out.extend(known_answer_note(results))
    if any((rec.get("Summary") or {}).get("CliFrameThrottled") is not None for rec in results.values()):
        out.extend(THROTTLE_NOTE)
    if any(network_of(rec) for rec in results.values()):
        out.extend(NETWORK_NOTE)
    if any(r.get("NativeState") for r in runs):
        out.extend(NATIVE_NOTE)
    if any(rec.get("FromTable") for rec in results.values()):
        out.append("Rows noted \"from Output table\" have no @@BENCH line in the input; their values are the orchestrator's")
        out.append("printed summary table (rounded as printed, notes cut at 24 characters, no RPC calls/s or Kind).")
    if provenance:
        out.append("Capture source manifest supplied: " + str(provenance.get("SourceHash", "unknown")) + ".")
        out.append("The collector records this manifest without claiming it verified the loaded Roblox place.")
    out.append("")
    out += stall_notes(results, failures)
    by_scen: dict[str, list] = defaultdict(list)
    kinds = {}
    for rec in results.values():
        lib, scen = rec.get("Lib"), rec.get("Scenario")
        kinds[lib] = rec.get("Kind") or kinds.get(lib)
        if is_security(rec):
            continue  # the security tables below
        row = report_row(rec)
        row["Kind"] = rec.get("Kind") or kinds.get(lib)
        by_scen[scen].append(row)
    scen_ids = [s for s in SCENARIO_ORDER if s in by_scen] + [s for s in by_scen if s not in SCENARIO_ORDER]
    # List Signet variants last without ranks even if the ordinary entry has no results.
    counts: dict[str, int] = defaultdict(int)
    for rec in results.values():
        if signet_entry(str(rec.get("Lib"))):
            counts[rec["Lib"]] += 1
    primary = signet_primary(counts, signet_off_beside(results.values(), runs))
    second = {label for label in counts if label != primary}
    for scen in scen_ids:
        rows = by_scen[scen]
        key = SORT_KEY.get(scen, "SrvOutKBps")
        finer = FINER_SORT_KEY.get(key)
        if finer and rows and all(r.get(finer) is not None for r in rows if not r.get("Unsupported")):
            key = finer
        rows.sort(key=lambda row: (row.get("Lib") in second, rank(row, key)))
        seconds = sorted({r["Lib"] for r in rows if r.get("Lib") in second})
        columns = columns_for(scen, [c for c in MEASURED_COLUMNS if any(r.get(c[1]) is not None for r in rows)])
        out.append(f"## {scen}")
        out.append("")
        out.append(f"Sorted by delivery status, then {key} (lower is better at equal delivered workload)."
                   + (" Rows whose library ran interpreted (native code generation failed) follow the others: shown, never"
                      " ranked by CPU." if key in NATIVE_UNRANKED_KEYS and any(r.get("Interpreted") for r in rows) else "")
                   + (" Rows of a second Signet entry (" + ", ".join(seconds) + ") follow every other row: shown, never"
                      " ranked." if seconds else ""))
        out.append("")
        out.append("| " + " | ".join(c[0] for c in columns) + " |")
        out.append("|" + "|".join("---" if c[2] is None else "---:" for c in columns) + "|")
        # Use the stall status in place of loss and latency.
        shown = {c[1] for c in columns}
        if "Network" in shown:
            for r in rows:
                r.setdefault("Network", "clean")
        for r in rows:
            if r.get("Stalled"):
                for k in ("LossPct", "LatP50Ms", "LatP99Ms"):
                    if k in shown:
                        r[k] = r["Stalled"]
            elif r.get("Excluded") and "LossPct" in shown:
                r["LossPct"] = "excluded"
        for r in rows:
            out.append("| " + " | ".join(fmt(r.get(c[1]), c[2]) for c in columns) + " |")
        out.append("")
    out += render_security(results, runs)
    out += render_lib_frames(results)
    out += render_phase_frames(results)
    out += render_order_probes(runs)
    out += render_probes(runs)
    out += render_span_probes(runs)
    out += render_call_probes(runs)
    out += render_label_probes(runs)
    out += render_lib_clock(results)
    out += render_attempts(results)
    if failures or errors:
        out.append("## Setup failures and errors")
        out.append("")
        for f in failures:
            err = str(f.get("Error", "")).splitlines()[0][:200]
            out.append(f"- **{f.get('Lib')}** ({f.get('Side')}): {err}")
        for e in errors:
            err = str(e.get("Error", "")).splitlines()[0][:200]
            out.append(f"- **{e.get('Lib')}** / {e.get('Scenario')}: {err}")
        out.append("")
    if setups:
        # Only an adapter with a ServerReady step has this part of the server setup.
        ready = any("ServerReadyMs" in s for s in setups)
        out.append("## Library setup")
        out.append("")
        out.append("| Library | Version | Server setup ms |" + (" of it ServerReady ms |" if ready else "")
                   + " Kernel | Remotes created at setup | Clients ok | Client errors | Load order | Native code |")
        out.append("|---|---|---:|" + ("---:|" if ready else "") + "---|---:|---:|---|---:|---|")
        for s in setups:
            errs = "; ".join(f"{k}: {str(v)[:80]}" for k, v in (s.get("ClientErrors") or {}).items()) or "-"
            line = (f"| {s.get('Lib')} | {s.get('Version')} | {fmt(s.get('ServerSetupMs'), '{:.1f}')} | "
                    + (f"{fmt(s.get('ServerReadyMs'), '{:.1f}')} | " if ready else "")
                    + f"{str(s.get('Kernel') or '-').replace('|', '/')} | "
                    + f"{s.get('RemotesAtSetup')} | {s.get('ClientsOk')} | {errs.replace('|', '/')} | "
                    + f"{fmt(s.get('LoadOrder'), '{:.0f}')} | {native_cell(s, runs).replace('|', '/')} |")
            out.append(line)
        out.append("")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("inputs", nargs="+", help="Output text files ('-' for stdin)")
    ap.add_argument("--out", default=str(Path(__file__).resolve().parents[1] / "results"))
    ap.add_argument("--round", type=int, default=None, help="only use this round from each run (default: all rounds)")
    ap.add_argument("--manifest", type=Path, help="source manifest saved for this capture, not today's source tree")
    ap.add_argument("--tables", action="store_true",
                    help="also read the printed summary tables, for pairs whose @@BENCH line is missing from the paste")
    args = ap.parse_args()
    texts = []
    for p in args.inputs:
        texts.append(sys.stdin.read() if p == "-" else decode(Path(p).read_bytes()))
    parsed = [parse_lines([text], tables=args.tables) for text in texts]
    for name, recs in zip(args.inputs, parsed):
        check_format(recs, name)
    records = [r for recs in parsed for r in recs]
    if not records:
        print("no @@BENCH lines found", file=sys.stderr)
        sys.exit(1)
    results, setups, failures, runs, errors = build(records, args.round, [i for i, recs in enumerate(parsed) for _ in recs])
    for number, r in enumerate(runs, 1):
        if r.get("Truncated"):
            early = f"; it ended early: {r['EndedEarly']}" if r.get("EndedEarly") else ""
            print(f"note: run {number} (run id {r.get('RunId') or 'none'}) is truncated: no Done record{early}; "
                  "its results up to there are kept", file=sys.stderr)
    apart = idle_disagreements(records)
    if apart:
        print(f"warning: {len(apart)} pair(s) whose client idle windows disagree by more than max({IDLE_APART_SDS} SD, "
              f"{IDLE_APART_KBPS} KB/s): " + "; ".join(apart[:8]) + ("; ..." if len(apart) > 8 else ""),
              file=sys.stderr)
    provenance = json.loads(args.manifest.read_text(encoding="utf-8")) if args.manifest else None
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "results.json").write_text(json.dumps(records, indent=1), encoding="utf-8")
    md = render_md(results, setups, failures, runs, errors, provenance)
    leaks = render_leaks(leak_rows(records))
    if leaks:
        md += "\n" + "\n".join(leaks)
    (out / "results.md").write_text(number_clients(md, client_names(records)), encoding="utf-8")
    manifest = {
        "FormatVersion": 1, "CaptureManifest": provenance,
        "Inputs": [{"Name": name, "TextSha256": hashlib.sha256(text.encode()).hexdigest()} for name, text in zip(args.inputs, texts)],
        "CollectorSha256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
        "RoundFilter": args.round,
    }
    (out / "collection.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"{len(records)} records, {len(results)} (run, round, library, scenario) results -> {out / 'results.md'}, {out / 'results.json'}")


if __name__ == "__main__":
    main()
