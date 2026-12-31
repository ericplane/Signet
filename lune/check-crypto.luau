--!nonstrict
-- Checks the crypto kernels, their generators and numeric behaviour across devices. Run
-- `lune run lune/check-crypto -- [--full] [--only=lint,ladder] [--skip=a,b]
-- [--require-python] [--json=out.json]`.
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Tools = require("./lib/Tools")
local args = require("./lib/Args")()

assert(fs.isDir("src/Security") and fs.isDir("tools/crypto"), "run lune/check-crypto from the repository root")

local only, skip = nil, {}
local full, requirePython, jsonPath = false, process.env.SIGNET_CRYPTO_REQUIRE_PYTHON == "1", nil
for _, arg in args do
	local key, value = string.match(arg, "^%-%-([%w%-]+)=?(.*)$")
	if key == "only" then
		only = {}
		for name in string.gmatch(value, "[^,]+") do
			only[name] = true
		end
	elseif key == "skip" then
		for name in string.gmatch(value, "[^,]+") do
			skip[name] = true
		end
	elseif key == "full" then
		full = true
	elseif key == "require-python" then
		requirePython = true
	elseif key == "json" and value ~= "" then
		jsonPath = value
	else
		error("unknown argument " .. arg .. " (use --only=a,b --skip=a,b --full --require-python --json=file)")
	end
end

local Audit = require("../tools/crypto/Audit")
local Lint = require("../tools/crypto/Lint")
local Ladder = require("../tools/crypto/Ladder")
local Kats = require("../tools/crypto/Kats")
local CodecAudit = require("../tools/crypto/Codec")

local report = {}

local function findPython(): (string?, { string }, string)
	local candidates = {}
	if process.env.PYTHON and process.env.PYTHON ~= "" then
		table.insert(candidates, { process.env.PYTHON, {} })
	end
	table.insert(candidates, { "python3", {} })
	table.insert(candidates, { "python", {} })
	if process.os == "windows" then
		table.insert(candidates, { "py", { "-3" } })
	end
	local tried = {}
	for _, candidate in candidates do
		local program, prefix = candidate[1], candidate[2]
		local argv = table.clone(prefix)
		table.insert(argv, "--version")
		local ok, result = pcall(process.exec, program, argv)
		local text = if ok then (result.stdout or "") .. (result.stderr or "") else ""
		local minor = tonumber(string.match(text, "Python 3%.(%d+)"))
		if ok and result.ok and minor and minor >= 9 then
			return program, prefix, string.match(text, "Python [%d%.]+") or "Python 3"
		end
		table.insert(tried, program)
	end
	return nil, {}, table.concat(tried, ", ")
end

local function kernels()
	local python, prefix, version = findPython()
	if not python then
		local message = `Python 3.9+ not found (tried {version}; set PYTHON): generator --check not run`
		if requirePython then
			return false, message
		end
		print("  SKIPPED: " .. message)
		return nil, message
	end
	print(`  {version} ({python})`)
	local env = { STYLUA = Tools.Path("stylua"), PYTHONDONTWRITEBYTECODE = "1", PYTHONIOENCODING = "utf-8" }
	local failed, skippedVectors = {}, nil
	for _, script in { "gen_poly1305.py", "gen_x25519.py", "gen_vectors.py" } do
		local argv = table.clone(prefix)
		table.insert(argv, "tools/crypto/" .. script)
		table.insert(argv, "--check")
		local ok, result = pcall(process.exec, python, argv, { env = env, stdio = "inherit" })
		if not ok then
			table.insert(failed, `{script} (could not start: {result})`)
		elseif script == "gen_vectors.py" and result.code == 3 then
			skippedVectors = "pyca/cryptography missing: OpenSSL vectors not regenerated (pip install cryptography)"
		elseif not result.ok then
			table.insert(failed, script)
		end
	end
	report.kernels = { python = version, vectors = if skippedVectors then "skipped" else "checked" }
	if #failed > 0 then
		return false, table.concat(failed, ", ")
	end
	if skippedVectors then
		if requirePython then
			return false, skippedVectors
		end
		print("  NOTE: " .. skippedVectors)
		return true, "kernels proven and matched after LF normalisation; " .. skippedVectors
	end
	return true, "kernels proven, matched after LF normalisation; vectors and self-test answers regenerated identically"
end

