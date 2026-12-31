--!strict
-- Builds the event troubleshooting guide from the runtime's drop reasons and hints.

local Flowchart = {}

export type Step = { Reason: string, Question: string, Fallback: string }
export type Path = { Title: string, Start: string, Steps: { Step } }

local function step(reason: string, question: string, fallback: string): Step
	return { Reason = reason, Question = question, Fallback = fallback }
end

-- Each direction lists checks in the order a record encounters them.
Flowchart.Paths = {
	{
		Title = "A client event never reaches the server",
		Start = "net.Hit.Fire(...) on the client",
		Steps = {
			step(
				"Rejected",
				"Was this client rejected (version mismatch, shutdown, no crypto for the server's mode)?",
				"the client is inert after a Reject: check Net.Client.OnRejected"
			),
			step(
				"NotGranted",
				"Did the server revoke this define from the player (Net.Server.Revoke)?",
				"grant it again on the server (Net.Server.Grant) before using it"
			),
			step(
				"Invalid",
				'Did the value fail its schema (OnInvalid = "Drop" live)?',
				"fix the value; Studio raises the path-precise error at the Fire line"
			),
			step(
				"Resimulating",
				"Was it fired during a Server Authority resimulation?",
				"fire from non-resimulated code"
			),
			step("RateLocal", "Was it fired faster than its RateLimit?", "raise RateLimit or fire less often"),
			step(
				"GlobalLocal",
				"Did the client exceed the global events budget (600/s)?",
				"lower Cost or fire less often"
			),
			step(
				"PreHandshake",
				"Was it Unreliable / Latest and fired before the handshake or the grant?",
				"wait for Net.Client.WaitReady() or use Reliable"
			),
			step(
				"StartupOverflow",
				"Were more than 128 events / 16 KB waiting for the handshake or the grant?",
				"fire less before Ready, or wait for Net.Client.WaitReady()"
			),
			step(
				"HoldExpired",
				"Was the define not granted to this player, or required by no server script, for 30 s after the fire?",
				"grant it (Net.Server.Grant(player, name)), or require the define in a server script"
			),
			step("BytesLocal", "Did the unreliable byte mirror run dry?", "send fewer or smaller unreliable records"),
			step("HeapLocal", "Did the heap mirror run dry?", "send smaller containers"),
			step(
				"Rehandshake",
				"Was it encoded just before a re-key?",
				"rare and harmless; reliable traffic is re-sent"
			),
			step(
				"Quarantined",
				"Is the player quarantined?",
				"check Net.Server.OnViolation; Unquarantine if it was a false positive"
			),
			step(
				"Rate",
				"Did the server refuse its rate token?",
				"raise RateLimit; the server allows 1 s x rate of jitter"
			),
			step(
				"Stale",
				"Was it a call that waited in the server's inbound backlog past its Timeout (answered Busy)?",
				"check the (server) handler CPU and shield lines of Net.Debug.Why"
			),
			step(
				"Value",
				"Did the server decode an impossible value (a forged or stale client)?",
				"a high-severity strike: inspect OnViolation"
			),
			step(
				"InstancePolicy",
				'Did an Instance fail its policy (Within, Owner = "Self")?',
				"loosen the t.Ref policy or send another Instance"
			),
			step(
				"InstanceMissing",
				"Was a required Instance nil on arrival (not replicated / streamed out)?",
				"use t.Optional or make sure the Instance exists on the server"
			),
			step(
				"InstanceGone",
				"Was the Instance destroyed or reparented to nil within the round trip?",
				"expected for respawns and pooled parts; t.Optional tolerates it"
			),
			step(
				"RefMismatch",
				"Did the Instance argument not match its binding tag (swapped by a hook)?",
				"an exploit signal; no action needed for honest clients"
			),
			step(
				"EnumSkew",
				"Was an EnumItem unknown to the server's engine version?",
				"a newer client sent a new item; it is dropped without a strike"
			),
			step(
				"TicketInvalid",
				"Did it carry a t.Ticket never issued to that player for that scope?",
				"a high-severity strike: issue one ticket per player, and send it in its own scope's field"
			),
			step(
				"TicketReused",
				"Did it carry a t.Ticket that was already used up?",
				"expected for double clicks; issue Uses > 1 if the action may repeat"
			),
			step(
				"TicketExpired",
				"Did it carry a t.Ticket past its Expires, voided, or forgotten?",
				"raise Expires, or issue a fresh ticket"
			),
			step("Guard", "Did a Guard return false?", "counted, reported with severity Info; check the Guard logic"),
			step("UseVeto", "Did a Net.Use inbound hook veto it?", "check your middleware"),
			step(
				"Suspended",
				"Does the player already have 64 yielding listener threads?",
				"do not yield in listeners, or spawn the work"
			),
			step(
				"PreListener",
				"Did events pile up before any listener was connected?",
				"connect On before the first events arrive"
			),
			step("Iter", "Did its Net.Iter queue overflow?", "drain more often or raise Max"),
			step(
				"LatestOlder",
				"Was it a Latest record older than the last one applied?",
				"expected: Latest never applies an older value"
			),
		},
	},
	{
		Title = "A server event never reaches the client",
		Start = "net.Damaged.Fire(player, ...) on the server",
		Steps = {
			step(
				"Invalid",
				'Did the value fail its schema (OnInvalid = "Drop" live)?',
				"fix the value; Studio raises the error at the Fire line"
			),
			step(
				"Resimulating",
				"Was it fired during a Server Authority resimulation?",
				"fire from non-resimulated code"
			),
			step("UseVeto", "Did a Net.Use outbound hook veto it?", "check your middleware"),
			step(
				"NotGranted",
				'Is the define Audience "Granted" and not granted to this player (never, or revoked)?',
				"Net.Server.Grant(player, name) before firing to that player"
			),
			step(
				"NotRequired",
				"Has the client never required the define module (30 s)?",
				"require the define on the client, or Lazy = true on purpose"
			),
			step(
				"Held",
				"Did its hold queue (define not yet required by the client) overflow?",
				"require the define earlier on the client"
			),
			step(
				"HoldExpired",
				"Did the hold queue expire before the client required the define?",
				"require the define on the client"
			),
			step("Rehandshake", "Was it encoded just before a re-key?", "rare and harmless"),
			step(
				"Backpressure",
				"Was the player's backlog above BacklogSoft (calls answer Busy)?",
				"send less to that player; watch Net.Server.OnBacklog"
			),
			step(
				"LowShed",
				'Was it Priority = "Low" and older than LowMaxAge at the head of the queue?',
				"expected under load; use Normal if it must arrive"
			),
			step(
				"DgramShed",
				"Was there no datagram room this flush for an unreliable record?",
				"send fewer unreliable records per frame, or use Latest"
			),
			step(
				"BcastShed",
				"Was a broadcast datagram skipped because players' budgets were in debt?",
				"lower broadcast volume"
			),
			step(
				"BacklogDesync",
				"Was the reliable queue dropped above BacklogHard?",
				"handle Net.Server.OnResyncNeeded and send less"
			),
			step(
				"StartupOverflow",
				"Did the player's startup queue overflow before their handshake?",
				"send initial state from Net.Server.OnReady instead"
			),
			step(
				"InstanceMissing",
				"Was a required Instance not replicated to the client yet (streaming)?",
				"use t.Optional or t.Handle for streamed Instances"
			),
			step("InstanceGone", "Was the Instance gone on the client?", "expected for destroyed Instances"),
			step("RefMismatch", "Did the Instance not match its binding tag?", "rare race; resend"),
			step(
				"EnumSkew",
				"Was an EnumItem unknown to the client's engine?",
				"the client is older than the server; harmless"
			),
			step(
				"PreListener",
				"Did events pile up before the client connected a listener?",
				"connect On earlier on the client"
			),
			step("LatestOlder", "Was it a Latest record older than the last one applied?", "expected for Latest"),
		},
	},
} :: { Path }

