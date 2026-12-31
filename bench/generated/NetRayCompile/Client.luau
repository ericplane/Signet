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
type Entity = typeof(Types.Entity)
type Guild = typeof(Types.Guild)
type Settings = typeof(Types.Settings)
type Mixed = typeof(Types.Mixed)
type Item = typeof(Types.Item)
type InventoryData = typeof(Types.InventoryData)
type UploadData = typeof(Types.UploadData)
type Net_Entities_reliable_ClientApi = typeof(Types.Net_Entities_reliable_ClientApi)
type Net_Entities_reliable_ClientEventCallback = typeof(Types.Net_Entities_reliable_ClientEventCallback)
type Net_Bools_reliable_ClientApi = typeof(Types.Net_Bools_reliable_ClientApi)
type Net_Bools_reliable_ClientEventCallback = typeof(Types.Net_Bools_reliable_ClientEventCallback)
type Net_MixedDown_reliable_ClientApi = typeof(Types.Net_MixedDown_reliable_ClientApi)
type Net_MixedDown_reliable_ClientEventCallback = typeof(Types.Net_MixedDown_reliable_ClientEventCallback)
type Net_MixedUp_reliable_ClientApi = typeof(Types.Net_MixedUp_reliable_ClientApi)
type Net_MixedUp_reliable_ClientEventCallback = typeof(Types.Net_MixedUp_reliable_ClientEventCallback)
type Net_Small_reliable_ClientApi = typeof(Types.Net_Small_reliable_ClientApi)
type Net_Small_reliable_ClientEventCallback = typeof(Types.Net_Small_reliable_ClientEventCallback)
type Net_Echo_function_ClientApi = typeof(Types.Net_Echo_function_ClientApi)
type Net_Echo_function_ClientFunctionCallback = typeof(Types.Net_Echo_function_ClientFunctionCallback)
type Net_Inventory_reliable_ClientApi = typeof(Types.Net_Inventory_reliable_ClientApi)
type Net_Inventory_reliable_ClientEventCallback = typeof(Types.Net_Inventory_reliable_ClientEventCallback)
type Net_Upload_reliable_ClientApi = typeof(Types.Net_Upload_reliable_ClientApi)
type Net_Upload_reliable_ClientEventCallback = typeof(Types.Net_Upload_reliable_ClientEventCallback)

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Reliable = ReplicatedStorage:WaitForChild("BENCH_NETRAY_RELIABLE") :: RemoteEvent
local Unreliable = ReplicatedStorage:WaitForChild("BENCH_NETRAY_UNRELIABLE") :: UnreliableRemoteEvent
local FunctionRemote = ReplicatedStorage:WaitForChild("BENCH_NETRAY_FUNCTION") :: RemoteFunction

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
local writeu16 = buffer.writeu16
local writeu32 = buffer.writeu32

local writef32 = buffer.writef32
local writestring = buffer.writestring
local readu8 = buffer.readu8
local readu16 = buffer.readu16
local readu32 = buffer.readu32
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
local Net_Entities_reliable_1: Net_Entities_reliable_ClientApi = {} :: Net_Entities_reliable_ClientApi
local MESSAGE_ID_Net_Entities_reliable_1 = 1

