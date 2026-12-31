--!nonstrict
-- Records and verifies hashes of accepted performance baselines.
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local DateTime = require("@lune/datetime")

local Ledger = {}

Ledger.PATH = "bench/gates/LEDGER.md"

-- Each check owns one baseline file.
Ledger.FILES = {
	perf = "bench/gates/budgets.json",
	wire = "bench/gates/wire.json",
	loopback = "bench/gates/loopback.json",
	native = "bench/gates/native.json",
}

local HEADER = [[
# Performance ledger

Every accepted baseline of the performance gates, newest last. [README.md](README.md) explains the gates and how a
baseline is updated. A gate's `--update --reason="..."` adds its row here. A baseline changed by
`lune run lune/check-perf -- --update` is recorded with `lune run lune/check-ledger -- --record=perf --reason="..."`.
`lune run lune/check-ledger` fails when a baseline file differs from the hash in its newest row.

| Date | Gate | Baseline file | File hash | Signet source | Lune | Reason |
|---|---|---|---|---|---|---|
]]

--- Normalises line endings to LF and returns 12 hexadecimal digits of the file's SHA-1,
--- or "missing" for an absent file.
function Ledger.FileHash(path: string): string
	if not fs.isFile(path) then
		return "missing"
	end
	local text = string.gsub(fs.readFile(path), "\r\n", "\n")
	return string.sub(serde.hash("sha1", text), 1, 12)
end

export type Row = {
	Date: string,
	Gate: string,
	File: string,
	Hash: string,
	Source: string,
	Lune: string,
	Reason: string,
}

--- Returns the ledger rows in order from oldest to newest.
function Ledger.Rows(): { Row }
	local rows: { Row } = {}
	if not fs.isFile(Ledger.PATH) then
		return rows
	end
	for line in string.gmatch(string.gsub(fs.readFile(Ledger.PATH), "\r\n", "\n") .. "\n", "([^\n]*)\n") do
		local cells = {}
		if string.sub(line, 1, 1) ~= "|" then
			continue
		end
		for cell in string.gmatch(string.sub(line, 2), "([^|]*)|") do
			table.insert(cells, (string.gsub(string.gsub(cell, "^%s+", ""), "%s+$", "")))
		end
		if #cells >= 7 and string.match(cells[1], "^%d%d%d%d%-%d%d%-%d%d$") then
			table.insert(rows, {
				Date = cells[1],
				Gate = cells[2],
				File = (string.gsub(cells[3], "`", "")),
				Hash = (string.gsub(cells[4], "`", "")),
				Source = (string.gsub(cells[5], "`", "")),
				Lune = cells[6],
				Reason = table.concat(cells, " | ", 7),
			})
		end
	end
	return rows
end

--- Returns the latest row for a baseline file, or nil if it has no entry.
function Ledger.Latest(file: string): Row?
	local found = nil
	for _, row in Ledger.Rows() do
		if row.File == file then
			found = row
		end
	end
	return found
end

--- Records the current baseline for `gate`. The reason must explain why the baseline is
--- accepted.
function Ledger.Append(gate: string, file: string, source: string, reason: string?)
	assert(
		type(reason) == "string" and #string.gsub(reason, "%s", "") >= 8,
		`{gate}: --update needs --reason="why this baseline is accepted" (8 characters or more; bench/gates/README.md)`
	)
	local clean = string.gsub(string.gsub(reason :: string, "[\r\n]+", " "), "|", "/")
	local text = if fs.isFile(Ledger.PATH) then string.gsub(fs.readFile(Ledger.PATH), "\r\n", "\n") else HEADER
	if string.sub(text, -1) ~= "\n" then
		text ..= "\n"
	end
	local row = string.format(
		"| %s | %s | `%s` | `%s` | `%s` | %s | %s |\n",
		string.sub(DateTime.now():toIsoDate(), 1, 10),
		gate,
		file,
		Ledger.FileHash(file),
		source,
		string.match(_VERSION, "[%d%.]+[%+%d]*") or _VERSION,
		clean
	)
	fs.writeFile(Ledger.PATH, text .. row)
	print(`ledger: recorded {file} for {gate} in {Ledger.PATH}`)
end

Ledger.MEMORY_NOISE = 0.002
Ledger.MEMORY_NOISE_BYTES = 64

function Ledger.MemoryLimit(baseline: number): number
	return baseline + math.max(Ledger.MEMORY_NOISE_BYTES, math.floor(baseline * Ledger.MEMORY_NOISE))
end

function Ledger.NativeLimit(baseline: number): number
	return baseline
end

-- Rows with drops tolerate clock drift in the simulated token buckets. Other rows
-- compare exactly.
Ledger.WIRE_LOSSY_NOISE = 0.03

function Ledger.WireLimit(baseline: number, lossy: boolean): number
	return if lossy then baseline * (1 + Ledger.WIRE_LOSSY_NOISE) else baseline
end

function Ledger.RequireReason(gate: string, update: boolean, reason: string?)
	if update then
		assert(
			type(reason) == "string" and #string.gsub(reason, "%s", "") >= 8,
			`{gate}: --update needs --reason="why this baseline is accepted" (8 characters or more; bench/gates/README.md)`
		)
	end
end

return Ledger