local function canary()
	local missed = Audit.Canary()
	for _, line in Lint.SelfTest() do
		table.insert(missed, "lint: " .. line)
	end
	for _, line in missed do
		print("  MISSED: " .. line)
	end
	if #missed > 0 then
		return false, `{#missed} defect class(es) not detected`
	end
	return true, "emulator sees rounding, subnormals, pow, -0, bit32 range and all 7 configurations; lint rules hold"
end

local function emulation()
	local result = Audit.Run({ Quick = not full })
	report.emulation = result
	for _, line in result.failures do
		print("  FAIL: " .. line)
	end
	if #result.failures > 0 then
		return false, `{#result.failures} failure(s)`
	end
	local ops, cases = 0, 0
	for _, k in result.kernels do
		ops += k.census.ops
		cases += k.cases
	end
	return true,
		string.format(
			"%s: %d kernels, %d cases, %.1f M ops, 0 rounding, 0 mismatches in %d configurations",
			if full then "full" else "quick",
			#result.kernels,
			cases,
			ops / 1e6,
			#result.configs
		)
end

local function lint()
	local findings, allowed, files, missing = Lint.Run()
	report.lint = { findings = findings, allowed = allowed, files = files, missing = missing }
	for _, f in findings do
		print(`  {f.file}:{f.line}: {f.rule}: {f.text}`)
	end
	for _, f in allowed do
		print(`  allowed {f.file}:{f.line}: {f.rule}`)
	end
	for _, target in missing do
		print(`  missing lint target {target}`)
	end
	if #findings > 0 or #missing > 0 then
		return false, `{#findings} finding(s), {#missing} missing target(s)`
	end
	return true, `{files} files clean ({#allowed} reviewed exception)`
end

local function native()
	local result = Kats.Run()
	report.native = result
	for _, line in result.failures do
		print("  FAIL: " .. line)
	end
	if #result.failures > 0 then
		return false, `{#result.failures} known-answer failure(s)`
	end
	return true, `{result.checks} Poly1305 / ChaCha / BLAKE2s known answers under native codegen`
end

local function ladder()
	local result = Ladder.Run()
	report.ladder = result
	for _, line in result.failures do
		print("  FAIL: " .. line)
	end
	if #result.failures > 0 then
		return false, `{#result.failures} mismatch(es)`
	end
	return true,
		string.format(
			"%d KATs x 2 fields: %d sliced jobs (%d units) = one-shot (%.1fs)",
			result.kats,
			result.jobs,
			result.units,
			result.seconds
		)
end

local function codec()
	local result = CodecAudit.Run()
	report.codec = result
	for _, row in result.rows do
		local parts = {}
		for _, id in result.configs do
			table.insert(parts, `{id} {row.worst[id] or 0}`)
		end
		print(string.format("  %-22s %7d cases  failures: %s", row.check, row.cases, table.concat(parts, ", ")))
	end
	for _, line in result.failures do
		print("  FAIL: " .. line)
	end
	if #result.failures > 0 then
		return false, `{#result.failures} failure(s)`
	end
	return true,
		string.format(
			"steps, codes and varints hold: %d checks in %d configurations; canary: plain ceil differs %d times (%.1fs)",
			result.checks,
			#result.configs,
			result.canary,
			result.seconds
		)
end

local STEPS = {
	{ name = "kernels", run = kernels },
	{ name = "canary", run = canary },
	{ name = "emulation", run = emulation },
	{ name = "lint", run = lint },
	{ name = "native", run = native },
	{ name = "ladder", run = ladder },
	{ name = "codec", run = codec },
}

local results = {}
local anyFailed = false
for _, step in STEPS do
	if (only and not only[step.name]) or skip[step.name] then
		continue
	end
	print(`\n==> crypto {step.name}`)
	local started = os.clock()
	local okCall, ok, detail = pcall(step.run)
	if not okCall then
		ok, detail = false, tostring(ok)
		print("  ERROR: " .. detail)
	end
	local status = if ok == nil then "SKIP" elseif ok then "PASS" else "FAIL"
	if status == "FAIL" then
		anyFailed = true
	end
	table.insert(results, { name = step.name, status = status, detail = detail, seconds = os.clock() - started })
end

print("\nSignet check-crypto")
for _, entry in results do
	print(
		string.format(
			"  %-10s %-4s %7.1fs  %s",
			entry.name,
			entry.status,
			entry.seconds,
			if entry.detail then tostring(entry.detail) else ""
		)
	)
end

if jsonPath then
	report.steps = results
	fs.writeFile(jsonPath, serde.encode("json", report, true))
	print("wrote " .. jsonPath)
end
process.exit(if anyFailed then 1 else 0)
