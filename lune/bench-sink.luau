--!nonstrict
-- Collects benchmark logs posted by the Studio place. Run `lune run lune/bench-sink [--
-- --port=34873] [--out=bench-results/captures] [--collect]`.

local fs = require("@lune/fs")
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local stdio = require("@lune/stdio")
local datetime = require("@lune/datetime")

local PROTOCOL = "signet-bench-sink 1"
local MAX_BODY = 64 * 1024 * 1024

local port, out, collect = 34873, "bench-results/captures", false
for _, a in process.args do
	local key, value = string.match(a, "^%-%-([%w-]+)=?(.*)$")
	if key == "port" then
		port = assert(tonumber(value), "--port needs a number")
	elseif key == "out" and value ~= "" then
		out = value
	elseif key == "collect" then
		collect = true
	elseif a ~= "--" then
		error(`unknown argument {a}`)
	end
end

type RunState = { Dir: string, Sources: { [string]: { Lines: { string }, Seq: number } }, Order: { string } }
local runs: { [string]: RunState } = {}

local function safeName(s: string): string
	return (string.gsub(s, "[^%w%-_.]", "_"))
end

local function fileFor(source: string): string
	if source == "Server" then
		return "server.txt"
	end
	return `client-{safeName(string.gsub(source, "^Client%s*", ""))}.txt`
end

local function runFor(id: string): RunState
	local run = runs[id]
	if run == nil then
		local stamp = datetime.now():formatLocalTime("%Y%m%d-%H%M%S")
		local dir = `{out}/{stamp}-{string.sub(safeName(id), 1, 8)}`
		fs.writeDir(dir)
		run = { Dir = dir, Sources = {}, Order = {} }
		runs[id] = run
		print(`[sink] run {id} -> {dir}`)
	end
	return run
end

local function finish(run: RunState)
	local parts = {}
	local function add(source: string)
		local s = run.Sources[source]
		if s == nil then
			return
		end
		table.insert(parts, `==== {source} ({#s.Lines} lines) ====`)
		table.insert(parts, table.concat(s.Lines, "\n"))
	end
	add("Server")
	for _, source in run.Order do
		if source ~= "Server" then
			add(source)
		end
	end
	local all = `{run.Dir}/all.txt`
	fs.writeFile(all, table.concat(parts, "\n") .. "\n")
	print(`[sink] run complete: {all}`)
	if collect then
		local result = process.exec("python", { "bench/tools/collect.py", all, "--tables", `--out={run.Dir}` })
		print(result.stdout .. result.stderr)
	else
		print(`[sink] next: python bench/tools/collect.py {all} --out={run.Dir}`)
	end
end

local function handle(request)
	if request.path == "/signet-bench/ping" then
		return { status = 200, body = PROTOCOL }
	end
	if request.path ~= "/signet-bench/log" or request.method ~= "POST" then
		return { status = 404, body = "not found" }
	end
	if #request.body > MAX_BODY then
		return { status = 413, body = "too large" }
	end
	local ok, msg = pcall(serde.decode, "json", request.body)
	if not ok or type(msg) ~= "table" or type(msg.Run) ~= "string" or type(msg.Source) ~= "string" then
		return { status = 400, body = "bad message" }
	end
	local run = runFor(msg.Run)
	local source = run.Sources[msg.Source]
	if source == nil then
		source = { Lines = {}, Seq = 0 }
		run.Sources[msg.Source] = source
		table.insert(run.Order, msg.Source)
	end
	local seq = tonumber(msg.Seq) or (source.Seq + 1)
	if seq <= source.Seq then
		return { status = 200, body = "duplicate" }
	end
	if seq > source.Seq + 1 then
		table.insert(source.Lines, `==== [sink] {seq - source.Seq - 1} batch(es) missing before batch {seq} ====`)
	end
	source.Seq = seq
	for _, line in (if type(msg.Lines) == "table" then msg.Lines else {}) do
		if type(line) == "string" then
			table.insert(source.Lines, line)
		end
	end
	fs.writeFile(`{run.Dir}/{fileFor(msg.Source)}`, table.concat(source.Lines, "\n") .. "\n")
	stdio.write(`[sink] {msg.Source}: {#source.Lines} lines\r`)
	if msg.Final == true and msg.Source == "Server" then
		print("")
		finish(run)
	end
	return { status = 200, body = `ok {run.Dir}` }
end

net.serve(port, { address = "http://127.0.0.1", handleRequest = handle })
print(`[sink] listening on http://127.0.0.1:{port} (Ctrl+C to stop); captures go to {out}/`)
print("[sink] the bench place needs HttpService.HttpEnabled (bench.project.json sets it)")
