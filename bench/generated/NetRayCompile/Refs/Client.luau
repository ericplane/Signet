--!strict
--!native
--!optimize 2
--!nolint LocalShadow
--#selene: allow(shadowing)
-- Name: Client
-- Purpose: Generated runtime for client networking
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
type NetRoot = typeof(Types.NetClient)
type NetStats = typeof(Types.NetStats)
type Connection = typeof(Types.Connection)
type TargetState = typeof(Types.TargetState)
type Net_Targets_reliable_ClientApi = typeof(Types.Net_Targets_reliable_ClientApi)
type Net_Targets_reliable_ClientEventCallback = typeof(Types.Net_Targets_reliable_ClientEventCallback)
type Net_Hit_reliable_ClientApi = typeof(Types.Net_Hit_reliable_ClientApi)
type Net_Hit_reliable_ClientEventCallback = typeof(Types.Net_Hit_reliable_ClientEventCallback)

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Reliable = ReplicatedStorage:WaitForChild("BENCH_NETRAY_REFS_RELIABLE") :: RemoteEvent
local Unreliable = ReplicatedStorage:WaitForChild("BENCH_NETRAY_REFS_UNRELIABLE") :: UnreliableRemoteEvent
local FunctionRemote = ReplicatedStorage:WaitForChild("BENCH_NETRAY_REFS_FUNCTION") :: RemoteFunction

local function WithCount(...)
    return select("#", ...), ...
end

local DEFAULT_BATCH_CAPACITY = 2048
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
local create = buffer.create
local copy = buffer.copy
local len = buffer.len
local writeu8 = buffer.writeu8

local writef32 = buffer.writef32
local readu8 = buffer.readu8

local readf32 = buffer.readf32
local band = bit32.band
local bor = bit32.bor
local rshift = bit32.rshift
local lshift = bit32.lshift

local ERR_BOUNDS = "E_BOUNDS"
local ERR_SCHEMA = "E_SCHEMA"
local ERR_TAG = "E_TAG"
local ERR_TYPE = "E_TYPE"
local ERR_PASS = "E_PASS"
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
local MAX_RELIABLE_ID = 2
local MAX_UNRELIABLE_ID = 0
local MAX_FUNCTION_ID = 0
local RELIABLE_DISPATCH = table.create(MAX_RELIABLE_ID)
local UNRELIABLE_DISPATCH = table.create(MAX_UNRELIABLE_ID)
local FUNCTION_DISPATCH = table.create(MAX_FUNCTION_ID)

local RELIABLE_ARENA_CAPACITY = 0
local RELIABLE_ARENA = create(RELIABLE_ARENA_CAPACITY)
local RELIABLE_CURSOR = 0
local RELIABLE_QUEUE_SIZE = 0
local RELIABLE_DROPPED = 0
local RELIABLE_QUEUE_PASS_1 = table.create(DEFAULT_BATCH_CAPACITY)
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
    local messageCount = RELIABLE_QUEUE_SIZE
    RELIABLE_CURSOR = 0
    RELIABLE_QUEUE_SIZE = 0
    table.clear(RELIABLE_ENDS)
    table.clear(RELIABLE_IDS)
    local passList_1_size = messageCount
    while passList_1_size > 0 and RELIABLE_QUEUE_PASS_1[passList_1_size] == nil do passList_1_size -= 1 end
    local passList_1 = table.create(passList_1_size)
    for index = 1, passList_1_size do
        passList_1[index] = RELIABLE_QUEUE_PASS_1[index]
        RELIABLE_QUEUE_PASS_1[index] = nil
    end
    Reliable:FireServer(payloadToSend, passList_1)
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
    Unreliable:FireServer(payloadToSend)
end

do
local Net_Targets_reliable_1: Net_Targets_reliable_ClientApi = {} :: Net_Targets_reliable_ClientApi
local MESSAGE_ID_Net_Targets_reliable_1 = 1

local function ValidatePass_Net_Targets_reliable_1(passCount, pass1)
    if passCount ~= 1 then
        return false
    end
    if pass1 == nil then
        return false
    end
    return true
end

