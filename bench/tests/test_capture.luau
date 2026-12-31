-- Checks capture retention, streaming and the client log panel with simulated Output.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")

local Tools = require("../../lune/lib/Tools")

local CAPTURE = process.args[1] or "bench/src/Shared/Capture.luau"

local handlers = {}
local MessageOut = {
	Connect = function(_self, fn)
		table.insert(handlers, fn)
		return { Disconnect = function() end }
	end,
}
local Enum = {
	MessageType = { MessageOutput = "Output", MessageInfo = "Info", MessageWarning = "Warning", MessageError = "Error" },
	HttpContentType = { ApplicationJson = "json" },
	CompressionAlgorithm = { Zstd = "Zstd" },
	HashAlgorithm = { Blake3 = "Blake3" },
}

local function checkUtf8(value: any)
	if type(value) == "string" then
		assert(utf8.len(value) ~= nil, "Can't convert to JSON")
	elseif type(value) == "table" then
		for k, v in value do
			checkUtf8(k)
			checkUtf8(v)
		end
	end
end

local posts = {}
local refusals = 0 -- posts to refuse at the request limit
local HttpService = {
	JSONEncode = function(_self, value)
		checkUtf8(value)
		return serde.encode("json", value)
	end,
	GetAsync = function()
		return "signet-bench-sink 1"
	end,
	PostAsync = function(_self, _url, body)
		if refusals > 0 then
			refusals -= 1
			error("Number of requests exceeded limit")
		end
		table.insert(posts, serde.decode("json", body))
		return "ok captures/run"
	end,
}

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64VALUE = {}
for i = 1, #B64 do
	B64VALUE[string.byte(B64, i)] = i - 1