--- Lists reasons in Const.Drop that neither path mentions.
function Flowchart.Unplaced(drop: { [string]: string }): { string }
	local placed: { [string]: boolean } = {}
	for _, path in Flowchart.Paths do
		for _, item in path.Steps do
			placed[item.Reason] = true
		end
	end
	local out: { string } = {}
	for reason in drop do
		if not placed[reason] then
			table.insert(out, reason)
		end
	end
	table.sort(out)
	return out
end

--- Finds chart entries absent from the runtime drop reasons.
function Flowchart.Stale(drop: { [string]: string }): { string }
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, path in Flowchart.Paths do
		for _, item in path.Steps do
			if drop[item.Reason] == nil and not seen[item.Reason] then
				seen[item.Reason] = true
				table.insert(out, item.Reason)
			end
		end
	end
	table.sort(out)
	return out
end

-- Why.Hints contains placeholders such as {rate}. The guide shows each placeholder by
-- name.
local function untemplate(text: string): string
	return (string.gsub(text, "{([%w_]+)}", "[%1]"))
end

local function label(text: string): string
	-- Quotes become `#quot;`, so that Mermaid keeps the whole label.
	return (string.gsub(text, '"', "#quot;"))
end

export type Options = {
	Drop: { [string]: string }, -- Const.Drop
	DropField: { [string]: string }, -- Const.DropField
	Hints: { [string]: string }?, -- Debug/Why.Hints
}