local function Decode_Net_Targets_reliable_1(payload, payloadLength, offset, decodeBudget)
    decodeBudget = decodeBudget or { remaining = MaxDecodeWork }
    local decoded_v2
    local prefixCursor_1 = offset
    local lengthNext_3 = prefixCursor_1 + 1
    if lengthNext_3 > payloadLength then error(ERR_BOUNDS) end
    local arrayCount_2 = readu8(payload, prefixCursor_1)
    prefixCursor_1 = lengthNext_3
    if arrayCount_2 > 32 then
        error(ERR_SCHEMA)
    end
    local fixedCursor_4 = prefixCursor_1
    local varCursor_5 = fixedCursor_4
    if varCursor_5 > payloadLength then
        error(ERR_BOUNDS)
    end
    if arrayCount_2 > 32 or arrayCount_2 * 2 > payloadLength - varCursor_5 then error(ERR_BOUNDS) end
    decodeBudget.remaining -= arrayCount_2
    if decodeBudget.remaining < 0 then error(ERR_BOUNDS) end
    local arrayValues_7 = table.create(arrayCount_2)
    for arrayIndex_6 = 1, arrayCount_2 do
        local arrayValue_8
        local structValue_9 = {}
        local structField_10
        local fieldNext_11 = varCursor_5 + 1
        if fieldNext_11 > payloadLength then
            error(ERR_BOUNDS)
        end
        structField_10 = (readu8(payload, varCursor_5) :: u8)
        varCursor_5 = fieldNext_11
        structValue_9["hp"] = structField_10
        local structField_12
        local vectorNext_13 = varCursor_5 + 12
        if vectorNext_13 > payloadLength then
            error(ERR_BOUNDS)
        end
        local vectorX_14 = readf32(payload, varCursor_5)
        local vectorY_15 = readf32(payload, varCursor_5 + 4)
        local vectorZ_16 = readf32(payload, varCursor_5 + 8)
        structField_12 = Vector3.new(vectorX_14, vectorY_15, vectorZ_16)
        varCursor_5 = vectorNext_13
        structValue_9["pos"] = structField_12
        arrayValue_8 = structValue_9
        arrayValues_7[arrayIndex_6] = arrayValue_8
    end
    decoded_v2 = arrayValues_7
    offset = varCursor_5
    return decoded_v2, offset
end

local Handler_Net_Targets_reliable_1: ((v1: any, v2: { TargetState }) -> ())? = nil
local HandlerToken_Net_Targets_reliable_1 = 0

local function Skip_Net_Targets_reliable_1(payload, payloadLength, offset, decodeBudget)
    decodeBudget = decodeBudget or { remaining = MaxDecodeWork }
    local prefixCursor_1 = offset
    local lengthNext_3 = prefixCursor_1 + 1
    if lengthNext_3 > payloadLength then error(ERR_BOUNDS) end
    local arrayCount_2 = readu8(payload, prefixCursor_1)
    prefixCursor_1 = lengthNext_3
    if arrayCount_2 > 32 then
        error(ERR_SCHEMA)
    end
    local fixedCursor_4 = prefixCursor_1
    local varCursor_5 = fixedCursor_4
    if varCursor_5 > payloadLength then
        error(ERR_BOUNDS)
    end
    decodeBudget.remaining -= arrayCount_2
    if decodeBudget.remaining < 0 then error(ERR_BOUNDS) end
    for skipArrayIndex_6 = 1, arrayCount_2 do
        local skipNext_7 = varCursor_5 + 1
        if skipNext_7 > payloadLength then
            error(ERR_BOUNDS)
        end
        varCursor_5 = skipNext_7
        local skipVectorNext_8 = varCursor_5 + 12
        if skipVectorNext_8 > payloadLength then
            error(ERR_BOUNDS)
        end
        varCursor_5 = skipVectorNext_8
    end
    offset = varCursor_5
    return offset
end

function Net_Targets_reliable_1.On(callback: Net_Targets_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Targets_reliable_1 += 1
    local token = HandlerToken_Net_Targets_reliable_1
    Handler_Net_Targets_reliable_1 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Targets_reliable_1 == token then
            HandlerToken_Net_Targets_reliable_1 += 1
            Handler_Net_Targets_reliable_1 = nil
        end
    end)
end

RELIABLE_DISPATCH[1] = function(payload, payloadLength, offset, pass1)
    if not ValidatePass_Net_Targets_reliable_1(1, pass1) then
        return Skip_Net_Targets_reliable_1(payload, payloadLength, offset)
    end
    local decoded_v2, nextOffset = Decode_Net_Targets_reliable_1(payload, payloadLength, offset)
    local callback = Handler_Net_Targets_reliable_1
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, pass1, decoded_v2)
    return nextOffset
end

APIs[1] = Net_Targets_reliable_1
end
do
local Net_Hit_reliable_2: Net_Hit_reliable_ClientApi = {} :: Net_Hit_reliable_ClientApi
local MESSAGE_ID_Net_Hit_reliable_2 = 2

