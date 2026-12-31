--!nonstrict
-- Checks each performance baseline against the hash in its latest ledger entry. Run
-- `lune run lune/check-ledger [-- --record=perf --reason="..."]`.
local process = require("@lune/process")
local PerfSuite = require("./lib/PerfSuite")
local Ledger = require("./lib/Ledger")
local args = require("./lib/Args")()

local record: string? = nil
local reason: string? = nil
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == "record" then
		record = value
	elseif key == "reason" then
		reason = value
	else
		error(`unknown argument {arg} (use --record=<gate> --reason="...")`)
	end
end

if record ~= nil then
	local file = Ledger.FILES[record]
	assert(file, `--record: unknown gate {record} (perf, wire, loopback, native)`)
	Ledger.Append(record, file, PerfSuite.TreeHash("."), reason)
end

local failures = {}
local gates = {}
for gate in Ledger.FILES do
	table.insert(gates, gate)
end
table.sort(gates)
print(`check-ledger: {Ledger.PATH}`)
for _, gate in gates do
	local file = Ledger.FILES[gate]
	local now = Ledger.FileHash(file)
	local row = Ledger.Latest(file)
	local status = "ok"
	if row == nil then
		status = "FAIL: not in the ledger"
		table.insert(failures, `{file} ({gate}) has no ledger row: record it with --record={gate} --reason="..."`)
	elseif row.Hash ~= now then
		status = `FAIL: changed since the {row.Date} row`
		table.insert(
			failures,
			`{file} ({gate}) is {now}, its newest ledger row ({row.Date}) says {row.Hash}: a baseline changed without a`
				.. ` recorded reason (lune run lune/check-ledger -- --record={gate} --reason="...")`
		)
	end
	print(string.format("  %-9s %-28s %-14s %s", gate, file, now, status))
end
if #failures > 0 then
	for _, failure in failures do
		print("  " .. failure)
	end
	print('check-ledger: FAIL (bench/gates/README.md, "Update a baseline")')
	process.exit(1)
end
print(`check-ledger: PASS ({#Ledger.Rows()} rows)`)
