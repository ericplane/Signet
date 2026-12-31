--!strict
-- Captures this peer's Output from log history and live messages. The server combines
-- the peer logs for the client panel and optional local sink.

local HttpService = game:GetService("HttpService")
local LogService = game:GetService("LogService")
local RunService = game:GetService("RunService")

local Capture = {}

-- The line limit exempts harness messages and @@BENCH records so a noisy library cannot
-- crowd out results.
Capture.MAX_LINES = 500000
Capture.ANNOUNCE_AT = { 0.5, 1 }
Capture.CHUNK_CHARS = 30000 -- per remote message
-- The sink accepts up to 64 MB per post.
Capture.SINK_CHARS = 1000000
-- A request limit can take a minute to clear. Wait these intervals in seconds between
-- attempts.
Capture.SINK_RETRY = { 5, 15, 40 }
-- A repeat of any of the last RECENT distinct lines counts against that line.
Capture.RECENT = 4
-- A repeat group closes after this many seconds, so a flood keeps a line (with its
-- time) per minute.
Capture.GROUP_SECONDS = 60
-- Trim other scripts' messages after this many characters.
Capture.LINE_CHARS = 400
Capture.PACK_LEVEL = 9
-- A TextBox holds fewer than 200,000 characters, so leave room on each page.
Capture.PAGE_CHARS = 150000
Capture.PACK_WIDTH = 100
Capture.PACK_HEADER = "SIGNETLOG1"
Capture.PACK_END = "END SIGNETLOG1"
-- Stop waiting for a client's final log after this many seconds without a new part.
Capture.LOG_IDLE = 60
-- Add this many seconds to the longest expected server silence before reporting an
-- early end.
Capture.SILENT_MARGIN = 60
Capture.SILENT_CALIBRATION = 90
Capture.EARLY_END_WAIT = 30

-- This tag must match Shared/Report.PREFIX so collect.py recognises each record.
local RECORD_TAG = "@@BENCH "

local IS_SERVER = RunService:IsServer()
local REALM = if IS_SERVER then "Server" else "Client"

-- A group remembers the line to update when its repeat count is final.
type Group = { Text: string, Tail: string, Head: string, Index: number, Repeats: number, Opened: number }

local lines: { string } = {}
local recent: { Group } = {} -- oldest of at most RECENT groups first
local dropped = 0
local kept = 0
local announced = 0 -- thresholds reached
local started = false
local ignore: { string } = {}

local function stamp(at: DateTime?): string
	return (at or DateTime.now()):FormatUniversalTime("HH:mm:ss.SSS", "en-us")
end

local function tailFor(kind: Enum.MessageType): string
	if kind == Enum.MessageType.MessageWarning then
		return `  -  {REALM} - warn`
	elseif kind == Enum.MessageType.MessageError then
		return `  -  {REALM} - error`
	end
	return `  -  {REALM}`
end

-- Count repeats as they arrive and write the total once on closing. This limits each
-- repeat during measurement to a few comparisons.
local function closeGroup(g: Group)
	if g.Repeats > 0 then
		lines[g.Index] = `{g.Head} (x{g.Repeats + 1}){g.Tail}`
	end
end

-- After closing, even a repeated message starts a new line.
local function close()
	for _, g in recent do
		closeGroup(g)
	end
	table.clear(recent)
end

-- Each invalid byte becomes the text "\xNN".
local function utf8Safe(text: string): string
	if utf8.len(text) ~= nil then
		return text
	end
	local parts, i = {}, 1
	while i <= #text do
		local n, bad = utf8.len(text, i)
		if n ~= nil or bad == nil then
			table.insert(parts, string.sub(text, i))
			break
		end
		table.insert(parts, string.sub(text, i, bad - 1))
		table.insert(parts, string.format("\\x%02X", string.byte(text, bad)))
		i = bad + 1
	end
	return table.concat(parts)
end

local function asciiOnly(text: string): string
	return (
		string.gsub(text, "[\128-\255]", function(c: string): string
			return string.format("\\x%02X", string.byte(c))
		end)
	)
end

