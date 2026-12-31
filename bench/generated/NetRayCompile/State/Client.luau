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
type CrowdState = typeof(Types.CrowdState)
type KeyedRecord = typeof(Types.KeyedRecord)
type Net_Crowd_unreliable_ClientApi = typeof(Types.Net_Crowd_unreliable_ClientApi)
type Net_Crowd_unreliable_ClientEventCallback = typeof(Types.Net_Crowd_unreliable_ClientEventCallback)
type Net_Records_reliable_ClientApi = typeof(Types.Net_Records_reliable_ClientApi)
type Net_Records_reliable_ClientEventCallback = typeof(Types.Net_Records_reliable_ClientEventCallback)

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Reliable = ReplicatedStorage:WaitForChild("BENCH_NETRAY_STATE_RELIABLE") :: RemoteEvent
local Unreliable = ReplicatedStorage:WaitForChild("BENCH_NETRAY_STATE_UNRELIABLE") :: UnreliableRemoteEvent
local FunctionRemote = ReplicatedStorage:WaitForChild("BENCH_NETRAY_STATE_FUNCTION") :: RemoteFunction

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
local create = buffer.create
local copy = buffer.copy
local len = buffer.len
local writeu8 = buffer.writeu8

local readu8 = buffer.readu8
local readu16 = buffer.readu16
local function readf16(payload, offset)
    local bits = readu16(payload, offset)
    local sign = if bit32.band(bits, 32768) ~= 0 then -1 else 1
    local exp = bit32.band(bit32.rshift(bits, 10), 31)
    local mant = bit32.band(bits, 1023)
    if exp == 0 then
        if mant == 0 then
            return sign * 0
        end
        return sign * (mant / 1024) * (2 ^ -14)
    end
    if exp == 31 then
        if mant == 0 then
            return sign * math.huge
        end
        return 0 / 0
    end
    return sign * (1 + mant / 1024) * (2 ^ (exp - 15))
end

local readf32 = buffer.readf32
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
local MAX_RELIABLE_ID = 1
local MAX_UNRELIABLE_ID = 1
local MAX_FUNCTION_ID = 0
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
    Reliable:FireServer(payloadToSend)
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
local Net_Crowd_unreliable_1: Net_Crowd_unreliable_ClientApi = {} :: Net_Crowd_unreliable_ClientApi
local MESSAGE_ID_Net_Crowd_unreliable_1 = 1

local function Decode_Net_Crowd_unreliable_1(payload, payloadLength, offset, decodeBudget)
    local decoded_data
    local structValue_1 = {}
    local structField_2
    local fieldNext_3 = offset + 2
    if fieldNext_3 > payloadLength then
        error(ERR_BOUNDS)
    end
    structField_2 = (readu16(payload, offset) :: u16)
    offset = fieldNext_3
    structValue_1["id"] = structField_2
    local structField_4
    local fieldNext_5 = offset + 2
    if fieldNext_5 > payloadLength then
        error(ERR_BOUNDS)
    end
    structField_4 = (readu16(payload, offset) :: u16)
    offset = fieldNext_5
    structValue_1["seq"] = structField_4
    local structField_6
    local vectorNext_7 = offset + 12
    if vectorNext_7 > payloadLength then
        error(ERR_BOUNDS)
    end
    local vectorX_8 = readf32(payload, offset)
    local vectorY_9 = readf32(payload, offset + 4)
    local vectorZ_10 = readf32(payload, offset + 8)
    structField_6 = Vector3.new(vectorX_8, vectorY_9, vectorZ_10)
    offset = vectorNext_7
    structValue_1["pos"] = structField_6
    local structField_11
    local fieldNext_12 = offset + 2
    if fieldNext_12 > payloadLength then
        error(ERR_BOUNDS)
    end
    structField_11 = (readf16(payload, offset) :: f16)
    offset = fieldNext_12
    structValue_1["yaw"] = structField_11
    decoded_data = structValue_1
    return decoded_data, offset
end

local Handler_Net_Crowd_unreliable_1: ((data: CrowdState) -> ())? = nil
local HandlerToken_Net_Crowd_unreliable_1 = 0

function Net_Crowd_unreliable_1.On(callback: Net_Crowd_unreliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Crowd_unreliable_1 += 1
    local token = HandlerToken_Net_Crowd_unreliable_1
    Handler_Net_Crowd_unreliable_1 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Crowd_unreliable_1 == token then
            HandlerToken_Net_Crowd_unreliable_1 += 1
            Handler_Net_Crowd_unreliable_1 = nil
        end
    end)
