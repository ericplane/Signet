--!strict
--!native
--!optimize 2
--!nolint LocalShadow
--#selene: allow(shadowing)
-- Name: Server
-- Purpose: Generated runtime for server networking
-- Generated-by: NetRay-Compiler
-- Version: 0.2.1

local Types = require(script.Parent.Types)
type u8 = typeof(Types.u8)
type i8 = typeof(Types.i8)
type u16 = typeof(Types.u16)
type i16 = typeof(Types.i16)
type u32 = typeof(Types.u32)
type i32 = typeof(Types.i32)
type f16 = typeof(Types.f16)
type f32 = typeof(Types.f32)
type f64 = typeof(Types.f64)
type NetRoot = typeof(Types.NetServer)
type NetStats = typeof(Types.NetStats)
type Connection = typeof(Types.Connection)
type Entity = typeof(Types.Entity)
type Guild = typeof(Types.Guild)
type Settings = typeof(Types.Settings)
type Mixed = typeof(Types.Mixed)
type Item = typeof(Types.Item)
type InventoryData = typeof(Types.InventoryData)
type UploadData = typeof(Types.UploadData)
type Net_Entities_reliable_ServerApi = typeof(Types.Net_Entities_reliable_ServerApi)
type Net_Entities_reliable_ServerEventCallback = typeof(Types.Net_Entities_reliable_ServerEventCallback)
type Net_Bools_reliable_ServerApi = typeof(Types.Net_Bools_reliable_ServerApi)
type Net_Bools_reliable_ServerEventCallback = typeof(Types.Net_Bools_reliable_ServerEventCallback)
type Net_MixedDown_reliable_ServerApi = typeof(Types.Net_MixedDown_reliable_ServerApi)
type Net_MixedDown_reliable_ServerEventCallback = typeof(Types.Net_MixedDown_reliable_ServerEventCallback)
type Net_MixedUp_reliable_ServerApi = typeof(Types.Net_MixedUp_reliable_ServerApi)
type Net_MixedUp_reliable_ServerEventCallback = typeof(Types.Net_MixedUp_reliable_ServerEventCallback)
type Net_Small_reliable_ServerApi = typeof(Types.Net_Small_reliable_ServerApi)
type Net_Small_reliable_ServerEventCallback = typeof(Types.Net_Small_reliable_ServerEventCallback)
type Net_Echo_function_ServerApi = typeof(Types.Net_Echo_function_ServerApi)
type Net_Echo_function_ServerFunctionCallback = typeof(Types.Net_Echo_function_ServerFunctionCallback)
type Net_Inventory_reliable_ServerApi = typeof(Types.Net_Inventory_reliable_ServerApi)
type Net_Inventory_reliable_ServerEventCallback = typeof(Types.Net_Inventory_reliable_ServerEventCallback)
type Net_Upload_reliable_ServerApi = typeof(Types.Net_Upload_reliable_ServerApi)
type Net_Upload_reliable_ServerEventCallback = typeof(Types.Net_Upload_reliable_ServerEventCallback)

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
-- Roblox can collect the last reference to a connected Player, which would empty the weak tables below.
local ConnectedPlayers = {}
Players.PlayerAdded:Connect(function(player) ConnectedPlayers[player] = true end)
Players.PlayerRemoving:Connect(function(player) ConnectedPlayers[player] = nil end)
for _, player in Players:GetPlayers() do ConnectedPlayers[player] = true end

local function FindOrCreateRemote(className, remoteName)
    local existing = ReplicatedStorage:FindFirstChild(remoteName)
    if existing ~= nil then
        if existing.ClassName ~= className then
            error(("Remote '%s' exists as '%s', expected '%s'"):format(remoteName, existing.ClassName, className))
        end
        return existing
    end
    local remote = Instance.new(className)
    remote.Name = remoteName
    remote.Parent = ReplicatedStorage
    return remote
end

local Reliable = FindOrCreateRemote("RemoteEvent", "BENCH_NETRAY_RELIABLE") :: RemoteEvent
local Unreliable = FindOrCreateRemote("UnreliableRemoteEvent", "BENCH_NETRAY_UNRELIABLE") :: UnreliableRemoteEvent
local FunctionRemote = FindOrCreateRemote("RemoteFunction", "BENCH_NETRAY_FUNCTION") :: RemoteFunction

local function WithCount(...)
    return select("#", ...), ...
end

local MAX_BATCH_MESSAGES = 65535
local DEFAULT_ARENA_CAPACITY = 256
local MaxBatchBytes = math.huge
local MaxUnreliableBytes = 1000
local MaxPollingMessages = math.huge
local MaxDecodeWork = math.huge
local LastErrorTime = -math.huge
local function ReportError(message)
    local now = os.clock()
    if now - LastErrorTime >= 1 then LastErrorTime = now; warn(message) end
end
local ReceiveBudgets = setmetatable({}, { __mode = "k" })
local function Admit(player, byteCost, messageCost)
    return true
end
local create = buffer.create
local copy = buffer.copy
local len = buffer.len
local writeu8 = buffer.writeu8
local writeu16 = buffer.writeu16
local writeu32 = buffer.writeu32
local function writef16(payload, offset, value)
    local sign = 0
    if value < 0 or (value == 0 and 1 / value < 0) then
        sign = 32768
        value = -value
    end
    if value ~= value then
        writeu16(payload, offset, sign + 32256)
        return
    end
    if value == math.huge then
        writeu16(payload, offset, sign + 31744)
        return
    end
    if value == 0 then
        writeu16(payload, offset, sign)
        return
    end
    local fraction, exponent = math.frexp(value)
    local exp = exponent - 1
    local mant = fraction * 2 - 1
    local halfExp = exp + 15
    local halfMant
    if halfExp <= 0 then
        local scaled = value / (2 ^ -24)
        halfMant = math.floor(scaled)
        local remainder = scaled - halfMant
        if remainder > 0.5 or (remainder == 0.5 and halfMant % 2 ~= 0) then halfMant += 1 end
        writeu16(payload, offset, sign + halfMant)
        return
    end
    if halfExp >= 31 then
        writeu16(payload, offset, sign + 31744)
        return
    end
    local scaled = mant * 1024
    halfMant = math.floor(scaled)
    local remainder = scaled - halfMant
    if remainder > 0.5 or (remainder == 0.5 and halfMant % 2 ~= 0) then halfMant += 1 end
    if halfMant >= 1024 then
        halfMant = 0
        halfExp += 1
        if halfExp >= 31 then
            writeu16(payload, offset, sign + 31744)
            return
        end
    end
    writeu16(payload, offset, sign + halfExp * 1024 + halfMant)
end

local writef32 = buffer.writef32
local writestring = buffer.writestring
local readu8 = buffer.readu8
local readu16 = buffer.readu16
local readu32 = buffer.readu32

local readf32 = buffer.readf32
local readstring = buffer.readstring
local band = bit32.band
local bor = bit32.bor
local rshift = bit32.rshift
local lshift = bit32.lshift

local ERR_BOUNDS = "E_BOUNDS"
local ERR_SCHEMA = "E_SCHEMA"
local ERR_TAG = "E_TAG"
local ERR_TYPE = "E_TYPE"
local SEGMENT_MARKER_ID = 0

local function VarUIntSize(value)
    if value < 128 then return 1 end
    if value < 16384 then return 2 end
    if value < 2097152 then return 3 end
    if value < 268435456 then return 4 end
    return 5
end

local function WriteVarUInt(payload, offset, value)
    if value < 128 then
        writeu8(payload, offset, value)
        return offset + 1
    end
    if value < 16384 then
        writeu8(payload, offset, bor(band(value, 127), 128))
        writeu8(payload, offset + 1, band(rshift(value, 7), 127))
        return offset + 2
    end
    if value < 2097152 then
        writeu8(payload, offset, bor(band(value, 127), 128))
        writeu8(payload, offset + 1, bor(band(rshift(value, 7), 127), 128))
        writeu8(payload, offset + 2, band(rshift(value, 14), 127))
        return offset + 3
    end
    if value < 268435456 then
        writeu8(payload, offset, bor(band(value, 127), 128))
        writeu8(payload, offset + 1, bor(band(rshift(value, 7), 127), 128))
        writeu8(payload, offset + 2, bor(band(rshift(value, 14), 127), 128))
        writeu8(payload, offset + 3, band(rshift(value, 21), 127))
        return offset + 4
    end
    writeu8(payload, offset, bor(band(value, 127), 128))
    writeu8(payload, offset + 1, bor(band(rshift(value, 7), 127), 128))
    writeu8(payload, offset + 2, bor(band(rshift(value, 14), 127), 128))
    writeu8(payload, offset + 3, bor(band(rshift(value, 21), 127), 128))
    writeu8(payload, offset + 4, band(rshift(value, 28), 15))
    return offset + 5
end