-- Replace line breaks with a vertical bar between spaces so each message occupies one
-- line. Mark cuts at LINE_CHARS with " [...]" to bound the cost of long errors on every
-- frame.
local function shorten(text: string): string
	if string.find(text, "\n", 1, true) then
		text = string.gsub(string.gsub(text, "%s+$", ""), "%s*\n%s*", " | ")
	end
	if #text > Capture.LINE_CHARS then
		local cut = utf8.offset(text, Capture.LINE_CHARS + 1)
		if cut then
			text = string.sub(text, 1, cut - 1) .. " [...]"
		end
	end
	return text
end

-- Count pending Output copies of lines already captured by Echo or a limit notice so
-- each appears once.
local echoed: { [string]: number } = {}

-- Keep @@BENCH records, harness lines and summary tables intact for collect.py and its
-- --tables option. Never collapse repeated records.
local function append(raw: string, kind: Enum.MessageType, at: DateTime?)
	local record = string.find(raw, RECORD_TAG, 1, true) ~= nil
	local harness = record or string.sub(raw, 1, 7) == "[Bench]" or string.sub(raw, 1, 4) == "\n== "
	local text = if harness then raw else shorten(raw)
	local tail = tailFor(kind)
	local now = os.clock()
	if not record then
		for i = #recent, 1, -1 do
			local g = recent[i]
			if g.Text == text and g.Tail == tail then
				if now - g.Opened < Capture.GROUP_SECONDS and (not harness or i == #recent) then
					g.Repeats += 1
					if i < #recent then
						table.remove(recent, i)
						table.insert(recent, g)
					end
					return
				end
				closeGroup(g)
				table.remove(recent, i)
				break
			end
		end
	end
	if harness then
		close()
	elseif kept >= Capture.MAX_LINES then
		dropped += 1
		return
	else
		kept += 1
	end
	local head = `{stamp(at)}  {text}`
	table.insert(lines, head .. tail)
	if not record then
		table.insert(recent, { Text = text, Tail = tail, Head = head, Index = #lines, Repeats = 0, Opened = now })
		if #recent > Capture.RECENT then
			closeGroup(table.remove(recent, 1) :: Group)
		end
	end
	local mark = Capture.ANNOUNCE_AT[announced + 1]
	if not harness and mark and kept >= math.ceil(mark * Capture.MAX_LINES) then
		announced += 1
		local notice = if mark < 1
			then `[Bench] capture: {kept} {REALM:lower()} lines kept, {math.floor(mark * 100)} % of the {Capture.MAX_LINES} `
				.. "that are not the harness's; past them such lines are counted, not kept (records always are)"
			else `[Bench] capture: the ceiling of {Capture.MAX_LINES} {REALM:lower()} lines that are not the harness's `
				.. "is reached: from here on only the harness's lines and records are kept, the others counted"
		echoed[notice] = (echoed[notice] or 0) + 1
		append(notice, Enum.MessageType.MessageWarning)
		warn(notice)
	end
end

-- Roblox emits each traceback frame separately between Stack Begin and Stack End.
local MAX_FRAMES = 50
local held: { Text: string, Kind: Enum.MessageType, At: DateTime, Frames: { string }? }? = nil

-- Appends the held error line with the frames read so far.
local function settle()
	local h = held
	if h == nil then
		return
	end
	held = nil
	local frames = h.Frames
	append(if frames and #frames > 0 then `{h.Text}  [stack: {table.concat(frames, " < ")}]` else h.Text, h.Kind, h.At)
end

local function add(raw: string, kind: Enum.MessageType, at: DateTime?)
	for _, pattern in ignore do
		if string.find(raw, pattern) then
			return
		end
	end
	local copies = echoed[raw]
	if copies then
		echoed[raw] = if copies > 1 then copies - 1 else nil
		return
	end
	local text = utf8Safe(raw)
	local h = held
	if h then
		local frames = h.Frames
		if frames == nil then
			if text == "Stack Begin" then
				h.Frames = {}
				return
			end
			settle()
		elseif text == "Stack End" then
			settle()
			return
		elseif #frames < MAX_FRAMES then
			table.insert(frames, text)
			return
		else
			settle()
		end
	end
	if kind == Enum.MessageType.MessageError then
		held = { Text = text, Kind = kind, At = at or DateTime.now() }
		return
	end
	append(text, kind, at)
end

--- Ignore Output lines matching the supplied Lua patterns, such as Roblox UI warnings.
function Capture.Start(ignorePatterns: { string }?)
	if started then
		return
	end
	started = true
	ignore = ignorePatterns or {}
	-- Read earlier Output without yielding before Connect so no lines fall between the
	-- two.
	local ok, history = pcall(function()
		-- The headless simulator lacks GetLogHistory, so look it up inside pcall.
		return LogService:GetLogHistory()
	end)
	if ok then
		for _, entry in history do
			local at = if type(entry.timestamp) == "number"
				then DateTime.fromUnixTimestampMillis(math.floor(entry.timestamp * 1000))
				else nil
			add(entry.message, entry.messageType, at)
		end
	end
	LogService.MessageOut:Connect(function(text: string, kind: Enum.MessageType)
		add(text, kind)
	end)
end

--- Capture the line immediately and skip its later Output copy.
function Capture.Echo(text: string, kind: Enum.MessageType?)
	if not started then
		return
	end
	for _, pattern in ignore do
		if string.find(text, pattern) then
			return
		end
	end
	echoed[text] = (echoed[text] or 0) + 1
	append(utf8Safe(text), kind or Enum.MessageType.MessageOutput)
end

function Capture.Count(): number
	return #lines
end

function Capture.Dropped(): number
	return dropped
end

--- Close repeat groups so later messages cannot change lines already returned.
function Capture.Since(from: number): { string }
	settle()
	close()
	return table.move(lines, from + 1, #lines, 1, {})
end

--- Group whole lines up to maxChars characters. A longer line gets a group of its own.
function Capture.Chunks(list: { string }, maxChars: number): { { string } }
	local out, current, size = {}, {}, 0
	for _, line in list do
		if size + #line > maxChars and #current > 0 then
			table.insert(out, current)
			current, size = {}, 0
		end
		table.insert(current, line)
		size += #line + 1
	end
	if #current > 0 then
		table.insert(out, current)
	end
	return out
end

--- Splits text into pages of at most `size` characters at line breaks.
function Capture.Pages(text: string, size: number): { string }
	local pages, start = {}, 1
	while start <= #text do
		local stop = math.min(start + size - 1, #text)
		if stop < #text then
			local cut = stop
			while cut > start and string.byte(text, cut) ~= 10 do
				cut -= 1
			end
			if cut > start then
				stop = cut
			end
		end
		table.insert(pages, string.sub(text, start, stop))
		start = stop + 1
	end
	return pages
end

local function hex(b: buffer): string
	local parts = table.create(buffer.len(b))
	for i = 0, buffer.len(b) - 1 do
		parts[i + 1] = string.format("%02x", buffer.readu8(b, i))
	end
	return table.concat(parts)
end

local PAGE_SPARE = 400

--- Split at line breaks and compress each page independently with zstd before base64
--- encoding. A copying error then loses only that page's lines.
function Capture.Pack(text: string, runId: string, yield: (() -> ())?): string?
	local pause: () -> () = yield or function()
		task.wait()
	end
	local ok, result = pcall(function(): string
		local EncodingService = game:GetService("EncodingService") :: any
		local zstd = Enum.CompressionAlgorithm.Zstd
		local rowsPerPage = (Capture.PAGE_CHARS - PAGE_SPARE) // (Capture.PACK_WIDTH + 1)
		-- Each four encoded characters hold three compressed bytes.
		local capacity = rowsPerPage * Capture.PACK_WIDTH // 4 * 3
		local function compress(piece: string): buffer
			local raw = buffer.fromstring(piece)
			local okLevel, packed =
				pcall(EncodingService.CompressBuffer, EncodingService, raw, zstd, Capture.PACK_LEVEL)
			return if okLevel then packed else EncodingService:CompressBuffer(raw, zstd)
		end
		local function cut(start: number, size: number): string
			local stop = math.min(start + size - 1, #text)
			if stop < #text then
				local last = string.find(string.sub(text, start, stop), "\n[^\n]*$")
				if last then
					stop = start + last - 1
				end
			end
			return string.sub(text, start, stop)
		end
		local pieces = {}
		local start, size = 1, capacity * 8
		while start <= #text do
			local piece, packed, grown = "", buffer.create(0), 0
			while true do
				piece = cut(start, size)
				packed = compress(piece)
				local fill = buffer.len(packed) / capacity
				if fill > 1 then
					size = math.max(1, math.floor(#piece / fill * 0.95))
				elseif fill < 0.9 and start + #piece <= #text and grown < 4 then
					grown += 1
					size = math.floor(#piece / math.max(fill, 0.01) * 0.97)
				else
					break
				end
				pause()
			end
			table.insert(pieces, { Text = piece, Packed = packed })
			start += #piece
			size = math.max(1, math.floor(#piece / math.max(buffer.len(packed) / capacity, 0.01) * 0.97))
			pause()
		end
		if #pieces == 0 then
			table.insert(pieces, { Text = "", Packed = compress("") })
		end
		local rows = {}
		for i, piece in pieces do
			local body = buffer.tostring(EncodingService:Base64Encode(piece.Packed))
			local digest =
				hex(EncodingService:ComputeBufferHash(buffer.fromstring(piece.Text), Enum.HashAlgorithm.Blake3))
			local count = (#body + Capture.PACK_WIDTH - 1) // Capture.PACK_WIDTH
			table.insert(
				rows,
				`{Capture.PACK_HEADER} run={runId} page={i}/{#pieces} bytes={#piece.Text} blake3={digest} rows={count}`
			)
			for j = 1, #body, Capture.PACK_WIDTH do
				table.insert(rows, string.sub(body, j, j + Capture.PACK_WIDTH - 1))
			end
			table.insert(rows, `{Capture.PACK_END} page={i}/{#pieces}`)
		end
		return table.concat(rows, "\n")
	end)
	return if ok then result else nil
end

--- Split a pack into the pages the Log panel shows, one header line and block each.
function Capture.PackPages(pack: string): { string }
	local pages, start = {}, 1
	local mark = `\n{Capture.PACK_HEADER} `
	while true do
		local nextAt = string.find(pack, mark, start, true)
		if nextAt == nil then
			local last = string.sub(pack, start)
			table.insert(pages, if string.sub(last, -1) == "\n" then last else last .. "\n")
			return pages
		end
		table.insert(pages, string.sub(pack, start, nextAt))
		start = nextAt + 1
	end
end

--- Unpack the server's log for the panel's plain text view.
function Capture.Unpack(pack: string): string?
	local ok, result = pcall(function(): string
		local EncodingService = game:GetService("EncodingService") :: any
		local parts = {}
		for _, page in Capture.PackPages(pack) do
			local body = string.gsub(string.gsub(page, "^[^\n]*\n", ""), "\n?END SIGNETLOG1[^\n]*%s*$", "")
			body = string.gsub(body, "%s", "")
			local raw = EncodingService:DecompressBuffer(
				EncodingService:Base64Decode(buffer.fromstring(body)),
				Enum.CompressionAlgorithm.Zstd
			)
			table.insert(parts, buffer.tostring(raw))
		end
		return table.concat(parts)
	end)
	return if ok then result else nil
end

--- The transfer can take any length of time. Return true when state reports completion
--- and false after idle seconds without progress. The second return from state counts
--- received parts.
function Capture.AwaitParts(
	state: () -> (boolean, number),
	idle: number,
	step: (() -> number)?,
	report: ((number) -> ())?
): boolean
	local quiet, seen, sinceReport = 0, -1, 0
	while true do
		local done, got = state()
		if done then
			return true
		end
		if got ~= seen then
			seen, quiet = got, 0
		elseif quiet >= idle then
			return false
		end
		local waited = if step then step() else task.wait(0.1)
		quiet += waited
		sinceReport += waited
		if report and sinceReport >= 5 then
			sinceReport = 0
			report(got)
		end
	end
end

--- Compress with zstd at PACK_LEVEL or return nil if compression is unavailable.
function Capture.Deflate(text: string): buffer?
	local ok, packed = pcall(function(): buffer
		local EncodingService = game:GetService("EncodingService") :: any
		local raw = buffer.fromstring(text)
		local zstd = Enum.CompressionAlgorithm.Zstd
		local okLevel, out = pcall(EncodingService.CompressBuffer, EncodingService, raw, zstd, Capture.PACK_LEVEL)
		return if okLevel then out else EncodingService:CompressBuffer(raw, zstd)
	end)
	return if ok and type(packed) == "buffer" then packed else nil
end

--- Undo Deflate or return nil if the data cannot be unpacked.
function Capture.Inflate(data: buffer): string?
	local ok, text = pcall(function(): string
		local EncodingService = game:GetService("EncodingService") :: any
		return buffer.tostring(EncodingService:DecompressBuffer(data, Enum.CompressionAlgorithm.Zstd))
	end)
	return if ok and type(text) == "string" then text else nil
end

--- Split a server log segment into zstd buffers of at most CHUNK_CHARS bytes. Without
--- compression, split text at line breaks using the same limit in characters.
function Capture.SegmentParts(list: { string }): ({ any }, boolean)
	local text = if #list > 0 then table.concat(list, "\n") .. "\n" else ""
	local packed = Capture.Deflate(text)
	local parts: { any } = {}
	if packed then
		local size, at = buffer.len(packed), 0
		repeat
			local n = math.min(Capture.CHUNK_CHARS, size - at)
			local slice = buffer.create(n)
			buffer.copy(slice, 0, packed, at, n)
			table.insert(parts, slice)
			at += n
		until at >= size
		return parts, true
	end
	for _, chunk in Capture.Chunks(list, Capture.CHUNK_CHARS) do
		table.insert(parts, table.concat(chunk, "\n") .. "\n")
	end
	if #parts == 0 then
		table.insert(parts, "")
	end
	return parts, false
end

-- Hold parts as they arrive on the client and defer decompression until HeldText.
export type HeldSegment = { Parts: { [number]: any }, Got: number, Total: number, Lines: number, Packed: boolean }
export type Held = {
	Segments: { [number]: HeldSegment },
	Last: number,
	Complete: number,
	Lines: number,
}

function Capture.NewHeld(): Held
	return { Segments = {}, Last = 0, Complete = 0, Lines = 0 }
end

--- Store a LogSegment part and return true if it completes the segment.
function Capture.Hold(store: Held, msg: any): boolean
	if type(msg) ~= "table" then
		return false
	end
	local seq, part, total, data = msg.Seq, msg.Part, msg.Parts, msg.Data
	local packed = msg.Packed == true
	if type(seq) ~= "number" or type(part) ~= "number" or type(total) ~= "number" then
		return false
	end
	if seq < 1 or seq % 1 ~= 0 or seq > 1e6 or part < 1 or part % 1 ~= 0 or part > total or total > 1e6 then
		return false
	end
	if type(data) ~= (if packed then "buffer" else "string") then
		return false
	end
	local segment = store.Segments[seq]
	if segment == nil then
		segment = {
			Parts = {},
			Got = 0,
			Total = total,
			Lines = if type(msg.Lines) == "number" then msg.Lines else 0,
			Packed = packed,
		}
		store.Segments[seq] = segment
	end
	if segment.Total ~= total or segment.Packed ~= packed or segment.Parts[part] ~= nil then
		return false
	end
	segment.Parts[part] = data
	segment.Got += 1
	store.Last = math.max(store.Last, seq)
	if segment.Got < segment.Total then
		return false
	end
	store.Complete += 1
	store.Lines += segment.Lines
	return true
end

-- Return nil for an incomplete segment or one that fails to unpack.
local function segmentText(segment: HeldSegment?): string?
	if segment == nil or segment.Got < segment.Total then
		return nil
	end
	if not segment.Packed then
		return table.concat(segment.Parts)
	end
	local size = 0
	for i = 1, segment.Total do
		size += buffer.len(segment.Parts[i])
	end
	local joined, at = buffer.create(size), 0
	for i = 1, segment.Total do
		local slice = segment.Parts[i]
		buffer.copy(joined, at, slice)
		at += buffer.len(slice)
	end
	return Capture.Inflate(joined)
end

--- Restore server lines in segment order. Mark each incomplete or unreadable segment
--- with a line between ==== delimiters.
function Capture.HeldText(store: Held): (string, number, { number })
	local parts, missing, count = {}, {}, 0
	for seq = 1, store.Last do
		local segment = store.Segments[seq]
		local text = segmentText(segment)
		if text and segment then
			table.insert(parts, text)
			count += segment.Lines
		else
			table.insert(missing, seq)
			table.insert(
				parts,
				`==== the server's log segment {seq} did not arrive whole; its lines are not here ====\n`
			)
		end
	end
	return table.concat(parts), count, missing
end

-- Clients show this reason after SilentAfter seconds without a server message.
Capture.SILENT_REASON = "the server stopped responding"

--- Allow for slow setup, collection, calibration and attacks before declaring the
--- server silent. Another server message clears the warning.
function Capture.SilentAfter(config: any, attacks: boolean): number
	local longest = math.max(
		tonumber(config.SetupTimeout) or 0,
		tonumber(config.ResultTimeout) or 0,
		(tonumber(config.Duration) or 0) + (tonumber(config.Drain) or 0),
		Capture.SILENT_CALIBRATION
	)
	local attack = config.Attack
	if attacks and type(attack) == "table" then
		longest = math.max(
			longest,
			2 * (tonumber(attack.UploadMax) or 0) + (tonumber(attack.DrainMax) or 0),
			tonumber(attack.FrozenWait) or 0
		)
	end
	return longest + Capture.SILENT_MARGIN
end

local sink = { Url = nil :: string?, Run = "", Seq = {} :: { [string]: number }, Dir = nil :: string? }

--- The server enables the sink only after a successful ping. Without HTTP or a
--- reachable sink, the Log panel still holds the capture.
function Capture.SinkStart(url: string?, runId: string): (boolean, string)
	sink.Run = runId
	if not IS_SERVER or url == nil then
		return false, "no sink configured (Config.CaptureSink)"
	end
	local ok, reply = pcall(function()
		return HttpService:GetAsync(url .. "/signet-bench/ping", true)
	end)
	if ok and type(reply) == "string" and string.find(reply, "signet-bench-sink", 1, true) == 1 then
		sink.Url = url
		return true, reply
	end
	return false, tostring(reply)
end

function Capture.SinkActive(): boolean
	return sink.Url ~= nil
end

function Capture.SinkDir(): string?
	return sink.Dir
end

--- Send one source in chunks of SINK_CHARS characters. This yields, so call from one
--- thread at a time.
function Capture.SinkPost(source: string, list: { string }, final: boolean?)
	local url = sink.Url
	if url == nil then
		return
	end
	local chunks = Capture.Chunks(list, Capture.SINK_CHARS)
	if #chunks == 0 then
		table.insert(chunks, {})
	end
	for i, chunk in chunks do
		local seq = (sink.Seq[source] or 0) + 1
		sink.Seq[source] = seq
		local message = {
			Run = sink.Run,
			Source = source,
			Seq = seq,
			Lines = chunk,
			Final = final == true and i == #chunks,
		}
		local encoded, body = pcall(HttpService.JSONEncode, HttpService, message)
		if not encoded then
			local safe = table.create(#chunk)
			for j, line in chunk do
				safe[j] = asciiOnly(line)
			end
			message.Lines = safe
			body = HttpService:JSONEncode(message)
		end
		local ok, reply = pcall(
			HttpService.PostAsync,
			HttpService,
			url .. "/signet-bench/log",
			body,
			Enum.HttpContentType.ApplicationJson
		)
		for _, seconds in Capture.SINK_RETRY do
			if ok then
				break
			end
			warn(`[Bench] capture: a sink post failed ({reply}); trying again in {seconds} s`)
			task.wait(seconds)
			ok, reply = pcall(
				HttpService.PostAsync,
				HttpService,
				url .. "/signet-bench/log",
				body,
				Enum.HttpContentType.ApplicationJson
			)
		end
		if not ok then
			sink.Url = nil
			warn(`[Bench] capture: the sink stopped answering ({reply}); the Log panel still gets the whole log`)
			return
		end
		local dir = if type(reply) == "string" then string.match(reply, "^ok (.+)$") else nil
		if dir then
			sink.Dir = dir
		end
	end
end

return Capture
