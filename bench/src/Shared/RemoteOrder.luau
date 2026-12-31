--!strict
-- Checks whether reliable fires on two remotes arrive in the order the server sent
-- them.

local RemoteOrder = {}

RemoteOrder.PER_FRAME = 50

-- Next tracks the expected arrival. Pair n puts A at 2n - 1 and B at 2n.
export type Log = { Pairs: number, Next: number, Arrived: number, OutOfOrder: number, First: string? }

function RemoteOrder.NewLog(pairs: number): Log
	return { Pairs = pairs, Next = 1, Arrived = 0, OutOfOrder = 0, First = nil }
end

--- Record a numbered arrival on A or B and return true when all pairs have arrived.
function RemoteOrder.Arrive(log: Log, remote: string, n: number): boolean
	local at = 2 * n - (if remote == "A" then 1 else 0)
	log.Arrived += 1
	if at ~= log.Next then
		log.OutOfOrder += 1
		log.First = log.First
			or `{remote}{n} arrived where {if log.Next % 2 == 1 then "A" else "B"}{(log.Next + 1) // 2} was due`
	end
	log.Next = at + 1
	return log.Arrived >= 2 * log.Pairs
end

function RemoteOrder.Report(log: Log): { [string]: any }
	return { Pairs = log.Pairs, Arrived = log.Arrived, OutOfOrder = log.OutOfOrder, First = log.First }
end

--- Send A then B to every player for each pair. Call wait after each frame's quota.
function RemoteOrder.Send(a: RemoteEvent, b: RemoteEvent, players: { Player }, pairs: number, wait: () -> ())
	local n = 0
	while n < pairs do
		for _ = 1, math.min(RemoteOrder.PER_FRAME, pairs - n) do
			n += 1
			for _, player in players do
				a:FireClient(player, n)
				b:FireClient(player, n)
			end
		end
		wait()
	end
end

--- Format one line for Output and the results.
function RemoteOrder.Text(report: any): string
	if type(report) ~= "table" or type(report.Arrived) ~= "number" then
		return "no reply"
	elseif report.Arrived < 2 * report.Pairs then
		return `{report.Arrived} of {2 * report.Pairs} arrived in time`
	elseif report.OutOfOrder == 0 then
		return `{report.Pairs} pairs arrived in fire order`
	end
	return `{report.OutOfOrder} of {2 * report.Pairs} arrivals out of fire order (first: {report.First})`
end

return RemoteOrder