local function ReadVarUInt(payload, payloadLength, offset)
    local next1 = offset + 1
    if next1 > payloadLength then error(ERR_BOUNDS) end
    local b1 = readu8(payload, offset)
    if b1 < 128 then return b1, next1 end
    local next2 = next1 + 1
    if next2 > payloadLength then error(ERR_BOUNDS) end
    local b2 = readu8(payload, next1)
    local value = band(b1, 127) + lshift(band(b2, 127), 7)
    if b2 < 128 then return value, next2 end
    local next3 = next2 + 1
    if next3 > payloadLength then error(ERR_BOUNDS) end
    local b3 = readu8(payload, next2)
    value += lshift(band(b3, 127), 14)
    if b3 < 128 then return value, next3 end
    local next4 = next3 + 1
    if next4 > payloadLength then error(ERR_BOUNDS) end
    local b4 = readu8(payload, next3)
    value += lshift(band(b4, 127), 21)
    if b4 < 128 then return value, next4 end
    local next5 = next4 + 1
    if next5 > payloadLength then error(ERR_BOUNDS) end
    local b5 = readu8(payload, next4)
    if b5 >= 16 then error(ERR_SCHEMA) end
    value += lshift(b5, 28)
    return value, next5
end

local function CreateConnection(disconnectFn: () -> ()): Connection
    local active = true
    local connection = {} :: any
    connection.Connected = true
    function connection:Disconnect()
        if not active then
            return
        end
        active = false
        connection.Connected = false
        disconnectFn()
    end
    return connection :: Connection
end

local APIs = {}
local MAX_RELIABLE_ID = 7
local MAX_UNRELIABLE_ID = 0
local MAX_FUNCTION_ID = 1
local RELIABLE_DISPATCH = table.create(MAX_RELIABLE_ID)
local UNRELIABLE_DISPATCH = table.create(MAX_UNRELIABLE_ID)
local FUNCTION_DISPATCH = table.create(MAX_FUNCTION_ID)

local RELIABLE_ARENA_CAPACITY = 0
local RELIABLE_ARENA = create(RELIABLE_ARENA_CAPACITY)
local RELIABLE_CURSOR = 0
local RELIABLE_QUEUE_SIZE = 0
local RELIABLE_DROPPED = 0
local RELIABLE_ENDS = {}
local RELIABLE_IDS = {}
local function FlushReliable()
    if RELIABLE_QUEUE_SIZE == 0 then return end
    local outputSize = RELIABLE_CURSOR
    local index = 1
    while index <= RELIABLE_QUEUE_SIZE do
        local last = index
        local messageId = RELIABLE_IDS[index]
        while last < RELIABLE_QUEUE_SIZE and RELIABLE_IDS[last + 1] == messageId do last += 1 end
        local count = last - index + 1
        local savings = count * 1 - (2 * 1 + VarUIntSize(count))
        if savings > 0 then outputSize -= savings end
        index = last + 1
    end
    local payloadToSend = create(outputSize)
    local outputOffset = 0
    local sourceOffset = 0
    index = 1
    while index <= RELIABLE_QUEUE_SIZE do
        local last = index
        local messageId = RELIABLE_IDS[index]
        while last < RELIABLE_QUEUE_SIZE and RELIABLE_IDS[last + 1] == messageId do last += 1 end
        local count = last - index + 1
        if count * 1 > 2 * 1 + VarUIntSize(count) then
            writeu8(payloadToSend, outputOffset, SEGMENT_MARKER_ID)
            writeu8(payloadToSend, outputOffset + 1, messageId)
            outputOffset = WriteVarUInt(payloadToSend, outputOffset + 2 * 1, count)
            for bodyIndex = index, last do
                local bodyStart = sourceOffset + 1
                local bodyEnd = RELIABLE_ENDS[bodyIndex]
                local bodySize = bodyEnd - bodyStart
                copy(payloadToSend, outputOffset, RELIABLE_ARENA, bodyStart, bodySize)
                outputOffset += bodySize
                sourceOffset = bodyEnd
            end
        else
            local runEnd = RELIABLE_ENDS[last]
            local runSize = runEnd - sourceOffset
            copy(payloadToSend, outputOffset, RELIABLE_ARENA, sourceOffset, runSize)
            outputOffset += runSize
            sourceOffset = runEnd
        end
        index = last + 1
    end
    RELIABLE_CURSOR = 0
    RELIABLE_QUEUE_SIZE = 0
    table.clear(RELIABLE_ENDS)
    table.clear(RELIABLE_IDS)
    Reliable:FireAllClients(payloadToSend)
end

local UNRELIABLE_ARENA_CAPACITY = 0
local UNRELIABLE_ARENA = create(UNRELIABLE_ARENA_CAPACITY)
local UNRELIABLE_CURSOR = 0
local UNRELIABLE_QUEUE_SIZE = 0
local UNRELIABLE_DROPPED = 0
local UNRELIABLE_ENDS = {}
local UNRELIABLE_IDS = {}
local function FlushUnreliable()
    if UNRELIABLE_QUEUE_SIZE == 0 then return end
    local outputSize = UNRELIABLE_CURSOR
    local index = 1
    while index <= UNRELIABLE_QUEUE_SIZE do
        local last = index
        local messageId = UNRELIABLE_IDS[index]
        while last < UNRELIABLE_QUEUE_SIZE and UNRELIABLE_IDS[last + 1] == messageId do last += 1 end
        local count = last - index + 1
        local savings = count * 1 - (2 * 1 + VarUIntSize(count))
        if savings > 0 then outputSize -= savings end
        index = last + 1
    end
    local payloadToSend = create(outputSize)
    local outputOffset = 0
    local sourceOffset = 0
    index = 1
    while index <= UNRELIABLE_QUEUE_SIZE do
        local last = index
        local messageId = UNRELIABLE_IDS[index]
        while last < UNRELIABLE_QUEUE_SIZE and UNRELIABLE_IDS[last + 1] == messageId do last += 1 end
        local count = last - index + 1
        if count * 1 > 2 * 1 + VarUIntSize(count) then
            writeu8(payloadToSend, outputOffset, SEGMENT_MARKER_ID)
            writeu8(payloadToSend, outputOffset + 1, messageId)
            outputOffset = WriteVarUInt(payloadToSend, outputOffset + 2 * 1, count)
            for bodyIndex = index, last do
                local bodyStart = sourceOffset + 1
                local bodyEnd = UNRELIABLE_ENDS[bodyIndex]
                local bodySize = bodyEnd - bodyStart
                copy(payloadToSend, outputOffset, UNRELIABLE_ARENA, bodyStart, bodySize)
                outputOffset += bodySize
                sourceOffset = bodyEnd
            end
        else
            local runEnd = UNRELIABLE_ENDS[last]
            local runSize = runEnd - sourceOffset
            copy(payloadToSend, outputOffset, UNRELIABLE_ARENA, sourceOffset, runSize)
            outputOffset += runSize
            sourceOffset = runEnd
        end
        index = last + 1
    end
    UNRELIABLE_CURSOR = 0
    UNRELIABLE_QUEUE_SIZE = 0
    table.clear(UNRELIABLE_ENDS)
    table.clear(UNRELIABLE_IDS)
    Unreliable:FireAllClients(payloadToSend)
end

local RELIABLE_TARGETS = {}
local RELIABLE_TARGET_IDS = {}
local RELIABLE_TARGET_COUNT = 0
local RELIABLE_TARGET_ARENA = create(DEFAULT_ARENA_CAPACITY)
local function FlushReliableTargets()
    if next(RELIABLE_TARGET_IDS) == nil then return end
    local pending = RELIABLE_TARGETS
    RELIABLE_TARGETS, RELIABLE_TARGET_COUNT = {}, 0
    table.clear(RELIABLE_TARGET_IDS)
    for player, queue in pending do
        local total = #queue
        local first = 1
        while first <= total do
            local last = first
            local bytes = len(queue[first][1])
            while last < total and last - first + 1 < MAX_BATCH_MESSAGES do
                local nextBytes = bytes + len(queue[last + 1][1])
                if nextBytes > MaxBatchBytes then break end
                bytes = nextBytes
                last += 1
            end
            if bytes > len(RELIABLE_TARGET_ARENA) then
                RELIABLE_TARGET_ARENA = create(math.max(bytes, len(RELIABLE_TARGET_ARENA) * 2))
            end
            local arena = RELIABLE_TARGET_ARENA
            local offset = 0
            local index = first
            while index <= last do
                local id = queue[index][2]
                local runEnd = index
                while runEnd < last and queue[runEnd + 1][2] == id do runEnd += 1 end
                local count = runEnd - index + 1
                local grouped = count * 1 > 2 * 1 + VarUIntSize(count)
                if grouped then
                    writeu8(arena, offset, SEGMENT_MARKER_ID)
                    writeu8(arena, offset + 1, id)
                    offset = WriteVarUInt(arena, offset + 2 * 1, count)
                end
                for recordIndex = index, runEnd do
                    if not grouped then
                        writeu8(arena, offset, id)
                        offset += 1
                    end
                    local body = queue[recordIndex][1]
                    local bodyBytes = len(body) - 1
                    copy(arena, offset, body, 1, bodyBytes)
                    offset += bodyBytes
                end
                index = runEnd + 1
            end
            local payload = create(offset)
            copy(payload, 0, arena, 0, offset)
            local ok, failure = pcall(Reliable.FireClient, Reliable, player, payload)
            if not ok then
                RELIABLE_DROPPED += last - first + 1
                ReportError(failure)
            end
            first = last + 1
        end
    end
