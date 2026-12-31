--!strict
-- Runs a fresh loopback simulation for each client-to-server member.

local Fuzz = {}

local FUZZED: { [string]: boolean } = { ToServer = true, Duplex = true, Call = true }
-- A t.Player field must be able to name someone besides the sender.
local PLAYERS = 2
local DEFAULT_SEED = 1 -- SignetTest's default for the simulation and its values

export type Input = {
	SignetTest: any, -- game's SignetTest paired with Net
	Net: any, -- Signet package used by the bundles
	Bundles: { any }, -- Net.Define results
	-- Names of members, defines or namespaces. Without them every member runs.
	Paths: { string }?,
	Cases: number?,
	Seed: number?,
	Setup: ((sim: any) -> any)?,
}

export type Entry = {
	Path: string, -- full member name
	Kind: string,
	Report: any?, -- SignetTest's FuzzReport
	Skipped: string?, -- why it did not run
	Error: string?, -- error raised by SignetTest.Fuzz
}

export type Outcome = {
	Entries: { Entry },
	Failed: boolean,
	Seed: number,
	Defines: { string }, -- defines in registration order
	-- The --paths entries that matched nothing. With any of them the run does not
	-- start.
	Unmatched: { string },
}

type Target = { Path: string, Member: any }

-- Returns targets by full name and any --paths entries that match no member.
local function targetsOf(records: { any }, paths: { string }?): ({ Target }, { string })
	local targets: { Target } = {}
	for _, record in records do
		for _, member in record.Members do
			if FUZZED[member.Kind] then
				table.insert(targets, { Path = `{record.Name}.{member.Path}`, Member = member })
			end
		end
	end
	table.sort(targets, function(a: Target, b: Target): boolean
		return a.Path < b.Path
	end)
	if paths == nil then
		return targets, {}
	end
	local kept: { Target } = {}
	local used: { [string]: boolean } = {}
	for _, target in targets do
		for _, path in paths do
			if target.Path == path or string.sub(target.Path, 1, #path + 1) == path .. "." then
				used[path] = true
				table.insert(kept, target)
				break
			end
		end
	end
	local unmatched: { string } = {}
	for _, path in paths do
		if not used[path] then
			table.insert(unmatched, path)
		end
	end
	return kept, unmatched
end

local function carriesNone(member: any): boolean
	if member.Tuple then
		return false
	end
	local node = if member.Kind == "Call" then member.RequestSchema else member.Schema
	return node ~= nil and node.Kind == "None"
end

-- Runs one member in its own simulation and returns its report entry.
local function runOne(input: Input, target: Target, seed: number): Entry
	local member = target.Member
	local entry: Entry = { Path = target.Path, Kind = member.Kind }
	if carriesNone(member) then
		entry.Skipped = "it carries t.None, no value to vary"
		return entry
	end
	local rest = table.clone(input.Bundles)
	local first = table.remove(rest, 1)
	local sim = input.SignetTest.Loopback(first, { Players = PLAYERS, Seed = seed, Defines = rest })
	local ok, err = pcall(function()
		local shared: any = nil
		if input.Setup then
			local okSetup, value = pcall(input.Setup, sim)
			if not okSetup then
				error(`Signet: the --setup function raised: {value}`, 0)
			elseif value ~= nil and type(value) ~= "table" then
				local got = typeof(value)
				error(
					`Signet: the --setup function must return nil or a table of SignetTest.Fuzz options, got {got}`,
					0
				)
			end
			shared = value
		end
		-- A bare path in the first define can hide a full name. Check which member the
		-- full name resolves to before using it.
		local path = if sim._Member(target.Path) == member then target.Path else member.Path
		local runtime = input.Net._Internal.Runtime
		if member.Kind == "Call" and runtime.Member(sim._ServerRuntime, member).Handler == nil then
			entry.Skipped = "no handler (install one in the --setup module)"
			return
		end
		local options: any = if shared then table.clone(shared) else {}
		options.Cases = input.Cases or options.Cases
		options.Seed = seed -- one seed for simulation and replay
		options.Raise = false
		local okRun, report = pcall(input.SignetTest.Fuzz, sim, path, options)
		if okRun then
			entry.Report = report
		else
			entry.Error = tostring(report)
		end
	end)
	pcall(sim.Destroy)
	if not ok then
		error(err, 0)
	end
	return entry
end

--- Runs every chosen member in a fresh simulation. Setup errors reach the caller.
function Fuzz.Run(input: Input): Outcome
	local internal = input.Net._Internal
	local records: { any } = {}
	local defines: { string } = {}
	for _, bundle in input.Bundles do
		local record = internal.BundleRecord(bundle)
		table.insert(records, record)
		table.insert(defines, record.Name)
	end
	local seed = input.Seed or DEFAULT_SEED
	local targets, unmatched = targetsOf(records, input.Paths)
	local outcome: Outcome = { Entries = {}, Failed = false, Seed = seed, Defines = defines, Unmatched = unmatched }
	if #unmatched > 0 then
		return outcome
	end
	for _, target in targets do
		local entry = runOne(input, target, seed)
		if entry.Error ~= nil or (entry.Report ~= nil and entry.Report.Failure ~= nil) then
			outcome.Failed = true
		end
		table.insert(outcome.Entries, entry)
	end
	return outcome
end

--- Lists each member with a replay spec below any failure and ends with a summary.
function Fuzz.Format(outcome: Outcome): { string }
	local lines: { string } = {}
	local failed, skipped = 0, 0
	for _, entry in outcome.Entries do
		local head = `Signet: fuzz {entry.Path} ({entry.Kind})`
		local report = entry.Report
		if entry.Skipped ~= nil then
			skipped += 1
			table.insert(lines, `{head}: skipped, {entry.Skipped}.`)
		elseif entry.Error ~= nil or report == nil then
			failed += 1
			table.insert(lines, `{head}: ERROR {entry.Error or "no report"}`)
		else
			local counts = `{report.Cases} case(s), {report.Accepted} accepted, {report.Refused} refused`
			local failure = report.Failure
			if failure == nil then
				local note = if report.Accepted == 0 and report.Refused > 0
					then " (Signet refused every case: a guard, a rate limit or the define's audience)"
					else ""
				table.insert(lines, `{head}: {counts}{note}.`)
			else
				failed += 1
				local kind = if failure.Cause then `{failure.Kind}, {failure.Cause}` else failure.Kind
				table.insert(lines, `{head}: FAILED on case {failure.Case} ({kind}): {failure.Message}`)
				if string.find(tostring(failure.Message), "attempt to index vector with", 1, true) then
					table.insert(
						lines,
						"  the CLI's world is not Roblox: a Vector3 there has .X, .Y and .Z and no .Magnitude, .Unit, :Dot or"
							.. " :Lerp, so this may pass in a game (compute from the components, or give --setup a handler)"
					)
				end
				if not failure.Reproduced then
					table.insert(
						lines,
						"  it did not fail again on its own: it depends on earlier cases (return a Reset from the --setup function)"
					)
				end
				if failure.Spec ~= nil then
					local others = table.clone(outcome.Defines)
					local first = table.remove(others, 1)
					local extra = if #others > 0 then `, Defines = \{ {table.concat(others, ", ")} \}` else ""
					table.insert(
						lines,
						`  a spec that replays it, in the command's sim (SignetTest.Loopback({first}, \{ Players = {PLAYERS}, Seed = {outcome.Seed}{extra} \}) and the --setup function run on it):`
					)
					for line in string.gmatch(failure.Spec, "[^\n]+") do
						table.insert(lines, "    " .. line)
					end
				end
			end
		end
	end
	table.insert(
		lines,
		`Signet: fuzz {if failed > 0 then "FAILED" else "passed"}: {#outcome.Entries} member(s), {failed} failed, {skipped} skipped (seed {outcome.Seed}).`
	)
	return lines
end

return Fuzz
