--!nonstrict
-- Reassembles benchmark output copied from the Studio log panel. Run `lune run
-- lune/bench-unpack -- <pasted.txt> [more.txt ...] [--out=<file>]`.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local inputs, output = {}, nil
for _, a in process.args do
	local value = string.match(a, "^%-%-out=(.+)$")
	if value then
		output = value
	elseif a ~= "--" then
		table.insert(inputs, a)
	end
end
if #inputs == 0 then
	print("usage: lune run lune/bench-unpack -- <pasted.txt> [more.txt ...] [--out=<file>]")
	process.exit(2)
end

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local VALUE = {}
for i = 1, #ALPHABET do
	VALUE[string.byte(ALPHABET, i)] = i - 1
end

local function base64(text: string): buffer
	local clean = string.gsub(text, "[^%w%+/]", "")
	local out = buffer.create(#clean * 3 // 4 + 3)
	local n, acc, bits = 0, 0, 0
	for i = 1, #clean do
		acc = bit32.bor(bit32.lshift(acc, 6), VALUE[string.byte(clean, i)])
		bits += 6
		if bits >= 8 then
			bits -= 8
			buffer.writeu8(out, n, bit32.band(bit32.rshift(acc, bits), 0xFF))
			n += 1
			acc = bit32.band(acc, bit32.lshift(1, bits) - 1)
		end
	end
	local exact = buffer.create(n)
	buffer.copy(exact, 0, out, 0, n)
	return exact
end

type Page = {
	Run: string,
	Index: number,
	Count: number,
	Bytes: number?,
	Digest: string?,
	Rows: number?,
	Body: { string },
	Ended: boolean,
	Where: string,
	Log: string?,
	Problem: string?,
}

-- Keep the pages in input order.
local pages: { Page } = {}
local stray: { string } = {}
local HEADER = "SIGNETLOG1 run=" -- header prefix from Capture.Pack
for _, input in inputs do
	if not fs.isFile(input) then
		print(`no such file: {input}`)
		process.exit(2)
	end
	local text = fs.readFile(input)
	if string.find(text, "S\0I\0G\0N\0E\0T\0L\0O\0G", 1, true) then
		-- Windows PowerShell can redirect output as UTF-16. The pages are ASCII, so
		-- removing zero bytes recovers the text.
		text = string.gsub(text, "%z", "")
	end
	text = string.gsub(text, "\r\n?", "\n")
	local current: Page? = nil
	local strayRows, strayAt = 0, nil
	local function flushStray()
		if strayRows > 0 then
			table.insert(stray, `{strayRows} packed line(s) outside every page in {input} from line {strayAt}`)
		end
		strayRows, strayAt = 0, nil
	end
	local n = 0
	local function take(line: string)
		local trimmed = string.match(line, "^%s*(.-)%s*$")
		local fields = string.match(trimmed, "^SIGNETLOG1%s+(.*)$")
		if fields or trimmed == "SIGNETLOG1" then
			flushStray()
			fields = fields or ""
			local index, count = string.match(fields, "page=(%d+)/(%d+)")
			current = {
				Run = string.match(fields, "run=(%S+)") or "?",
				Index = tonumber(index) or 1,
				Count = tonumber(count) or 1,
				Bytes = tonumber(string.match(fields, "bytes=(%d+)")),
				Digest = string.match(fields, "blake3=(%x+)"),
				Rows = tonumber(string.match(fields, "rows=(%d+)")),
				Body = {},
				Ended = false,
				Where = `{input} line {n}`,
			}
			table.insert(pages, current)
		elseif string.match(trimmed, "^END SIGNETLOG1") then
			if current then
				current.Ended = true
			end
			current = nil
		elseif current then
			if trimmed ~= "" then
				table.insert(current.Body, trimmed)
			end
		elseif #trimmed >= 20 and string.match(trimmed, "^[%w%+/=]+$") then
			strayRows += 1
			strayAt = strayAt or n
		end
	end
	for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
		n += 1
		-- A missing newline between pasted pages can leave the next header mid-line.
		local from = 1
		while true do
			local at = string.find(line, HEADER, from + 1, true)
			if at == nil then
				break
			end
			take(string.sub(line, from, at - 1))
			from = at
		end
		take(if from == 1 then line else string.sub(line, from))
	end
	flushStray()
end
if #pages == 0 then
	print(
		`no SIGNETLOG1 page in {table.concat(inputs, ", ")} (plain-view pages can go to bench/tools/collect.py directly)`
	)
	process.exit(1)
end

local function check(page: Page)
	local ok, log = pcall(serde.decompress, "zstd", base64(table.concat(page.Body)))
	local copied = if page.Rows and #page.Body ~= page.Rows
		then ` ({#page.Body} of its {page.Rows} lines were copied)`
		elseif not page.Ended then " (its END line was not copied)"
		else ""
	if not ok then
		page.Problem = `does not unpack{copied}; copy it again`
	elseif page.Bytes and #log ~= page.Bytes then
		page.Problem = `unpacks to {#log} bytes, its header says {page.Bytes}{copied}; copy it again`
	elseif page.Digest and serde.hash("blake3", log) ~= page.Digest then
		page.Problem = `BLAKE3 mismatch, the copy is damaged{copied}; copy it again`
	else
		page.Log = log
	end
end

-- Keep runs in order of first appearance and the first good copy of each page within a
-- run.
local runs, byRun = {}, {}
for _, page in pages do
	check(page)
	local run = byRun[page.Run]
	if run == nil then
		run = { Id = page.Run, Count = 0, Pages = {} }
		byRun[page.Run] = run
		table.insert(runs, run)
	end
	run.Count = math.max(run.Count, page.Count)
	local copies = run.Pages[page.Index] or {}
	run.Pages[page.Index] = copies
	table.insert(copies, page)
end

local function ending(log: string): (number, { string })
	local open, reasons, seen = 0, {}, {}
	local function because(reason: string?)
		if reason and reason ~= "" and not seen[reason] then
			seen[reason] = true
			table.insert(reasons, reason)
		end
	end
	for record in string.gmatch(log, "@@BENCH [^\n]*") do
		if string.find(record, '"Type":"Run"', 1, true) then
			open += 1
		elseif string.find(record, '"Type":"Done"', 1, true) then
			open = math.max(open - 1, 0)
			because(string.match(record, '"EndedEarly":"([^"]*)"'))
		elseif string.find(record, '"Type":"EndedEarly"', 1, true) then
			because(string.match(record, '"Reason":"([^"]*)"') or "no reason given")
		end
	end
	return open, reasons
end

local logs, bad = {}, 0
for _, run in runs do
	local parts, missing = {}, {}
	local size = 0
	for i = 1, run.Count do
		local good, first = nil, nil
		for _, copy in run.Pages[i] or {} do
			first = first or copy
			if copy.Log and good == nil then
				good = copy
			end
		end
		if good then
			table.insert(parts, good.Log)
			size += #good.Log
		else
			local why = if first
				then `{first.Problem} (in {first.Where})`
				else "missing: it is in none of the files; copy it from the Log panel"
			print(`run {run.Id} page {i} of {run.Count}: {why}`)
			table.insert(missing, i)
			local last = parts[#parts]
			if last and string.sub(last, -1) ~= "\n" then
				table.insert(parts, "\n")
			end
			table.insert(
				parts,
				`==== bench-unpack: run {run.Id} page {i} of {run.Count} is {if first then "damaged" else "missing"}; `
					.. "its lines are not in this file ====\n"
			)
		end
	end
	for i in run.Pages do
		if i > run.Count or i < 1 then
			print(`run {run.Id}: a page numbered {i} of {run.Count} was ignored`)
		end
	end
	if #missing == 0 then
		print(`run {run.Id}: {run.Count} page(s), {size} bytes, every page checked`)
	else
		bad += #missing
		print(
			`run {run.Id}: page(s) {table.concat(missing, ", ")} of {run.Count} missing or damaged; the other `
				.. `{run.Count - #missing} page(s) ({size} bytes) are written`
		)
	end
	local log = table.concat(parts)
	local open, reasons = ending(log)
	if #reasons > 0 then
		print(`run {run.Id}: the run ended early: {table.concat(reasons, "; ")}`)
	end
	if open > 0 then
		print(
			`run {run.Id}: `
				.. (if open == 1 then "its log ends" else `{open} of the runs in its log end`)
				.. " without the run's Done record: a truncated run (it ended early, or this is the Log panel's log so far); "
				.. "written all the same, and collect.py reads the results it holds"
		)
	end
	table.insert(logs, log)
end
for _, note in stray do
	print(`note: {note} (a page whose SIGNETLOG1 line was not copied?)`)
end
output = output or (string.gsub(inputs[1], "%.%w+$", "") .. ".log.txt")
fs.writeFile(output, table.concat(logs, "\n"))
print(`wrote {output}; next: python bench/tools/collect.py {output}`)
if bad > 0 then
	print(`{bad} page(s) to copy again (listed above); then run this again with every file`)
	process.exit(1)
end