end

UNRELIABLE_DISPATCH[1] = function(payload, payloadLength, offset)
    local decoded_data, nextOffset = Decode_Net_Crowd_unreliable_1(payload, payloadLength, offset)
    local callback = Handler_Net_Crowd_unreliable_1
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_data)
    return nextOffset
end

APIs[1] = Net_Crowd_unreliable_1
end
do
local Net_Records_reliable_1: Net_Records_reliable_ClientApi = {} :: Net_Records_reliable_ClientApi
local MESSAGE_ID_Net_Records_reliable_1 = 1

local function Decode_Net_Records_reliable_1(payload, payloadLength, offset, decodeBudget)
    decodeBudget = decodeBudget or { remaining = MaxDecodeWork }
    local decoded_data
    local prefixCursor_1 = offset
    local lengthNext_3 = prefixCursor_1 + 2
    if lengthNext_3 > payloadLength then error(ERR_BOUNDS) end
    local arrayCount_2 = readu16(payload, prefixCursor_1)
    prefixCursor_1 = lengthNext_3
    if arrayCount_2 > 4096 then
        error(ERR_SCHEMA)
    end
    local fixedCursor_4 = prefixCursor_1
    local varCursor_5 = fixedCursor_4
    if varCursor_5 > payloadLength then
        error(ERR_BOUNDS)
    end
    if arrayCount_2 > 4096 or arrayCount_2 * 6 > payloadLength - varCursor_5 then error(ERR_BOUNDS) end
    decodeBudget.remaining -= arrayCount_2
    if decodeBudget.remaining < 0 then error(ERR_BOUNDS) end
    local arrayValues_7 = table.create(arrayCount_2)
    for arrayIndex_6 = 1, arrayCount_2 do
        local arrayValue_8
        local fixedStructValue_9 = {}
        local fixedStructField_10
        fixedStructField_10 = (readu16(payload, varCursor_5) :: u16)
        fixedStructValue_9["id"] = fixedStructField_10
        local fixedStructField_11
        fixedStructField_11 = (readu16(payload, varCursor_5 + 2) :: u16)
        fixedStructValue_9["count"] = fixedStructField_11
        local fixedStructField_12
        fixedStructField_12 = (readu8(payload, varCursor_5 + 4) :: u8)
        fixedStructValue_9["level"] = fixedStructField_12
        local fixedStructField_13
        local rawBool_14 = readu8(payload, varCursor_5 + 5)
        if rawBool_14 ~= 0 and rawBool_14 ~= 1 then
            error(ERR_TAG)
        end
        fixedStructField_13 = rawBool_14 == 1
        fixedStructValue_9["equipped"] = fixedStructField_13
        arrayValue_8 = fixedStructValue_9
        varCursor_5 += 6
        arrayValues_7[arrayIndex_6] = arrayValue_8
    end
    decoded_data = arrayValues_7
    offset = varCursor_5
    return decoded_data, offset
end

local Handler_Net_Records_reliable_1: ((data: { KeyedRecord }) -> ())? = nil
local HandlerToken_Net_Records_reliable_1 = 0

function Net_Records_reliable_1.On(callback: Net_Records_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Records_reliable_1 += 1
    local token = HandlerToken_Net_Records_reliable_1
    Handler_Net_Records_reliable_1 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Records_reliable_1 == token then
            HandlerToken_Net_Records_reliable_1 += 1
            Handler_Net_Records_reliable_1 = nil
        end
    end)
end

RELIABLE_DISPATCH[1] = function(payload, payloadLength, offset)
    local decoded_data, nextOffset = Decode_Net_Records_reliable_1(payload, payloadLength, offset)
    local callback = Handler_Net_Records_reliable_1
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_data)
    return nextOffset
end

APIs[2] = Net_Records_reliable_1
end
local function StepReplication()
    FlushReliable()
    FlushUnreliable()
end

RunService.Heartbeat:Connect(StepReplication)

local function ReceiveReliable(payload)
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
Crowd = APIs[1],
Records = APIs[2],
}

Net.StepReplication = StepReplication
Net.Stats = Stats
local NetTyped: NetRoot = Net

return table.freeze(NetTyped)