local function Decode_Net_Entities_reliable_1(payload, payloadLength, offset, decodeBudget)
    decodeBudget = decodeBudget or { remaining = MaxDecodeWork }
    local decoded_data
    local prefixCursor_1 = offset
    local lengthNext_3 = prefixCursor_1 + 1
    if lengthNext_3 > payloadLength then error(ERR_BOUNDS) end
    local arrayCount_2 = readu8(payload, prefixCursor_1)
    prefixCursor_1 = lengthNext_3
    if arrayCount_2 > 128 then
        error(ERR_SCHEMA)
    end
    local fixedCursor_4 = prefixCursor_1
    local varCursor_5 = fixedCursor_4
    if varCursor_5 > payloadLength then
        error(ERR_BOUNDS)
    end
    if arrayCount_2 > 128 or arrayCount_2 * 9 > payloadLength - varCursor_5 then error(ERR_BOUNDS) end
    decodeBudget.remaining -= arrayCount_2
    if decodeBudget.remaining < 0 then error(ERR_BOUNDS) end
    local arrayValues_7 = table.create(arrayCount_2)
    for arrayIndex_6 = 1, arrayCount_2 do
        local arrayValue_8
        local structValue_9 = {}
        local structField_10
        local fieldNext_11 = varCursor_5 + 2
        if fieldNext_11 > payloadLength then
            error(ERR_BOUNDS)
        end
        structField_10 = (readu16(payload, varCursor_5) :: u16)
        varCursor_5 = fieldNext_11
        structValue_9["id"] = structField_10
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
        local structField_17
        local vectorNext_18 = varCursor_5 + 6
        if vectorNext_18 > payloadLength then
            error(ERR_BOUNDS)
        end
        local vectorX_19 = readf16(payload, varCursor_5)
        local vectorY_20 = readf16(payload, varCursor_5 + 2)
        local vectorZ_21 = readf16(payload, varCursor_5 + 4)
        structField_17 = Vector3.new(vectorX_19, vectorY_20, vectorZ_21)
        varCursor_5 = vectorNext_18
        structValue_9["rot"] = structField_17
        local structField_22
        local fieldNext_23 = varCursor_5 + 1
        if fieldNext_23 > payloadLength then
            error(ERR_BOUNDS)
        end
        structField_22 = (readu8(payload, varCursor_5) :: u8)
        varCursor_5 = fieldNext_23
        structValue_9["hp"] = structField_22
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
        structValue_9["alive"] = structField_24
        local structField_27
        local boolNext_28 = varCursor_5 + 1
        if boolNext_28 > payloadLength then
            error(ERR_BOUNDS)
        end
        local rawBool_29 = readu8(payload, varCursor_5)
        varCursor_5 = boolNext_28
        if rawBool_29 ~= 0 and rawBool_29 ~= 1 then
            error(ERR_TAG)
        end
        structField_27 = rawBool_29 == 1
        structValue_9["crouching"] = structField_27
        local structField_30
        local boolNext_31 = varCursor_5 + 1
        if boolNext_31 > payloadLength then
            error(ERR_BOUNDS)
        end
        local rawBool_32 = readu8(payload, varCursor_5)
        varCursor_5 = boolNext_31
        if rawBool_32 ~= 0 and rawBool_32 ~= 1 then
            error(ERR_TAG)
        end
        structField_30 = rawBool_32 == 1
        structValue_9["sprinting"] = structField_30
        local structField_33
        local boolNext_34 = varCursor_5 + 1
        if boolNext_34 > payloadLength then
            error(ERR_BOUNDS)
        end
        local rawBool_35 = readu8(payload, varCursor_5)
        varCursor_5 = boolNext_34
        if rawBool_35 ~= 0 and rawBool_35 ~= 1 then
            error(ERR_TAG)
        end
        structField_33 = rawBool_35 == 1
        structValue_9["grounded"] = structField_33
        arrayValue_8 = structValue_9
        arrayValues_7[arrayIndex_6] = arrayValue_8
    end
    decoded_data = arrayValues_7
    offset = varCursor_5
    return decoded_data, offset
end

local Handler_Net_Entities_reliable_1: ((data: { Entity }) -> ())? = nil
local HandlerToken_Net_Entities_reliable_1 = 0

function Net_Entities_reliable_1.On(callback: Net_Entities_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Entities_reliable_1 += 1
    local token = HandlerToken_Net_Entities_reliable_1
    Handler_Net_Entities_reliable_1 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Entities_reliable_1 == token then
            HandlerToken_Net_Entities_reliable_1 += 1
            Handler_Net_Entities_reliable_1 = nil
        end
    end)
end

RELIABLE_DISPATCH[1] = function(payload, payloadLength, offset)
    local decoded_data, nextOffset = Decode_Net_Entities_reliable_1(payload, payloadLength, offset)
    local callback = Handler_Net_Entities_reliable_1
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_data)
    return nextOffset
end

APIs[1] = Net_Entities_reliable_1
end
do
local Net_Bools_reliable_2: Net_Bools_reliable_ClientApi = {} :: Net_Bools_reliable_ClientApi
local MESSAGE_ID_Net_Bools_reliable_2 = 2

