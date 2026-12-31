--!strict
-- Tracks consecutive long server frames and attributes a sustained stall to the active
-- library or probe.

local Stall = {}

export type Rule = {
	Frame: number, -- long frame threshold in seconds
	Hold: number, -- minimum consecutive seconds in long frames
	Frames: number, -- minimum consecutive long frames
	Continue: boolean, -- false ends the batch immediately
	Settle: number, -- seconds of normal frames needed for recovery
	Recover: number, -- maximum seconds to recover
}

export type Streak = {
	Frames: number, -- consecutive long frames
	Seconds: number,
	Longest: number, -- longest frame in seconds
	Onset: any, -- turn at the start of the first long frame
	OnsetPhase: string?,
	Since: number, -- the clock when that frame began
}

export type Guard = {
	Rule: Rule,
	Last: number?,
	Turn: any, -- turn at the previous frame start
	Phase: string?,
	Streak: Streak?,
	Tripped: boolean,
}

export type Recovery = {
	Rule: Rule,
	Since: number,
	Last: number,
	Normal: number?, -- start of consecutive normal frames
	Frames: number,
	Long: number,
}

Stall.DEFAULT = table.freeze({ Frame = 2, Hold = 60, Frames = 3, Continue = true, Settle = 10, Recover = 60 }) :: Rule

--- Use defaults for missing or nonpositive numeric limits in Config.Stall.
function Stall.Rule(config: any): Rule
	local function pick(key: string): number
		local v = if type(config) == "table" then config[key] else nil
		return if type(v) == "number" and v > 0 then v else (Stall.DEFAULT :: any)[key]
	end
	local on = if type(config) == "table" then config.Continue else nil
	return {
		Frame = pick("Frame"),
		Hold = pick("Hold"),
		Frames = math.max(1, math.floor(pick("Frames"))),
		Continue = if type(on) == "boolean" then on else Stall.DEFAULT.Continue,
		Settle = pick("Settle"),
		Recover = pick("Recover"),
	}
end

function Stall.New(rule: Rule): Guard
	return { Rule = rule, Last = nil, Turn = nil, Phase = nil, Streak = nil, Tripped = false }
end

--- Charge a streak to the turn that began its first long frame, even if the guard trips
--- later.
function Stall.Frame(g: Guard, now: number, turn: any, phase: string?): Streak?
	local last, began, beganPhase = g.Last, g.Turn, g.Phase
	g.Last, g.Turn, g.Phase = now, turn, phase
	if last == nil or g.Tripped then
		return nil
	end
	local dt = now - last
	if dt <= g.Rule.Frame then
		g.Streak = nil
		return nil
	end
	local s = g.Streak
	if s == nil then
		local onsetPhase = if turn == began then phase else beganPhase
		s = { Frames = 0, Seconds = 0, Longest = 0, Onset = began, OnsetPhase = onsetPhase, Since = last }
		g.Streak = s
	end
	s.Frames += 1
	s.Seconds += dt
	s.Longest = math.max(s.Longest, dt)
	if s.Frames >= g.Rule.Frames and s.Seconds >= g.Rule.Hold then
		g.Tripped = true
		return s
	end
	return nil
end

--- Clear the guard while disarmed and after a recovery.
function Stall.Reset(g: Guard)
	g.Last, g.Turn, g.Phase, g.Streak, g.Tripped = nil, nil, nil, nil, false
end

function Stall.Recovering(rule: Rule, now: number): Recovery
	return { Rule = rule, Since = now, Last = now, Normal = nil, Frames = 0, Long = 0 }
end

--- Check each frame. Return true on recovery, false on timeout and nil while waiting.
function Stall.Recover(r: Recovery, now: number): boolean?
	r.Frames += 1
	if now - r.Last > r.Rule.Frame then
		r.Long += 1
		r.Normal = nil
	elseif r.Normal == nil then
		r.Normal = r.Last
	end
	r.Last = now
	if r.Normal and now - r.Normal >= r.Rule.Settle then
		return true
	end
	if now - r.Since >= r.Rule.Recover then
		return false
	end
	return nil
end

--- The report recognises these words for a stalled pair and each pair left unrun.
function Stall.Note(longest: number, where: string): string
	return `stalled the server (frame {string.format("%.1f", longest)} s) in {where}`
end

function Stall.NotRunNote(where: string): string
	return `not run: stalled the server in {where}`
end

return Stall
