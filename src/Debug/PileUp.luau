--!optimize 1
--!strict
-- Signet owns its listeners, so a GUI or tool script that restarts on respawn can add
-- another listener each time. Studio warns when one line keeps connecting while its
-- earlier listeners remain active.

local Shapes = require(script.Parent.Parent.Core.Shapes)
local Log = require(script.Parent.Parent.Features.Log)
local Tab = require(script.Parent.Parent.Sched.Tab)

local PileUp = {}

local MANY = 10 -- listeners from one line in separate frames
local WINDOW = 64 -- most recent listeners to compare

local madeAt: { [Shapes.Listener]: number } = setmetatable({}, { __mode = "k" }) :: any

local function report(rt: Shapes.Runtime, ms: Shapes.MemberState, source: string, line: number, text: string)
	local key = `LISTENERS_PILE_UP:{ms.FullName}:{source}:{line}`
	Log.OncePer(rt, key, "LISTENERS_PILE_UP", "Warn", `Signet: {ms.FullName}: {text}`, ms.FullName)
end

--- Expects the connected listeners from oldest to newest, the one just made for
--- callback among them.
function PileUp.Check(
	rt: Shapes.Runtime,
	ms: Shapes.MemberState,
	listeners: { Shapes.Listener },
	callback: (...any) -> ...any
): ()
	local at = #listeners
	while at > 0 and (listeners[at].Callback ~= callback or madeAt[listeners[at]] ~= nil) do
		at -= 1
	end
	if at == 0 then
		return -- Once already consumed by a queued event
	end
	Tab.CatchUp(rt)
	local last = rt.Frame
	madeAt[listeners[at]] = last
	local source, line = debug.info(callback, "sl")
	if line < 1 then
		return -- built-in function
	end
	local replaced = rt.Host.Replaced
	local count = 1
	for i = at - 1, math.max(1, at - WINDOW), -1 do
		local old = listeners[i]
		local made = madeAt[old]
		if made == nil or made == last then
			-- Connections in one frame can come from a loop over objects.
			continue
		end
		local oldSource, oldLine = debug.info(old.Callback, "sl")
		if oldLine ~= line or oldSource ~= source then
			continue
		end
		if count == 1 and replaced ~= nil and replaced(old.Callback, callback) then
			report(
				rt,
				ms,
				source,
				line,
				`the listener at {source}:{line} is connected again, and the one from before is still there although its script is gone: the next event runs both. A Signet connection outlives the script that made it. Connect in a script that is not reset (in StarterPlayerScripts, or in a ScreenGui with ResetOnSpawn off), or keep the connection in a ModuleScript and disconnect it before you connect again.`
			)
			return
		end
		count += 1
		last = made
	end
	if count > MANY then
		report(
			rt,
			ms,
			source,
			line,
			`{count} listeners from {source}:{line} are connected, each made in another frame: the next event runs them all. If that line runs again after a respawn or a reset, disconnect the old connection first. One listener per object is fine; this is said once.`
		)
	end
end

return PileUp