local function Decode_Net_Bools_reliable_2(payload, payloadLength, offset, decodeBudget)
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
    local varCursor_5 = fixedCursor_4
    if varCursor_5 > payloadLength then
        error(ERR_BOUNDS)
    end
    if arrayCount_2 > 1024 or ((arrayCount_2 + 7) // 8) > payloadLength - varCursor_5 then error(ERR_BOUNDS) end
    decodeBudget.remaining -= arrayCount_2
    if decodeBudget.remaining < 0 then error(ERR_BOUNDS) end
    local arrayValues_7 = table.create(arrayCount_2)
    local arrayPackedByteCount_9 = ((arrayCount_2 + 7) // 8)
    local arrayPackedCursor_10 = varCursor_5
    local arrayPackedNext_11 = arrayPackedCursor_10 + arrayPackedByteCount_9
    if arrayPackedNext_11 > payloadLength then
        error(ERR_BOUNDS)
    end
    local boolIndex_12 = 1
    for _ = 1, arrayCount_2 // 8 do
        local boolByte_13 = readu8(payload, arrayPackedCursor_10)
        arrayValues_7[boolIndex_12] = band(boolByte_13, 1) ~= 0
        arrayValues_7[boolIndex_12 + 1] = band(boolByte_13, 2) ~= 0
        arrayValues_7[boolIndex_12 + 2] = band(boolByte_13, 4) ~= 0
        arrayValues_7[boolIndex_12 + 3] = band(boolByte_13, 8) ~= 0
        arrayValues_7[boolIndex_12 + 4] = band(boolByte_13, 16) ~= 0
        arrayValues_7[boolIndex_12 + 5] = band(boolByte_13, 32) ~= 0
        arrayValues_7[boolIndex_12 + 6] = band(boolByte_13, 64) ~= 0
        arrayValues_7[boolIndex_12 + 7] = band(boolByte_13, 128) ~= 0
        boolIndex_12 += 8
        arrayPackedCursor_10 += 1
    end
    if boolIndex_12 <= arrayCount_2 then
        local boolByte_13 = readu8(payload, arrayPackedCursor_10)
        for boolIndex_12 = boolIndex_12, arrayCount_2 do
            arrayValues_7[boolIndex_12] = band(boolByte_13, 1) ~= 0
            boolByte_13 = rshift(boolByte_13, 1)
        end
        arrayPackedCursor_10 += 1
    end
    varCursor_5 = arrayPackedCursor_10
    decoded_data = arrayValues_7
    offset = varCursor_5
    return decoded_data, offset
end

local Handler_Net_Bools_reliable_2: ((data: { boolean }) -> ())? = nil
local HandlerToken_Net_Bools_reliable_2 = 0

function Net_Bools_reliable_2.On(callback: Net_Bools_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Bools_reliable_2 += 1
    local token = HandlerToken_Net_Bools_reliable_2
    Handler_Net_Bools_reliable_2 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Bools_reliable_2 == token then
            HandlerToken_Net_Bools_reliable_2 += 1
            Handler_Net_Bools_reliable_2 = nil
        end
    end)
end

RELIABLE_DISPATCH[2] = function(payload, payloadLength, offset)
    local decoded_data, nextOffset = Decode_Net_Bools_reliable_2(payload, payloadLength, offset)
    local callback = Handler_Net_Bools_reliable_2
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_data)
    return nextOffset
end

APIs[2] = Net_Bools_reliable_2
end
do
local Net_MixedDown_reliable_3: Net_MixedDown_reliable_ClientApi = {} :: Net_MixedDown_reliable_ClientApi
local MESSAGE_ID_Net_MixedDown_reliable_3 = 3

local function Decode_Net_MixedDown_reliable_3(payload, payloadLength, offset, decodeBudget)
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

local Handler_Net_MixedDown_reliable_3: ((data: Mixed) -> ())? = nil
local HandlerToken_Net_MixedDown_reliable_3 = 0

function Net_MixedDown_reliable_3.On(callback: Net_MixedDown_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_MixedDown_reliable_3 += 1
    local token = HandlerToken_Net_MixedDown_reliable_3
    Handler_Net_MixedDown_reliable_3 = callback
    return CreateConnection(function()
        if HandlerToken_Net_MixedDown_reliable_3 == token then
            HandlerToken_Net_MixedDown_reliable_3 += 1
            Handler_Net_MixedDown_reliable_3 = nil
        end
    end)
end

RELIABLE_DISPATCH[3] = function(payload, payloadLength, offset)
    local decoded_data, nextOffset = Decode_Net_MixedDown_reliable_3(payload, payloadLength, offset)
    local callback = Handler_Net_MixedDown_reliable_3
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_data)
    return nextOffset
end

APIs[3] = Net_MixedDown_reliable_3
end
do
local Net_MixedUp_reliable_4: Net_MixedUp_reliable_ClientApi = {} :: Net_MixedUp_reliable_ClientApi
local MESSAGE_ID_Net_MixedUp_reliable_4 = 4

local Handler_Net_MixedUp_reliable_4: ((data: Mixed) -> ())? = nil
local HandlerToken_Net_MixedUp_reliable_4 = 0

function Net_MixedUp_reliable_4.Fire(p_data: Mixed): boolean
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_MixedUp_reliable_4)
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
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_MixedUp_reliable_4
    return true
