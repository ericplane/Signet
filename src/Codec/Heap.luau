--!native
--!optimize 2
--!strict
-- The encoder and decoder charge the same number of bytes for each retained table.

local Heap = {}

Heap.ChargeTable = 48 -- bytes for a table without a hash part
Heap.ChargeNode = 32 -- bytes per hash node
Heap.ChargeSlot = 16 -- bytes per array slot

local CHARGE_TABLE = Heap.ChargeTable
local CHARGE_NODE = Heap.ChargeNode
local CHARGE_SLOT = Heap.ChargeSlot

--- Hash nodes round up to a power of two.
function Heap.TableRetained(keys: number, slots: number): number
	local nodes = 0
	if keys > 0 then
		nodes = 1
		while nodes < keys do
			nodes *= 2
		end
	end
	return CHARGE_TABLE + CHARGE_NODE * nodes + CHARGE_SLOT * slots
end

return Heap
