--!strict
-- Describes a member and its schema in one readable line, so a wrong option or codec
-- shows up in the failure message.
local Signet = game:GetService("ReplicatedStorage").Packages.Signet
local Canon = require(Signet.Schema.Canon)

local function num(v: number): string
	return if v % 1 == 0 then string.format("%d", v) else string.format("%.17g", v)
end

local function schemaText(single: any, args: { any }?): string
	if args then
		local parts = {}
		for _, node in args do
			table.insert(parts, Canon.Text(node))
		end
		return `({table.concat(parts, ",")})`
	end
	return if single then Canon.Text(single) else "none"
end

return function(member: any): string
	local opts = member.Options
	local parts: { string } = { member.Kind, opts.Delivery }
	local function add(present: any, text: string)
		if present then
			table.insert(parts, text)
		end
	end
	add(opts.Hot, "hot")
	add(opts.LatestKey, `key={opts.LatestKey}`)
	add(opts.Chunk, "chunk")
	add(opts.Broadcast ~= "Auto", `broadcast={opts.Broadcast}`)
	add(opts.Priority ~= "Normal", `priority={opts.Priority}`)
	if opts.RateLimit then
		add(true, `rate={num(opts.RateLimit.PerSecond)}/{num(opts.RateLimit.Burst)}`)
	end
	add(opts.Cost ~= 1, `cost={num(opts.Cost)}`)
	add(opts.AllowUnknown, "allowunknown")
	add(opts.AllowCustom, "allowcustom")
	add(opts.Delta, "delta")
	local args = if member.Tuple then member.Args else nil
	if member.Kind == "Call" or member.Kind == "CallClient" then
		add(opts.Idempotent, "idempotent")
		add(true, `inflight={num(opts.InFlight)}`)
		add(true, `request={schemaText(member.RequestSchema, args)}`)
		add(true, `response={schemaText(member.ResponseSchema, nil)}`)
	else
		add(true, `payload={schemaText(member.Schema, args)}`)
	end
	return table.concat(parts, " ")
end
