--!strict
-- Writes machine-readable benchmark records and human-readable summaries to Output.

local HttpService = game:GetService("HttpService")

local Report = {}

Report.PREFIX = "@@BENCH "
-- Clients take the run ID for every record from the server's messages.
Report.RunId = nil :: string?

local function printable(s: string): string
	if string.find(s, '[%c"\\]') then
		s = string.gsub(string.gsub(string.gsub(s, '"', "'"), "\\", "/"), "%c", " ")
	end
	if utf8.len(s) == nil then
		s = string.gsub(s, "[\128-\255]", "?")
	end
	return s
end

-- Copy values for JSON. Omit functions, Instances and nonfinite numbers, round floats
-- and make strings printable.
local function clean(v: any, depth: number): any
	local tv = type(v)
	if tv == "number" then
		if v ~= v or v == math.huge or v == -math.huge then
			return nil
		end
		if v % 1 ~= 0 then
			return math.round(v * 1000) / 1000
		end
		return v
	elseif tv == "string" then
		return printable(v)
	elseif tv == "boolean" then
		return v
	elseif tv == "table" then
		if depth > 8 then
			return nil
		end
		local out = {}
		for k, x in v do
			if type(k) == "string" then
				out[printable(k)] = clean(x, depth + 1)
			elseif type(k) == "number" then
				out[k] = clean(x, depth + 1)
			end
		end
		return out
	elseif typeof(v) == "Instance" then
		return printable((v :: Instance).Name)
	end
	return nil
end

function Report.Clean(v: any): any
	return clean(v, 0)
end

function Report.Encode(record: any): string
	local ok, json = pcall(HttpService.JSONEncode, HttpService, clean(record, 0))
	if ok then
		return json
	end
	return '{"Type":"EncodeError","Error":' .. HttpService:JSONEncode(printable(tostring(json))) .. "}"
end

-- The final log can leave before Output delivers a stall record. Both peers set Echo to
-- Capture.Echo to capture each printed line immediately.
Report.Echo = nil :: ((line: string) -> ())?

function Report.Emit(record: any)
	if Report.RunId ~= nil and record.RunId == nil then
		record.RunId = Report.RunId
	end
	local line = Report.PREFIX .. Report.Encode(record)
	print(line)
	local echo = Report.Echo
	if echo then
		echo(line)
	end
end

