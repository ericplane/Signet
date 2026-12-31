-- Check that adapters with bit packing preserve S4's list even when the last byte
-- contains fewer than eight flags.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("../../lune/lib/Tools")

local place = process.args[1] or "bench.rbxl"
assert(fs.isFile(place), `no built place at {place} (rojo build bench.project.json -o {place})`)
local TMP = process.env.TEMP or process.env.TMPDIR or "/tmp"
local PACKED = {
	"Signet",
	"Blink",
	"Zap",
	"BlinkBlox",
	"NetRayCompile",
	"Courier",
	"Packet",
	"QuickNet",
	"BitNet",
	"Lync",
	"Jolt",
	"Satset",
}
local HEADER = 40 -- bytes for IDs, lengths and engine framing

local tests = 0
local function is(a: any, b: any, what: string)
	if a ~= b then
		error(`{what}: {a} ~= {b}`, 2)
	end
	tests += 1
end

for _, count in { 1000, 1001 } do
	local out = `{TMP}/signet-test-bools-{os.time()}-{math.random(1e6)}`
	fs.writeDir(out)
	local argv = { "run", "bench/tools/sim/sim.luau", place, "--clock", "steps", "--libs", table.concat(PACKED, ",") }
	for _, a in { "--scenarios", "Booleans", "--set", `BoolCount={count}`, "--quiet", "--out", out } do
		table.insert(argv, a)
	end
	local result = process.exec(Tools.Path("lune"), argv)
	assert(result.ok, `the simulator failed:\n{string.sub(result.stdout .. result.stderr, -2000)}`)
	local rows = {}
	for line in string.gmatch(fs.readFile(`{out}/sim_bench_lines.txt`), "[^\n]+") do
		local json = string.match(line, "@@BENCH (%b{})")
		local r = if json then serde.decode("json", json) else nil
		if r and r.Type == "Result" then
			rows[r.Lib] = r
		end
	end
	pcall(fs.removeDir, out)
	for _, lib in PACKED do
		local r = rows[lib]
		is(r ~= nil, true, `{lib}, {count} booleans: a Result`)
		local s = r.Summary
		is(
			`{s.LossPct} {s.Invalid == true} {r.Validation.Ok}`,
			"0 false true",
			`{lib}, {count} booleans: delivered as sent`
		)
		is(s.BytesPerMsg <= count / 8 + HEADER, true, `{lib}, {count} booleans: {s.BytesPerMsg} B a message, packed`)
		if count == 1000 then
			print(string.format("%-14s %.1f B", lib, s.BytesPerMsg))
		end
	end
end
print(`test_bools_sim: {tests} checks passed`)