end

APIs[4] = Net_MixedUp_reliable_4
end
do
local Net_Small_reliable_5: Net_Small_reliable_ClientApi = {} :: Net_Small_reliable_ClientApi
local MESSAGE_ID_Net_Small_reliable_5 = 5

local Handler_Net_Small_reliable_5: ((v1: u8, v2: f32) -> ())? = nil
local HandlerToken_Net_Small_reliable_5 = 0

function Net_Small_reliable_5.Fire(p_v1: u8, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 6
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Small_reliable_5)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu8(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 1, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Small_reliable_5
    return true
end

APIs[5] = Net_Small_reliable_5
end
do
local Net_Echo_function_1: Net_Echo_function_ClientApi = {} :: Net_Echo_function_ClientApi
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

local Handler_Net_Echo_function_1: ((v1: u32) -> u32)? = nil
local HandlerToken_Net_Echo_function_1 = 0

function Net_Echo_function_1.On(callback: Net_Echo_function_ClientFunctionCallback): Connection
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

function Net_Echo_function_1.Call(p_v1: u32): u32
    local requestPayload = Encode_Net_Echo_function_1(p_v1)
    local responseCount, responsePayload = WithCount(FunctionRemote:InvokeServer(requestPayload))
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

FUNCTION_DISPATCH[1] = function(payload, payloadLength)
    local decoded_v1, offset = Decode_Net_Echo_function_1(payload, payloadLength, 1)
    if offset ~= payloadLength then
        error(ERR_SCHEMA)
    end
    local callback = Handler_Net_Echo_function_1
    if callback == nil then
        error(ERR_SCHEMA)
    end
    local callbackRet_1 = callback(decoded_v1)
    local responsePayload = EncodeReturn_Net_Echo_function_1(callbackRet_1)
    return responsePayload
end

APIs[6] = Net_Echo_function_1
end
do
local Net_Inventory_reliable_6: Net_Inventory_reliable_ClientApi = {} :: Net_Inventory_reliable_ClientApi
local MESSAGE_ID_Net_Inventory_reliable_6 = 6

local function Decode_Net_Inventory_reliable_6(payload, payloadLength, offset, decodeBudget)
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
    if arrayCount_2 > 4096 or arrayCount_2 * 7 > payloadLength - varCursor_5 then error(ERR_BOUNDS) end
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

local Handler_Net_Inventory_reliable_6: ((data: InventoryData) -> ())? = nil
local HandlerToken_Net_Inventory_reliable_6 = 0

function Net_Inventory_reliable_6.On(callback: Net_Inventory_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Inventory_reliable_6 += 1
    local token = HandlerToken_Net_Inventory_reliable_6
    Handler_Net_Inventory_reliable_6 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Inventory_reliable_6 == token then
            HandlerToken_Net_Inventory_reliable_6 += 1
            Handler_Net_Inventory_reliable_6 = nil
        end
    end)
end

RELIABLE_DISPATCH[6] = function(payload, payloadLength, offset)
    local decoded_data, nextOffset = Decode_Net_Inventory_reliable_6(payload, payloadLength, offset)
    local callback = Handler_Net_Inventory_reliable_6
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_data)
    return nextOffset
end

APIs[7] = Net_Inventory_reliable_6
end
do
local Net_Upload_reliable_7: Net_Upload_reliable_ClientApi = {} :: Net_Upload_reliable_ClientApi
local MESSAGE_ID_Net_Upload_reliable_7 = 7

local Handler_Net_Upload_reliable_7: ((data: UploadData) -> ())? = nil
local HandlerToken_Net_Upload_reliable_7 = 0

function Net_Upload_reliable_7.Fire(p_data: UploadData): boolean
    local __nr_prefixSize = 0
    local __nr_varSize = 0
    local arrayLen_1 = #p_data.items
    if arrayLen_1 > 1024 then error(ERR_SCHEMA) end
    if arrayLen_1 > 1024 then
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Upload_reliable_7)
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
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Upload_reliable_7
    return true
end

APIs[8] = Net_Upload_reliable_7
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