end
local function QueueReliableTarget(player, record)
    local queue = RELIABLE_TARGETS[player]
    if queue == nil then queue = {}; RELIABLE_TARGETS[player] = queue end
    queue[#queue + 1] = record
    RELIABLE_TARGET_IDS[record[2]] = true
    RELIABLE_TARGET_COUNT += 1
end
Players.PlayerRemoving:Connect(function(player)
    local queue = RELIABLE_TARGETS[player]
    if queue then RELIABLE_TARGET_COUNT -= #queue; RELIABLE_TARGETS[player] = nil end
end)

local UNRELIABLE_TARGETS = {}
local UNRELIABLE_TARGET_IDS = {}
local UNRELIABLE_TARGET_COUNT = 0
local UNRELIABLE_TARGET_ARENA = create(DEFAULT_ARENA_CAPACITY)
local function FlushUnreliableTargets()
    if next(UNRELIABLE_TARGET_IDS) == nil then return end
    local pending = UNRELIABLE_TARGETS
    UNRELIABLE_TARGETS, UNRELIABLE_TARGET_COUNT = {}, 0
    table.clear(UNRELIABLE_TARGET_IDS)
    for player, queue in pending do
        local total = #queue
        local first = 1
        while first <= total do
            local last = first
            local bytes = len(queue[first][1])
            while last < total and last - first + 1 < MAX_BATCH_MESSAGES do
                local nextBytes = bytes + len(queue[last + 1][1])
                if nextBytes > MaxUnreliableBytes then break end
                bytes = nextBytes
                last += 1
            end
            if bytes > len(UNRELIABLE_TARGET_ARENA) then
                UNRELIABLE_TARGET_ARENA = create(math.max(bytes, len(UNRELIABLE_TARGET_ARENA) * 2))
            end
            local arena = UNRELIABLE_TARGET_ARENA
            local offset = 0
            local index = first
            while index <= last do
                local id = queue[index][2]
                local runEnd = index
                while runEnd < last and queue[runEnd + 1][2] == id do runEnd += 1 end
                local count = runEnd - index + 1
                local grouped = count * 1 > 2 * 1 + VarUIntSize(count)
                if grouped then
                    writeu8(arena, offset, SEGMENT_MARKER_ID)
                    writeu8(arena, offset + 1, id)
                    offset = WriteVarUInt(arena, offset + 2 * 1, count)
                end
                for recordIndex = index, runEnd do
                    if not grouped then
                        writeu8(arena, offset, id)
                        offset += 1
                    end
                    local body = queue[recordIndex][1]
                    local bodyBytes = len(body) - 1
                    copy(arena, offset, body, 1, bodyBytes)
                    offset += bodyBytes
                end
                index = runEnd + 1
            end
            local payload = create(offset)
            copy(payload, 0, arena, 0, offset)
            local ok, failure = pcall(Unreliable.FireClient, Unreliable, player, payload)
            if not ok then
                UNRELIABLE_DROPPED += last - first + 1
                ReportError(failure)
            end
            first = last + 1
        end
    end
end
local function QueueUnreliableTarget(player, record)
    local queue = UNRELIABLE_TARGETS[player]
    if queue == nil then queue = {}; UNRELIABLE_TARGETS[player] = queue end
    queue[#queue + 1] = record
    UNRELIABLE_TARGET_IDS[record[2]] = true
    UNRELIABLE_TARGET_COUNT += 1
end
Players.PlayerRemoving:Connect(function(player)
    local queue = UNRELIABLE_TARGETS[player]
    if queue then UNRELIABLE_TARGET_COUNT -= #queue; UNRELIABLE_TARGETS[player] = nil end
end)

do
local Net_Entities_reliable_1: Net_Entities_reliable_ServerApi = {} :: Net_Entities_reliable_ServerApi
local MESSAGE_ID_Net_Entities_reliable_1 = 1

local function Encode_Net_Entities_reliable_1(p_data)
    local prefixSize = 0
    local varSize = 0
    local arrayLen_1 = #p_data
    if arrayLen_1 > 128 then error(ERR_SCHEMA) end
    if arrayLen_1 > 128 then
        error(ERR_SCHEMA)
    end
    prefixSize += 1
    for arrayIndex_2 = 1, arrayLen_1 do
        varSize += 2
        local vectorValue_4 = p_data[arrayIndex_2].pos
        varSize += 12
        local vectorValue_5 = p_data[arrayIndex_2].rot
        varSize += 6
        varSize += 1
        varSize += 1
        varSize += 1
        varSize += 1
        varSize += 1
    end
    local totalSize = 1 + prefixSize + varSize
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Entities_reliable_1)
    local prefixOffset = 1
    local fixedOffset = prefixOffset + prefixSize
    local varOffset = fixedOffset
    writeu8(payload, prefixOffset, arrayLen_1)
    prefixOffset += 1
    for arrayIndex_6 = 1, arrayLen_1 do
        writeu16(payload, varOffset, p_data[arrayIndex_6].id)
        varOffset += 2
        local vectorValue_7 = p_data[arrayIndex_6].pos
        writef32(payload, varOffset, vectorValue_7.X)
        varOffset += 4
        writef32(payload, varOffset, vectorValue_7.Y)
        varOffset += 4
        writef32(payload, varOffset, vectorValue_7.Z)
        varOffset += 4
        local vectorValue_8 = p_data[arrayIndex_6].rot
        writef16(payload, varOffset, vectorValue_8.X)
        varOffset += 2
        writef16(payload, varOffset, vectorValue_8.Y)
        varOffset += 2
        writef16(payload, varOffset, vectorValue_8.Z)
        varOffset += 2
        writeu8(payload, varOffset, p_data[arrayIndex_6].hp)
        varOffset += 1
        writeu8(payload, varOffset, p_data[arrayIndex_6].alive and 1 or 0)
        varOffset += 1
        writeu8(payload, varOffset, p_data[arrayIndex_6].crouching and 1 or 0)
        varOffset += 1
        writeu8(payload, varOffset, p_data[arrayIndex_6].sprinting and 1 or 0)
        varOffset += 1
        writeu8(payload, varOffset, p_data[arrayIndex_6].grounded and 1 or 0)
        varOffset += 1
    end
    return payload
end

local Handler_Net_Entities_reliable_1: ((player: Player, data: { Entity }) -> ())? = nil
local HandlerToken_Net_Entities_reliable_1 = 0

function Net_Entities_reliable_1.FireAll(p_data: { Entity }): boolean
    local __nr_prefixSize = 0
    local __nr_varSize = 0
    local arrayLen_1 = #p_data
    if arrayLen_1 > 128 then error(ERR_SCHEMA) end
    if arrayLen_1 > 128 then
        error(ERR_SCHEMA)
    end
    __nr_prefixSize += 1
    for arrayIndex_2 = 1, arrayLen_1 do
        __nr_varSize += 2
        local vectorValue_4 = p_data[arrayIndex_2].pos
        __nr_varSize += 12
        local vectorValue_5 = p_data[arrayIndex_2].rot
        __nr_varSize += 6
        __nr_varSize += 1
        __nr_varSize += 1
        __nr_varSize += 1
        __nr_varSize += 1
        __nr_varSize += 1
    end
    local __nr_totalSize = 1 + __nr_prefixSize + __nr_varSize
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Entities_reliable_1] then FlushReliable(); FlushReliableTargets() end
    if RELIABLE_QUEUE_SIZE >= MAX_BATCH_MESSAGES or RELIABLE_CURSOR + __nr_totalSize > MaxBatchBytes then FlushReliable() end
    local __nr_base = RELIABLE_CURSOR
    local __nr_required = __nr_base + __nr_totalSize
    if __nr_required > RELIABLE_ARENA_CAPACITY then
        local nextCapacity = math.max(DEFAULT_ARENA_CAPACITY, RELIABLE_ARENA_CAPACITY)
        while nextCapacity < __nr_required do
            nextCapacity *= 2
        end
        nextCapacity = math.min(nextCapacity, MaxBatchBytes)
        local nextArena = create(nextCapacity)
        if RELIABLE_CURSOR > 0 then
            copy(nextArena, 0, RELIABLE_ARENA, 0, RELIABLE_CURSOR)
        end
        RELIABLE_ARENA = nextArena
        RELIABLE_ARENA_CAPACITY = nextCapacity
    end
    local __nr_payload = RELIABLE_ARENA
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Entities_reliable_1)
    local __nr_prefix = __nr_base + 1
    local __nr_fixed = __nr_prefix + __nr_prefixSize
    local __nr_var = __nr_fixed
    writeu8(__nr_payload, __nr_prefix, arrayLen_1)
    __nr_prefix += 1
    for arrayIndex_6 = 1, arrayLen_1 do
        writeu16(__nr_payload, __nr_var, p_data[arrayIndex_6].id)
        __nr_var += 2
        local vectorValue_7 = p_data[arrayIndex_6].pos
        writef32(__nr_payload, __nr_var, vectorValue_7.X)
        __nr_var += 4
        writef32(__nr_payload, __nr_var, vectorValue_7.Y)
        __nr_var += 4
        writef32(__nr_payload, __nr_var, vectorValue_7.Z)
        __nr_var += 4
        local vectorValue_8 = p_data[arrayIndex_6].rot
        writef16(__nr_payload, __nr_var, vectorValue_8.X)
        __nr_var += 2
        writef16(__nr_payload, __nr_var, vectorValue_8.Y)
        __nr_var += 2
        writef16(__nr_payload, __nr_var, vectorValue_8.Z)
        __nr_var += 2
        writeu8(__nr_payload, __nr_var, p_data[arrayIndex_6].hp)
        __nr_var += 1
        writeu8(__nr_payload, __nr_var, p_data[arrayIndex_6].alive and 1 or 0)
        __nr_var += 1
        writeu8(__nr_payload, __nr_var, p_data[arrayIndex_6].crouching and 1 or 0)
        __nr_var += 1
        writeu8(__nr_payload, __nr_var, p_data[arrayIndex_6].sprinting and 1 or 0)
        __nr_var += 1
        writeu8(__nr_payload, __nr_var, p_data[arrayIndex_6].grounded and 1 or 0)
        __nr_var += 1
    end
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Entities_reliable_1
    return true