local function ValidatePass_Net_Hit_reliable_2(passCount, pass1)
    if passCount ~= 1 then
        return false
    end
    if pass1 == nil then
        return false
    end
    local passType_1 = typeof(pass1)
    if passType_1 ~= "Instance" then
        if passType_1 ~= "Instance" or not pass1:IsA("Instance") then
            return false
        end
    end
    return true
end

local Handler_Net_Hit_reliable_2: ((v1: Instance, v2: Vector3, v3: Vector3, v4: u8) -> ())? = nil
local HandlerToken_Net_Hit_reliable_2 = 0

function Net_Hit_reliable_2.Fire(p_v1: Instance, p_v2: Vector3, p_v3: Vector3, p_v4: u8): boolean
    if not ValidatePass_Net_Hit_reliable_2(1, p_v1) then
        error(ERR_PASS)
    end
    local __nr_totalSize = 1
    local vectorValue_1 = p_v2
    if not (vectorValue_1.X >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_1.X <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_1.Y >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_1.Y <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_1.Z >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_1.Z <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    __nr_totalSize += 12
    local vectorValue_2 = p_v3
    if not (vectorValue_2.X >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_2.X <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_2.Y >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_2.Y <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_2.Z >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (vectorValue_2.Z <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    __nr_totalSize += 12
    __nr_totalSize += 1
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Hit_reliable_2)
    local __nr_p = __nr_base + 1
    local vectorValue_3 = p_v2
    writef32(__nr_payload, __nr_p, vectorValue_3.X)
    __nr_p += 4
    writef32(__nr_payload, __nr_p, vectorValue_3.Y)
    __nr_p += 4
    writef32(__nr_payload, __nr_p, vectorValue_3.Z)
    __nr_p += 4
    local vectorValue_4 = p_v3
    writef32(__nr_payload, __nr_p, vectorValue_4.X)
    __nr_p += 4
    writef32(__nr_payload, __nr_p, vectorValue_4.Y)
    __nr_p += 4
    writef32(__nr_payload, __nr_p, vectorValue_4.Z)
    __nr_p += 4
    local fixedWriteBase_5 = __nr_p
    writeu8(__nr_payload, fixedWriteBase_5, p_v4)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Hit_reliable_2
    local __nr_slot = RELIABLE_QUEUE_SIZE
    RELIABLE_QUEUE_PASS_1[__nr_slot] = p_v1
    return true
end

APIs[2] = Net_Hit_reliable_2
end
local function StepReplication()
    FlushReliable()
    FlushUnreliable()
end

RunService.Heartbeat:Connect(StepReplication)

local function ReceiveReliable(payload, ...)
    if typeof(payload) ~= "buffer" then
        return
    end
    local payloadLength = len(payload)
    if payloadLength > MaxBatchBytes then return end
    if payloadLength < 1 then
        return
    end
    local passTable1 = ...
    local offset = 0
    local remainingMessages = MAX_BATCH_MESSAGES
    local messageIndex = 0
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
        remainingMessages -= segmentCount
        for _segmentIndex = 1, segmentCount do
            messageIndex += 1
            local messagePass1 = nil
            if type(passTable1) == "table" then
                messagePass1 = passTable1[messageIndex]
            end
            local nextOffset = dispatch(payload, payloadLength, offset, messagePass1)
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
Reliable.OnClientEvent:Connect(function(...)
    local ok, failure = pcall(ReceiveReliable, ...)
    if not ok then ReportError(failure) end
end)

local function ReceiveUnreliable(payload)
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
        remainingMessages -= segmentCount
        for _segmentIndex = 1, segmentCount do
            local nextOffset = dispatch(payload, payloadLength, offset)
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
Unreliable.OnClientEvent:Connect(function(...)
    local ok, failure = pcall(ReceiveUnreliable, ...)
    if not ok then ReportError(failure) end
end)

FunctionRemote.OnClientInvoke = function(payload, ...)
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
    return dispatch(payload, payloadLength)
end

local Stats: NetStats = {
    GetReliableDropped = function() return RELIABLE_DROPPED end,
    GetUnreliableDropped = function() return UNRELIABLE_DROPPED end,
    GetReliableQueueSize = function() return RELIABLE_QUEUE_SIZE end,
    GetUnreliableQueueSize = function() return UNRELIABLE_QUEUE_SIZE end,
}

local Net = {
Targets = APIs[1],
Hit = APIs[2],
}

Net.StepReplication = StepReplication
Net.Stats = Stats
local NetTyped: NetRoot = Net

return table.freeze(NetTyped)