end
local function b64encode(s: string): string
	local out = table.create((#s + 2) // 3)
	for i = 1, #s, 3 do
		local a, b, c = string.byte(s, i, i + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		local d1, d2, d3, d4 = n // 262144 % 64, n // 4096 % 64, n // 64 % 64, n % 64
		out[#out + 1] = string.sub(B64, d1 + 1, d1 + 1)
			.. string.sub(B64, d2 + 1, d2 + 1)
			.. (if b then string.sub(B64, d3 + 1, d3 + 1) else "=")
			.. (if c then string.sub(B64, d4 + 1, d4 + 1) else "=")
	end
	return table.concat(out)
end
local function b64decode(s: string): string
	local clean = string.gsub(s, "[^%w%+/]", "")
	local out, acc, bits = {}, 0, 0
	for i = 1, #clean do
		acc = acc * 64 + B64VALUE[string.byte(clean, i)]
		bits += 6
		if bits >= 8 then
			bits -= 8
			local byte = acc // 2 ^ bits
			out[#out + 1] = string.char(byte)
			acc -= byte * 2 ^ bits
		end
	end
	return table.concat(out)
end
local levels = {}
local EncodingService = {
	CompressBuffer = function(_self, input: buffer, _algorithm, level: number?)
		table.insert(levels, level or "default")
		return buffer.fromstring(serde.compress("zstd", buffer.tostring(input), level))
	end,
	DecompressBuffer = function(_self, input: buffer, _algorithm)
		return buffer.fromstring(serde.decompress("zstd", buffer.tostring(input)))
	end,
	Base64Encode = function(_self, input: buffer)
		return buffer.fromstring(b64encode(buffer.tostring(input)))
	end,
	Base64Decode = function(_self, input: buffer)
		return buffer.fromstring(b64decode(buffer.tostring(input)))
	end,
	ComputeBufferHash = function(_self, input: buffer, _algorithm)
		local digest = serde.hash("blake3", buffer.tostring(input))
		local raw = buffer.create(#digest // 2)
		for i = 0, buffer.len(raw) - 1 do
			buffer.writeu8(raw, i, tonumber(string.sub(digest, 2 * i + 1, 2 * i + 2), 16) :: number)
		end
		return raw
	end,
}
local services = {
	HttpService = HttpService,
	EncodingService = EncodingService,
	LogService = {
		MessageOut = MessageOut,
		GetLogHistory = function()
			return {}
		end,
	},
	RunService = {
		IsServer = function()
			return true
		end,
	},
}
local stamp = {
	FormatUniversalTime = function()
		return "00:00:00.000"
	end,
	FormatLocalTime = function()
		return "01:00:00.000"
	end,
}
local clock = 0
local virtualWait = nil
-- selene: allow(global_usage) -- standalone benchmark-module loader, as bench/tests/test_security.luau
local env = setmetatable({
	game = {
		GetService = function(_self, name)
			return services[name] or {}
		end,
	},
	Enum = Enum,
	task = setmetatable({
		wait = function(seconds: number?): number
			if virtualWait then
				return virtualWait(seconds)
			end
			return task.wait(seconds)
		end,
	}, { __index = task }),
	os = setmetatable({
		clock = function()
			return clock
		end,
	}, { __index = os }),
	DateTime = {
		now = function()
			return stamp
		end,
		fromUnixTimestampMillis = function()
			return stamp
		end,
	},
}, { __index = _G })
local Capture = luau.load(fs.readFile(CAPTURE), { environment = env })()
Capture.Start({ "^%[Roblox%]" })
assert(#handlers == 1, "Start connects the Output")

local tests, failures = 0, {}
local function is(a: any, b: any, what: string)
	tests += 1
	if a ~= b then
		table.insert(failures, `{what}: {a} ~= {b}`)
	end
end
local function section(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if not ok then
		tests += 1
		table.insert(failures, `{name}: raised {err}`)
	end
end
local function out(text: string, kind: string)
	for _, fn in handlers do
		fn(text, kind)
	end
end
local function errorWithStack(text: string, line: number, lib: string?)
	out(text, Enum.MessageType.MessageError)
	out("Stack Begin", Enum.MessageType.MessageInfo)
	out(`Script 'ReplicatedStorage.{lib or "Lib"}.Server', Line {line}`, Enum.MessageType.MessageInfo)
	out(`Script 'ReplicatedStorage.{lib or "Lib"}.Loop', Line 12`, Enum.MessageType.MessageInfo)
	out("Stack End", Enum.MessageType.MessageInfo)
end
local STREAM = "ReplicatedStorage.Lib.Server:315: attempt to get length of a nil value"
local lines

section("tracebacks", function()
	-- A repeated traceback should collapse to one line even when it arrives every
	-- frame.
	for _ = 1, 240 do
		errorWithStack(STREAM, 315)
	end
	out("[Bench] Lib / Scenario: done", Enum.MessageType.MessageOutput)
	lines = Capture.Since(0)
	is(#lines, 2, "the repeated error and the next line")
	is(
		lines[1],
		`00:00:00.000  {STREAM}  [stack: Script 'ReplicatedStorage.Lib.Server', Line 315 < Script 'ReplicatedStorage.Lib.Loop', Line 12] (x240)  -  Server - error`,
		"frames folded into the error's line, the repeats counted"
	)
	is(lines[2], "00:00:00.000  [Bench] Lib / Scenario: done  -  Server", "the next line in order")

	-- An error without a traceback must keep its place before the next line.
	local from = Capture.Count()
	out("an error without a stack", Enum.MessageType.MessageError)
	out("a print", Enum.MessageType.MessageOutput)
	lines = Capture.Since(from)
	is(#lines, 2, "two lines")
	is(lines[1], "00:00:00.000  an error without a stack  -  Server - error", "the error first")
	is(lines[2], "00:00:00.000  a print  -  Server", "then the print")

	-- Taking the lines must also release any pending error.
	from = Capture.Count()
	out("the last error", Enum.MessageType.MessageError)
	lines = Capture.Since(from)
	is(#lines, 1, "the held error is taken")
	is(lines[1], "00:00:00.000  the last error  -  Server - error", "as it was")

	-- Traceback lines without an error remain plain text.
	from = Capture.Count()
	out("Stack Begin", Enum.MessageType.MessageInfo)
	out("Stack End", Enum.MessageType.MessageInfo)
	is(#Capture.Since(from), 2, "plain lines")
end)

section("utf8", function()
	local from = Capture.Count()
	out("Lib: bad packet \255\254 from client", Enum.MessageType.MessageError)
	out("utf8 é stays", Enum.MessageType.MessageOutput)
	lines = Capture.Since(from)
	is(lines[1], "00:00:00.000  Lib: bad packet \\xFF\\xFE from client  -  Server - error", "invalid bytes escaped")
	is(lines[2], "00:00:00.000  utf8 é stays  -  Server", "valid UTF-8 unchanged")
	is(utf8.len(table.concat(Capture.Since(0), "\n")) ~= nil, true, "the whole capture is UTF-8")

	from = Capture.Count()
	out("[Roblox] a CoreScript warning", Enum.MessageType.MessageWarning)
	is(#Capture.Since(from), 0, "ignored")
end)

section("alternating flood", function()
	local from = Capture.Count()
	out("[Bench] Red / X3: start", Enum.MessageType.MessageOutput)
	for frame = 1, 300 do
		errorWithStack("Max lua stack size reached", 39, "BridgeNet2")
		errorWithStack("Max lua stack size reached", 80, "Red")
		if frame % 100 == 0 then
			out("Unreliable Event dropped as its payload is too large.", Enum.MessageType.MessageWarning)
		end
	end
	out("[Bench] Red / X3: done", Enum.MessageType.MessageOutput)
	lines = Capture.Since(from)
	is(#lines, 5, "start, the two errors, the warning, done")
	is(
		lines[2],
		"00:00:00.000  Max lua stack size reached  [stack: Script 'ReplicatedStorage.BridgeNet2.Server', Line 39 < "
			.. "Script 'ReplicatedStorage.BridgeNet2.Loop', Line 12] (x300)  -  Server - error",
		"the first library's error, counted"
	)
	is(
		lines[3],
		"00:00:00.000  Max lua stack size reached  [stack: Script 'ReplicatedStorage.Red.Server', Line 80 < "
			.. "Script 'ReplicatedStorage.Red.Loop', Line 12] (x300)  -  Server - error",
		"the second library's error, counted"
	)
	is(
		lines[4],
		"00:00:00.000  Unreliable Event dropped as its payload is too large. (x3)  -  Server - warn",
		"a third line in between"
	)
	is(lines[5], "00:00:00.000  [Bench] Red / X3: done  -  Server", "the pair line after them")

	-- Cycling through RECENT lines collapses repeats. One more distinct line prevents
	-- it.
	local function cycle(n: number, rounds: number): { string }
		local start = Capture.Count()
		for _ = 1, rounds do
			for i = 1, n do
				out(`cycling line {i}`, Enum.MessageType.MessageOutput)
			end
		end
		out("[Bench] next", Enum.MessageType.MessageOutput)
		return Capture.Since(start)
	end
	lines = cycle(Capture.RECENT, 3)
	is(#lines, Capture.RECENT + 1, "RECENT lines in turn: one line each")
	is(lines[1], "00:00:00.000  cycling line 1 (x3)  -  Server", "with its count")
	is(#cycle(Capture.RECENT + 1, 2), 2 * (Capture.RECENT + 1) + 1, "one more line in turn: nothing collapses")

	-- Severity distinguishes two lines with identical text.
	local start = Capture.Count()
	out("same text", Enum.MessageType.MessageWarning)
	out("same text", Enum.MessageType.MessageError)
	out("same text", Enum.MessageType.MessageWarning)
	lines = Capture.Since(start)
	is(#lines, 2, "kind matters")
	is(lines[1], "00:00:00.000  same text (x2)  -  Server - warn", "the warning counted")

	-- A sustained flood keeps one line per minute as each group expires.
	start = Capture.Count()
	out("a flood", Enum.MessageType.MessageOutput)
	out("a flood", Enum.MessageType.MessageOutput)
	clock += Capture.GROUP_SECONDS
	out("a flood", Enum.MessageType.MessageOutput)
	lines = Capture.Since(start)
	is(#lines, 2, "a new line after GROUP_SECONDS")
	is(lines[1], "00:00:00.000  a flood (x2)  -  Server", "the first minute's count")

	start = Capture.Count()
	out("flood a", Enum.MessageType.MessageOutput)
	out("[Bench] a pair line", Enum.MessageType.MessageOutput)
	out("flood a", Enum.MessageType.MessageOutput)
	out("[Bench] a pair line", Enum.MessageType.MessageOutput)
	out("[Bench] a pair line", Enum.MessageType.MessageOutput)
	lines = Capture.Since(start)
	is(#lines, 4, "flood a, pair, flood a, pair (x2)")
	is(lines[4], "00:00:00.000  [Bench] a pair line (x2)  -  Server", "a harness line repeats back to back")
end)

-- Preserve @@BENCH records byte for byte and keep harness lines and summary tables
-- whole. Fold and shorten other messages to about LINE_CHARS characters.
section("records and long lines", function()
	local record = '@@BENCH {"Type":"Result","Lib":"A","Pad":"' .. string.rep("x", 17000) .. '"}'
	local from = Capture.Count()
	out("flood b", Enum.MessageType.MessageOutput)
	out(record, Enum.MessageType.MessageOutput)
	out(record, Enum.MessageType.MessageOutput)
	out("flood b", Enum.MessageType.MessageOutput)
	lines = Capture.Since(from)
	is(#lines, 4, "identical records both kept; no repeat counted across them")
	is(lines[2], `00:00:00.000  {record}  -  Server`, "a 17 KB record byte for byte")
	is(lines[3], lines[2], "the second copy too")

	from = Capture.Count()
	local long = "Lib.Server:12: bad value\n" .. string.rep("y", 600) .. "\n  stack line\n"
	out(long, Enum.MessageType.MessageError)
	out("x" .. string.rep("z", 398) .. "é tail", Enum.MessageType.MessageOutput)
	local bench = "[Bench] " .. string.rep("w", 700) .. "\nsecond line"
	out(bench, Enum.MessageType.MessageOutput)
	local tableText = "\n== S1 EntitiesMoving20: title (sorted by TrafficKBps) ==\nLibrary  Round\n-------- -----\n"
		.. string.rep("A        1    \n", 40)
	out(tableText, Enum.MessageType.MessageOutput)
	lines = Capture.Since(from)
	local first = string.sub(lines[1], 15)
	is(string.find(first, "\n", 1, true), nil, "a multi-line message folds to one line")
	is(string.sub(first, 1, 30), "Lib.Server:12: bad value | yyy", "its line breaks read ' | '")
	is(string.sub(first, -25), " [...]  -  Server - error", "cut, the cut marked")
	is(utf8.len(first), Capture.LINE_CHARS + #" [...]  -  Server - error", "LINE_CHARS characters of text")
	is(utf8.len(lines[2]) ~= nil, true, "a cut keeps whole UTF-8 characters")
	is(lines[2], `00:00:00.000  x{string.rep("z", 398)}é [...]  -  Server`, "cut after LINE_CHARS characters")
	is(lines[3], `00:00:00.000  {bench}  -  Server`, "a harness line is kept whole")
	is(lines[4], `00:00:00.000  {tableText}  -  Server`, "a summary table is kept whole")
end)

section("sink", function()
	assert(Capture.SinkStart("http://127.0.0.1:34873", "run"), "the stub sink answers")
	Capture.SinkPost("Server", Capture.Since(0), false)
	Capture.SinkPost("Client a", { "00:00:00.000  raw \200 bytes  -  Client" }, true)
	is(Capture.SinkActive(), true, "the sink stays in use")
	is(#posts, 2, "both posts sent")
	is(posts[2].Lines[1], "00:00:00.000  raw \\xC8 bytes  -  Client", "a refused chunk goes escaped")
	is(posts[2].Final, true, "the final flag kept")

	local long = {}
	for i = 1, 5000 do
		long[i] = `00:00:00.000  {string.rep("x", 400)} {i}  -  Client`
	end
	local before = #posts
	Capture.SinkPost("Client b", long, false)
	is(#posts - before, 3, "about 2 MB in three posts")

	-- Retry a refused post without delaying the test and keep the sink active.
	Capture.SINK_RETRY = { 0, 0 }
	refusals = 2
	before = #posts
	Capture.SinkPost("Server", { "00:00:00.000  after a refusal  -  Server" }, false)
	is(#posts - before, 1, "posted on the third try")
	is(Capture.SinkActive(), true, "still in use")
	refusals = 3
	Capture.SinkPost("Server", { "00:00:00.000  refused every time  -  Server" }, false)
	is(Capture.SinkActive(), false, "every try refused: the sink is given up")
end)

-- Random hex compresses about two to one. Generate enough to fill several pages.
local seed = 12345
local function random(): number
	seed = seed * 48271 % 2147483647
	return seed
end
local logLines = {}
for i = 1, 6000 do
	local row = table.create(13)
	for j = 1, 13 do
		row[j] = string.format("%08x", random())
	end
	logLines[i] = `00:00:00.000  line {i} {table.concat(row)}  -  Server`
end
local bigLog = table.concat(logLines, "\n") .. "\n"
local pack, pages, pieces = nil, {}, {}

section("pack", function()
	table.clear(levels)
	pack = Capture.Pack(bigLog, "run-1")
	assert(pack, "Pack works with the stub EncodingService")
	is(#levels > 0, true, "Pack compresses")
	local other = 0
	for _, level in levels do
		if level ~= Capture.PACK_LEVEL then
			other += 1
		end
	end
	is(other, 0, `every compression at PACK_LEVEL ({Capture.PACK_LEVEL})`)
	is(Capture.PACK_LEVEL <= 12, true, "a level that does not stall the server on a long log")
	table.clear(levels)
	Capture.Pack("a short log\n", "run-2")
	is(levels[1], Capture.PACK_LEVEL, "a short log too")

	pages = Capture.PackPages(pack :: string)
	is(#pages >= 3, true, `the log packs to several pages ({#pages})`)
	local longest, joined = 0, {}
	for i, page in pages do
		longest = math.max(longest, #page)
		is(
			string.match(page, "^SIGNETLOG1 run=run%-1 page=(%d+/%d+) bytes=%d+ blake3=%x+ rows=%d+\n"),
			`{i}/{#pages}`,
			`page {i}: its header line`
		)
		-- A trailing newline keeps the next pasted page on its own line.
		is(string.match(page, "\nEND SIGNETLOG1 page=(%d+/%d+)\n$"), `{i}/{#pages}`, `page {i}: its end line`)
		local alone = Capture.Unpack(page)
		is(alone ~= nil, true, `page {i} unpacks on its own`)
		pieces[i] = alone or ""
		table.insert(joined, pieces[i])
		is(string.sub(pieces[i], -1), "\n", `page {i} ends at a line break`)
	end
	is(longest <= Capture.PAGE_CHARS, true, `every page within PAGE_CHARS ({longest})`)
	is(table.concat(pages) == pack .. "\n", true, "the pages, pasted back to back, are the pack")
	is(table.concat(joined) == bigLog, true, "the pages, joined, are the log")
	is(Capture.Unpack(pack :: string) == bigLog, true, "Unpack of the whole pack is the log")
	is(Capture.Unpack(Capture.Pack("", "run-3") :: string), "", "an empty log packs to one page")
end)

-- Stub Instances let the test exercise the Log panel outside Studio.
local function stub(): any
	return setmetatable({}, {
		__index = function(t, k)
			local s = stub()
			rawset(t, k, s)
			return s
		end,
		__call = function()
			return stub()
		end,
	})
end
local function loadLogPanel(): any
	-- selene: allow(global_usage) -- the same loader, for the client panel
	local panelEnv = setmetatable({
		game = {
			GetService = function()
				return stub()
			end,
		},
		Enum = stub(),
		Instance = stub(),
		UDim2 = stub(),
		UDim = stub(),
		Color3 = stub(),
		Vector2 = stub(),
		require = function()
			return Capture
		end,
	}, { __index = _G })
	return luau.load(fs.readFile("bench/src/Client/Runner/LogPanel.luau"), { environment = panelEnv })()
end

-- The help must give the page count and explain how to copy every page in order into
-- one file.
section("log panel", function()
	local LogPanel = loadLogPanel()
	local panel = LogPanel.new()
	panel:Show(pack, nil, "123 KB of Output")
	is(panel.PageLabel.Text, `Page 1 of {#pages}`, "the compact view shows the pack's pages")
	is(panel.Box.Text, pages[1], "page 1 is the pack's first page")
	local help = panel.Help.Text
	is(string.find(help, `{#pages} pages`, 1, true) ~= nil, true, `the help says how many pages: {help}`)
	is(string.find(help, "copy every page, in order, into one file", 1, true) ~= nil, true, "and to copy every page")
	is(string.find(help, "lune run lune/bench-unpack", 1, true) ~= nil, true, "and how to unpack them")
	panel:ShowPage(#pages)
	is(panel.Box.Text, pages[#pages], "the last page")
	panel:SetCompact(false)
	is(string.find(panel.Help.Text, "copy every page, in order, into one file", 1, true) ~= nil, true, "plain too")
end)

-- Check separate files, combined pages and incomplete or damaged copies.
section("bench-unpack", function()
	local dir = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-capture-{os.time()}-{math.random(1e6)}`
	fs.writeDir(dir)
	local lune = Tools.Path("lune")
	local function unpack(files: { string }): (number, string, string?)
		local argv = { "run", "lune/bench-unpack", "--" }
		for _, f in files do
			table.insert(argv, `{dir}/{f}`)
		end
		table.insert(argv, `--out={dir}/out.txt`)
		local result = process.exec(lune, argv)
		local text = if fs.isFile(`{dir}/out.txt`) then fs.readFile(`{dir}/out.txt`) else nil
		pcall(fs.removeFile, `{dir}/out.txt`)
		return result.code, result.stdout .. result.stderr, text
	end
	local function write(name: string, text: string)
		fs.writeFile(`{dir}/{name}`, text)
	end
	local ok, err = pcall(function()
		-- Model a Windows paste with CRLF and a trailing space per page file.
		for i, page in pages do
			write(`p{i}.txt`, (string.gsub(page, "\n", " \r\n")))
		end
		local names = {}
		for i in pages do
			names[i] = `p{i}.txt`
		end
		local code, said, text = unpack(names)
		is(code, 0, `one file per page: exit 0 ({said})`)
		is(text == bigLog, true, "one file per page: the log")
		-- Mix shuffled pages with unrelated text in one file.
		local shuffled = { "copied from the panel" }
		for i = #pages, 1, -1 do
			table.insert(shuffled, pages[i])
			table.insert(shuffled, if i % 2 == 0 then "" else "some note")
		end
		write("all.txt", table.concat(shuffled, "\n"))
		code, said, text = unpack({ "all.txt" })
		is(code, 0, `one file: exit 0 ({said})`)
		is(text == bigLog, true, "one file: the pages joined in page order")
		-- Paste consecutive pages directly together as the panel instructs.
		write("pasted.txt", table.concat(pages))
		code, said, text = unpack({ "pasted.txt" })
		is(code, 0, `pasted back to back: exit 0 ({said})`)
		is(text == bigLog, true, "pasted back to back: the log")
		local glued = {}
		for i, page in pages do
			glued[i] = string.gsub(page, "\n$", "")
		end
		write("glued.txt", table.concat(glued))
		code, said, text = unpack({ "glued.txt" })
		is(code, 0, `each page on the END line of the one before: exit 0 ({said})`)
		is(text == bigLog, true, "each page on the END line of the one before: the log")
		is(string.find(said, "outside every page", 1, true), nil, "no rows left outside a page")
		-- Windows PowerShell redirection can save UTF-16.
		write("utf16.txt", "\xFF\xFE" .. string.gsub(table.concat(pages), ".", "%0\0"))
		code, said, text = unpack({ "utf16.txt" })
		is(code, 0, `UTF-16: exit 0 ({said})`)
		is(text == bigLog, true, "UTF-16: the log")
		for name, fmt in { le = "%0\0", be = "\0%0" } do
			write(name .. ".txt", (string.gsub(table.concat(pages), ".", fmt)))
			code, said, text = unpack({ name .. ".txt" })
			is(text == bigLog, true, "unmarked UTF-16 " .. name)
		end
		-- Name missing page two and mark its position while keeping the other pages.
		local without2 = table.clone(names)
		table.remove(without2, 2)
		code, said, text = unpack(without2)
		is(code, 1, "a missing page: exit 1")
		is(string.find(said, `page 2 of {#pages}: missing`, 1, true) ~= nil, true, `the missing page named ({said})`)
		local expect = pieces[1]
			.. `==== bench-unpack: run run-1 page 2 of {#pages} is missing; its lines are not in this file ====\n`
			.. table.concat(pieces, "", 3)
		is(text == expect, true, "the other pages written, the gap marked")
		-- Report a truncated second page as damaged. A complete copy in another file
		-- repairs it.
		local cutPage = string.gsub(pages[2], "\n[%w%+/=]+\n[%w%+/=]+\nEND SIGNETLOG1[^\n]*\n$", "")
		is(#cutPage < #pages[2], true, "page 2 cut")
		write("p2bad.txt", cutPage)
		local bad2 = table.clone(names)
		bad2[2] = "p2bad.txt"
		code, said, text = unpack(bad2)
		is(code, 1, "a damaged page: exit 1")
		is(string.find(said, `page 2 of {#pages}: `, 1, true) ~= nil, true, `the damaged page named ({said})`)
		is(string.find(said, "copy it again", 1, true) ~= nil, true, "to be copied again")
		is(string.find(said, "lines were copied", 1, true) ~= nil, true, "with how many of its lines came")
		is(text ~= nil and string.find(text, pieces[3], 1, true) ~= nil, true, "the pages after it still written")
		-- A truncated page must leave the next pasted page readable.
		write("cut-then-3.txt", pages[1] .. cutPage .. table.concat(pages, "", 3))
		code, said, text = unpack({ "cut-then-3.txt" })
		is(code, 1, "a cut page with the next page on its last row: exit 1")
		is(string.find(said, `page 2 of {#pages}: `, 1, true) ~= nil, true, `page 2 named ({said})`)
		is(string.find(said, `page 3 of {#pages}`, 1, true), nil, "page 3 found on page 2's last row")
		is(text ~= nil and string.find(text, pieces[3], 1, true) ~= nil, true, "and written")
		table.insert(bad2, "p2.txt")
		code, said, text = unpack(bad2)
		is(code, 0, `the page copied again, as one more file: exit 0 ({said})`)
		is(text == bigLog, true, "then the whole log")
	end)
	pcall(fs.removeDir, dir)
	assert(ok, err)
end)

-- Keep waiting for each client's final log as long as parts arrive.
section("upload wait", function()
	local got, waited, reports = 0, 0, 0
	local done = Capture.AwaitParts(
		function()
			return got >= 800, got
		end,
		Capture.LOG_IDLE,
		function()
			waited += 0.5
			got += 1
			return 0.5
		end,
		function()
			reports += 1
		end
	)
	is(done, true, "a 400 s upload whose parts keep coming completes")
	is(waited, 400, "it waited for all of it")
	is(reports >= 70, true, "with progress reports")
	got, waited = 0, 0
	done = Capture.AwaitParts(
		function()
			return false, got
		end,
		Capture.LOG_IDLE,
		function()
			waited += 0.5
			if waited <= 100 then
				got += 1
			end
			return 0.5
		end
	)
	is(done, false, "a client that stops sending: given up")
	is(waited, 100 + Capture.LOG_IDLE, "LOG_IDLE s after its last part")
end)

-- Extract a top-level function through its closing end.
local function extractFrom(source: string, header: string): string
	local first = string.find(source, `\n{header}(`, 1, true)
	local last = first and string.find(source, "\nend\n", first, true)
	assert(first and last, `{header} in the script`)
	return string.sub(source, first + 1, last + 4)
end
-- Include both boundary lines when taking a section of script source.
local function linesFrom(source: string, from: string, to: string): string
	local first = string.find(source, `\n{from}`, 1, true)
	local last = first and string.find(source, `\n{to}`, first, true)
	local stop = last and string.find(source, "\n", last + 1, true)
	assert(first and stop, `{from} ... {to} in the script`)
	return string.sub(source, first + 1, stop)
end

-- Give each peer an independent capture and MessageOut signal.
local function newCapture(server: boolean): (any, (string, string) -> ())
	local own = {}
	local ownServices = table.clone(services)
	ownServices.LogService = {
		MessageOut = {
			Connect = function(_self, fn)
				table.insert(own, fn)
				return { Disconnect = function() end }
			end,
		},
		GetLogHistory = function()
			return {}
		end,
	}
	ownServices.RunService = {
		IsServer = function()
			return server
		end,
	}
	local ownEnv = table.clone(env)
	ownEnv.game = {
		GetService = function(_self, name)
			return ownServices[name] or {}
		end,
	}
	local module = luau.load(fs.readFile(CAPTURE), { environment = ownEnv })()
	module.Start({})
	return module, function(text: string, kind: string)
		for _, fn in own do
			fn(text, kind)
		end
	end
end

-- Client logs must restore server segments regardless of part order or compression
-- support. Missing parts leave a marker in place.
section("log so far: segments", function()
	local pairA = { "00:00:00.000  [Bench] A / S1: done  -  Server", "00:00:00.000  @@BENCH {}  -  Server" }
	local pairB = table.move(logLines, 1, 3000, 1, {})
	local pairC = {}
	local list = { pairA, pairB, pairC }
	local messages = {}
	for seq, segmentLines in list do
		local parts, packed = Capture.SegmentParts(segmentLines)
		is(packed, true, `segment {seq} is zstd`)
		local largest = 0
		for i, part in parts do
			largest = math.max(largest, buffer.len(part))
			table.insert(messages, {
				Seq = seq,
				Part = i,
				Parts = #parts,
				Lines = #segmentLines,
				Packed = packed,
				Data = part,
				RunId = "r",
			})
		end
		is(largest <= Capture.CHUNK_CHARS, true, `segment {seq}: every part within CHUNK_CHARS ({largest})`)
		if seq == 2 then
			is(#parts >= 3, true, `a large segment comes in several parts ({#parts})`)
		end
	end
	local expected = table.concat(pairA, "\n") .. "\n" .. table.concat(pairB, "\n") .. "\n"

	-- Deliver in both orders with duplicates and malformed messages mixed in.
	local inOrder, reversed = Capture.NewHeld(), Capture.NewHeld()
	local completed = 0
	for _, msg in messages do
		if Capture.Hold(inOrder, msg) then
			completed += 1
		end
	end
	is(completed, 3, "every segment completes once")
	for i = #messages, 1, -1 do
		Capture.Hold(reversed, messages[i])
	end
	is(Capture.Hold(reversed, messages[1]), false, "a part held already changes nothing")
	is(Capture.Hold(reversed, { Seq = 1, Part = 1, Parts = 1, Packed = true, Data = "text" }), false, "a wrong type")
	is(Capture.Hold(reversed, { Seq = 0, Part = 1, Parts = 1, Packed = false, Data = "" }), false, "a bad number")
	is(Capture.Hold(reversed, "nothing"), false, "not a table")
	for name, held in { ["in order"] = inOrder, reversed = reversed } do
		local text, count, missing = Capture.HeldText(held)
		is(text == expected, true, `{name}: the server's lines, whole and in order`)
		is(count, #pairA + #pairB, `{name}: the line count`)
		is(#missing, 0, `{name}: nothing missing`)
	end

	-- Losing one part should affect only its own segment.
	local gap = Capture.NewHeld()
	for i, msg in messages do
		if not (msg.Seq == 2 and msg.Part == 2) then
			Capture.Hold(gap, messages[i])
		end
	end
	local text, count, missing = Capture.HeldText(gap)
	is(missing[1], 2, "the incomplete segment named")
	is(count, #pairA, "its lines not counted")
	is(
		text,
		table.concat(pairA, "\n")
			.. "\n==== the server's log segment 2 did not arrive whole; its lines are not here ====\n",
		"marked where its lines belong"
	)

	-- Without EncodingService, split text at line breaks.
	local real = services.EncodingService
	services.EncodingService = {}
	local parts, packed = Capture.SegmentParts(pairB)
	services.EncodingService = real
	is(packed, false, "no compression: text parts")
	local plain = Capture.NewHeld()
	for i, part in parts do
		is(#part <= Capture.CHUNK_CHARS + 600, true, `text part {i} near CHUNK_CHARS`)
		Capture.Hold(plain, { Seq = 1, Part = i, Parts = #parts, Lines = #pairB, Packed = false, Data = part })
	end
	is(Capture.HeldText(plain) == table.concat(pairB, "\n") .. "\n", true, "text parts: the lines")
end)

-- For live presets the client's silence timeout must outlast every expected server
-- wait.
section("log so far: silence", function()
	local function preset(name: string): any
		local text = string.gsub(fs.readFile("bench/src/Config.luau"), "\n\tPreset = nil,", `\n\tPreset = "{name}",`)
		return luau.load(text, { environment = env })()
	end
	local live, security = preset("LiveAll"), preset("LiveSecurity")
	is(Capture.SilentAfter(live, false), 150, "LiveAll: the span calibration's 90 s wait + 60")
	is(Capture.SilentAfter(security, true), 2 * 180 + 20 + 60, "LiveSecurity: twice UploadMax + DrainMax + 60")
	is(Capture.SilentAfter({ ResultTimeout = 300 }, false), 360, "a longer result wait counts")
	is(
		Capture.EARLY_END_WAIT < Capture.SilentAfter({}, false),
		true,
		"the wait for an early end's last lines ends before any silence shows"
	)
end)

-- Exercise server delivery and client log handlers together with two clients. Extract
-- the actual functions and stub their dependencies.
section("log so far: delivery", function()
	local server = fs.readFile("bench/src/Server/Orchestrator.server.luau")
	local runner = fs.readFile("bench/src/Client/Runner/init.client.luau")
	local LogPanel = loadLogPanel()
	local Players = {}
	local clients, inbox = {}, {}
	local serverCapture, serverNow = newCapture(true)
	local pendingOut = {}
	local function serverOut(text: string, kind: string)
		table.insert(pendingOut, { text, kind })
	end
	local function resume()
		local queue = pendingOut
		pendingOut = {}
		for _, item in queue do
			serverNow(item[1], item[2])
		end
	end
	local duringWait: (() -> ())? = nil -- one client action during the next server wait
	local function emit(record: { [string]: any })
		record.RunId = record.RunId or "run-live"
		serverOut("@@BENCH " .. serde.encode("json", record), Enum.MessageType.MessageOutput)
	end
	local warned = {}
	-- selene: allow(global_usage) -- the same loader, for the Orchestrator's functions
	local serverEnv = setmetatable({
		Config = { Capture = true },
		Players = Players,
		Participants = {},
		Capture = serverCapture,
		RunInfo = { RunId = "run-live" },
		Report = { Emit = emit },
		warn = function(text: string)
			table.insert(warned, text)
		end,
		Control = {
			FireClient = function(_self, player, op: string, msg)
				table.insert(inbox[player], { op, msg })
			end,
		},
		task = {
			wait = function(): number
				resume()
				local fn = duringWait
				duringWait = nil
				if fn then
					fn()
				end
				return 1 / 60
			end,
			spawn = function(fn, ...)
				fn(...)
			end,
		},
	}, { __index = _G })
	local deliverLog, afterPair, endCaptureEarly = luau.load(
		"local Logs = { Sent = 0, Busy = false, Delivered = 0, Segments = 0, EndedEarly = nil }\nfunction Logs.Flush() end\n"
			.. extractFrom(server, "function Logs.Deliver")
			.. extractFrom(server, "function Logs.AfterPair")
			.. extractFrom(server, "function Logs.EndEarly")
			.. "return Logs.Deliver, Logs.AfterPair, Logs.EndEarly\n",
		{ debugName = "orchestrator capture", environment = serverEnv }
	)()

	local function newClient(name: string, config: { [string]: any }?): any
		local own, ownOut = newCapture(false)
		local panel = LogPanel.new()
		local c = { Name = name, Parent = Players, Out = ownOut, Panel = panel, Statuses = {}, Clock = 0 }
		local clientEnv = table.clone(env)
		for key, value in
			{
				Capture = own,
				Config = config or { Capture = true },
				Board = {
					SetStatus = function(_self, text: string, alert: boolean?)
						table.insert(c.Statuses, { Text = text, Alert = alert == true })
					end,
					SetProgress = function() end,
				},
				LogPanel = {
					new = function()
						return panel
					end,
				},
				LocalPlayer = { Name = name },
				Report = {
					RunId = "run-live",
					-- Emit one record into this client's Output as Shared/Report does.
					Emit = function(record: { [string]: any })
						record.RunId = record.RunId or "run-live"
						ownOut("@@BENCH " .. serde.encode("json", record), Enum.MessageType.MessageOutput)
					end,
				},
				Active = {},
				os = setmetatable({
					clock = function()
						return c.Clock
					end,
				}, { __index = os }),
			} :: { [string]: any }
		do
			clientEnv[key] = value
		end
		local chunk = "local Handlers = {}\n"
			.. linesFrom(runner, "local LogHeld = ", "local BUSY_OPS = ")
			.. "local SILENT_AFTER = 100\nlocal Panel = nil\nlocal LogIn = { Parts = {}, Got = 0 }\n"
		for _, header in
			{
				"local function runStatus",
				"local function logButton",
				"local function buildSoFar",
				"local function tryBuild",
				"local function openLog",
				"local function ensurePanel",
				"local function heard",
				"local function checkSilence",
				"local function checkEarlyEnd",
				"function Handlers.LogSegment",
				"function Handlers.RunEnded",
				"function Handlers.Status",
				"function Handlers.Progress",
				"function Handlers.Done",
				"function Handlers.LogText",
			}
		do
			chunk ..= extractFrom(runner, header)
		end
		local returned =
			"return { Run = Run, Held = LogHeld, Handlers = Handlers, heard = heard, checkSilence = checkSilence"
		chunk ..= returned .. ", checkEarlyEnd = checkEarlyEnd, ensurePanel = ensurePanel }\n"
		local api = luau.load(chunk, { debugName = `runner {name}`, environment = clientEnv })()
		c.Api = api
		api.ensurePanel()
		function c.Send(op: string, msg: any?)
			api.heard(op)
			local h = api.Handlers[op]
			if h then
				h(msg or {})
			end
		end
		inbox[c] = {}
		table.insert(clients, c)
		table.insert(serverEnv.Participants, c)
		return c
	end
	-- Deliver pending server messages to each client in order.
	local function pump()
		for _, c in clients do
			local queue = inbox[c]
			inbox[c] = {}
			for _, item in queue do
				c.Send(item[1], item[2])
			end
		end
	end
	local function lastStatus(c: any): any
		return c.Statuses[#c.Statuses] or { Text = "", Alert = false }
	end
	local function shown(c: any): (string, { string })
		local shownPages = c.Panel.Pages
		return Capture.Unpack(table.concat(shownPages)) or "", shownPages
	end

	local one, two = newClient("one"), newClient("two")
	is(one.Panel.Open.Text, "Log so far", "the Log button from the start")

	-- Before the first pair Log can build immediately.
	two.Panel.OnOpen()
	is(two.Panel.Partial, true, "client two: the log so far shown before the run")
	local first = shown(two)
	is(string.find(first, "==== Server (0 lines", 1, true) ~= nil, true, "no server line yet")

	emit({ Type = "Run", FormatVersion = 23, Players = 2 })
	local function pair(lib: string, scenario: string)
		for _, c in clients do
			c.Send("ValidateStart", { Lib = lib, Scenario = scenario })
		end
		emit({
			Type = "Result",
			Lib = lib,
			Round = 1,
			Scenario = scenario,
			Supported = true,
			Summary = { LossPct = 0, CliOutKBps = 2 },
		})
		serverOut(`[Bench] {lib} / {scenario}: done`, Enum.MessageType.MessageOutput)
	end

	-- During a pair Log must wait for the segment that ends it.
	pair("Blink", "SmallEvents")
	one.Out('@@BENCH {"Type":"ClientResult"}', Enum.MessageType.MessageOutput)
	one.Panel.OnOpen()
	is(one.Panel.IsWaiting, true, "client one: the build waits while the pair runs")
	is(string.find(one.Panel.Help.Text, "current pair ends", 1, true) ~= nil, true, "and says so")
	afterPair()
	pump()
	is(one.Panel.IsWaiting, false, "the pair's segment came: built")
	local text = shown(one)
	is(string.find(text, '"Lib":"Blink"', 1, true) ~= nil, true, "the pair's Result is in the log so far")
	is(string.find(text, "==== Client one (", 1, true) ~= nil, true, "with this client's own lines")
	is(string.find(text, "ClientResult", 1, true) ~= nil, true, "its own records")
	is(string.find(text, "the run is still going", 1, true) ~= nil, true, "and the run's state")
	local _, pagesOne = shown(one)
	is(
		string.match(pagesOne[1], "^SIGNETLOG1 run=(%S+) "),
		"run-live/so-far-1",
		"the pages carry the build's own run token"
	)

	-- Even an empty segment needs one part to tell clients the pair ended.
	for _, c in clients do
		c.Send("ValidateStart", { Lib = "Blink", Scenario = "Burst" })
	end
	deliverLog()
	is(#inbox[one], 1, "an empty segment: one message")
	is(inbox[one][1][2].Lines, 0, "with no line")
	pump()
	is(one.Api.Run.Busy, false, "the pair is over for the client")

	pair("Zap", "SmallEvents")
	afterPair()
	pump()
	pair("Warp10", "SmallEvents")
	afterPair()
	pump()
	for _, c in clients do
		c.Send("ValidateStart", { Lib = "Warp10", Scenario = "InstanceRefs" })
	end
	-- Client one asks for the log while the stalled pair's own lines are still
	-- arriving.
	serverOut("[Bench] Warp10 / InstanceRefs: measuring", Enum.MessageType.MessageOutput)
	resume()
	one.Panel.OnOpen()
	is(one.Panel.IsWaiting, true, "client one: the build waits while the stalled pair runs")
	local buildsBefore = one.Api.Run.Builds
	-- Output delivers the guard callback's lines only at the server's next resumption.
	serverOut("[Bench] Warp10 / InstanceRefs: stalled the server (frame 10.0 s)", Enum.MessageType.MessageOutput)
	local between = {}
	duringWait = function()
		is(inbox[one][1][1], "RunEnded", "the early end goes first")
		pump()
		two.Panel.OnOpen()
		for _, c in clients do
			between[c.Name] = {
				Waiting = c.Panel.IsWaiting,
				Builds = c.Api.Run.Builds,
				Held = (Capture.HeldText(c.Api.Held)),
			}
		end
	end
	endCaptureEarly("Warp10 stalled the server in InstanceRefs")
	is(duringWait, nil, "Logs.EndEarly waits a frame between its deliveries")
	local mid = between.one or { Held = "" }
	is(
		string.find(mid.Held, "InstanceRefs: measuring", 1, true) ~= nil,
		true,
		"the first delivery: the stalled pair's lines"
	)
	is(string.find(mid.Held, "stalled the server (frame", 1, true), nil, "but not yet the guard's")
	is(mid.Waiting, true, "between the deliveries: client one's build waits for the server's last lines")
	is(mid.Builds, buildsBefore, "so it did not build")
	is((between.two or {}).Waiting, true, "a Log click then waits too")
	pump()
	local whole = table.concat(serverCapture.Since(0), "\n") .. "\n"
	for _, c in { one, two } do
		local built = shown(c)
		is(c.Panel.IsWaiting, false, `client {c.Name}: the server's last lines came: built`)
		is(
			string.find(built, "stalled the server (frame 10.0 s)", 1, true) ~= nil,
			true,
			`client {c.Name}: the guard's lines`
		)
		is(c.Api.Run.Builds, (between[c.Name] or {}).Builds + 1, `client {c.Name}: one build`)
	end
	for _, c in clients do
		local held = Capture.HeldText(c.Api.Held)
		is(held == whole, true, `client {c.Name} holds every server line`)
		is(
			string.find(held, '"Type":"EndedEarly"', 1, true) ~= nil,
			true,
			`client {c.Name}: with the server's EndedEarly record`
		)
		local status = lastStatus(c)
		is(
			string.find(status.Text, "Run ended early: Warp10 stalled", 1, true) == 1,
			true,
			`client {c.Name}: the status says so`
		)
		is(status.Alert, true, `client {c.Name}: in red`)
		is(c.Panel.Open.Text, "Log: ended early", `client {c.Name}: the Log button too`)
	end
	is(#warned, 0, `no delivery warning ({table.concat(warned, "; ")})`)
	-- Keep the server's own early end message intact. Prefix the following line with
	-- the reason.
	local serverLine =
		"Run ended early: Warp10 stalled the server in InstanceRefs. Resume with Config.StartAfter = 'Warp10'."
	one.Send("Status", { Text = serverLine })
	is(lastStatus(one).Text, serverLine, "a server line that says so: as it is")
	one.Send("Status", { Text = "Collecting every client's Output for the Log panel..." })
	is(
		lastStatus(one).Text,
		"Run ended early: Warp10 stalled the server in InstanceRefs. Collecting every client's Output for the Log panel...",
		"another line: the early end in front"
	)
	-- After Done supplies resume instructions, every status line must keep them after
	-- the reason.
	one.Send("Done", { Stalled = { ResumeWith = 'Config.StartAfter = "Warp10"', ResumeNote = "the same Preset" } })
	one.Send("Status", { Text = "Collecting every client's Output for the Log panel..." })
	is(
		lastStatus(one).Text,
		'Run ended early: Warp10 stalled the server in InstanceRefs. Resume with Config.StartAfter = "Warp10" (the same '
			.. "Preset). Collecting every client's Output for the Log panel...",
		"after Done: the resume line kept"
	)
	one.Send("Status", { Text = serverLine })
	is(lastStatus(one).Text, serverLine, "a server line that has its own resume line: as it is")

	local twoBuilds = two.Api.Run.Builds
	two.Panel.OnOpen()
	is(two.Api.Run.Builds, twoBuilds, "the Log button after the early end: the build with the server's last lines")
	local log, twoPages = shown(two)
	is(
		string.find(log, "the run ended early: Warp10 stalled", 1, true) ~= nil,
		true,
		"the log so far says why it ended"
	)
	is(string.find(log, '"Type":"EndedEarly"', 1, true) ~= nil, true, "with the EndedEarly record")
	is(
		string.find(log, '"Side":"Client"', 1, true) ~= nil,
		true,
		"and the client's own record of it (the server told it so)"
	)
	local dir = `{process.env.TEMP or process.env.TMPDIR or "/tmp"}/signet-test-sofar-{os.time()}-{math.random(1e6)}`
	fs.writeDir(dir)
	local ok, err = pcall(function()
		fs.writeFile(`{dir}/pages.txt`, table.concat(twoPages))
		local result = process.exec(
			Tools.Path("lune"),
			{ "run", "lune/bench-unpack", "--", `{dir}/pages.txt`, `--out={dir}/log.txt` }
		)
		local said = result.stdout .. result.stderr
		is(result.code, 0, `bench-unpack: every page checked ({said})`)
		is(string.find(said, "run-live/so-far-", 1, true) ~= nil, true, "it names the build")
		is(string.find(said, "a truncated run", 1, true) ~= nil, true, `it says the run is truncated ({said})`)
		is(
			string.find(said, "the run ended early: Warp10 stalled the server in InstanceRefs\n", 1, true) ~= nil,
			true,
			"and why, once (the server's record and the clients' say the same)"
		)
		is(fs.isFile(`{dir}/log.txt`) and fs.readFile(`{dir}/log.txt`) == log, true, "the log written")
		local python, prefix = Tools.Python(9)
		if python == nil then
			print("note: no Python 3.9+, collect.py on the log so far not checked")
			return
		end
		local argv = table.clone(prefix)
		for _, a in { "bench/tools/collect.py", `{dir}/log.txt`, "--out", `{dir}/collected` } do
			table.insert(argv, a)
		end
		local collected = process.exec(python, argv)
		local note = collected.stdout .. collected.stderr
		is(collected.code, 0, `collect.py reads it ({note})`)
		is(
			string.find(note, "is truncated: no Done record", 1, true) ~= nil,
			true,
			`collect.py says truncated ({note})`
		)
		local md = if fs.isFile(`{dir}/collected/results.md`) then fs.readFile(`{dir}/collected/results.md`) else ""
		is(
			string.find(md, "Run 1 ended early: Warp10 stalled the server in InstanceRefs%.\r?\n") ~= nil,
			true,
			"results.md: why, once"
		)
		is(string.find(md, "Run 1 is truncated", 1, true) ~= nil, true, "results.md: truncated")
		is(string.find(md, "| Zap |", 1, true) ~= nil, true, "results.md: the results up to there")

		local clean = log
			.. '00:00:00.000  @@BENCH {"EndedEarly":"Warp10 stalled the server in InstanceRefs","RunId":"run-live",'
			.. '"Type":"Done"}  -  Server\n'
		fs.writeFile(`{dir}/clean.txt`, clean)
		argv[#argv - 2] = `{dir}/clean.txt`
		collected = process.exec(python, argv)
		note = collected.stdout .. collected.stderr
		md = if fs.isFile(`{dir}/collected/results.md`) then fs.readFile(`{dir}/collected/results.md`) else ""
		is(string.find(note, "is truncated", 1, true), nil, `a Done record: not truncated ({note})`)
		is(
			string.find(md, "Run 1 ended early: Warp10 stalled the server in InstanceRefs%.\r?\n") ~= nil,
			true,
			"but ended early, its reason once"
		)
		is(string.find(md, "Run 1 is truncated", 1, true), nil, "results.md: not truncated")
	end)
	pcall(fs.removeDir, dir)
	assert(ok, err)

	local three = newClient("three")
	three.Send("Progress", { Lib = "Warp10", LibIndex = 16, Libs = 34 })
	three.Send("Measure", {})
	three.Clock = 99
	three.Api.checkSilence()
	is(three.Api.Run.Ended, nil, "within the wait: nothing")
	three.Clock = 101
	three.Api.checkSilence()
	is(three.Api.Run.Ended, Capture.SILENT_REASON, "past it: the server stopped responding")
	is(
		string.find(lastStatus(three).Text, "Run ended early: the server stopped responding", 1, true) == 1,
		true,
		"said"
	)
	is(
		string.find(
			lastStatus(three).Text,
			'the server stopped responding. In Warp10\'s turn: resume after it with Config.StartAfter = "Warp10".',
			1,
			true
		) ~= nil,
		true,
		"with the library whose turn it was (the server's last Progress) and its StartAfter line"
	)
	is(three.Panel.Partial and not three.Panel.IsWaiting, true, "the log so far shown at once")
	three.Send("Status", { Text = "x" })
	is(three.Api.Run.Ended, nil, "a later message clears it")
	is(lastStatus(three).Alert, false, "the status line normal again")
	local rounds = newClient("rounds", { Capture = true, Repeat = 3 })
	rounds.Send("Progress", { Lib = "Zap", LibIndex = 5, Libs = 5 })
	rounds.Send("Measure", {})
	rounds.Clock = 101
	rounds.Api.checkSilence()
	is(
		string.find(
			lastStatus(rounds).Text,
			`In Zap's turn: resume after it with Config.StartAfter = "Zap", Config.Rounds = 1.`,
			1,
			true
		) ~= nil,
		true,
		"with Config.Rounds = 1 on a run of several rounds"
	)
	local parts = newClient("parts", { Capture = true, Repeat = 2, ByScenario = true })
	parts.Send("Progress", {
		Lib = "Remo",
		LibIndex = 3,
		Libs = 3,
		Round = 1,
		Part = "measured once",
		Resume = { Parts = { 'Config.Scenarios = { "SmallEvents" }', 'Config.Scenarios = { "LargePayload" }' } },
	})
	parts.Send("Measure", {})
	parts.Clock = 101
	parts.Api.checkSilence()
	is(string.find(lastStatus(parts).Text, "remaining parts", 1, true) ~= nil, true, "last library of a part")
	local instructions = shown(parts)
	is(string.find(instructions, "SmallEvents", 1, true) ~= nil, true, "next part in the Log")
	is(string.find(instructions, "LargePayload", 1, true) ~= nil, true, "last part in the Log")
	parts.Send("Status", { Text = "again" })
	parts.Panel.OnOpen()
	is(string.find(shown(parts), "LargePayload", 1, true), nil, "the server is back")
	local later = newClient("later", { Capture = true, Repeat = 2 })
	local resumeWith = 'Config.StartAfter = "Zap", Config.Rounds = 1, Config.Scenarios = { "SmallEvents" }'
	local security = 'Config.Libraries = { "Red", "Zap" }, Config.Scenarios = "Security"'
	later.Send("Progress", {
		Lib = "Zap",
		LibIndex = 2,
		Libs = 2,
		Round = 2,
		Resume = {
			With = resumeWith,
			Note = "the same Preset",
			Security = security,
			SecurityNote = "the same Preset",
			SecurityOf = "Red, Zap",
		},
	})
	later.Send("Measure", {})
	later.Clock = 101
	later.Api.checkSilence()
	is(
		string.find(
			lastStatus(later).Text,
			`In Zap's turn: resume after it with {resumeWith} (the same Preset); and run the security suite of Red, Zap with `
				.. `{security} (the same Preset).`,
			1,
			true
		) ~= nil,
		true,
		"a later round: the stall guard's lines"
	)
	later.Send("Progress", { Lib = "Zap", LibIndex = 2, Libs = 2, Round = 1, Pass = "security suite" })
	later.Clock = 220
	later.Api.Run.Silent = false
	later.Api.checkSilence()
	is(
		string.find(
			lastStatus(later).Text,
			`In Zap's turn: resume after it with Config.StartAfter = "Zap", Config.Rounds = 1.`,
			1,
			true
		) ~= nil,
		true,
		"a Progress without them clears them"
	)
	local withRounds = 0
	for _, st in three.Statuses do
		if string.find(st.Text, "Config.Rounds", 1, true) then
			withRounds += 1
		end
	end
	is(withRounds, 0, "one round: no Rounds key")

	local four = newClient("four")
	four.Send("ValidateStart", { Lib = "Warp10", Scenario = "InstanceRefs" })
	four.Clock = 1000
	four.Send("RunEnded", { RunId = "run-live", Early = true, Reason = "Warp10 stalled the server in InstanceRefs" })
	four.Panel.OnOpen()
	is(four.Panel.IsWaiting, true, "the server went quiet after its early end: the build waits for its last lines")
	is(
		string.find(four.Panel.Help.Text, `{Capture.EARLY_END_WAIT} s`, 1, true) ~= nil,
		true,
		`and says for how long ({four.Panel.Help.Text})`
	)
	four.Clock = 1000 + Capture.EARLY_END_WAIT - 1
	four.Api.checkEarlyEnd()
	is(four.Panel.IsWaiting, true, "within the wait: still waiting")
	four.Clock = 1000 + Capture.EARLY_END_WAIT + 1
	four.Api.checkEarlyEnd()
	is(four.Panel.IsWaiting, false, "past it: built with what came")
	local fourLog = shown(four)
	is(
		string.find(fourLog, '"Reason":"Warp10 stalled the server in InstanceRefs"', 1, true) ~= nil,
		true,
		"with the client's own record of the early end, for collect.py and bench-unpack"
	)
	is(
		string.find(four.Panel.Help.Text, "the server's last lines did not come", 1, true) ~= nil,
		true,
		`and the panel says those lines did not come ({four.Panel.Help.Text})`
	)
	-- The next click must include segments that arrive late.
	four.Api.Handlers.LogSegment({ Seq = 1, Part = 1, Parts = 1, Lines = 0, Packed = false, Data = "", EarlyEnd = true })
	is(four.Api.Run.EarlyEnd, "held", "the server's last lines held")
end)

section("end of run", function()
	local source = fs.readFile("bench/src/Server/Orchestrator.server.luau")
	local function extract(name: string): string
		local first = string.find(source, `\n{name}(`, 1, true)
		local last = first and string.find(source, "\nend\n", first, true)
		assert(first and last, `{name} in the Orchestrator`)
		return string.sub(source, first + 1, last + 4)
	end
	local Players = {}
	local stays = { Name = "stays", Parent = Players }
	local leaves = { Name = "leaves", Parent = Players }
	local ClientLogs = {}
	local sent, statuses, logged, ops = {}, {}, {}, {}
	-- selene: allow(global_usage) -- the same loader, for one Orchestrator function
	local orchestrator = setmetatable({
		Config = { Capture = true },
		Players = Players,
		Participants = { stays, leaves },
		ClientLogs = ClientLogs,
		Capture = Capture,
		RunInfo = { RunId = "run-end" },
		status = function(text: string)
			table.insert(statuses, text)
		end,
		log = function(text: string)
			table.insert(logged, text)
		end,
		broadcast = function() end,
		Control = {
			FireClient = function(_self, player, op: string, msg)
				if player == stays then
					table.insert(ops, op)
				end
				if player == stays and op == "LogText" then
					table.insert(sent, msg)
				end
			end,
		},
		task = {
			wait = function(seconds: number?): number
				return virtualWait(seconds)
			end,
			spawn = function(fn, ...)
				fn(...)
			end,
		},
	}, { __index = _G })
	local finishCapture, counted = luau.load(
		"local ClientLogParts = 0\nlocal Logs = { Sent = 0, Busy = false, Delivered = 0, Segments = 0, EndedEarly = nil }\nfunction Logs.Flush() end\n"
			.. extract("local function waitAll")
			.. extract("function Logs.Deliver")
			.. extract("function Logs.Finish")
			.. "return Logs.Finish, function() ClientLogParts += 1 end\n",
		{ debugName = "finishCapture", environment = orchestrator }
	)()
	local function receive(player, seq: number, total: number)
		local entry = ClientLogs[player] or { Parts = {}, Total = total, Got = 0 }
		ClientLogs[player] = entry
		entry.Parts[seq] = { `00:00:00.000  {player.Name} part {seq}  -  Client` }
		entry.Got += 1
		counted()
	end
	local now = 0
	virtualWait = function(seconds: number?): number
		local step = math.max(seconds or 0, 1 / 60)
		local before = now
		now += step
		assert(now < 5000, "finishCapture still waiting after 5000 s")
		for k = math.floor(before / 0.5) + 1, math.floor(now / 0.5) do
			if k <= 800 then
				receive(stays, k, 800)
			end
			if k <= 3 then
				receive(leaves, k, 10)
			elseif k == 4 then
				leaves.Parent = nil
			end
		end
		return step
	end
	local ok, err = pcall(finishCapture)
	virtualWait = nil
	assert(ok, err)
	is(now >= 400, true, `it waited for the whole 400 s upload ({now} s)`)
	is(now < 400 + Capture.LOG_IDLE, true, "and not for the client that left")
	local said = table.concat(statuses, "\n")
	is(string.find(said, "parts so far", 1, true) ~= nil, true, "with progress on the status line")
	is(#sent > 0 and sent[1].Packed == true, true, "the panel gets the packed log")
	table.sort(sent, function(a, b)
		return a.Seq < b.Seq
	end)
	local body = {}
	for i, msg in sent do
		is(msg.Seq == i and msg.Total == #sent, true, `panel part {i} of {#sent}`)
		body[i] = msg.Part
	end
	local text = Capture.Unpack(table.concat(body)) or ""
	is(string.find(text, "\n==== Client stays (800 lines) ====\n", 1, true) ~= nil, true, "the whole log of the client")
	is(string.find(text, "stays part 800  -  Client", 1, true) ~= nil, true, "to its last part")
	local _, incomplete = string.gsub(text, "this client's log is incomplete", "")
	is(incomplete, 1, "only the client that left is marked incomplete")
	is(string.find(text, "leaves part 3  -  Client", 1, true) ~= nil, true, "with the parts it sent")
	local count = #Capture.PackPages(table.concat(body))
	is(string.find(logged[#logged] or "", `into {count} copy page(s)`, 1, true) ~= nil, true, "the page count logged")
	is(ops[1], "LogSegment", "the log so far goes to the clients before anything else at the end")
end)

section("echo", function()
	local from = Capture.Count()
	local record = '@@BENCH {"Type":"EndedEarly","Reason":"X stalled the server (frame 10.1 s) in S11"}'
	Capture.Echo('[Bench] stall guard: resume with Config.StartAfter = "X"')
	Capture.Echo(record)
	Capture.Echo("[Bench] stall guard: X stalled the server", Enum.MessageType.MessageWarning)
	lines = Capture.Since(from)
	is(#lines, 3, "three lines at once, before Output's copies")
	is(lines[1], '00:00:00.000  [Bench] stall guard: resume with Config.StartAfter = "X"  -  Server', "a print")
	is(lines[2], `00:00:00.000  {record}  -  Server`, "a record, byte for byte")
	is(lines[3], "00:00:00.000  [Bench] stall guard: X stalled the server  -  Server - warn", "a warning")
	out("ReplicatedStorage.Lib.Server:9: an error between them", Enum.MessageType.MessageError)
	out(record, Enum.MessageType.MessageOutput)
	out('[Bench] stall guard: resume with Config.StartAfter = "X"', Enum.MessageType.MessageOutput)
	out("[Bench] stall guard: X stalled the server", Enum.MessageType.MessageWarning)
	lines = Capture.Since(from)
	is(#lines, 4, "Output's copies are left out, in any order; other lines are kept")
	is(lines[4], "00:00:00.000  ReplicatedStorage.Lib.Server:9: an error between them  -  Server - error", "the error")
	out(record, Enum.MessageType.MessageOutput)
	is(#Capture.Since(from), 5, "a later print of the same text is kept: each echo leaves out one copy")
	-- Echoing both prints must suppress both Output copies.
	from = Capture.Count()
	Capture.Echo("[Bench] Run ended early: X.")
	Capture.Echo("[Bench] Run ended early: X.")
	out("[Bench] Run ended early: X.", Enum.MessageType.MessageOutput)
	out("[Bench] Run ended early: X.", Enum.MessageType.MessageOutput)
	lines = Capture.Since(from)
	is(#lines, 1, "two echoes (one line, a repeat), two copies left out")
	is(string.find(lines[1] or "", "(x2)", 1, true) ~= nil, true, "the repeat counted once")
	from = Capture.Count()
	Capture.Echo("[Roblox] a CoreScript line")
	is(#Capture.Since(from), 0, "an ignored line is not echoed")
end)

if #failures > 0 then
	for _, failure in failures do
		print(`FAIL {failure}`)
	end
	print(`test_capture: {#failures} of {tests} checks failed`)
	process.exit(1)
end
print(`test_capture: {tests} checks passed`)