end

function Net_Entities_reliable_1.Fire(player: Player, p_data: { Entity }): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Entities_reliable_1(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Entities_reliable_1 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Entities_reliable_1.FireList(players: { Player }, p_data: { Entity }): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Entities_reliable_1(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Entities_reliable_1 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Entities_reliable_1.FireExcept(excludedPlayer: Player, p_data: { Entity }): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Entities_reliable_1(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Entities_reliable_1 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[1] = Net_Entities_reliable_1
end
do
local Net_Bools_reliable_2: Net_Bools_reliable_ServerApi = {} :: Net_Bools_reliable_ServerApi
local MESSAGE_ID_Net_Bools_reliable_2 = 2

local function Encode_Net_Bools_reliable_2(p_data)
    local prefixSize = 0
    local varSize = 0
    local arrayLen_1 = #p_data
    if arrayLen_1 > 1024 then error(ERR_SCHEMA) end
    if arrayLen_1 > 1024 then
        error(ERR_SCHEMA)
    end
    prefixSize += 2
    varSize += ((arrayLen_1 + 7) // 8)
    local totalSize = 1 + prefixSize + varSize
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Bools_reliable_2)
    local prefixOffset = 1
    local fixedOffset = prefixOffset + prefixSize
    local varOffset = fixedOffset
    writeu16(payload, prefixOffset, arrayLen_1)
    prefixOffset += 2
    local boolIndex_5 = 1
    for _ = 1, arrayLen_1 // 8 do
        writeu8(payload, varOffset,
            (if p_data[boolIndex_5] then 1 else 0) +
            (if p_data[boolIndex_5 + 1] then 2 else 0) +
            (if p_data[boolIndex_5 + 2] then 4 else 0) +
            (if p_data[boolIndex_5 + 3] then 8 else 0) +
            (if p_data[boolIndex_5 + 4] then 16 else 0) +
            (if p_data[boolIndex_5 + 5] then 32 else 0) +
            (if p_data[boolIndex_5 + 6] then 64 else 0) +
            (if p_data[boolIndex_5 + 7] then 128 else 0)
        )
        boolIndex_5 += 8
        varOffset += 1
    end
    if boolIndex_5 <= arrayLen_1 then
        local boolByte_6, boolMask_7 = 0, 1
        for boolIndex_5 = boolIndex_5, arrayLen_1 do
            if p_data[boolIndex_5] then boolByte_6 += boolMask_7 end
            boolMask_7 *= 2
        end
        writeu8(payload, varOffset, boolByte_6)
        varOffset += 1
    end
    return payload
end

local Handler_Net_Bools_reliable_2: ((player: Player, data: { boolean }) -> ())? = nil
local HandlerToken_Net_Bools_reliable_2 = 0

function Net_Bools_reliable_2.FireAll(p_data: { boolean }): boolean
    local __nr_prefixSize = 0
    local __nr_varSize = 0
    local arrayLen_1 = #p_data
    if arrayLen_1 > 1024 then error(ERR_SCHEMA) end
    if arrayLen_1 > 1024 then
        error(ERR_SCHEMA)
    end
    __nr_prefixSize += 2
    __nr_varSize += ((arrayLen_1 + 7) // 8)
    local __nr_totalSize = 1 + __nr_prefixSize + __nr_varSize
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Bools_reliable_2] then FlushReliable(); FlushReliableTargets() end
    if RELIABLE_QUEUE_SIZE >= MAX_BATCH_MESSAGES or RELIABLE_CURSOR + __nr_totalSize > MaxBatchBytes then FlushReliable() end
    local __nr_base = RELIABLE_CURSOR
    local __nr_required = __nr_base + __nr_totalSize
    if __nr_required > RELIABLE_ARENA_CAPACITY then
        local nextCapacity = math.max(DEFAULT_ARENA_CAPACITY, RELIABLE_ARENA_CAPACITY)
        while nextCapacity < __nr_required do
            nextCapacity *= 2
        end
        nextCapacity = math.min(nextCapacity, MaxBatchBytes)
        local nextArena = create(nextCapacity)
        if RELIABLE_CURSOR > 0 then
            copy(nextArena, 0, RELIABLE_ARENA, 0, RELIABLE_CURSOR)
        end
        RELIABLE_ARENA = nextArena
        RELIABLE_ARENA_CAPACITY = nextCapacity
    end
    local __nr_payload = RELIABLE_ARENA
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Bools_reliable_2)
    local __nr_prefix = __nr_base + 1
    local __nr_fixed = __nr_prefix + __nr_prefixSize
    local __nr_var = __nr_fixed
    writeu16(__nr_payload, __nr_prefix, arrayLen_1)
    __nr_prefix += 2
    local boolIndex_5 = 1
    for _ = 1, arrayLen_1 // 8 do
        writeu8(__nr_payload, __nr_var,
            (if p_data[boolIndex_5] then 1 else 0) +
            (if p_data[boolIndex_5 + 1] then 2 else 0) +
            (if p_data[boolIndex_5 + 2] then 4 else 0) +
            (if p_data[boolIndex_5 + 3] then 8 else 0) +
            (if p_data[boolIndex_5 + 4] then 16 else 0) +
            (if p_data[boolIndex_5 + 5] then 32 else 0) +
            (if p_data[boolIndex_5 + 6] then 64 else 0) +
            (if p_data[boolIndex_5 + 7] then 128 else 0)
        )
        boolIndex_5 += 8
        __nr_var += 1
    end
    if boolIndex_5 <= arrayLen_1 then
        local boolByte_6, boolMask_7 = 0, 1
        for boolIndex_5 = boolIndex_5, arrayLen_1 do
            if p_data[boolIndex_5] then boolByte_6 += boolMask_7 end
            boolMask_7 *= 2
        end
        writeu8(__nr_payload, __nr_var, boolByte_6)
        __nr_var += 1
    end
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Bools_reliable_2
    return true
end

function Net_Bools_reliable_2.Fire(player: Player, p_data: { boolean }): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Bools_reliable_2(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Bools_reliable_2 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Bools_reliable_2.FireList(players: { Player }, p_data: { boolean }): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Bools_reliable_2(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Bools_reliable_2 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Bools_reliable_2.FireExcept(excludedPlayer: Player, p_data: { boolean }): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Bools_reliable_2(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Bools_reliable_2 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[2] = Net_Bools_reliable_2
end
do
local Net_MixedDown_reliable_3: Net_MixedDown_reliable_ServerApi = {} :: Net_MixedDown_reliable_ServerApi
local MESSAGE_ID_Net_MixedDown_reliable_3 = 3

local function Encode_Net_MixedDown_reliable_3(p_data)
    local prefixSize = 0
    local varSize = 0
    local stringLen_1 = #p_data.name
    if stringLen_1 > 32 then
        error(ERR_SCHEMA)
    end
    prefixSize += 1
    varSize += stringLen_1
    if p_data.title ~= nil then
        local stringLen_2 = #p_data.title
        if stringLen_2 > 32 then
            error(ERR_SCHEMA)
        end
        varSize += 1 + stringLen_2
    end
    if p_data.guild ~= nil then
        local stringLen_3 = #p_data.guild.name
        if stringLen_3 > 32 then
            error(ERR_SCHEMA)
        end
        varSize += 1 + stringLen_3
        varSize += 1
        varSize += 1
        if p_data.guild.motto ~= nil then
            local stringLen_4 = #p_data.guild.motto
            if stringLen_4 > 64 then
                error(ERR_SCHEMA)
            end
            varSize += 1 + stringLen_4
        end
    end
    if not (p_data.settings.sensitivity >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_data.settings.sensitivity <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if p_data.settings.language ~= nil then
        local stringLen_5 = #p_data.settings.language
        if stringLen_5 > 16 then
            error(ERR_SCHEMA)
        end
        varSize += 1 + stringLen_5
    end
    if p_data.lastMessage ~= nil then
        local stringLen_6 = #p_data.lastMessage
        if stringLen_6 > 128 then
            error(ERR_SCHEMA)
        end
        varSize += 1 + stringLen_6
    end
    local totalSize = 2 + prefixSize + 7 + varSize
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_MixedDown_reliable_3)
    writeu8(payload, 1, (p_data.title ~= nil and 1 or 0) + (p_data.guild ~= nil and 2 or 0) + (p_data.settings.language ~= nil and 4 or 0) + (p_data.lastMessage ~= nil and 8 or 0))
    local prefixOffset = 2
    local fixedOffset = prefixOffset + prefixSize
    local varOffset = fixedOffset + 7
    writeu8(payload, prefixOffset, stringLen_1)
    prefixOffset += 1
    writestring(payload, varOffset, p_data.name)
    varOffset += stringLen_1
    if p_data.title ~= nil then
        local stringLen_7 = #p_data.title
        local stringBase_8 = varOffset
        writeu8(payload, stringBase_8, stringLen_7)
        writestring(payload, stringBase_8 + 1, p_data.title)
        varOffset = stringBase_8 + 1 + stringLen_7
    end
    writeu16(payload, fixedOffset, p_data.level)
    fixedOffset += 2
    if p_data.guild ~= nil then
        local stringLen_9 = #p_data.guild.name
        local stringBase_10 = varOffset
        writeu8(payload, stringBase_10, stringLen_9)
        writestring(payload, stringBase_10 + 1, p_data.guild.name)
        varOffset = stringBase_10 + 1 + stringLen_9
        writeu8(payload, varOffset, p_data.guild.rank)
        varOffset += 1
        if p_data.guild.motto == nil then
            writeu8(payload, varOffset, 0)
            varOffset += 1
        else
            writeu8(payload, varOffset, 1)
            varOffset += 1
            local stringLen_11 = #p_data.guild.motto
            local stringBase_12 = varOffset
            writeu8(payload, stringBase_12, stringLen_11)
            writestring(payload, stringBase_12 + 1, p_data.guild.motto)
            varOffset = stringBase_12 + 1 + stringLen_11
        end
    end
    writeu8(payload, fixedOffset, p_data.settings.volume)
    fixedOffset += 1
    writef32(payload, fixedOffset, p_data.settings.sensitivity)
    fixedOffset += 4
    if p_data.settings.language ~= nil then
        local stringLen_13 = #p_data.settings.language
        local stringBase_14 = varOffset
        writeu8(payload, stringBase_14, stringLen_13)
        writestring(payload, stringBase_14 + 1, p_data.settings.language)
        varOffset = stringBase_14 + 1 + stringLen_13
    end
    if p_data.lastMessage ~= nil then
        local stringLen_15 = #p_data.lastMessage
        local stringBase_16 = varOffset
        writeu8(payload, stringBase_16, stringLen_15)
        writestring(payload, stringBase_16 + 1, p_data.lastMessage)
        varOffset = stringBase_16 + 1 + stringLen_15
    end
    return payload
end

local Handler_Net_MixedDown_reliable_3: ((player: Player, data: Mixed) -> ())? = nil
local HandlerToken_Net_MixedDown_reliable_3 = 0

function Net_MixedDown_reliable_3.FireAll(p_data: Mixed): boolean
    local __nr_prefixSize = 0
    local __nr_varSize = 0
    local stringLen_1 = #p_data.name
    if stringLen_1 > 32 then
        error(ERR_SCHEMA)
    end
    __nr_prefixSize += 1
    __nr_varSize += stringLen_1
    if p_data.title ~= nil then
        local stringLen_2 = #p_data.title
        if stringLen_2 > 32 then
            error(ERR_SCHEMA)
        end
        __nr_varSize += 1 + stringLen_2
    end
    if p_data.guild ~= nil then
        local stringLen_3 = #p_data.guild.name
        if stringLen_3 > 32 then
            error(ERR_SCHEMA)
        end
        __nr_varSize += 1 + stringLen_3
        __nr_varSize += 1
        __nr_varSize += 1
        if p_data.guild.motto ~= nil then
            local stringLen_4 = #p_data.guild.motto
            if stringLen_4 > 64 then
                error(ERR_SCHEMA)
            end
            __nr_varSize += 1 + stringLen_4
        end
    end
    if not (p_data.settings.sensitivity >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_data.settings.sensitivity <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if p_data.settings.language ~= nil then
        local stringLen_5 = #p_data.settings.language
        if stringLen_5 > 16 then
            error(ERR_SCHEMA)
        end
        __nr_varSize += 1 + stringLen_5
    end
    if p_data.lastMessage ~= nil then
        local stringLen_6 = #p_data.lastMessage
        if stringLen_6 > 128 then
            error(ERR_SCHEMA)
        end
        __nr_varSize += 1 + stringLen_6
    end
    local __nr_totalSize = 2 + __nr_prefixSize + 7 + __nr_varSize
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_MixedDown_reliable_3] then FlushReliable(); FlushReliableTargets() end
    if RELIABLE_QUEUE_SIZE >= MAX_BATCH_MESSAGES or RELIABLE_CURSOR + __nr_totalSize > MaxBatchBytes then FlushReliable() end
    local __nr_base = RELIABLE_CURSOR
    local __nr_required = __nr_base + __nr_totalSize
    if __nr_required > RELIABLE_ARENA_CAPACITY then
        local nextCapacity = math.max(DEFAULT_ARENA_CAPACITY, RELIABLE_ARENA_CAPACITY)
        while nextCapacity < __nr_required do
            nextCapacity *= 2
        end
        nextCapacity = math.min(nextCapacity, MaxBatchBytes)
        local nextArena = create(nextCapacity)
        if RELIABLE_CURSOR > 0 then
            copy(nextArena, 0, RELIABLE_ARENA, 0, RELIABLE_CURSOR)
        end
        RELIABLE_ARENA = nextArena
        RELIABLE_ARENA_CAPACITY = nextCapacity
    end
    local __nr_payload = RELIABLE_ARENA
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_MixedDown_reliable_3)
    writeu8(__nr_payload, __nr_base + 1, (p_data.title ~= nil and 1 or 0) + (p_data.guild ~= nil and 2 or 0) + (p_data.settings.language ~= nil and 4 or 0) + (p_data.lastMessage ~= nil and 8 or 0))
    local __nr_prefix = __nr_base + 2
    local __nr_fixed = __nr_prefix + __nr_prefixSize
    local __nr_var = __nr_fixed + 7
    writeu8(__nr_payload, __nr_prefix, stringLen_1)
    __nr_prefix += 1
    writestring(__nr_payload, __nr_var, p_data.name)
    __nr_var += stringLen_1
    if p_data.title ~= nil then
        local stringLen_7 = #p_data.title
        local stringBase_8 = __nr_var
        writeu8(__nr_payload, stringBase_8, stringLen_7)
        writestring(__nr_payload, stringBase_8 + 1, p_data.title)
        __nr_var = stringBase_8 + 1 + stringLen_7
    end
    writeu16(__nr_payload, __nr_fixed, p_data.level)
    __nr_fixed += 2
    if p_data.guild ~= nil then
        local stringLen_9 = #p_data.guild.name
        local stringBase_10 = __nr_var
        writeu8(__nr_payload, stringBase_10, stringLen_9)
        writestring(__nr_payload, stringBase_10 + 1, p_data.guild.name)
        __nr_var = stringBase_10 + 1 + stringLen_9
        writeu8(__nr_payload, __nr_var, p_data.guild.rank)
        __nr_var += 1
        if p_data.guild.motto == nil then
            writeu8(__nr_payload, __nr_var, 0)
            __nr_var += 1
        else
            writeu8(__nr_payload, __nr_var, 1)
            __nr_var += 1
            local stringLen_11 = #p_data.guild.motto
            local stringBase_12 = __nr_var
            writeu8(__nr_payload, stringBase_12, stringLen_11)
            writestring(__nr_payload, stringBase_12 + 1, p_data.guild.motto)
            __nr_var = stringBase_12 + 1 + stringLen_11
        end
    end
    writeu8(__nr_payload, __nr_fixed, p_data.settings.volume)
    __nr_fixed += 1
    writef32(__nr_payload, __nr_fixed, p_data.settings.sensitivity)
    __nr_fixed += 4
    if p_data.settings.language ~= nil then
        local stringLen_13 = #p_data.settings.language
        local stringBase_14 = __nr_var
        writeu8(__nr_payload, stringBase_14, stringLen_13)
        writestring(__nr_payload, stringBase_14 + 1, p_data.settings.language)
        __nr_var = stringBase_14 + 1 + stringLen_13
    end
    if p_data.lastMessage ~= nil then
        local stringLen_15 = #p_data.lastMessage
        local stringBase_16 = __nr_var
        writeu8(__nr_payload, stringBase_16, stringLen_15)
        writestring(__nr_payload, stringBase_16 + 1, p_data.lastMessage)
        __nr_var = stringBase_16 + 1 + stringLen_15
    end
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_MixedDown_reliable_3
    return true
end

function Net_MixedDown_reliable_3.Fire(player: Player, p_data: Mixed): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_MixedDown_reliable_3(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_MixedDown_reliable_3 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_MixedDown_reliable_3.FireList(players: { Player }, p_data: Mixed): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_MixedDown_reliable_3(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_MixedDown_reliable_3 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_MixedDown_reliable_3.FireExcept(excludedPlayer: Player, p_data: Mixed): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_MixedDown_reliable_3(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_MixedDown_reliable_3 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[3] = Net_MixedDown_reliable_3
end
do
local Net_MixedUp_reliable_4: Net_MixedUp_reliable_ServerApi = {} :: Net_MixedUp_reliable_ServerApi
local MESSAGE_ID_Net_MixedUp_reliable_4 = 4

local function Decode_Net_MixedUp_reliable_4(payload, payloadLength, offset, decodeBudget)
    local decoded_data
    if offset + 1 > payloadLength then
        error(ERR_BOUNDS)
    end
    local flags1 = readu8(payload, offset)
    offset += 1
    if flags1 >= 16 then
        error(ERR_TAG)
    end
    local prefixCursor_1 = offset
    local lengthNext_3 = prefixCursor_1 + 1
    if lengthNext_3 > payloadLength then error(ERR_BOUNDS) end
    local stringLen_2 = readu8(payload, prefixCursor_1)
    prefixCursor_1 = lengthNext_3
    if stringLen_2 > 32 then
        error(ERR_SCHEMA)
    end
    local fixedCursor_4 = prefixCursor_1
    local varCursor_5 = fixedCursor_4 + 7
    if varCursor_5 > payloadLength then
        error(ERR_BOUNDS)
    end
    local structValue_6 = {}
    local structField_7
    local stringNext_8 = varCursor_5 + stringLen_2
    if stringNext_8 > payloadLength then
        error(ERR_BOUNDS)
    end
    structField_7 = readstring(payload, varCursor_5, stringLen_2)
    varCursor_5 = stringNext_8
    structValue_6["name"] = structField_7
    local structField_9
    if band(flags1, 1) == 0 then
        structField_9 = nil
    else
        local optionalValue_10
        local lengthNext_13 = varCursor_5 + 1
        if lengthNext_13 > payloadLength then error(ERR_BOUNDS) end
        local stringLen_11 = readu8(payload, varCursor_5)
        varCursor_5 = lengthNext_13
        if stringLen_11 > 32 then
            error(ERR_SCHEMA)
        end
        local stringNext_12 = varCursor_5 + stringLen_11
        if stringNext_12 > payloadLength then
            error(ERR_BOUNDS)
        end
        optionalValue_10 = readstring(payload, varCursor_5, stringLen_11)
        varCursor_5 = stringNext_12
        structField_9 = optionalValue_10
    end
    structValue_6["title"] = structField_9
    local structField_14
    structField_14 = (readu16(payload, fixedCursor_4) :: u16)
    fixedCursor_4 += 2
    structValue_6["level"] = structField_14
    local structField_15
    if band(flags1, 2) == 0 then
        structField_15 = nil
    else
        local optionalValue_16
        local structValue_17 = {}
        local structField_18
        local lengthNext_21 = varCursor_5 + 1
        if lengthNext_21 > payloadLength then error(ERR_BOUNDS) end
        local stringLen_19 = readu8(payload, varCursor_5)
        varCursor_5 = lengthNext_21
        if stringLen_19 > 32 then
            error(ERR_SCHEMA)
        end
        local stringNext_20 = varCursor_5 + stringLen_19
        if stringNext_20 > payloadLength then
            error(ERR_BOUNDS)
        end
        structField_18 = readstring(payload, varCursor_5, stringLen_19)
        varCursor_5 = stringNext_20
        structValue_17["name"] = structField_18
        local structField_22
        local fieldNext_23 = varCursor_5 + 1
        if fieldNext_23 > payloadLength then
            error(ERR_BOUNDS)
        end
        structField_22 = (readu8(payload, varCursor_5) :: u8)
        varCursor_5 = fieldNext_23
        structValue_17["rank"] = structField_22
        local structField_24
        local optionalFlagNext_25 = varCursor_5 + 1
        if optionalFlagNext_25 > payloadLength then
            error(ERR_BOUNDS)
        end
        local optionalFlag_26 = readu8(payload, varCursor_5)
        varCursor_5 = optionalFlagNext_25
        if optionalFlag_26 == 0 then
            structField_24 = nil
        elseif optionalFlag_26 == 1 then
            local optionalValue_27
            local lengthNext_30 = varCursor_5 + 1
            if lengthNext_30 > payloadLength then error(ERR_BOUNDS) end
            local stringLen_28 = readu8(payload, varCursor_5)
            varCursor_5 = lengthNext_30
            if stringLen_28 > 64 then
                error(ERR_SCHEMA)
            end
            local stringNext_29 = varCursor_5 + stringLen_28
            if stringNext_29 > payloadLength then
                error(ERR_BOUNDS)
            end
            optionalValue_27 = readstring(payload, varCursor_5, stringLen_28)
            varCursor_5 = stringNext_29
            structField_24 = optionalValue_27
        else
            error(ERR_TAG)
        end
        structValue_17["motto"] = structField_24
        optionalValue_16 = structValue_17
        structField_15 = optionalValue_16
    end
    structValue_6["guild"] = structField_15
    local structField_31
    local structValue_32 = {}
    local structField_33
    structField_33 = (readu8(payload, fixedCursor_4) :: u8)
    fixedCursor_4 += 1
    structValue_32["volume"] = structField_33
    local structField_34
    structField_34 = (readf32(payload, fixedCursor_4) :: f32)
    if not (structField_34 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (structField_34 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    fixedCursor_4 += 4
    structValue_32["sensitivity"] = structField_34
    local structField_35
    if band(flags1, 4) == 0 then
        structField_35 = nil
    else
        local optionalValue_36
        local lengthNext_39 = varCursor_5 + 1
        if lengthNext_39 > payloadLength then error(ERR_BOUNDS) end
        local stringLen_37 = readu8(payload, varCursor_5)
        varCursor_5 = lengthNext_39
        if stringLen_37 > 16 then
            error(ERR_SCHEMA)
        end
        local stringNext_38 = varCursor_5 + stringLen_37
        if stringNext_38 > payloadLength then
            error(ERR_BOUNDS)
        end
        optionalValue_36 = readstring(payload, varCursor_5, stringLen_37)
        varCursor_5 = stringNext_38
        structField_35 = optionalValue_36
    end
    structValue_32["language"] = structField_35
    structField_31 = structValue_32
    structValue_6["settings"] = structField_31
    local structField_40
    if band(flags1, 8) == 0 then
        structField_40 = nil
    else
        local optionalValue_41
        local lengthNext_44 = varCursor_5 + 1
        if lengthNext_44 > payloadLength then error(ERR_BOUNDS) end
        local stringLen_42 = readu8(payload, varCursor_5)
        varCursor_5 = lengthNext_44
        if stringLen_42 > 128 then
            error(ERR_SCHEMA)
        end
        local stringNext_43 = varCursor_5 + stringLen_42
        if stringNext_43 > payloadLength then
            error(ERR_BOUNDS)
        end
        optionalValue_41 = readstring(payload, varCursor_5, stringLen_42)
        varCursor_5 = stringNext_43
        structField_40 = optionalValue_41
    end
    structValue_6["lastMessage"] = structField_40
    decoded_data = structValue_6
    offset = varCursor_5
    return decoded_data, offset
end

local Handler_Net_MixedUp_reliable_4: ((player: Player, data: Mixed) -> ())? = nil
local HandlerToken_Net_MixedUp_reliable_4 = 0

function Net_MixedUp_reliable_4.On(callback: Net_MixedUp_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_MixedUp_reliable_4 += 1
    local token = HandlerToken_Net_MixedUp_reliable_4
    Handler_Net_MixedUp_reliable_4 = callback
    return CreateConnection(function()
        if HandlerToken_Net_MixedUp_reliable_4 == token then
            HandlerToken_Net_MixedUp_reliable_4 += 1
            Handler_Net_MixedUp_reliable_4 = nil
        end
    end)
end

RELIABLE_DISPATCH[4] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_data, nextOffset = Decode_Net_MixedUp_reliable_4(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_MixedUp_reliable_4
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_data)
    return nextOffset
end

APIs[4] = Net_MixedUp_reliable_4
end
do
local Net_Small_reliable_5: Net_Small_reliable_ServerApi = {} :: Net_Small_reliable_ServerApi
local MESSAGE_ID_Net_Small_reliable_5 = 5

local function Decode_Net_Small_reliable_5(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 5
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu8(payload, fixedBlock_1) :: u8)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 1) :: f32)
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Small_reliable_5: ((player: Player, v1: u8, v2: f32) -> ())? = nil
local HandlerToken_Net_Small_reliable_5 = 0

function Net_Small_reliable_5.On(callback: Net_Small_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Small_reliable_5 += 1
    local token = HandlerToken_Net_Small_reliable_5
    Handler_Net_Small_reliable_5 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Small_reliable_5 == token then
            HandlerToken_Net_Small_reliable_5 += 1
            Handler_Net_Small_reliable_5 = nil
        end
    end)
end

RELIABLE_DISPATCH[5] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Small_reliable_5(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Small_reliable_5
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[5] = Net_Small_reliable_5
end
do
local Net_Echo_function_1: Net_Echo_function_ServerApi = {} :: Net_Echo_function_ServerApi
local MESSAGE_ID_Net_Echo_function_1 = 1

local function Encode_Net_Echo_function_1(p_v1)
    local totalSize = 5
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Echo_function_1)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu32(payload, fixedWriteBase_1, p_v1)
    return payload
end

local function Decode_Net_Echo_function_1(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 4
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu32(payload, fixedBlock_1) :: u32)
    return decoded_v1, offset
end

local function EncodeReturn_Net_Echo_function_1(p_r1)
    local totalSize = 5
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Echo_function_1)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu32(payload, fixedWriteBase_1, p_r1)
    return payload
end

local function DecodeReturn_Net_Echo_function_1(payload, payloadLength, offset, decodeBudget)
    local decoded_r1
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 4
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_r1 = (readu32(payload, fixedBlock_1) :: u32)
    return decoded_r1, offset
end

local Handler_Net_Echo_function_1: ((player: Player, v1: u32) -> u32)? = nil
local HandlerToken_Net_Echo_function_1 = 0

function Net_Echo_function_1.On(callback: Net_Echo_function_ServerFunctionCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Echo_function_1 += 1
    local token = HandlerToken_Net_Echo_function_1
    Handler_Net_Echo_function_1 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Echo_function_1 == token then
            HandlerToken_Net_Echo_function_1 += 1
            Handler_Net_Echo_function_1 = nil
        end
    end)
end

function Net_Echo_function_1.Call(player: Player, p_v1: u32): u32
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local requestPayload = Encode_Net_Echo_function_1(p_v1)
    local responseCount, responsePayload = WithCount(FunctionRemote:InvokeClient(player, requestPayload))
    if responseCount < 1 then
        error(ERR_SCHEMA)
    end
    if typeof(responsePayload) ~= "buffer" then
        error(ERR_TYPE)
    end
    local responseLength = len(responsePayload)
    if responseLength > MaxBatchBytes then error(ERR_BOUNDS) end
    if responseLength < 1 then
        error(ERR_BOUNDS)
    end
    local responseId = readu8(responsePayload, 0)
    if responseId ~= MESSAGE_ID_Net_Echo_function_1 then
        error(ERR_SCHEMA)
    end
    local decoded_r1, responseOffset = DecodeReturn_Net_Echo_function_1(responsePayload, responseLength, 1)
    if responseOffset ~= responseLength then
        error(ERR_SCHEMA)
    end
    return decoded_r1
end

FUNCTION_DISPATCH[1] = function(player, payload, payloadLength)
    local decoded_v1, offset = Decode_Net_Echo_function_1(payload, payloadLength, 1)
    if offset ~= payloadLength then
        error(ERR_SCHEMA)
    end
    local callback = Handler_Net_Echo_function_1
    if callback == nil then
        error(ERR_SCHEMA)
    end
    local callbackRet_1 = callback(player, decoded_v1)
    local responsePayload = EncodeReturn_Net_Echo_function_1(callbackRet_1)
    return responsePayload
end

APIs[6] = Net_Echo_function_1
end
do
local Net_Inventory_reliable_6: Net_Inventory_reliable_ServerApi = {} :: Net_Inventory_reliable_ServerApi
local MESSAGE_ID_Net_Inventory_reliable_6 = 6

local function Encode_Net_Inventory_reliable_6(p_data)
    local prefixSize = 0
    local varSize = 0
    local arrayLen_1 = #p_data.items
    if arrayLen_1 > 4096 then error(ERR_SCHEMA) end
    if arrayLen_1 > 4096 then
        error(ERR_SCHEMA)
    end
    prefixSize += 2
    for arrayIndex_2 = 1, arrayLen_1 do
        varSize += 2
        varSize += 2
        local stringLen_4 = #p_data.items[arrayIndex_2].name
        if stringLen_4 > 16 then
            error(ERR_SCHEMA)
        end
        varSize += 1 + stringLen_4
        varSize += 1
        varSize += 1
    end
    local totalSize = 1 + prefixSize + 6 + varSize
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Inventory_reliable_6)
    local prefixOffset = 1
    local fixedOffset = prefixOffset + prefixSize
    local varOffset = fixedOffset + 6
    writeu16(payload, fixedOffset, p_data.rev)
    fixedOffset += 2
    writeu32(payload, fixedOffset, p_data.gold)
    fixedOffset += 4
    writeu16(payload, prefixOffset, arrayLen_1)
    prefixOffset += 2
    for arrayIndex_5 = 1, arrayLen_1 do
        writeu16(payload, varOffset, p_data.items[arrayIndex_5].id)
        varOffset += 2
        writeu16(payload, varOffset, p_data.items[arrayIndex_5].count)
        varOffset += 2
        local stringLen_6 = #p_data.items[arrayIndex_5].name
        local stringBase_7 = varOffset
        writeu8(payload, stringBase_7, stringLen_6)
        writestring(payload, stringBase_7 + 1, p_data.items[arrayIndex_5].name)
        varOffset = stringBase_7 + 1 + stringLen_6
        writeu8(payload, varOffset, p_data.items[arrayIndex_5].rarity)
        varOffset += 1
        writeu8(payload, varOffset, p_data.items[arrayIndex_5].equipped and 1 or 0)
        varOffset += 1
    end
    return payload
end

local Handler_Net_Inventory_reliable_6: ((player: Player, data: InventoryData) -> ())? = nil
local HandlerToken_Net_Inventory_reliable_6 = 0

function Net_Inventory_reliable_6.FireAll(p_data: InventoryData): boolean
    local __nr_prefixSize = 0
    local __nr_varSize = 0
    local arrayLen_1 = #p_data.items
    if arrayLen_1 > 4096 then error(ERR_SCHEMA) end
    if arrayLen_1 > 4096 then
        error(ERR_SCHEMA)
    end
    __nr_prefixSize += 2
    for arrayIndex_2 = 1, arrayLen_1 do
        __nr_varSize += 2
        __nr_varSize += 2
        local stringLen_4 = #p_data.items[arrayIndex_2].name
        if stringLen_4 > 16 then
            error(ERR_SCHEMA)
        end
        __nr_varSize += 1 + stringLen_4
        __nr_varSize += 1
        __nr_varSize += 1
    end
    local __nr_totalSize = 1 + __nr_prefixSize + 6 + __nr_varSize
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Inventory_reliable_6] then FlushReliable(); FlushReliableTargets() end
    if RELIABLE_QUEUE_SIZE >= MAX_BATCH_MESSAGES or RELIABLE_CURSOR + __nr_totalSize > MaxBatchBytes then FlushReliable() end
    local __nr_base = RELIABLE_CURSOR
    local __nr_required = __nr_base + __nr_totalSize
    if __nr_required > RELIABLE_ARENA_CAPACITY then
        local nextCapacity = math.max(DEFAULT_ARENA_CAPACITY, RELIABLE_ARENA_CAPACITY)
        while nextCapacity < __nr_required do
            nextCapacity *= 2
        end
        nextCapacity = math.min(nextCapacity, MaxBatchBytes)
        local nextArena = create(nextCapacity)
        if RELIABLE_CURSOR > 0 then
            copy(nextArena, 0, RELIABLE_ARENA, 0, RELIABLE_CURSOR)
        end
        RELIABLE_ARENA = nextArena
        RELIABLE_ARENA_CAPACITY = nextCapacity
    end
    local __nr_payload = RELIABLE_ARENA
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Inventory_reliable_6)
    local __nr_prefix = __nr_base + 1
    local __nr_fixed = __nr_prefix + __nr_prefixSize
    local __nr_var = __nr_fixed + 6
    writeu16(__nr_payload, __nr_fixed, p_data.rev)
    __nr_fixed += 2
    writeu32(__nr_payload, __nr_fixed, p_data.gold)
    __nr_fixed += 4
    writeu16(__nr_payload, __nr_prefix, arrayLen_1)
    __nr_prefix += 2
    for arrayIndex_5 = 1, arrayLen_1 do
        writeu16(__nr_payload, __nr_var, p_data.items[arrayIndex_5].id)
        __nr_var += 2
        writeu16(__nr_payload, __nr_var, p_data.items[arrayIndex_5].count)
        __nr_var += 2
        local stringLen_6 = #p_data.items[arrayIndex_5].name
        local stringBase_7 = __nr_var
        writeu8(__nr_payload, stringBase_7, stringLen_6)
        writestring(__nr_payload, stringBase_7 + 1, p_data.items[arrayIndex_5].name)
        __nr_var = stringBase_7 + 1 + stringLen_6
        writeu8(__nr_payload, __nr_var, p_data.items[arrayIndex_5].rarity)
        __nr_var += 1
        writeu8(__nr_payload, __nr_var, p_data.items[arrayIndex_5].equipped and 1 or 0)
        __nr_var += 1
    end
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Inventory_reliable_6
    return true
end

function Net_Inventory_reliable_6.Fire(player: Player, p_data: InventoryData): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Inventory_reliable_6(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Inventory_reliable_6 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Inventory_reliable_6.FireList(players: { Player }, p_data: InventoryData): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Inventory_reliable_6(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Inventory_reliable_6 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Inventory_reliable_6.FireExcept(excludedPlayer: Player, p_data: InventoryData): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Inventory_reliable_6(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Inventory_reliable_6 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[7] = Net_Inventory_reliable_6
end
do
local Net_Upload_reliable_7: Net_Upload_reliable_ServerApi = {} :: Net_Upload_reliable_ServerApi
local MESSAGE_ID_Net_Upload_reliable_7 = 7

local function Decode_Net_Upload_reliable_7(payload, payloadLength, offset, decodeBudget)
    decodeBudget = decodeBudget or { remaining = MaxDecodeWork }
    local decoded_data
    local prefixCursor_1 = offset
    local lengthNext_3 = prefixCursor_1 + 2
    if lengthNext_3 > payloadLength then error(ERR_BOUNDS) end
    local arrayCount_2 = readu16(payload, prefixCursor_1)
    prefixCursor_1 = lengthNext_3
    if arrayCount_2 > 1024 then
        error(ERR_SCHEMA)
    end
    local fixedCursor_4 = prefixCursor_1
    local varCursor_5 = fixedCursor_4 + 6
    if varCursor_5 > payloadLength then
        error(ERR_BOUNDS)
    end
    local structValue_6 = {}
    local structField_7
    structField_7 = (readu16(payload, fixedCursor_4) :: u16)
    fixedCursor_4 += 2
    structValue_6["rev"] = structField_7
    local structField_8
    structField_8 = (readu32(payload, fixedCursor_4) :: u32)
    fixedCursor_4 += 4
    structValue_6["gold"] = structField_8
    local structField_9
    if arrayCount_2 > 1024 or arrayCount_2 * 7 > payloadLength - varCursor_5 then error(ERR_BOUNDS) end
    decodeBudget.remaining -= arrayCount_2
    if decodeBudget.remaining < 0 then error(ERR_BOUNDS) end
    local arrayValues_11 = table.create(arrayCount_2)
    for arrayIndex_10 = 1, arrayCount_2 do
        local arrayValue_12
        local structValue_13 = {}
        local structField_14
        local fieldNext_15 = varCursor_5 + 2
        if fieldNext_15 > payloadLength then
            error(ERR_BOUNDS)
        end
        structField_14 = (readu16(payload, varCursor_5) :: u16)
        varCursor_5 = fieldNext_15
        structValue_13["id"] = structField_14
        local structField_16
        local fieldNext_17 = varCursor_5 + 2
        if fieldNext_17 > payloadLength then
            error(ERR_BOUNDS)
        end
        structField_16 = (readu16(payload, varCursor_5) :: u16)
        varCursor_5 = fieldNext_17
        structValue_13["count"] = structField_16
        local structField_18
        local lengthNext_21 = varCursor_5 + 1
        if lengthNext_21 > payloadLength then error(ERR_BOUNDS) end
        local stringLen_19 = readu8(payload, varCursor_5)
        varCursor_5 = lengthNext_21
        if stringLen_19 > 16 then
            error(ERR_SCHEMA)
        end
        local stringNext_20 = varCursor_5 + stringLen_19
        if stringNext_20 > payloadLength then
            error(ERR_BOUNDS)
        end
        structField_18 = readstring(payload, varCursor_5, stringLen_19)
        varCursor_5 = stringNext_20
        structValue_13["name"] = structField_18
        local structField_22
        local fieldNext_23 = varCursor_5 + 1
        if fieldNext_23 > payloadLength then
            error(ERR_BOUNDS)
        end
        structField_22 = (readu8(payload, varCursor_5) :: u8)
        varCursor_5 = fieldNext_23
        structValue_13["rarity"] = structField_22
        local structField_24
        local boolNext_25 = varCursor_5 + 1
        if boolNext_25 > payloadLength then
            error(ERR_BOUNDS)
        end
        local rawBool_26 = readu8(payload, varCursor_5)
        varCursor_5 = boolNext_25
        if rawBool_26 ~= 0 and rawBool_26 ~= 1 then
            error(ERR_TAG)
        end
        structField_24 = rawBool_26 == 1
        structValue_13["equipped"] = structField_24
        arrayValue_12 = structValue_13
        arrayValues_11[arrayIndex_10] = arrayValue_12
    end
    structField_9 = arrayValues_11
    structValue_6["items"] = structField_9
    decoded_data = structValue_6
    offset = varCursor_5
    return decoded_data, offset
end

local Handler_Net_Upload_reliable_7: ((player: Player, data: UploadData) -> ())? = nil
local HandlerToken_Net_Upload_reliable_7 = 0

function Net_Upload_reliable_7.On(callback: Net_Upload_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Upload_reliable_7 += 1
    local token = HandlerToken_Net_Upload_reliable_7
    Handler_Net_Upload_reliable_7 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Upload_reliable_7 == token then
            HandlerToken_Net_Upload_reliable_7 += 1
            Handler_Net_Upload_reliable_7 = nil
        end
    end)
end

RELIABLE_DISPATCH[7] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_data, nextOffset = Decode_Net_Upload_reliable_7(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Upload_reliable_7
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_data)
    return nextOffset
end

APIs[8] = Net_Upload_reliable_7
end
local function StepReplication()
    FlushReliable()
    FlushReliableTargets()
    FlushUnreliable()
    FlushUnreliableTargets()
end

RunService.Heartbeat:Connect(StepReplication)

local function ReceiveReliable(player, payload)
    if not Admit(player, typeof(payload) == "buffer" and len(payload) or 0, 0) then return end
    if typeof(payload) ~= "buffer" then
        return
    end
    local payloadLength = len(payload)
    if payloadLength > MaxBatchBytes then return end
    if payloadLength < 1 then
        return
    end
    local offset = 0
    local remainingMessages = MAX_BATCH_MESSAGES
    local decodeBudget = { remaining = MaxDecodeWork }
    while offset < payloadLength do
        local messageId = readu8(payload, offset)
        offset += 1
        local segmentCount = 1
        local dispatch
        if messageId == SEGMENT_MARKER_ID then
            if offset >= payloadLength then
                return
            end
            messageId = readu8(payload, offset)
            offset += 1
            dispatch = RELIABLE_DISPATCH[messageId]
            if dispatch == nil then
                return
            end
            segmentCount, offset = ReadVarUInt(payload, payloadLength, offset)
            if segmentCount < 1 then
                return
            end
        else
            dispatch = RELIABLE_DISPATCH[messageId]
            if dispatch == nil then
                return
            end
        end
        if segmentCount > remainingMessages then return end
        if not Admit(player, nil, segmentCount) then return end
        remainingMessages -= segmentCount
        for _segmentIndex = 1, segmentCount do
            local nextOffset = dispatch(player, payload, payloadLength, offset, decodeBudget)
            if type(nextOffset) ~= "number" then
                return
            end
            if nextOffset < offset or nextOffset > payloadLength then
                return
            end
            offset = nextOffset
        end
    end
end
Reliable.OnServerEvent:Connect(function(...)
    local ok, failure = pcall(ReceiveReliable, ...)
    if not ok then ReportError(failure) end
end)

local function ReceiveUnreliable(player, payload)
    if not Admit(player, typeof(payload) == "buffer" and len(payload) or 0, 0) then return end
    if typeof(payload) ~= "buffer" then
        return
    end
    local payloadLength = len(payload)
    if payloadLength > MaxUnreliableBytes then return end
    if payloadLength < 1 then
        return
    end
    local offset = 0
    local remainingMessages = MAX_BATCH_MESSAGES
    local decodeBudget = { remaining = MaxDecodeWork }
    while offset < payloadLength do
        local messageId = readu8(payload, offset)
        offset += 1
        local segmentCount = 1
        local dispatch
        if messageId == SEGMENT_MARKER_ID then
            if offset >= payloadLength then
                return
            end
            messageId = readu8(payload, offset)
            offset += 1
            dispatch = UNRELIABLE_DISPATCH[messageId]
            if dispatch == nil then
                return
            end
            segmentCount, offset = ReadVarUInt(payload, payloadLength, offset)
            if segmentCount < 1 then
                return
            end
        else
            dispatch = UNRELIABLE_DISPATCH[messageId]
            if dispatch == nil then
                return
            end
        end
        if segmentCount > remainingMessages then return end
        if not Admit(player, nil, segmentCount) then return end
        remainingMessages -= segmentCount
        for _segmentIndex = 1, segmentCount do
            local nextOffset = dispatch(player, payload, payloadLength, offset, decodeBudget)
            if type(nextOffset) ~= "number" then
                return
            end
            if nextOffset < offset or nextOffset > payloadLength then
                return
            end
            offset = nextOffset
        end
    end
end
Unreliable.OnServerEvent:Connect(function(...)
    local ok, failure = pcall(ReceiveUnreliable, ...)
    if not ok then ReportError(failure) end
end)

FunctionRemote.OnServerInvoke = function(player, payload, ...)
    if not Admit(player, typeof(payload) == "buffer" and len(payload) or 0, 1) then error(ERR_BOUNDS) end
    if typeof(payload) ~= "buffer" then
        error(ERR_TYPE)
    end
    local payloadLength = len(payload)
    if payloadLength > MaxBatchBytes then error(ERR_BOUNDS) end
    if payloadLength < 1 then
        error(ERR_BOUNDS)
    end
    local messageId = readu8(payload, 0)
    local dispatch = FUNCTION_DISPATCH[messageId]
    if dispatch == nil then
        error(ERR_SCHEMA)
    end
    return dispatch(player, payload, payloadLength)
end

local Stats: NetStats = {
    GetReliableDropped = function() return RELIABLE_DROPPED end,
    GetUnreliableDropped = function() return UNRELIABLE_DROPPED end,
    GetReliableQueueSize = function() return RELIABLE_QUEUE_SIZE + RELIABLE_TARGET_COUNT end,
    GetUnreliableQueueSize = function() return UNRELIABLE_QUEUE_SIZE + UNRELIABLE_TARGET_COUNT end,
}

local Net = {
Entities = APIs[1],
Bools = APIs[2],
MixedDown = APIs[3],
MixedUp = APIs[4],
Small = APIs[5],
Echo = APIs[6],
Inventory = APIs[7],
Upload = APIs[8],
}

Net.StepReplication = StepReplication
Net.Stats = Stats
local NetTyped: NetRoot = Net

return table.freeze(NetTyped)