export type Report = { MissingHints: { string } }

--- Returns the Markdown page and any reasons without a Why hint.
function Flowchart.Generate(options: Options): (string, Report)
	local hints = options.Hints or {}
	local missing: { string } = {}
	local missingSeen: { [string]: boolean } = {}
	local function fix(item: Step): string
		local hint = hints[item.Reason]
		if hint == nil or hint == "" then
			if not missingSeen[item.Reason] then
				missingSeen[item.Reason] = true
				table.insert(missing, item.Reason)
			end
			return item.Fallback
		end
		return untemplate(hint)
	end
	local lines: { string } = {
		"<!-- Generated by `signet docs flowchart` from Const.Drop and Net.Debug.Why's hints. Do not edit by hand. -->",
		"# My event never arrives",
		"",
		"Signet never drops an event without counting it. Every silent drop has exactly one reason from a closed",
		'list, counted in `Net.Stats().Definitions["Define.Member"].Dropped` (field below) and remembered for',
		'`Net.Debug.Why("Define.Member")`, which prints the last 32 reasons with a suggested fix. With a player as second',
		'argument it prints what that player lost, on a live server too. In Studio, `Net.Debug.Trace("Define.*")` prints',
		"every decoded event. Walk the chart for the direction that fails.",
		"",
	}
	for index, path in Flowchart.Paths do
		table.insert(lines, "## " .. path.Title)
		table.insert(lines, "")
		table.insert(lines, "```mermaid")
		table.insert(lines, "flowchart TD")
		local prefix = if index == 1 then "C" else "S"
		table.insert(lines, `  {prefix}0["{label(path.Start)}"]`)
		local previous = prefix .. "0"
		for i, item in path.Steps do
			local q = `{prefix}Q{i}`
			local edge = if i == 1 then "-->" else "-- no -->"
			table.insert(lines, `  {previous} {edge} {q}\{"{label(item.Question)}"}`)
			table.insert(lines, `  {q} -- yes --> {prefix}D{i}["{item.Reason}: {label(fix(item))}"]`)
			previous = q
		end
		table.insert(lines, `  {previous} -- no --> {prefix}OK["delivered to listeners"]`)
		table.insert(lines, "```")
		table.insert(lines, "")
	end
	table.insert(lines, "## Every drop reason")
	table.insert(lines, "")
	table.insert(lines, "| Reason | Counted in `Dropped.` | Fix |")
	table.insert(lines, "|---|---|---|")
	local reasons: { string } = {}
	for reason in options.Drop do
		table.insert(reasons, reason)
	end
	table.sort(reasons)
	for _, reason in reasons do
		local first: Step? = nil
		for _, path in Flowchart.Paths do
			for _, item in path.Steps do
				if item.Reason == reason and first == nil then
					first = item
				end
			end
		end
		local text = if first then fix(first) else untemplate(hints[reason] or "")
		table.insert(
			lines,
			`| \`{reason}\` | \`{options.DropField[reason] or "?"}\` | {(string.gsub(text, "|", "\\|"))} |`
		)
	end
	table.insert(lines, "")
	return table.concat(lines, "\n"), { MissingHints = missing }
end

return Flowchart