local function pad(s: string, n: number, right: boolean?): string
	if #s >= n then
		return string.sub(s, 1, n)
	end
	if right then
		return string.rep(" ", n - #s) .. s
	end
	return s .. string.rep(" ", n - #s)
end

-- Missing supplies the text for an absent value and defaults to a dash.
export type Column = {
	Title: string,
	Width: number,
	Key: string,
	Right: boolean?,
	Format: string?,
	Missing: ((row: { [string]: any }) -> string?)?,
}

function Report.Table(columns: { Column }, rows: { { [string]: any } }): string
	local lines = {}
	local head = {}
	local rule = {}
	for _, c in columns do
		table.insert(head, pad(c.Title, c.Width, c.Right))
		table.insert(rule, string.rep("-", c.Width))
	end
	table.insert(lines, table.concat(head, " "))
	table.insert(lines, table.concat(rule, " "))
	for _, row in rows do
		local cells = {}
		for _, c in columns do
			local v = row[c.Key]
			local s: string
			if v == nil then
				s = c.Missing and c.Missing(row) or "-"
			elseif type(v) == "number" then
				s = string.format(c.Format or "%.1f", v)
			else
				s = tostring(v)
			end
			table.insert(cells, pad(s, c.Width, c.Right))
		end
		table.insert(lines, table.concat(cells, " "))
	end
	return table.concat(lines, "\n")
end

local function throttledCell(row: { [string]: any }): string?
	return if type(row.CliFrameThrottled) == "number" and row.CliFrameThrottled > 0 then "thrott" else nil
end

-- Server Output and the client leaderboard share these column keys.
Report.SummaryColumns = {
	{ Title = "Library", Width = 18, Key = "Lib" },
	{ Title = "Round", Width = 5, Key = "Round", Right = true, Format = "%d" },
	{ Title = "SrvOutKB/s", Width = 10, Key = "SrvOutKBps", Right = true, Format = "%.2f" },
	{ Title = "SrvInKB/s", Width = 9, Key = "SrvInKBps", Right = true, Format = "%.2f" },
	{ Title = "CliInKB/s", Width = 9, Key = "CliInKBps", Right = true, Format = "%.2f" },
	{ Title = "CliOutKB/s", Width = 10, Key = "CliOutKBps", Right = true, Format = "%.2f" },
	{ Title = "B/msg", Width = 7, Key = "BytesPerMsg", Right = true, Format = "%.0f" },
	{ Title = "Loss%", Width = 6, Key = "LossPct", Right = true, Format = "%.1f" },
	{ Title = "SendUs", Width = 8, Key = "SendUs", Right = true, Format = "%.1f" },
	{ Title = "SrvHB", Width = 7, Key = "SrvHeartbeat", Right = true, Format = "%.3f" },
	{ Title = "SrvMs95", Width = 7, Key = "SrvFrameP95", Right = true, Format = "%.2f" },
	{ Title = "CliFPS", Width = 6, Key = "CliFps", Right = true, Format = "%.0f", Missing = throttledCell },
	{ Title = "Low1%", Width = 6, Key = "CliLow1", Right = true, Format = "%.0f", Missing = throttledCell },
	{ Title = "RpcP50", Width = 7, Key = "RpcP50Ms", Right = true, Format = "%.1f" },
	{ Title = "RpcP99", Width = 7, Key = "RpcP99Ms", Right = true, Format = "%.1f" },
	-- One-way latency and HeartbeatTime use milliseconds.
	{ Title = "Lat50", Width = 7, Key = "LatP50Ms", Right = true, Format = "%.1f" },
	{ Title = "Lat99", Width = 7, Key = "LatP99Ms", Right = true, Format = "%.1f" },
	{ Title = "HBms", Width = 7, Key = "SrvHeartbeatMs", Right = true, Format = "%.3f" },
	-- CPU costs use milliseconds per second and average across clients.
	{ Title = "SrvCPU", Width = 7, Key = "SrvCpuMsPerSec", Right = true, Format = "%.2f" },
	{ Title = "CliCPU", Width = 7, Key = "CliCpuMsPerSec", Right = true, Format = "%.2f" },
	{ Title = "SpanSrv", Width = 7, Key = "SrvSpanCpuMsPerSec", Right = true, Format = "%.2f" },
	{ Title = "SpanCli", Width = 7, Key = "CliSpanCpuMsPerSec", Right = true, Format = "%.2f" },
	{
		Title = "CliFrm",
		Width = 7,
		Key = "CliFrameCostMs",
		Right = true,
		Format = "%.3f",
		Missing = function(row)
			return throttledCell(row)
				or if type(row.CliFrameCapped) == "number" and row.CliFrameCapped > 0 then "capped" else nil
		end,
	},
	{ Title = "Note", Width = 24, Key = "Note" },
} :: { Column }

-- X1 to X5 report server and handler deliveries, logs, frame time and Lua memory during
-- the attack and normal deliveries afterwards.
Report.SecurityColumns = {
	{ Title = "Library", Width = 18, Key = "Lib" },
	{ Title = "Round", Width = 5, Key = "Round", Right = true, Format = "%d" },
	{ Title = "Sent", Width = 6, Key = "Sent", Right = true, Format = "%d" },
	{ Title = "AtRemote", Width = 8, Key = "ReachedRemote", Right = true, Format = "%d" },
	{ Title = "Handler", Width = 7, Key = "ReachedHandler", Right = true, Format = "%d" },
	{ Title = "Invalid", Width = 7, Key = "InvalidValues", Right = true, Format = "%d" },
	{ Title = "SrvErr", Width = 6, Key = "ServerErrors", Right = true, Format = "%d" },
	{ Title = "SrvWarn", Width = 7, Key = "ServerWarnings", Right = true, Format = "%d" },
	{ Title = "Ms99", Width = 7, Key = "SrvFrameP99Ms", Right = true, Format = "%.1f" },
	{ Title = "MsMax", Width = 7, Key = "SrvFrameMaxMs", Right = true, Format = "%.1f" },
	{ Title = "LuaKB", Width = 8, Key = "LuaKBPeak", Right = true, Format = "%.0f" },
	{ Title = "RecovMs", Width = 7, Key = "RecoverMs", Right = true, Format = "%.0f" },
	{ Title = "After", Width = 5, Key = "NormalAfter", Right = true, Format = "%d" },
	-- Final counts normal deliveries after any reset or wait. X5 takes the minimum
	-- across variants.
	{ Title = "Final", Width = 5, Key = "FinalNormalAfter", Right = true, Format = "%d" },
	{ Title = "Note", Width = 40, Key = "Note" },
} :: { Column }

--- Choose security columns for X labels and summary columns otherwise.
function Report.ColumnsFor(label: string?): { Column }
	if type(label) == "string" and string.sub(label, 1, 1) == "X" then
		return Report.SecurityColumns
	end
	return Report.SummaryColumns
end

return Report
