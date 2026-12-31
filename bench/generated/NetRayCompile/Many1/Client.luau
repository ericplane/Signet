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
type Net_Event001Down_reliable_ClientApi = typeof(Types.Net_Event001Down_reliable_ClientApi)
type Net_Event001Down_reliable_ClientEventCallback = typeof(Types.Net_Event001Down_reliable_ClientEventCallback)
type Net_Event001Up_reliable_ClientApi = typeof(Types.Net_Event001Up_reliable_ClientApi)
type Net_Event001Up_reliable_ClientEventCallback = typeof(Types.Net_Event001Up_reliable_ClientEventCallback)
type Net_Event002Down_reliable_ClientApi = typeof(Types.Net_Event002Down_reliable_ClientApi)
type Net_Event002Down_reliable_ClientEventCallback = typeof(Types.Net_Event002Down_reliable_ClientEventCallback)
type Net_Event002Up_reliable_ClientApi = typeof(Types.Net_Event002Up_reliable_ClientApi)
type Net_Event002Up_reliable_ClientEventCallback = typeof(Types.Net_Event002Up_reliable_ClientEventCallback)
type Net_Event003Down_reliable_ClientApi = typeof(Types.Net_Event003Down_reliable_ClientApi)
type Net_Event003Down_reliable_ClientEventCallback = typeof(Types.Net_Event003Down_reliable_ClientEventCallback)
type Net_Event003Up_reliable_ClientApi = typeof(Types.Net_Event003Up_reliable_ClientApi)
type Net_Event003Up_reliable_ClientEventCallback = typeof(Types.Net_Event003Up_reliable_ClientEventCallback)
type Net_Event004Down_reliable_ClientApi = typeof(Types.Net_Event004Down_reliable_ClientApi)
type Net_Event004Down_reliable_ClientEventCallback = typeof(Types.Net_Event004Down_reliable_ClientEventCallback)
type Net_Event004Up_reliable_ClientApi = typeof(Types.Net_Event004Up_reliable_ClientApi)
type Net_Event004Up_reliable_ClientEventCallback = typeof(Types.Net_Event004Up_reliable_ClientEventCallback)
type Net_Event005Down_reliable_ClientApi = typeof(Types.Net_Event005Down_reliable_ClientApi)
type Net_Event005Down_reliable_ClientEventCallback = typeof(Types.Net_Event005Down_reliable_ClientEventCallback)
type Net_Event005Up_reliable_ClientApi = typeof(Types.Net_Event005Up_reliable_ClientApi)
type Net_Event005Up_reliable_ClientEventCallback = typeof(Types.Net_Event005Up_reliable_ClientEventCallback)
type Net_Event006Down_reliable_ClientApi = typeof(Types.Net_Event006Down_reliable_ClientApi)
type Net_Event006Down_reliable_ClientEventCallback = typeof(Types.Net_Event006Down_reliable_ClientEventCallback)
type Net_Event006Up_reliable_ClientApi = typeof(Types.Net_Event006Up_reliable_ClientApi)
type Net_Event006Up_reliable_ClientEventCallback = typeof(Types.Net_Event006Up_reliable_ClientEventCallback)
type Net_Event007Down_reliable_ClientApi = typeof(Types.Net_Event007Down_reliable_ClientApi)
type Net_Event007Down_reliable_ClientEventCallback = typeof(Types.Net_Event007Down_reliable_ClientEventCallback)
type Net_Event007Up_reliable_ClientApi = typeof(Types.Net_Event007Up_reliable_ClientApi)
type Net_Event007Up_reliable_ClientEventCallback = typeof(Types.Net_Event007Up_reliable_ClientEventCallback)
type Net_Event008Down_reliable_ClientApi = typeof(Types.Net_Event008Down_reliable_ClientApi)
type Net_Event008Down_reliable_ClientEventCallback = typeof(Types.Net_Event008Down_reliable_ClientEventCallback)
type Net_Event008Up_reliable_ClientApi = typeof(Types.Net_Event008Up_reliable_ClientApi)
type Net_Event008Up_reliable_ClientEventCallback = typeof(Types.Net_Event008Up_reliable_ClientEventCallback)
type Net_Event009Down_reliable_ClientApi = typeof(Types.Net_Event009Down_reliable_ClientApi)
type Net_Event009Down_reliable_ClientEventCallback = typeof(Types.Net_Event009Down_reliable_ClientEventCallback)
type Net_Event009Up_reliable_ClientApi = typeof(Types.Net_Event009Up_reliable_ClientApi)
type Net_Event009Up_reliable_ClientEventCallback = typeof(Types.Net_Event009Up_reliable_ClientEventCallback)
type Net_Event010Down_reliable_ClientApi = typeof(Types.Net_Event010Down_reliable_ClientApi)
type Net_Event010Down_reliable_ClientEventCallback = typeof(Types.Net_Event010Down_reliable_ClientEventCallback)
type Net_Event010Up_reliable_ClientApi = typeof(Types.Net_Event010Up_reliable_ClientApi)
type Net_Event010Up_reliable_ClientEventCallback = typeof(Types.Net_Event010Up_reliable_ClientEventCallback)
type Net_Event011Down_reliable_ClientApi = typeof(Types.Net_Event011Down_reliable_ClientApi)
type Net_Event011Down_reliable_ClientEventCallback = typeof(Types.Net_Event011Down_reliable_ClientEventCallback)
type Net_Event011Up_reliable_ClientApi = typeof(Types.Net_Event011Up_reliable_ClientApi)
type Net_Event011Up_reliable_ClientEventCallback = typeof(Types.Net_Event011Up_reliable_ClientEventCallback)
type Net_Event012Down_reliable_ClientApi = typeof(Types.Net_Event012Down_reliable_ClientApi)
type Net_Event012Down_reliable_ClientEventCallback = typeof(Types.Net_Event012Down_reliable_ClientEventCallback)
type Net_Event012Up_reliable_ClientApi = typeof(Types.Net_Event012Up_reliable_ClientApi)
type Net_Event012Up_reliable_ClientEventCallback = typeof(Types.Net_Event012Up_reliable_ClientEventCallback)
type Net_Event013Down_reliable_ClientApi = typeof(Types.Net_Event013Down_reliable_ClientApi)
type Net_Event013Down_reliable_ClientEventCallback = typeof(Types.Net_Event013Down_reliable_ClientEventCallback)
type Net_Event013Up_reliable_ClientApi = typeof(Types.Net_Event013Up_reliable_ClientApi)
type Net_Event013Up_reliable_ClientEventCallback = typeof(Types.Net_Event013Up_reliable_ClientEventCallback)
type Net_Event014Down_reliable_ClientApi = typeof(Types.Net_Event014Down_reliable_ClientApi)
type Net_Event014Down_reliable_ClientEventCallback = typeof(Types.Net_Event014Down_reliable_ClientEventCallback)
type Net_Event014Up_reliable_ClientApi = typeof(Types.Net_Event014Up_reliable_ClientApi)
type Net_Event014Up_reliable_ClientEventCallback = typeof(Types.Net_Event014Up_reliable_ClientEventCallback)
type Net_Event015Down_reliable_ClientApi = typeof(Types.Net_Event015Down_reliable_ClientApi)
type Net_Event015Down_reliable_ClientEventCallback = typeof(Types.Net_Event015Down_reliable_ClientEventCallback)
type Net_Event015Up_reliable_ClientApi = typeof(Types.Net_Event015Up_reliable_ClientApi)
type Net_Event015Up_reliable_ClientEventCallback = typeof(Types.Net_Event015Up_reliable_ClientEventCallback)
type Net_Event016Down_reliable_ClientApi = typeof(Types.Net_Event016Down_reliable_ClientApi)
type Net_Event016Down_reliable_ClientEventCallback = typeof(Types.Net_Event016Down_reliable_ClientEventCallback)
type Net_Event016Up_reliable_ClientApi = typeof(Types.Net_Event016Up_reliable_ClientApi)
type Net_Event016Up_reliable_ClientEventCallback = typeof(Types.Net_Event016Up_reliable_ClientEventCallback)
type Net_Event017Down_reliable_ClientApi = typeof(Types.Net_Event017Down_reliable_ClientApi)
type Net_Event017Down_reliable_ClientEventCallback = typeof(Types.Net_Event017Down_reliable_ClientEventCallback)
type Net_Event017Up_reliable_ClientApi = typeof(Types.Net_Event017Up_reliable_ClientApi)
type Net_Event017Up_reliable_ClientEventCallback = typeof(Types.Net_Event017Up_reliable_ClientEventCallback)
type Net_Event018Down_reliable_ClientApi = typeof(Types.Net_Event018Down_reliable_ClientApi)
type Net_Event018Down_reliable_ClientEventCallback = typeof(Types.Net_Event018Down_reliable_ClientEventCallback)
type Net_Event018Up_reliable_ClientApi = typeof(Types.Net_Event018Up_reliable_ClientApi)
type Net_Event018Up_reliable_ClientEventCallback = typeof(Types.Net_Event018Up_reliable_ClientEventCallback)
type Net_Event019Down_reliable_ClientApi = typeof(Types.Net_Event019Down_reliable_ClientApi)
type Net_Event019Down_reliable_ClientEventCallback = typeof(Types.Net_Event019Down_reliable_ClientEventCallback)
type Net_Event019Up_reliable_ClientApi = typeof(Types.Net_Event019Up_reliable_ClientApi)
type Net_Event019Up_reliable_ClientEventCallback = typeof(Types.Net_Event019Up_reliable_ClientEventCallback)
type Net_Event020Down_reliable_ClientApi = typeof(Types.Net_Event020Down_reliable_ClientApi)
type Net_Event020Down_reliable_ClientEventCallback = typeof(Types.Net_Event020Down_reliable_ClientEventCallback)
type Net_Event020Up_reliable_ClientApi = typeof(Types.Net_Event020Up_reliable_ClientApi)
type Net_Event020Up_reliable_ClientEventCallback = typeof(Types.Net_Event020Up_reliable_ClientEventCallback)
type Net_Event021Down_reliable_ClientApi = typeof(Types.Net_Event021Down_reliable_ClientApi)
type Net_Event021Down_reliable_ClientEventCallback = typeof(Types.Net_Event021Down_reliable_ClientEventCallback)
type Net_Event021Up_reliable_ClientApi = typeof(Types.Net_Event021Up_reliable_ClientApi)
type Net_Event021Up_reliable_ClientEventCallback = typeof(Types.Net_Event021Up_reliable_ClientEventCallback)
type Net_Event022Down_reliable_ClientApi = typeof(Types.Net_Event022Down_reliable_ClientApi)
type Net_Event022Down_reliable_ClientEventCallback = typeof(Types.Net_Event022Down_reliable_ClientEventCallback)
type Net_Event022Up_reliable_ClientApi = typeof(Types.Net_Event022Up_reliable_ClientApi)
type Net_Event022Up_reliable_ClientEventCallback = typeof(Types.Net_Event022Up_reliable_ClientEventCallback)
type Net_Event023Down_reliable_ClientApi = typeof(Types.Net_Event023Down_reliable_ClientApi)
type Net_Event023Down_reliable_ClientEventCallback = typeof(Types.Net_Event023Down_reliable_ClientEventCallback)
type Net_Event023Up_reliable_ClientApi = typeof(Types.Net_Event023Up_reliable_ClientApi)
type Net_Event023Up_reliable_ClientEventCallback = typeof(Types.Net_Event023Up_reliable_ClientEventCallback)
type Net_Event024Down_reliable_ClientApi = typeof(Types.Net_Event024Down_reliable_ClientApi)
type Net_Event024Down_reliable_ClientEventCallback = typeof(Types.Net_Event024Down_reliable_ClientEventCallback)
type Net_Event024Up_reliable_ClientApi = typeof(Types.Net_Event024Up_reliable_ClientApi)
type Net_Event024Up_reliable_ClientEventCallback = typeof(Types.Net_Event024Up_reliable_ClientEventCallback)
type Net_Event025Down_reliable_ClientApi = typeof(Types.Net_Event025Down_reliable_ClientApi)
type Net_Event025Down_reliable_ClientEventCallback = typeof(Types.Net_Event025Down_reliable_ClientEventCallback)
type Net_Event025Up_reliable_ClientApi = typeof(Types.Net_Event025Up_reliable_ClientApi)
type Net_Event025Up_reliable_ClientEventCallback = typeof(Types.Net_Event025Up_reliable_ClientEventCallback)
type Net_Event026Down_reliable_ClientApi = typeof(Types.Net_Event026Down_reliable_ClientApi)
type Net_Event026Down_reliable_ClientEventCallback = typeof(Types.Net_Event026Down_reliable_ClientEventCallback)
type Net_Event026Up_reliable_ClientApi = typeof(Types.Net_Event026Up_reliable_ClientApi)
type Net_Event026Up_reliable_ClientEventCallback = typeof(Types.Net_Event026Up_reliable_ClientEventCallback)
type Net_Event027Down_reliable_ClientApi = typeof(Types.Net_Event027Down_reliable_ClientApi)
type Net_Event027Down_reliable_ClientEventCallback = typeof(Types.Net_Event027Down_reliable_ClientEventCallback)
type Net_Event027Up_reliable_ClientApi = typeof(Types.Net_Event027Up_reliable_ClientApi)
type Net_Event027Up_reliable_ClientEventCallback = typeof(Types.Net_Event027Up_reliable_ClientEventCallback)
type Net_Event028Down_reliable_ClientApi = typeof(Types.Net_Event028Down_reliable_ClientApi)
type Net_Event028Down_reliable_ClientEventCallback = typeof(Types.Net_Event028Down_reliable_ClientEventCallback)
type Net_Event028Up_reliable_ClientApi = typeof(Types.Net_Event028Up_reliable_ClientApi)
type Net_Event028Up_reliable_ClientEventCallback = typeof(Types.Net_Event028Up_reliable_ClientEventCallback)
type Net_Event029Down_reliable_ClientApi = typeof(Types.Net_Event029Down_reliable_ClientApi)
type Net_Event029Down_reliable_ClientEventCallback = typeof(Types.Net_Event029Down_reliable_ClientEventCallback)
type Net_Event029Up_reliable_ClientApi = typeof(Types.Net_Event029Up_reliable_ClientApi)
type Net_Event029Up_reliable_ClientEventCallback = typeof(Types.Net_Event029Up_reliable_ClientEventCallback)
type Net_Event030Down_reliable_ClientApi = typeof(Types.Net_Event030Down_reliable_ClientApi)
type Net_Event030Down_reliable_ClientEventCallback = typeof(Types.Net_Event030Down_reliable_ClientEventCallback)
type Net_Event030Up_reliable_ClientApi = typeof(Types.Net_Event030Up_reliable_ClientApi)
type Net_Event030Up_reliable_ClientEventCallback = typeof(Types.Net_Event030Up_reliable_ClientEventCallback)
type Net_Event031Down_reliable_ClientApi = typeof(Types.Net_Event031Down_reliable_ClientApi)
type Net_Event031Down_reliable_ClientEventCallback = typeof(Types.Net_Event031Down_reliable_ClientEventCallback)
type Net_Event031Up_reliable_ClientApi = typeof(Types.Net_Event031Up_reliable_ClientApi)
type Net_Event031Up_reliable_ClientEventCallback = typeof(Types.Net_Event031Up_reliable_ClientEventCallback)
type Net_Event032Down_reliable_ClientApi = typeof(Types.Net_Event032Down_reliable_ClientApi)
type Net_Event032Down_reliable_ClientEventCallback = typeof(Types.Net_Event032Down_reliable_ClientEventCallback)
type Net_Event032Up_reliable_ClientApi = typeof(Types.Net_Event032Up_reliable_ClientApi)
type Net_Event032Up_reliable_ClientEventCallback = typeof(Types.Net_Event032Up_reliable_ClientEventCallback)
type Net_Event033Down_reliable_ClientApi = typeof(Types.Net_Event033Down_reliable_ClientApi)
type Net_Event033Down_reliable_ClientEventCallback = typeof(Types.Net_Event033Down_reliable_ClientEventCallback)
type Net_Event033Up_reliable_ClientApi = typeof(Types.Net_Event033Up_reliable_ClientApi)
type Net_Event033Up_reliable_ClientEventCallback = typeof(Types.Net_Event033Up_reliable_ClientEventCallback)
type Net_Event034Down_reliable_ClientApi = typeof(Types.Net_Event034Down_reliable_ClientApi)
type Net_Event034Down_reliable_ClientEventCallback = typeof(Types.Net_Event034Down_reliable_ClientEventCallback)
type Net_Event034Up_reliable_ClientApi = typeof(Types.Net_Event034Up_reliable_ClientApi)
type Net_Event034Up_reliable_ClientEventCallback = typeof(Types.Net_Event034Up_reliable_ClientEventCallback)
type Net_Event035Down_reliable_ClientApi = typeof(Types.Net_Event035Down_reliable_ClientApi)
type Net_Event035Down_reliable_ClientEventCallback = typeof(Types.Net_Event035Down_reliable_ClientEventCallback)
type Net_Event035Up_reliable_ClientApi = typeof(Types.Net_Event035Up_reliable_ClientApi)
type Net_Event035Up_reliable_ClientEventCallback = typeof(Types.Net_Event035Up_reliable_ClientEventCallback)
type Net_Event036Down_reliable_ClientApi = typeof(Types.Net_Event036Down_reliable_ClientApi)
type Net_Event036Down_reliable_ClientEventCallback = typeof(Types.Net_Event036Down_reliable_ClientEventCallback)
type Net_Event036Up_reliable_ClientApi = typeof(Types.Net_Event036Up_reliable_ClientApi)
type Net_Event036Up_reliable_ClientEventCallback = typeof(Types.Net_Event036Up_reliable_ClientEventCallback)
type Net_Event037Down_reliable_ClientApi = typeof(Types.Net_Event037Down_reliable_ClientApi)
type Net_Event037Down_reliable_ClientEventCallback = typeof(Types.Net_Event037Down_reliable_ClientEventCallback)
type Net_Event037Up_reliable_ClientApi = typeof(Types.Net_Event037Up_reliable_ClientApi)
type Net_Event037Up_reliable_ClientEventCallback = typeof(Types.Net_Event037Up_reliable_ClientEventCallback)
type Net_Event038Down_reliable_ClientApi = typeof(Types.Net_Event038Down_reliable_ClientApi)
type Net_Event038Down_reliable_ClientEventCallback = typeof(Types.Net_Event038Down_reliable_ClientEventCallback)
type Net_Event038Up_reliable_ClientApi = typeof(Types.Net_Event038Up_reliable_ClientApi)
type Net_Event038Up_reliable_ClientEventCallback = typeof(Types.Net_Event038Up_reliable_ClientEventCallback)
type Net_Event039Down_reliable_ClientApi = typeof(Types.Net_Event039Down_reliable_ClientApi)
type Net_Event039Down_reliable_ClientEventCallback = typeof(Types.Net_Event039Down_reliable_ClientEventCallback)
type Net_Event039Up_reliable_ClientApi = typeof(Types.Net_Event039Up_reliable_ClientApi)
type Net_Event039Up_reliable_ClientEventCallback = typeof(Types.Net_Event039Up_reliable_ClientEventCallback)
type Net_Event040Down_reliable_ClientApi = typeof(Types.Net_Event040Down_reliable_ClientApi)
type Net_Event040Down_reliable_ClientEventCallback = typeof(Types.Net_Event040Down_reliable_ClientEventCallback)
type Net_Event040Up_reliable_ClientApi = typeof(Types.Net_Event040Up_reliable_ClientApi)
type Net_Event040Up_reliable_ClientEventCallback = typeof(Types.Net_Event040Up_reliable_ClientEventCallback)
type Net_Event041Down_reliable_ClientApi = typeof(Types.Net_Event041Down_reliable_ClientApi)
type Net_Event041Down_reliable_ClientEventCallback = typeof(Types.Net_Event041Down_reliable_ClientEventCallback)
type Net_Event041Up_reliable_ClientApi = typeof(Types.Net_Event041Up_reliable_ClientApi)
type Net_Event041Up_reliable_ClientEventCallback = typeof(Types.Net_Event041Up_reliable_ClientEventCallback)
type Net_Event042Down_reliable_ClientApi = typeof(Types.Net_Event042Down_reliable_ClientApi)
type Net_Event042Down_reliable_ClientEventCallback = typeof(Types.Net_Event042Down_reliable_ClientEventCallback)
type Net_Event042Up_reliable_ClientApi = typeof(Types.Net_Event042Up_reliable_ClientApi)
type Net_Event042Up_reliable_ClientEventCallback = typeof(Types.Net_Event042Up_reliable_ClientEventCallback)
type Net_Event043Down_reliable_ClientApi = typeof(Types.Net_Event043Down_reliable_ClientApi)
type Net_Event043Down_reliable_ClientEventCallback = typeof(Types.Net_Event043Down_reliable_ClientEventCallback)
type Net_Event043Up_reliable_ClientApi = typeof(Types.Net_Event043Up_reliable_ClientApi)
type Net_Event043Up_reliable_ClientEventCallback = typeof(Types.Net_Event043Up_reliable_ClientEventCallback)
type Net_Event044Down_reliable_ClientApi = typeof(Types.Net_Event044Down_reliable_ClientApi)
type Net_Event044Down_reliable_ClientEventCallback = typeof(Types.Net_Event044Down_reliable_ClientEventCallback)
type Net_Event044Up_reliable_ClientApi = typeof(Types.Net_Event044Up_reliable_ClientApi)
type Net_Event044Up_reliable_ClientEventCallback = typeof(Types.Net_Event044Up_reliable_ClientEventCallback)
type Net_Event045Down_reliable_ClientApi = typeof(Types.Net_Event045Down_reliable_ClientApi)
type Net_Event045Down_reliable_ClientEventCallback = typeof(Types.Net_Event045Down_reliable_ClientEventCallback)
type Net_Event045Up_reliable_ClientApi = typeof(Types.Net_Event045Up_reliable_ClientApi)
type Net_Event045Up_reliable_ClientEventCallback = typeof(Types.Net_Event045Up_reliable_ClientEventCallback)
type Net_Event046Down_reliable_ClientApi = typeof(Types.Net_Event046Down_reliable_ClientApi)
type Net_Event046Down_reliable_ClientEventCallback = typeof(Types.Net_Event046Down_reliable_ClientEventCallback)
type Net_Event046Up_reliable_ClientApi = typeof(Types.Net_Event046Up_reliable_ClientApi)
type Net_Event046Up_reliable_ClientEventCallback = typeof(Types.Net_Event046Up_reliable_ClientEventCallback)
type Net_Event047Down_reliable_ClientApi = typeof(Types.Net_Event047Down_reliable_ClientApi)
type Net_Event047Down_reliable_ClientEventCallback = typeof(Types.Net_Event047Down_reliable_ClientEventCallback)
type Net_Event047Up_reliable_ClientApi = typeof(Types.Net_Event047Up_reliable_ClientApi)
type Net_Event047Up_reliable_ClientEventCallback = typeof(Types.Net_Event047Up_reliable_ClientEventCallback)
type Net_Event048Down_reliable_ClientApi = typeof(Types.Net_Event048Down_reliable_ClientApi)
type Net_Event048Down_reliable_ClientEventCallback = typeof(Types.Net_Event048Down_reliable_ClientEventCallback)
type Net_Event048Up_reliable_ClientApi = typeof(Types.Net_Event048Up_reliable_ClientApi)
type Net_Event048Up_reliable_ClientEventCallback = typeof(Types.Net_Event048Up_reliable_ClientEventCallback)
type Net_Event049Down_reliable_ClientApi = typeof(Types.Net_Event049Down_reliable_ClientApi)
type Net_Event049Down_reliable_ClientEventCallback = typeof(Types.Net_Event049Down_reliable_ClientEventCallback)
type Net_Event049Up_reliable_ClientApi = typeof(Types.Net_Event049Up_reliable_ClientApi)
type Net_Event049Up_reliable_ClientEventCallback = typeof(Types.Net_Event049Up_reliable_ClientEventCallback)
type Net_Event050Down_reliable_ClientApi = typeof(Types.Net_Event050Down_reliable_ClientApi)
type Net_Event050Down_reliable_ClientEventCallback = typeof(Types.Net_Event050Down_reliable_ClientEventCallback)
type Net_Event050Up_reliable_ClientApi = typeof(Types.Net_Event050Up_reliable_ClientApi)
type Net_Event050Up_reliable_ClientEventCallback = typeof(Types.Net_Event050Up_reliable_ClientEventCallback)

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Reliable = ReplicatedStorage:WaitForChild("BENCH_NETRAY_MANY1_RELIABLE") :: RemoteEvent
local Unreliable = ReplicatedStorage:WaitForChild("BENCH_NETRAY_MANY1_UNRELIABLE") :: UnreliableRemoteEvent
local FunctionRemote = ReplicatedStorage:WaitForChild("BENCH_NETRAY_MANY1_FUNCTION") :: RemoteFunction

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

local writef32 = buffer.writef32
local readu8 = buffer.readu8
local readu16 = buffer.readu16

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
local MAX_RELIABLE_ID = 100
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
local Net_Event001Down_reliable_1: Net_Event001Down_reliable_ClientApi = {} :: Net_Event001Down_reliable_ClientApi
local MESSAGE_ID_Net_Event001Down_reliable_1 = 1

local function Decode_Net_Event001Down_reliable_1(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event001Down_reliable_1: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event001Down_reliable_1 = 0

function Net_Event001Down_reliable_1.On(callback: Net_Event001Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event001Down_reliable_1 += 1
    local token = HandlerToken_Net_Event001Down_reliable_1
    Handler_Net_Event001Down_reliable_1 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event001Down_reliable_1 == token then
            HandlerToken_Net_Event001Down_reliable_1 += 1
            Handler_Net_Event001Down_reliable_1 = nil
        end
    end)
end

RELIABLE_DISPATCH[1] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event001Down_reliable_1(payload, payloadLength, offset)
    local callback = Handler_Net_Event001Down_reliable_1
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[1] = Net_Event001Down_reliable_1
end
do
local Net_Event001Up_reliable_2: Net_Event001Up_reliable_ClientApi = {} :: Net_Event001Up_reliable_ClientApi
local MESSAGE_ID_Net_Event001Up_reliable_2 = 2

local Handler_Net_Event001Up_reliable_2: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event001Up_reliable_2 = 0

function Net_Event001Up_reliable_2.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event001Up_reliable_2)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event001Up_reliable_2
    return true
end

APIs[2] = Net_Event001Up_reliable_2
end
do
local Net_Event002Down_reliable_3: Net_Event002Down_reliable_ClientApi = {} :: Net_Event002Down_reliable_ClientApi
local MESSAGE_ID_Net_Event002Down_reliable_3 = 3

local function Decode_Net_Event002Down_reliable_3(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event002Down_reliable_3: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event002Down_reliable_3 = 0

function Net_Event002Down_reliable_3.On(callback: Net_Event002Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event002Down_reliable_3 += 1
    local token = HandlerToken_Net_Event002Down_reliable_3
    Handler_Net_Event002Down_reliable_3 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event002Down_reliable_3 == token then
            HandlerToken_Net_Event002Down_reliable_3 += 1
            Handler_Net_Event002Down_reliable_3 = nil
        end
    end)
end

RELIABLE_DISPATCH[3] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event002Down_reliable_3(payload, payloadLength, offset)
    local callback = Handler_Net_Event002Down_reliable_3
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[3] = Net_Event002Down_reliable_3
end
do
local Net_Event002Up_reliable_4: Net_Event002Up_reliable_ClientApi = {} :: Net_Event002Up_reliable_ClientApi
local MESSAGE_ID_Net_Event002Up_reliable_4 = 4

local Handler_Net_Event002Up_reliable_4: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event002Up_reliable_4 = 0

function Net_Event002Up_reliable_4.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event002Up_reliable_4)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event002Up_reliable_4
    return true
end

APIs[4] = Net_Event002Up_reliable_4
end
do
local Net_Event003Down_reliable_5: Net_Event003Down_reliable_ClientApi = {} :: Net_Event003Down_reliable_ClientApi
local MESSAGE_ID_Net_Event003Down_reliable_5 = 5

local function Decode_Net_Event003Down_reliable_5(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event003Down_reliable_5: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event003Down_reliable_5 = 0

function Net_Event003Down_reliable_5.On(callback: Net_Event003Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event003Down_reliable_5 += 1
    local token = HandlerToken_Net_Event003Down_reliable_5
    Handler_Net_Event003Down_reliable_5 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event003Down_reliable_5 == token then
            HandlerToken_Net_Event003Down_reliable_5 += 1
            Handler_Net_Event003Down_reliable_5 = nil
        end
    end)
end

RELIABLE_DISPATCH[5] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event003Down_reliable_5(payload, payloadLength, offset)
    local callback = Handler_Net_Event003Down_reliable_5
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[5] = Net_Event003Down_reliable_5
end
do
local Net_Event003Up_reliable_6: Net_Event003Up_reliable_ClientApi = {} :: Net_Event003Up_reliable_ClientApi
local MESSAGE_ID_Net_Event003Up_reliable_6 = 6

local Handler_Net_Event003Up_reliable_6: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event003Up_reliable_6 = 0

function Net_Event003Up_reliable_6.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event003Up_reliable_6)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event003Up_reliable_6
    return true
end

APIs[6] = Net_Event003Up_reliable_6
end
do
local Net_Event004Down_reliable_7: Net_Event004Down_reliable_ClientApi = {} :: Net_Event004Down_reliable_ClientApi
local MESSAGE_ID_Net_Event004Down_reliable_7 = 7

local function Decode_Net_Event004Down_reliable_7(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event004Down_reliable_7: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event004Down_reliable_7 = 0

function Net_Event004Down_reliable_7.On(callback: Net_Event004Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event004Down_reliable_7 += 1
    local token = HandlerToken_Net_Event004Down_reliable_7
    Handler_Net_Event004Down_reliable_7 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event004Down_reliable_7 == token then
            HandlerToken_Net_Event004Down_reliable_7 += 1
            Handler_Net_Event004Down_reliable_7 = nil
        end
    end)
end

RELIABLE_DISPATCH[7] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event004Down_reliable_7(payload, payloadLength, offset)
    local callback = Handler_Net_Event004Down_reliable_7
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[7] = Net_Event004Down_reliable_7
end
do
local Net_Event004Up_reliable_8: Net_Event004Up_reliable_ClientApi = {} :: Net_Event004Up_reliable_ClientApi
local MESSAGE_ID_Net_Event004Up_reliable_8 = 8

local Handler_Net_Event004Up_reliable_8: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event004Up_reliable_8 = 0

function Net_Event004Up_reliable_8.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event004Up_reliable_8)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event004Up_reliable_8
    return true
end

APIs[8] = Net_Event004Up_reliable_8
end
do
local Net_Event005Down_reliable_9: Net_Event005Down_reliable_ClientApi = {} :: Net_Event005Down_reliable_ClientApi
local MESSAGE_ID_Net_Event005Down_reliable_9 = 9

local function Decode_Net_Event005Down_reliable_9(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event005Down_reliable_9: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event005Down_reliable_9 = 0

function Net_Event005Down_reliable_9.On(callback: Net_Event005Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event005Down_reliable_9 += 1
    local token = HandlerToken_Net_Event005Down_reliable_9
    Handler_Net_Event005Down_reliable_9 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event005Down_reliable_9 == token then
            HandlerToken_Net_Event005Down_reliable_9 += 1
            Handler_Net_Event005Down_reliable_9 = nil
        end
    end)
end

RELIABLE_DISPATCH[9] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event005Down_reliable_9(payload, payloadLength, offset)
    local callback = Handler_Net_Event005Down_reliable_9
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[9] = Net_Event005Down_reliable_9
end
do
local Net_Event005Up_reliable_10: Net_Event005Up_reliable_ClientApi = {} :: Net_Event005Up_reliable_ClientApi
local MESSAGE_ID_Net_Event005Up_reliable_10 = 10

local Handler_Net_Event005Up_reliable_10: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event005Up_reliable_10 = 0

function Net_Event005Up_reliable_10.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event005Up_reliable_10)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event005Up_reliable_10
    return true
end

APIs[10] = Net_Event005Up_reliable_10
end
do
local Net_Event006Down_reliable_11: Net_Event006Down_reliable_ClientApi = {} :: Net_Event006Down_reliable_ClientApi
local MESSAGE_ID_Net_Event006Down_reliable_11 = 11

local function Decode_Net_Event006Down_reliable_11(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event006Down_reliable_11: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event006Down_reliable_11 = 0

function Net_Event006Down_reliable_11.On(callback: Net_Event006Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event006Down_reliable_11 += 1
    local token = HandlerToken_Net_Event006Down_reliable_11
    Handler_Net_Event006Down_reliable_11 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event006Down_reliable_11 == token then
            HandlerToken_Net_Event006Down_reliable_11 += 1
            Handler_Net_Event006Down_reliable_11 = nil
        end
    end)
end

RELIABLE_DISPATCH[11] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event006Down_reliable_11(payload, payloadLength, offset)
    local callback = Handler_Net_Event006Down_reliable_11
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[11] = Net_Event006Down_reliable_11
end
do
local Net_Event006Up_reliable_12: Net_Event006Up_reliable_ClientApi = {} :: Net_Event006Up_reliable_ClientApi
local MESSAGE_ID_Net_Event006Up_reliable_12 = 12

local Handler_Net_Event006Up_reliable_12: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event006Up_reliable_12 = 0

function Net_Event006Up_reliable_12.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event006Up_reliable_12)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event006Up_reliable_12
    return true
end

APIs[12] = Net_Event006Up_reliable_12
end
do
local Net_Event007Down_reliable_13: Net_Event007Down_reliable_ClientApi = {} :: Net_Event007Down_reliable_ClientApi
local MESSAGE_ID_Net_Event007Down_reliable_13 = 13

local function Decode_Net_Event007Down_reliable_13(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event007Down_reliable_13: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event007Down_reliable_13 = 0

function Net_Event007Down_reliable_13.On(callback: Net_Event007Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event007Down_reliable_13 += 1
    local token = HandlerToken_Net_Event007Down_reliable_13
    Handler_Net_Event007Down_reliable_13 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event007Down_reliable_13 == token then
            HandlerToken_Net_Event007Down_reliable_13 += 1
            Handler_Net_Event007Down_reliable_13 = nil
        end
    end)
end

RELIABLE_DISPATCH[13] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event007Down_reliable_13(payload, payloadLength, offset)
    local callback = Handler_Net_Event007Down_reliable_13
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[13] = Net_Event007Down_reliable_13
end
do
local Net_Event007Up_reliable_14: Net_Event007Up_reliable_ClientApi = {} :: Net_Event007Up_reliable_ClientApi
local MESSAGE_ID_Net_Event007Up_reliable_14 = 14

local Handler_Net_Event007Up_reliable_14: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event007Up_reliable_14 = 0

function Net_Event007Up_reliable_14.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event007Up_reliable_14)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event007Up_reliable_14
    return true
end

APIs[14] = Net_Event007Up_reliable_14
end
do
local Net_Event008Down_reliable_15: Net_Event008Down_reliable_ClientApi = {} :: Net_Event008Down_reliable_ClientApi
local MESSAGE_ID_Net_Event008Down_reliable_15 = 15

local function Decode_Net_Event008Down_reliable_15(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event008Down_reliable_15: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event008Down_reliable_15 = 0

function Net_Event008Down_reliable_15.On(callback: Net_Event008Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event008Down_reliable_15 += 1
    local token = HandlerToken_Net_Event008Down_reliable_15
    Handler_Net_Event008Down_reliable_15 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event008Down_reliable_15 == token then
            HandlerToken_Net_Event008Down_reliable_15 += 1
            Handler_Net_Event008Down_reliable_15 = nil
        end
    end)
end

RELIABLE_DISPATCH[15] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event008Down_reliable_15(payload, payloadLength, offset)
    local callback = Handler_Net_Event008Down_reliable_15
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[15] = Net_Event008Down_reliable_15
end
do
local Net_Event008Up_reliable_16: Net_Event008Up_reliable_ClientApi = {} :: Net_Event008Up_reliable_ClientApi
local MESSAGE_ID_Net_Event008Up_reliable_16 = 16

local Handler_Net_Event008Up_reliable_16: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event008Up_reliable_16 = 0

function Net_Event008Up_reliable_16.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event008Up_reliable_16)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event008Up_reliable_16
    return true
end

APIs[16] = Net_Event008Up_reliable_16
end
do
local Net_Event009Down_reliable_17: Net_Event009Down_reliable_ClientApi = {} :: Net_Event009Down_reliable_ClientApi
local MESSAGE_ID_Net_Event009Down_reliable_17 = 17

local function Decode_Net_Event009Down_reliable_17(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event009Down_reliable_17: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event009Down_reliable_17 = 0

function Net_Event009Down_reliable_17.On(callback: Net_Event009Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event009Down_reliable_17 += 1
    local token = HandlerToken_Net_Event009Down_reliable_17
    Handler_Net_Event009Down_reliable_17 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event009Down_reliable_17 == token then
            HandlerToken_Net_Event009Down_reliable_17 += 1
            Handler_Net_Event009Down_reliable_17 = nil
        end
    end)
end

RELIABLE_DISPATCH[17] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event009Down_reliable_17(payload, payloadLength, offset)
    local callback = Handler_Net_Event009Down_reliable_17
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[17] = Net_Event009Down_reliable_17
end
do
local Net_Event009Up_reliable_18: Net_Event009Up_reliable_ClientApi = {} :: Net_Event009Up_reliable_ClientApi
local MESSAGE_ID_Net_Event009Up_reliable_18 = 18

local Handler_Net_Event009Up_reliable_18: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event009Up_reliable_18 = 0

function Net_Event009Up_reliable_18.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event009Up_reliable_18)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event009Up_reliable_18
    return true
end

APIs[18] = Net_Event009Up_reliable_18
end
do
local Net_Event010Down_reliable_19: Net_Event010Down_reliable_ClientApi = {} :: Net_Event010Down_reliable_ClientApi
local MESSAGE_ID_Net_Event010Down_reliable_19 = 19

local function Decode_Net_Event010Down_reliable_19(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event010Down_reliable_19: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event010Down_reliable_19 = 0

function Net_Event010Down_reliable_19.On(callback: Net_Event010Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event010Down_reliable_19 += 1
    local token = HandlerToken_Net_Event010Down_reliable_19
    Handler_Net_Event010Down_reliable_19 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event010Down_reliable_19 == token then
            HandlerToken_Net_Event010Down_reliable_19 += 1
            Handler_Net_Event010Down_reliable_19 = nil
        end
    end)
end

RELIABLE_DISPATCH[19] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event010Down_reliable_19(payload, payloadLength, offset)
    local callback = Handler_Net_Event010Down_reliable_19
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[19] = Net_Event010Down_reliable_19
end
do
local Net_Event010Up_reliable_20: Net_Event010Up_reliable_ClientApi = {} :: Net_Event010Up_reliable_ClientApi
local MESSAGE_ID_Net_Event010Up_reliable_20 = 20

local Handler_Net_Event010Up_reliable_20: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event010Up_reliable_20 = 0

function Net_Event010Up_reliable_20.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event010Up_reliable_20)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event010Up_reliable_20
    return true
end

APIs[20] = Net_Event010Up_reliable_20
end
do
local Net_Event011Down_reliable_21: Net_Event011Down_reliable_ClientApi = {} :: Net_Event011Down_reliable_ClientApi
local MESSAGE_ID_Net_Event011Down_reliable_21 = 21

local function Decode_Net_Event011Down_reliable_21(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event011Down_reliable_21: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event011Down_reliable_21 = 0

function Net_Event011Down_reliable_21.On(callback: Net_Event011Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event011Down_reliable_21 += 1
    local token = HandlerToken_Net_Event011Down_reliable_21
    Handler_Net_Event011Down_reliable_21 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event011Down_reliable_21 == token then
            HandlerToken_Net_Event011Down_reliable_21 += 1
            Handler_Net_Event011Down_reliable_21 = nil
        end
    end)
end

RELIABLE_DISPATCH[21] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event011Down_reliable_21(payload, payloadLength, offset)
    local callback = Handler_Net_Event011Down_reliable_21
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[21] = Net_Event011Down_reliable_21
end
do
local Net_Event011Up_reliable_22: Net_Event011Up_reliable_ClientApi = {} :: Net_Event011Up_reliable_ClientApi
local MESSAGE_ID_Net_Event011Up_reliable_22 = 22

local Handler_Net_Event011Up_reliable_22: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event011Up_reliable_22 = 0

function Net_Event011Up_reliable_22.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event011Up_reliable_22)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event011Up_reliable_22
    return true
end

APIs[22] = Net_Event011Up_reliable_22
end
do
local Net_Event012Down_reliable_23: Net_Event012Down_reliable_ClientApi = {} :: Net_Event012Down_reliable_ClientApi
local MESSAGE_ID_Net_Event012Down_reliable_23 = 23

local function Decode_Net_Event012Down_reliable_23(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event012Down_reliable_23: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event012Down_reliable_23 = 0

function Net_Event012Down_reliable_23.On(callback: Net_Event012Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event012Down_reliable_23 += 1
    local token = HandlerToken_Net_Event012Down_reliable_23
    Handler_Net_Event012Down_reliable_23 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event012Down_reliable_23 == token then
            HandlerToken_Net_Event012Down_reliable_23 += 1
            Handler_Net_Event012Down_reliable_23 = nil
        end
    end)
end

RELIABLE_DISPATCH[23] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event012Down_reliable_23(payload, payloadLength, offset)
    local callback = Handler_Net_Event012Down_reliable_23
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[23] = Net_Event012Down_reliable_23
end
do
local Net_Event012Up_reliable_24: Net_Event012Up_reliable_ClientApi = {} :: Net_Event012Up_reliable_ClientApi
local MESSAGE_ID_Net_Event012Up_reliable_24 = 24

local Handler_Net_Event012Up_reliable_24: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event012Up_reliable_24 = 0

function Net_Event012Up_reliable_24.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event012Up_reliable_24)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event012Up_reliable_24
    return true
end

APIs[24] = Net_Event012Up_reliable_24
end
do
local Net_Event013Down_reliable_25: Net_Event013Down_reliable_ClientApi = {} :: Net_Event013Down_reliable_ClientApi
local MESSAGE_ID_Net_Event013Down_reliable_25 = 25

local function Decode_Net_Event013Down_reliable_25(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event013Down_reliable_25: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event013Down_reliable_25 = 0

function Net_Event013Down_reliable_25.On(callback: Net_Event013Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event013Down_reliable_25 += 1
    local token = HandlerToken_Net_Event013Down_reliable_25
    Handler_Net_Event013Down_reliable_25 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event013Down_reliable_25 == token then
            HandlerToken_Net_Event013Down_reliable_25 += 1
            Handler_Net_Event013Down_reliable_25 = nil
        end
    end)
end

RELIABLE_DISPATCH[25] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event013Down_reliable_25(payload, payloadLength, offset)
    local callback = Handler_Net_Event013Down_reliable_25
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[25] = Net_Event013Down_reliable_25
end
do
local Net_Event013Up_reliable_26: Net_Event013Up_reliable_ClientApi = {} :: Net_Event013Up_reliable_ClientApi
local MESSAGE_ID_Net_Event013Up_reliable_26 = 26

local Handler_Net_Event013Up_reliable_26: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event013Up_reliable_26 = 0

function Net_Event013Up_reliable_26.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event013Up_reliable_26)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event013Up_reliable_26
    return true
end

APIs[26] = Net_Event013Up_reliable_26
end
do
local Net_Event014Down_reliable_27: Net_Event014Down_reliable_ClientApi = {} :: Net_Event014Down_reliable_ClientApi
local MESSAGE_ID_Net_Event014Down_reliable_27 = 27

local function Decode_Net_Event014Down_reliable_27(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event014Down_reliable_27: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event014Down_reliable_27 = 0

function Net_Event014Down_reliable_27.On(callback: Net_Event014Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event014Down_reliable_27 += 1
    local token = HandlerToken_Net_Event014Down_reliable_27
    Handler_Net_Event014Down_reliable_27 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event014Down_reliable_27 == token then
            HandlerToken_Net_Event014Down_reliable_27 += 1
            Handler_Net_Event014Down_reliable_27 = nil
        end
    end)
end

RELIABLE_DISPATCH[27] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event014Down_reliable_27(payload, payloadLength, offset)
    local callback = Handler_Net_Event014Down_reliable_27
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[27] = Net_Event014Down_reliable_27
end
do
local Net_Event014Up_reliable_28: Net_Event014Up_reliable_ClientApi = {} :: Net_Event014Up_reliable_ClientApi
local MESSAGE_ID_Net_Event014Up_reliable_28 = 28

local Handler_Net_Event014Up_reliable_28: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event014Up_reliable_28 = 0

function Net_Event014Up_reliable_28.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event014Up_reliable_28)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event014Up_reliable_28
    return true
end

APIs[28] = Net_Event014Up_reliable_28
end
do
local Net_Event015Down_reliable_29: Net_Event015Down_reliable_ClientApi = {} :: Net_Event015Down_reliable_ClientApi
local MESSAGE_ID_Net_Event015Down_reliable_29 = 29

local function Decode_Net_Event015Down_reliable_29(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event015Down_reliable_29: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event015Down_reliable_29 = 0

function Net_Event015Down_reliable_29.On(callback: Net_Event015Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event015Down_reliable_29 += 1
    local token = HandlerToken_Net_Event015Down_reliable_29
    Handler_Net_Event015Down_reliable_29 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event015Down_reliable_29 == token then
            HandlerToken_Net_Event015Down_reliable_29 += 1
            Handler_Net_Event015Down_reliable_29 = nil
        end
    end)
end

RELIABLE_DISPATCH[29] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event015Down_reliable_29(payload, payloadLength, offset)
    local callback = Handler_Net_Event015Down_reliable_29
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[29] = Net_Event015Down_reliable_29
end
do
local Net_Event015Up_reliable_30: Net_Event015Up_reliable_ClientApi = {} :: Net_Event015Up_reliable_ClientApi
local MESSAGE_ID_Net_Event015Up_reliable_30 = 30

local Handler_Net_Event015Up_reliable_30: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event015Up_reliable_30 = 0

function Net_Event015Up_reliable_30.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event015Up_reliable_30)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event015Up_reliable_30
    return true
end

APIs[30] = Net_Event015Up_reliable_30
end
do
local Net_Event016Down_reliable_31: Net_Event016Down_reliable_ClientApi = {} :: Net_Event016Down_reliable_ClientApi
local MESSAGE_ID_Net_Event016Down_reliable_31 = 31

local function Decode_Net_Event016Down_reliable_31(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event016Down_reliable_31: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event016Down_reliable_31 = 0

function Net_Event016Down_reliable_31.On(callback: Net_Event016Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event016Down_reliable_31 += 1
    local token = HandlerToken_Net_Event016Down_reliable_31
    Handler_Net_Event016Down_reliable_31 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event016Down_reliable_31 == token then
            HandlerToken_Net_Event016Down_reliable_31 += 1
            Handler_Net_Event016Down_reliable_31 = nil
        end
    end)
end

RELIABLE_DISPATCH[31] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event016Down_reliable_31(payload, payloadLength, offset)
    local callback = Handler_Net_Event016Down_reliable_31
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[31] = Net_Event016Down_reliable_31
end
do
local Net_Event016Up_reliable_32: Net_Event016Up_reliable_ClientApi = {} :: Net_Event016Up_reliable_ClientApi
local MESSAGE_ID_Net_Event016Up_reliable_32 = 32

local Handler_Net_Event016Up_reliable_32: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event016Up_reliable_32 = 0

function Net_Event016Up_reliable_32.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event016Up_reliable_32)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event016Up_reliable_32
    return true
end

APIs[32] = Net_Event016Up_reliable_32
end
do
local Net_Event017Down_reliable_33: Net_Event017Down_reliable_ClientApi = {} :: Net_Event017Down_reliable_ClientApi
local MESSAGE_ID_Net_Event017Down_reliable_33 = 33

local function Decode_Net_Event017Down_reliable_33(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event017Down_reliable_33: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event017Down_reliable_33 = 0

function Net_Event017Down_reliable_33.On(callback: Net_Event017Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event017Down_reliable_33 += 1
    local token = HandlerToken_Net_Event017Down_reliable_33
    Handler_Net_Event017Down_reliable_33 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event017Down_reliable_33 == token then
            HandlerToken_Net_Event017Down_reliable_33 += 1
            Handler_Net_Event017Down_reliable_33 = nil
        end
    end)
end

RELIABLE_DISPATCH[33] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event017Down_reliable_33(payload, payloadLength, offset)
    local callback = Handler_Net_Event017Down_reliable_33
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[33] = Net_Event017Down_reliable_33
end
do
local Net_Event017Up_reliable_34: Net_Event017Up_reliable_ClientApi = {} :: Net_Event017Up_reliable_ClientApi
local MESSAGE_ID_Net_Event017Up_reliable_34 = 34

local Handler_Net_Event017Up_reliable_34: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event017Up_reliable_34 = 0

function Net_Event017Up_reliable_34.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event017Up_reliable_34)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event017Up_reliable_34
    return true
end

APIs[34] = Net_Event017Up_reliable_34
end
do
local Net_Event018Down_reliable_35: Net_Event018Down_reliable_ClientApi = {} :: Net_Event018Down_reliable_ClientApi
local MESSAGE_ID_Net_Event018Down_reliable_35 = 35

local function Decode_Net_Event018Down_reliable_35(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event018Down_reliable_35: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event018Down_reliable_35 = 0

function Net_Event018Down_reliable_35.On(callback: Net_Event018Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event018Down_reliable_35 += 1
    local token = HandlerToken_Net_Event018Down_reliable_35
    Handler_Net_Event018Down_reliable_35 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event018Down_reliable_35 == token then
            HandlerToken_Net_Event018Down_reliable_35 += 1
            Handler_Net_Event018Down_reliable_35 = nil
        end
    end)
end

RELIABLE_DISPATCH[35] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event018Down_reliable_35(payload, payloadLength, offset)
    local callback = Handler_Net_Event018Down_reliable_35
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[35] = Net_Event018Down_reliable_35
end
do
local Net_Event018Up_reliable_36: Net_Event018Up_reliable_ClientApi = {} :: Net_Event018Up_reliable_ClientApi
local MESSAGE_ID_Net_Event018Up_reliable_36 = 36

local Handler_Net_Event018Up_reliable_36: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event018Up_reliable_36 = 0

function Net_Event018Up_reliable_36.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event018Up_reliable_36)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event018Up_reliable_36
    return true
end

APIs[36] = Net_Event018Up_reliable_36
end
do
local Net_Event019Down_reliable_37: Net_Event019Down_reliable_ClientApi = {} :: Net_Event019Down_reliable_ClientApi
local MESSAGE_ID_Net_Event019Down_reliable_37 = 37

local function Decode_Net_Event019Down_reliable_37(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event019Down_reliable_37: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event019Down_reliable_37 = 0

function Net_Event019Down_reliable_37.On(callback: Net_Event019Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event019Down_reliable_37 += 1
    local token = HandlerToken_Net_Event019Down_reliable_37
    Handler_Net_Event019Down_reliable_37 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event019Down_reliable_37 == token then
            HandlerToken_Net_Event019Down_reliable_37 += 1
            Handler_Net_Event019Down_reliable_37 = nil
        end
    end)
end

RELIABLE_DISPATCH[37] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event019Down_reliable_37(payload, payloadLength, offset)
    local callback = Handler_Net_Event019Down_reliable_37
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[37] = Net_Event019Down_reliable_37
end
do
local Net_Event019Up_reliable_38: Net_Event019Up_reliable_ClientApi = {} :: Net_Event019Up_reliable_ClientApi
local MESSAGE_ID_Net_Event019Up_reliable_38 = 38

local Handler_Net_Event019Up_reliable_38: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event019Up_reliable_38 = 0

function Net_Event019Up_reliable_38.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event019Up_reliable_38)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event019Up_reliable_38
    return true
end

APIs[38] = Net_Event019Up_reliable_38
end
do
local Net_Event020Down_reliable_39: Net_Event020Down_reliable_ClientApi = {} :: Net_Event020Down_reliable_ClientApi
local MESSAGE_ID_Net_Event020Down_reliable_39 = 39

local function Decode_Net_Event020Down_reliable_39(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event020Down_reliable_39: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event020Down_reliable_39 = 0

function Net_Event020Down_reliable_39.On(callback: Net_Event020Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event020Down_reliable_39 += 1
    local token = HandlerToken_Net_Event020Down_reliable_39
    Handler_Net_Event020Down_reliable_39 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event020Down_reliable_39 == token then
            HandlerToken_Net_Event020Down_reliable_39 += 1
            Handler_Net_Event020Down_reliable_39 = nil
        end
    end)
end

RELIABLE_DISPATCH[39] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event020Down_reliable_39(payload, payloadLength, offset)
    local callback = Handler_Net_Event020Down_reliable_39
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[39] = Net_Event020Down_reliable_39
end
do
local Net_Event020Up_reliable_40: Net_Event020Up_reliable_ClientApi = {} :: Net_Event020Up_reliable_ClientApi
local MESSAGE_ID_Net_Event020Up_reliable_40 = 40

local Handler_Net_Event020Up_reliable_40: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event020Up_reliable_40 = 0

function Net_Event020Up_reliable_40.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event020Up_reliable_40)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event020Up_reliable_40
    return true
end

APIs[40] = Net_Event020Up_reliable_40
end
do
local Net_Event021Down_reliable_41: Net_Event021Down_reliable_ClientApi = {} :: Net_Event021Down_reliable_ClientApi
local MESSAGE_ID_Net_Event021Down_reliable_41 = 41

local function Decode_Net_Event021Down_reliable_41(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event021Down_reliable_41: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event021Down_reliable_41 = 0

function Net_Event021Down_reliable_41.On(callback: Net_Event021Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event021Down_reliable_41 += 1
    local token = HandlerToken_Net_Event021Down_reliable_41
    Handler_Net_Event021Down_reliable_41 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event021Down_reliable_41 == token then
            HandlerToken_Net_Event021Down_reliable_41 += 1
            Handler_Net_Event021Down_reliable_41 = nil
        end
    end)
end

RELIABLE_DISPATCH[41] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event021Down_reliable_41(payload, payloadLength, offset)
    local callback = Handler_Net_Event021Down_reliable_41
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[41] = Net_Event021Down_reliable_41
end
do
local Net_Event021Up_reliable_42: Net_Event021Up_reliable_ClientApi = {} :: Net_Event021Up_reliable_ClientApi
local MESSAGE_ID_Net_Event021Up_reliable_42 = 42

local Handler_Net_Event021Up_reliable_42: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event021Up_reliable_42 = 0

function Net_Event021Up_reliable_42.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event021Up_reliable_42)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event021Up_reliable_42
    return true
end

APIs[42] = Net_Event021Up_reliable_42
end
do
local Net_Event022Down_reliable_43: Net_Event022Down_reliable_ClientApi = {} :: Net_Event022Down_reliable_ClientApi
local MESSAGE_ID_Net_Event022Down_reliable_43 = 43

local function Decode_Net_Event022Down_reliable_43(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event022Down_reliable_43: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event022Down_reliable_43 = 0

function Net_Event022Down_reliable_43.On(callback: Net_Event022Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event022Down_reliable_43 += 1
    local token = HandlerToken_Net_Event022Down_reliable_43
    Handler_Net_Event022Down_reliable_43 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event022Down_reliable_43 == token then
            HandlerToken_Net_Event022Down_reliable_43 += 1
            Handler_Net_Event022Down_reliable_43 = nil
        end
    end)
end

RELIABLE_DISPATCH[43] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event022Down_reliable_43(payload, payloadLength, offset)
    local callback = Handler_Net_Event022Down_reliable_43
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[43] = Net_Event022Down_reliable_43
end
do
local Net_Event022Up_reliable_44: Net_Event022Up_reliable_ClientApi = {} :: Net_Event022Up_reliable_ClientApi
local MESSAGE_ID_Net_Event022Up_reliable_44 = 44

local Handler_Net_Event022Up_reliable_44: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event022Up_reliable_44 = 0

function Net_Event022Up_reliable_44.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event022Up_reliable_44)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event022Up_reliable_44
    return true
end

APIs[44] = Net_Event022Up_reliable_44
end
do
local Net_Event023Down_reliable_45: Net_Event023Down_reliable_ClientApi = {} :: Net_Event023Down_reliable_ClientApi
local MESSAGE_ID_Net_Event023Down_reliable_45 = 45

local function Decode_Net_Event023Down_reliable_45(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event023Down_reliable_45: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event023Down_reliable_45 = 0

function Net_Event023Down_reliable_45.On(callback: Net_Event023Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event023Down_reliable_45 += 1
    local token = HandlerToken_Net_Event023Down_reliable_45
    Handler_Net_Event023Down_reliable_45 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event023Down_reliable_45 == token then
            HandlerToken_Net_Event023Down_reliable_45 += 1
            Handler_Net_Event023Down_reliable_45 = nil
        end
    end)
end

RELIABLE_DISPATCH[45] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event023Down_reliable_45(payload, payloadLength, offset)
    local callback = Handler_Net_Event023Down_reliable_45
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[45] = Net_Event023Down_reliable_45
end
do
local Net_Event023Up_reliable_46: Net_Event023Up_reliable_ClientApi = {} :: Net_Event023Up_reliable_ClientApi
local MESSAGE_ID_Net_Event023Up_reliable_46 = 46

local Handler_Net_Event023Up_reliable_46: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event023Up_reliable_46 = 0

function Net_Event023Up_reliable_46.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event023Up_reliable_46)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event023Up_reliable_46
    return true
end

APIs[46] = Net_Event023Up_reliable_46
end
do
local Net_Event024Down_reliable_47: Net_Event024Down_reliable_ClientApi = {} :: Net_Event024Down_reliable_ClientApi
local MESSAGE_ID_Net_Event024Down_reliable_47 = 47

local function Decode_Net_Event024Down_reliable_47(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event024Down_reliable_47: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event024Down_reliable_47 = 0

function Net_Event024Down_reliable_47.On(callback: Net_Event024Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event024Down_reliable_47 += 1
    local token = HandlerToken_Net_Event024Down_reliable_47
    Handler_Net_Event024Down_reliable_47 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event024Down_reliable_47 == token then
            HandlerToken_Net_Event024Down_reliable_47 += 1
            Handler_Net_Event024Down_reliable_47 = nil
        end
    end)
end

RELIABLE_DISPATCH[47] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event024Down_reliable_47(payload, payloadLength, offset)
    local callback = Handler_Net_Event024Down_reliable_47
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[47] = Net_Event024Down_reliable_47
end
do
local Net_Event024Up_reliable_48: Net_Event024Up_reliable_ClientApi = {} :: Net_Event024Up_reliable_ClientApi
local MESSAGE_ID_Net_Event024Up_reliable_48 = 48

local Handler_Net_Event024Up_reliable_48: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event024Up_reliable_48 = 0

function Net_Event024Up_reliable_48.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event024Up_reliable_48)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event024Up_reliable_48
    return true
end

APIs[48] = Net_Event024Up_reliable_48
end
do
local Net_Event025Down_reliable_49: Net_Event025Down_reliable_ClientApi = {} :: Net_Event025Down_reliable_ClientApi
local MESSAGE_ID_Net_Event025Down_reliable_49 = 49

local function Decode_Net_Event025Down_reliable_49(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event025Down_reliable_49: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event025Down_reliable_49 = 0

function Net_Event025Down_reliable_49.On(callback: Net_Event025Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event025Down_reliable_49 += 1
    local token = HandlerToken_Net_Event025Down_reliable_49
    Handler_Net_Event025Down_reliable_49 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event025Down_reliable_49 == token then
            HandlerToken_Net_Event025Down_reliable_49 += 1
            Handler_Net_Event025Down_reliable_49 = nil
        end
    end)
end

RELIABLE_DISPATCH[49] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event025Down_reliable_49(payload, payloadLength, offset)
    local callback = Handler_Net_Event025Down_reliable_49
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[49] = Net_Event025Down_reliable_49
end
do
local Net_Event025Up_reliable_50: Net_Event025Up_reliable_ClientApi = {} :: Net_Event025Up_reliable_ClientApi
local MESSAGE_ID_Net_Event025Up_reliable_50 = 50

local Handler_Net_Event025Up_reliable_50: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event025Up_reliable_50 = 0

function Net_Event025Up_reliable_50.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event025Up_reliable_50)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event025Up_reliable_50
    return true
end

APIs[50] = Net_Event025Up_reliable_50
end
do
local Net_Event026Down_reliable_51: Net_Event026Down_reliable_ClientApi = {} :: Net_Event026Down_reliable_ClientApi
local MESSAGE_ID_Net_Event026Down_reliable_51 = 51

local function Decode_Net_Event026Down_reliable_51(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event026Down_reliable_51: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event026Down_reliable_51 = 0

function Net_Event026Down_reliable_51.On(callback: Net_Event026Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event026Down_reliable_51 += 1
    local token = HandlerToken_Net_Event026Down_reliable_51
    Handler_Net_Event026Down_reliable_51 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event026Down_reliable_51 == token then
            HandlerToken_Net_Event026Down_reliable_51 += 1
            Handler_Net_Event026Down_reliable_51 = nil
        end
    end)
end

RELIABLE_DISPATCH[51] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event026Down_reliable_51(payload, payloadLength, offset)
    local callback = Handler_Net_Event026Down_reliable_51
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[51] = Net_Event026Down_reliable_51
end
do
local Net_Event026Up_reliable_52: Net_Event026Up_reliable_ClientApi = {} :: Net_Event026Up_reliable_ClientApi
local MESSAGE_ID_Net_Event026Up_reliable_52 = 52

local Handler_Net_Event026Up_reliable_52: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event026Up_reliable_52 = 0

function Net_Event026Up_reliable_52.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event026Up_reliable_52)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event026Up_reliable_52
    return true
end

APIs[52] = Net_Event026Up_reliable_52
end
do
local Net_Event027Down_reliable_53: Net_Event027Down_reliable_ClientApi = {} :: Net_Event027Down_reliable_ClientApi
local MESSAGE_ID_Net_Event027Down_reliable_53 = 53

local function Decode_Net_Event027Down_reliable_53(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event027Down_reliable_53: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event027Down_reliable_53 = 0

function Net_Event027Down_reliable_53.On(callback: Net_Event027Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event027Down_reliable_53 += 1
    local token = HandlerToken_Net_Event027Down_reliable_53
    Handler_Net_Event027Down_reliable_53 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event027Down_reliable_53 == token then
            HandlerToken_Net_Event027Down_reliable_53 += 1
            Handler_Net_Event027Down_reliable_53 = nil
        end
    end)
end

RELIABLE_DISPATCH[53] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event027Down_reliable_53(payload, payloadLength, offset)
    local callback = Handler_Net_Event027Down_reliable_53
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[53] = Net_Event027Down_reliable_53
end
do
local Net_Event027Up_reliable_54: Net_Event027Up_reliable_ClientApi = {} :: Net_Event027Up_reliable_ClientApi
local MESSAGE_ID_Net_Event027Up_reliable_54 = 54

local Handler_Net_Event027Up_reliable_54: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event027Up_reliable_54 = 0

function Net_Event027Up_reliable_54.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event027Up_reliable_54)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event027Up_reliable_54
    return true
end

APIs[54] = Net_Event027Up_reliable_54
end
do
local Net_Event028Down_reliable_55: Net_Event028Down_reliable_ClientApi = {} :: Net_Event028Down_reliable_ClientApi
local MESSAGE_ID_Net_Event028Down_reliable_55 = 55

local function Decode_Net_Event028Down_reliable_55(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event028Down_reliable_55: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event028Down_reliable_55 = 0

function Net_Event028Down_reliable_55.On(callback: Net_Event028Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event028Down_reliable_55 += 1
    local token = HandlerToken_Net_Event028Down_reliable_55
    Handler_Net_Event028Down_reliable_55 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event028Down_reliable_55 == token then
            HandlerToken_Net_Event028Down_reliable_55 += 1
            Handler_Net_Event028Down_reliable_55 = nil
        end
    end)
end

RELIABLE_DISPATCH[55] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event028Down_reliable_55(payload, payloadLength, offset)
    local callback = Handler_Net_Event028Down_reliable_55
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[55] = Net_Event028Down_reliable_55
end
do
local Net_Event028Up_reliable_56: Net_Event028Up_reliable_ClientApi = {} :: Net_Event028Up_reliable_ClientApi
local MESSAGE_ID_Net_Event028Up_reliable_56 = 56

local Handler_Net_Event028Up_reliable_56: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event028Up_reliable_56 = 0

function Net_Event028Up_reliable_56.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event028Up_reliable_56)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event028Up_reliable_56
    return true
end

APIs[56] = Net_Event028Up_reliable_56
end
do
local Net_Event029Down_reliable_57: Net_Event029Down_reliable_ClientApi = {} :: Net_Event029Down_reliable_ClientApi
local MESSAGE_ID_Net_Event029Down_reliable_57 = 57

local function Decode_Net_Event029Down_reliable_57(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event029Down_reliable_57: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event029Down_reliable_57 = 0

function Net_Event029Down_reliable_57.On(callback: Net_Event029Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event029Down_reliable_57 += 1
    local token = HandlerToken_Net_Event029Down_reliable_57
    Handler_Net_Event029Down_reliable_57 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event029Down_reliable_57 == token then
            HandlerToken_Net_Event029Down_reliable_57 += 1
            Handler_Net_Event029Down_reliable_57 = nil
        end
    end)
end

RELIABLE_DISPATCH[57] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event029Down_reliable_57(payload, payloadLength, offset)
    local callback = Handler_Net_Event029Down_reliable_57
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[57] = Net_Event029Down_reliable_57
end
do
local Net_Event029Up_reliable_58: Net_Event029Up_reliable_ClientApi = {} :: Net_Event029Up_reliable_ClientApi
local MESSAGE_ID_Net_Event029Up_reliable_58 = 58

local Handler_Net_Event029Up_reliable_58: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event029Up_reliable_58 = 0

function Net_Event029Up_reliable_58.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event029Up_reliable_58)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event029Up_reliable_58
    return true
end

APIs[58] = Net_Event029Up_reliable_58
end
do
local Net_Event030Down_reliable_59: Net_Event030Down_reliable_ClientApi = {} :: Net_Event030Down_reliable_ClientApi
local MESSAGE_ID_Net_Event030Down_reliable_59 = 59

local function Decode_Net_Event030Down_reliable_59(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event030Down_reliable_59: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event030Down_reliable_59 = 0

function Net_Event030Down_reliable_59.On(callback: Net_Event030Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event030Down_reliable_59 += 1
    local token = HandlerToken_Net_Event030Down_reliable_59
    Handler_Net_Event030Down_reliable_59 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event030Down_reliable_59 == token then
            HandlerToken_Net_Event030Down_reliable_59 += 1
            Handler_Net_Event030Down_reliable_59 = nil
        end
    end)
end

RELIABLE_DISPATCH[59] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event030Down_reliable_59(payload, payloadLength, offset)
    local callback = Handler_Net_Event030Down_reliable_59
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[59] = Net_Event030Down_reliable_59
end
do
local Net_Event030Up_reliable_60: Net_Event030Up_reliable_ClientApi = {} :: Net_Event030Up_reliable_ClientApi
local MESSAGE_ID_Net_Event030Up_reliable_60 = 60

local Handler_Net_Event030Up_reliable_60: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event030Up_reliable_60 = 0

function Net_Event030Up_reliable_60.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event030Up_reliable_60)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event030Up_reliable_60
    return true
end

APIs[60] = Net_Event030Up_reliable_60
end
do
local Net_Event031Down_reliable_61: Net_Event031Down_reliable_ClientApi = {} :: Net_Event031Down_reliable_ClientApi
local MESSAGE_ID_Net_Event031Down_reliable_61 = 61

local function Decode_Net_Event031Down_reliable_61(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event031Down_reliable_61: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event031Down_reliable_61 = 0

function Net_Event031Down_reliable_61.On(callback: Net_Event031Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event031Down_reliable_61 += 1
    local token = HandlerToken_Net_Event031Down_reliable_61
    Handler_Net_Event031Down_reliable_61 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event031Down_reliable_61 == token then
            HandlerToken_Net_Event031Down_reliable_61 += 1
            Handler_Net_Event031Down_reliable_61 = nil
        end
    end)
end

RELIABLE_DISPATCH[61] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event031Down_reliable_61(payload, payloadLength, offset)
    local callback = Handler_Net_Event031Down_reliable_61
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[61] = Net_Event031Down_reliable_61
end
do
local Net_Event031Up_reliable_62: Net_Event031Up_reliable_ClientApi = {} :: Net_Event031Up_reliable_ClientApi
local MESSAGE_ID_Net_Event031Up_reliable_62 = 62

local Handler_Net_Event031Up_reliable_62: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event031Up_reliable_62 = 0

function Net_Event031Up_reliable_62.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event031Up_reliable_62)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event031Up_reliable_62
    return true
end

APIs[62] = Net_Event031Up_reliable_62
end
do
local Net_Event032Down_reliable_63: Net_Event032Down_reliable_ClientApi = {} :: Net_Event032Down_reliable_ClientApi
local MESSAGE_ID_Net_Event032Down_reliable_63 = 63

local function Decode_Net_Event032Down_reliable_63(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event032Down_reliable_63: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event032Down_reliable_63 = 0

function Net_Event032Down_reliable_63.On(callback: Net_Event032Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event032Down_reliable_63 += 1
    local token = HandlerToken_Net_Event032Down_reliable_63
    Handler_Net_Event032Down_reliable_63 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event032Down_reliable_63 == token then
            HandlerToken_Net_Event032Down_reliable_63 += 1
            Handler_Net_Event032Down_reliable_63 = nil
        end
    end)
end

RELIABLE_DISPATCH[63] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event032Down_reliable_63(payload, payloadLength, offset)
    local callback = Handler_Net_Event032Down_reliable_63
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[63] = Net_Event032Down_reliable_63
end
do
local Net_Event032Up_reliable_64: Net_Event032Up_reliable_ClientApi = {} :: Net_Event032Up_reliable_ClientApi
local MESSAGE_ID_Net_Event032Up_reliable_64 = 64

local Handler_Net_Event032Up_reliable_64: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event032Up_reliable_64 = 0

function Net_Event032Up_reliable_64.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event032Up_reliable_64)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event032Up_reliable_64
    return true
end

APIs[64] = Net_Event032Up_reliable_64
end
do
local Net_Event033Down_reliable_65: Net_Event033Down_reliable_ClientApi = {} :: Net_Event033Down_reliable_ClientApi
local MESSAGE_ID_Net_Event033Down_reliable_65 = 65

local function Decode_Net_Event033Down_reliable_65(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event033Down_reliable_65: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event033Down_reliable_65 = 0

function Net_Event033Down_reliable_65.On(callback: Net_Event033Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event033Down_reliable_65 += 1
    local token = HandlerToken_Net_Event033Down_reliable_65
    Handler_Net_Event033Down_reliable_65 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event033Down_reliable_65 == token then
            HandlerToken_Net_Event033Down_reliable_65 += 1
            Handler_Net_Event033Down_reliable_65 = nil
        end
    end)
end

RELIABLE_DISPATCH[65] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event033Down_reliable_65(payload, payloadLength, offset)
    local callback = Handler_Net_Event033Down_reliable_65
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[65] = Net_Event033Down_reliable_65
end
do
local Net_Event033Up_reliable_66: Net_Event033Up_reliable_ClientApi = {} :: Net_Event033Up_reliable_ClientApi
local MESSAGE_ID_Net_Event033Up_reliable_66 = 66

local Handler_Net_Event033Up_reliable_66: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event033Up_reliable_66 = 0

function Net_Event033Up_reliable_66.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event033Up_reliable_66)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event033Up_reliable_66
    return true
end

APIs[66] = Net_Event033Up_reliable_66
end
do
local Net_Event034Down_reliable_67: Net_Event034Down_reliable_ClientApi = {} :: Net_Event034Down_reliable_ClientApi
local MESSAGE_ID_Net_Event034Down_reliable_67 = 67

local function Decode_Net_Event034Down_reliable_67(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event034Down_reliable_67: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event034Down_reliable_67 = 0

function Net_Event034Down_reliable_67.On(callback: Net_Event034Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event034Down_reliable_67 += 1
    local token = HandlerToken_Net_Event034Down_reliable_67
    Handler_Net_Event034Down_reliable_67 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event034Down_reliable_67 == token then
            HandlerToken_Net_Event034Down_reliable_67 += 1
            Handler_Net_Event034Down_reliable_67 = nil
        end
    end)
end

RELIABLE_DISPATCH[67] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event034Down_reliable_67(payload, payloadLength, offset)
    local callback = Handler_Net_Event034Down_reliable_67
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[67] = Net_Event034Down_reliable_67
end
do
local Net_Event034Up_reliable_68: Net_Event034Up_reliable_ClientApi = {} :: Net_Event034Up_reliable_ClientApi
local MESSAGE_ID_Net_Event034Up_reliable_68 = 68

local Handler_Net_Event034Up_reliable_68: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event034Up_reliable_68 = 0

function Net_Event034Up_reliable_68.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event034Up_reliable_68)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event034Up_reliable_68
    return true
end

APIs[68] = Net_Event034Up_reliable_68
end
do
local Net_Event035Down_reliable_69: Net_Event035Down_reliable_ClientApi = {} :: Net_Event035Down_reliable_ClientApi
local MESSAGE_ID_Net_Event035Down_reliable_69 = 69

local function Decode_Net_Event035Down_reliable_69(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event035Down_reliable_69: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event035Down_reliable_69 = 0

function Net_Event035Down_reliable_69.On(callback: Net_Event035Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event035Down_reliable_69 += 1
    local token = HandlerToken_Net_Event035Down_reliable_69
    Handler_Net_Event035Down_reliable_69 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event035Down_reliable_69 == token then
            HandlerToken_Net_Event035Down_reliable_69 += 1
            Handler_Net_Event035Down_reliable_69 = nil
        end
    end)
end

RELIABLE_DISPATCH[69] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event035Down_reliable_69(payload, payloadLength, offset)
    local callback = Handler_Net_Event035Down_reliable_69
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[69] = Net_Event035Down_reliable_69
end
do
local Net_Event035Up_reliable_70: Net_Event035Up_reliable_ClientApi = {} :: Net_Event035Up_reliable_ClientApi
local MESSAGE_ID_Net_Event035Up_reliable_70 = 70

local Handler_Net_Event035Up_reliable_70: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event035Up_reliable_70 = 0

function Net_Event035Up_reliable_70.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event035Up_reliable_70)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event035Up_reliable_70
    return true
end

APIs[70] = Net_Event035Up_reliable_70
end
do
local Net_Event036Down_reliable_71: Net_Event036Down_reliable_ClientApi = {} :: Net_Event036Down_reliable_ClientApi
local MESSAGE_ID_Net_Event036Down_reliable_71 = 71

local function Decode_Net_Event036Down_reliable_71(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event036Down_reliable_71: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event036Down_reliable_71 = 0

function Net_Event036Down_reliable_71.On(callback: Net_Event036Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event036Down_reliable_71 += 1
    local token = HandlerToken_Net_Event036Down_reliable_71
    Handler_Net_Event036Down_reliable_71 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event036Down_reliable_71 == token then
            HandlerToken_Net_Event036Down_reliable_71 += 1
            Handler_Net_Event036Down_reliable_71 = nil
        end
    end)
end

RELIABLE_DISPATCH[71] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event036Down_reliable_71(payload, payloadLength, offset)
    local callback = Handler_Net_Event036Down_reliable_71
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[71] = Net_Event036Down_reliable_71
end
do
local Net_Event036Up_reliable_72: Net_Event036Up_reliable_ClientApi = {} :: Net_Event036Up_reliable_ClientApi
local MESSAGE_ID_Net_Event036Up_reliable_72 = 72

local Handler_Net_Event036Up_reliable_72: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event036Up_reliable_72 = 0

function Net_Event036Up_reliable_72.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event036Up_reliable_72)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event036Up_reliable_72
    return true
end

APIs[72] = Net_Event036Up_reliable_72
end
do
local Net_Event037Down_reliable_73: Net_Event037Down_reliable_ClientApi = {} :: Net_Event037Down_reliable_ClientApi
local MESSAGE_ID_Net_Event037Down_reliable_73 = 73

local function Decode_Net_Event037Down_reliable_73(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event037Down_reliable_73: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event037Down_reliable_73 = 0

function Net_Event037Down_reliable_73.On(callback: Net_Event037Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event037Down_reliable_73 += 1
    local token = HandlerToken_Net_Event037Down_reliable_73
    Handler_Net_Event037Down_reliable_73 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event037Down_reliable_73 == token then
            HandlerToken_Net_Event037Down_reliable_73 += 1
            Handler_Net_Event037Down_reliable_73 = nil
        end
    end)
end

RELIABLE_DISPATCH[73] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event037Down_reliable_73(payload, payloadLength, offset)
    local callback = Handler_Net_Event037Down_reliable_73
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[73] = Net_Event037Down_reliable_73
end
do
local Net_Event037Up_reliable_74: Net_Event037Up_reliable_ClientApi = {} :: Net_Event037Up_reliable_ClientApi
local MESSAGE_ID_Net_Event037Up_reliable_74 = 74

local Handler_Net_Event037Up_reliable_74: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event037Up_reliable_74 = 0

function Net_Event037Up_reliable_74.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event037Up_reliable_74)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event037Up_reliable_74
    return true
end

APIs[74] = Net_Event037Up_reliable_74
end
do
local Net_Event038Down_reliable_75: Net_Event038Down_reliable_ClientApi = {} :: Net_Event038Down_reliable_ClientApi
local MESSAGE_ID_Net_Event038Down_reliable_75 = 75

local function Decode_Net_Event038Down_reliable_75(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event038Down_reliable_75: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event038Down_reliable_75 = 0

function Net_Event038Down_reliable_75.On(callback: Net_Event038Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event038Down_reliable_75 += 1
    local token = HandlerToken_Net_Event038Down_reliable_75
    Handler_Net_Event038Down_reliable_75 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event038Down_reliable_75 == token then
            HandlerToken_Net_Event038Down_reliable_75 += 1
            Handler_Net_Event038Down_reliable_75 = nil
        end
    end)
end

RELIABLE_DISPATCH[75] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event038Down_reliable_75(payload, payloadLength, offset)
    local callback = Handler_Net_Event038Down_reliable_75
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[75] = Net_Event038Down_reliable_75
end
do
local Net_Event038Up_reliable_76: Net_Event038Up_reliable_ClientApi = {} :: Net_Event038Up_reliable_ClientApi
local MESSAGE_ID_Net_Event038Up_reliable_76 = 76

local Handler_Net_Event038Up_reliable_76: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event038Up_reliable_76 = 0

function Net_Event038Up_reliable_76.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event038Up_reliable_76)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event038Up_reliable_76
    return true
end

APIs[76] = Net_Event038Up_reliable_76
end
do
local Net_Event039Down_reliable_77: Net_Event039Down_reliable_ClientApi = {} :: Net_Event039Down_reliable_ClientApi
local MESSAGE_ID_Net_Event039Down_reliable_77 = 77

local function Decode_Net_Event039Down_reliable_77(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event039Down_reliable_77: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event039Down_reliable_77 = 0

function Net_Event039Down_reliable_77.On(callback: Net_Event039Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event039Down_reliable_77 += 1
    local token = HandlerToken_Net_Event039Down_reliable_77
    Handler_Net_Event039Down_reliable_77 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event039Down_reliable_77 == token then
            HandlerToken_Net_Event039Down_reliable_77 += 1
            Handler_Net_Event039Down_reliable_77 = nil
        end
    end)
end

RELIABLE_DISPATCH[77] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event039Down_reliable_77(payload, payloadLength, offset)
    local callback = Handler_Net_Event039Down_reliable_77
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[77] = Net_Event039Down_reliable_77
end
do
local Net_Event039Up_reliable_78: Net_Event039Up_reliable_ClientApi = {} :: Net_Event039Up_reliable_ClientApi
local MESSAGE_ID_Net_Event039Up_reliable_78 = 78

local Handler_Net_Event039Up_reliable_78: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event039Up_reliable_78 = 0

function Net_Event039Up_reliable_78.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event039Up_reliable_78)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event039Up_reliable_78
    return true
end

APIs[78] = Net_Event039Up_reliable_78
end
do
local Net_Event040Down_reliable_79: Net_Event040Down_reliable_ClientApi = {} :: Net_Event040Down_reliable_ClientApi
local MESSAGE_ID_Net_Event040Down_reliable_79 = 79

local function Decode_Net_Event040Down_reliable_79(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event040Down_reliable_79: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event040Down_reliable_79 = 0

function Net_Event040Down_reliable_79.On(callback: Net_Event040Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event040Down_reliable_79 += 1
    local token = HandlerToken_Net_Event040Down_reliable_79
    Handler_Net_Event040Down_reliable_79 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event040Down_reliable_79 == token then
            HandlerToken_Net_Event040Down_reliable_79 += 1
            Handler_Net_Event040Down_reliable_79 = nil
        end
    end)
end

RELIABLE_DISPATCH[79] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event040Down_reliable_79(payload, payloadLength, offset)
    local callback = Handler_Net_Event040Down_reliable_79
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[79] = Net_Event040Down_reliable_79
end
do
local Net_Event040Up_reliable_80: Net_Event040Up_reliable_ClientApi = {} :: Net_Event040Up_reliable_ClientApi
local MESSAGE_ID_Net_Event040Up_reliable_80 = 80

local Handler_Net_Event040Up_reliable_80: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event040Up_reliable_80 = 0

function Net_Event040Up_reliable_80.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event040Up_reliable_80)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event040Up_reliable_80
    return true
end

APIs[80] = Net_Event040Up_reliable_80
end
do
local Net_Event041Down_reliable_81: Net_Event041Down_reliable_ClientApi = {} :: Net_Event041Down_reliable_ClientApi
local MESSAGE_ID_Net_Event041Down_reliable_81 = 81

local function Decode_Net_Event041Down_reliable_81(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event041Down_reliable_81: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event041Down_reliable_81 = 0

function Net_Event041Down_reliable_81.On(callback: Net_Event041Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event041Down_reliable_81 += 1
    local token = HandlerToken_Net_Event041Down_reliable_81
    Handler_Net_Event041Down_reliable_81 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event041Down_reliable_81 == token then
            HandlerToken_Net_Event041Down_reliable_81 += 1
            Handler_Net_Event041Down_reliable_81 = nil
        end
    end)
end

RELIABLE_DISPATCH[81] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event041Down_reliable_81(payload, payloadLength, offset)
    local callback = Handler_Net_Event041Down_reliable_81
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[81] = Net_Event041Down_reliable_81
end
do
local Net_Event041Up_reliable_82: Net_Event041Up_reliable_ClientApi = {} :: Net_Event041Up_reliable_ClientApi
local MESSAGE_ID_Net_Event041Up_reliable_82 = 82

local Handler_Net_Event041Up_reliable_82: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event041Up_reliable_82 = 0

function Net_Event041Up_reliable_82.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event041Up_reliable_82)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event041Up_reliable_82
    return true
end

APIs[82] = Net_Event041Up_reliable_82
end
do
local Net_Event042Down_reliable_83: Net_Event042Down_reliable_ClientApi = {} :: Net_Event042Down_reliable_ClientApi
local MESSAGE_ID_Net_Event042Down_reliable_83 = 83

local function Decode_Net_Event042Down_reliable_83(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event042Down_reliable_83: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event042Down_reliable_83 = 0

function Net_Event042Down_reliable_83.On(callback: Net_Event042Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event042Down_reliable_83 += 1
    local token = HandlerToken_Net_Event042Down_reliable_83
    Handler_Net_Event042Down_reliable_83 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event042Down_reliable_83 == token then
            HandlerToken_Net_Event042Down_reliable_83 += 1
            Handler_Net_Event042Down_reliable_83 = nil
        end
    end)
end

RELIABLE_DISPATCH[83] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event042Down_reliable_83(payload, payloadLength, offset)
    local callback = Handler_Net_Event042Down_reliable_83
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[83] = Net_Event042Down_reliable_83
end
do
local Net_Event042Up_reliable_84: Net_Event042Up_reliable_ClientApi = {} :: Net_Event042Up_reliable_ClientApi
local MESSAGE_ID_Net_Event042Up_reliable_84 = 84

local Handler_Net_Event042Up_reliable_84: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event042Up_reliable_84 = 0

function Net_Event042Up_reliable_84.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event042Up_reliable_84)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event042Up_reliable_84
    return true
end

APIs[84] = Net_Event042Up_reliable_84
end
do
local Net_Event043Down_reliable_85: Net_Event043Down_reliable_ClientApi = {} :: Net_Event043Down_reliable_ClientApi
local MESSAGE_ID_Net_Event043Down_reliable_85 = 85

local function Decode_Net_Event043Down_reliable_85(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event043Down_reliable_85: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event043Down_reliable_85 = 0

function Net_Event043Down_reliable_85.On(callback: Net_Event043Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event043Down_reliable_85 += 1
    local token = HandlerToken_Net_Event043Down_reliable_85
    Handler_Net_Event043Down_reliable_85 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event043Down_reliable_85 == token then
            HandlerToken_Net_Event043Down_reliable_85 += 1
            Handler_Net_Event043Down_reliable_85 = nil
        end
    end)
end

RELIABLE_DISPATCH[85] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event043Down_reliable_85(payload, payloadLength, offset)
    local callback = Handler_Net_Event043Down_reliable_85
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[85] = Net_Event043Down_reliable_85
end
do
local Net_Event043Up_reliable_86: Net_Event043Up_reliable_ClientApi = {} :: Net_Event043Up_reliable_ClientApi
local MESSAGE_ID_Net_Event043Up_reliable_86 = 86

local Handler_Net_Event043Up_reliable_86: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event043Up_reliable_86 = 0

function Net_Event043Up_reliable_86.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event043Up_reliable_86)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event043Up_reliable_86
    return true
end

APIs[86] = Net_Event043Up_reliable_86
end
do
local Net_Event044Down_reliable_87: Net_Event044Down_reliable_ClientApi = {} :: Net_Event044Down_reliable_ClientApi
local MESSAGE_ID_Net_Event044Down_reliable_87 = 87

local function Decode_Net_Event044Down_reliable_87(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event044Down_reliable_87: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event044Down_reliable_87 = 0

function Net_Event044Down_reliable_87.On(callback: Net_Event044Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event044Down_reliable_87 += 1
    local token = HandlerToken_Net_Event044Down_reliable_87
    Handler_Net_Event044Down_reliable_87 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event044Down_reliable_87 == token then
            HandlerToken_Net_Event044Down_reliable_87 += 1
            Handler_Net_Event044Down_reliable_87 = nil
        end
    end)
end

RELIABLE_DISPATCH[87] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event044Down_reliable_87(payload, payloadLength, offset)
    local callback = Handler_Net_Event044Down_reliable_87
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[87] = Net_Event044Down_reliable_87
end
do
local Net_Event044Up_reliable_88: Net_Event044Up_reliable_ClientApi = {} :: Net_Event044Up_reliable_ClientApi
local MESSAGE_ID_Net_Event044Up_reliable_88 = 88

local Handler_Net_Event044Up_reliable_88: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event044Up_reliable_88 = 0

function Net_Event044Up_reliable_88.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event044Up_reliable_88)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event044Up_reliable_88
    return true
end

APIs[88] = Net_Event044Up_reliable_88
end
do
local Net_Event045Down_reliable_89: Net_Event045Down_reliable_ClientApi = {} :: Net_Event045Down_reliable_ClientApi
local MESSAGE_ID_Net_Event045Down_reliable_89 = 89

local function Decode_Net_Event045Down_reliable_89(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event045Down_reliable_89: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event045Down_reliable_89 = 0

function Net_Event045Down_reliable_89.On(callback: Net_Event045Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event045Down_reliable_89 += 1
    local token = HandlerToken_Net_Event045Down_reliable_89
    Handler_Net_Event045Down_reliable_89 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event045Down_reliable_89 == token then
            HandlerToken_Net_Event045Down_reliable_89 += 1
            Handler_Net_Event045Down_reliable_89 = nil
        end
    end)
end

RELIABLE_DISPATCH[89] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event045Down_reliable_89(payload, payloadLength, offset)
    local callback = Handler_Net_Event045Down_reliable_89
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[89] = Net_Event045Down_reliable_89
end
do
local Net_Event045Up_reliable_90: Net_Event045Up_reliable_ClientApi = {} :: Net_Event045Up_reliable_ClientApi
local MESSAGE_ID_Net_Event045Up_reliable_90 = 90

local Handler_Net_Event045Up_reliable_90: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event045Up_reliable_90 = 0

function Net_Event045Up_reliable_90.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event045Up_reliable_90)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event045Up_reliable_90
    return true
end

APIs[90] = Net_Event045Up_reliable_90
end
do
local Net_Event046Down_reliable_91: Net_Event046Down_reliable_ClientApi = {} :: Net_Event046Down_reliable_ClientApi
local MESSAGE_ID_Net_Event046Down_reliable_91 = 91

local function Decode_Net_Event046Down_reliable_91(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event046Down_reliable_91: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event046Down_reliable_91 = 0

function Net_Event046Down_reliable_91.On(callback: Net_Event046Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event046Down_reliable_91 += 1
    local token = HandlerToken_Net_Event046Down_reliable_91
    Handler_Net_Event046Down_reliable_91 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event046Down_reliable_91 == token then
            HandlerToken_Net_Event046Down_reliable_91 += 1
            Handler_Net_Event046Down_reliable_91 = nil
        end
    end)
end

RELIABLE_DISPATCH[91] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event046Down_reliable_91(payload, payloadLength, offset)
    local callback = Handler_Net_Event046Down_reliable_91
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[91] = Net_Event046Down_reliable_91
end
do
local Net_Event046Up_reliable_92: Net_Event046Up_reliable_ClientApi = {} :: Net_Event046Up_reliable_ClientApi
local MESSAGE_ID_Net_Event046Up_reliable_92 = 92

local Handler_Net_Event046Up_reliable_92: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event046Up_reliable_92 = 0

function Net_Event046Up_reliable_92.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event046Up_reliable_92)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event046Up_reliable_92
    return true
end

APIs[92] = Net_Event046Up_reliable_92
end
do
local Net_Event047Down_reliable_93: Net_Event047Down_reliable_ClientApi = {} :: Net_Event047Down_reliable_ClientApi
local MESSAGE_ID_Net_Event047Down_reliable_93 = 93

local function Decode_Net_Event047Down_reliable_93(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event047Down_reliable_93: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event047Down_reliable_93 = 0

function Net_Event047Down_reliable_93.On(callback: Net_Event047Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event047Down_reliable_93 += 1
    local token = HandlerToken_Net_Event047Down_reliable_93
    Handler_Net_Event047Down_reliable_93 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event047Down_reliable_93 == token then
            HandlerToken_Net_Event047Down_reliable_93 += 1
            Handler_Net_Event047Down_reliable_93 = nil
        end
    end)
end

RELIABLE_DISPATCH[93] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event047Down_reliable_93(payload, payloadLength, offset)
    local callback = Handler_Net_Event047Down_reliable_93
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[93] = Net_Event047Down_reliable_93
end
do
local Net_Event047Up_reliable_94: Net_Event047Up_reliable_ClientApi = {} :: Net_Event047Up_reliable_ClientApi
local MESSAGE_ID_Net_Event047Up_reliable_94 = 94

local Handler_Net_Event047Up_reliable_94: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event047Up_reliable_94 = 0

function Net_Event047Up_reliable_94.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event047Up_reliable_94)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event047Up_reliable_94
    return true
end

APIs[94] = Net_Event047Up_reliable_94
end
do
local Net_Event048Down_reliable_95: Net_Event048Down_reliable_ClientApi = {} :: Net_Event048Down_reliable_ClientApi
local MESSAGE_ID_Net_Event048Down_reliable_95 = 95

local function Decode_Net_Event048Down_reliable_95(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event048Down_reliable_95: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event048Down_reliable_95 = 0

function Net_Event048Down_reliable_95.On(callback: Net_Event048Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event048Down_reliable_95 += 1
    local token = HandlerToken_Net_Event048Down_reliable_95
    Handler_Net_Event048Down_reliable_95 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event048Down_reliable_95 == token then
            HandlerToken_Net_Event048Down_reliable_95 += 1
            Handler_Net_Event048Down_reliable_95 = nil
        end
    end)
end

RELIABLE_DISPATCH[95] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event048Down_reliable_95(payload, payloadLength, offset)
    local callback = Handler_Net_Event048Down_reliable_95
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[95] = Net_Event048Down_reliable_95
end
do
local Net_Event048Up_reliable_96: Net_Event048Up_reliable_ClientApi = {} :: Net_Event048Up_reliable_ClientApi
local MESSAGE_ID_Net_Event048Up_reliable_96 = 96

local Handler_Net_Event048Up_reliable_96: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event048Up_reliable_96 = 0

function Net_Event048Up_reliable_96.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event048Up_reliable_96)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event048Up_reliable_96
    return true
end

APIs[96] = Net_Event048Up_reliable_96
end
do
local Net_Event049Down_reliable_97: Net_Event049Down_reliable_ClientApi = {} :: Net_Event049Down_reliable_ClientApi
local MESSAGE_ID_Net_Event049Down_reliable_97 = 97

local function Decode_Net_Event049Down_reliable_97(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event049Down_reliable_97: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event049Down_reliable_97 = 0

function Net_Event049Down_reliable_97.On(callback: Net_Event049Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event049Down_reliable_97 += 1
    local token = HandlerToken_Net_Event049Down_reliable_97
    Handler_Net_Event049Down_reliable_97 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event049Down_reliable_97 == token then
            HandlerToken_Net_Event049Down_reliable_97 += 1
            Handler_Net_Event049Down_reliable_97 = nil
        end
    end)
end

RELIABLE_DISPATCH[97] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event049Down_reliable_97(payload, payloadLength, offset)
    local callback = Handler_Net_Event049Down_reliable_97
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[97] = Net_Event049Down_reliable_97
end
do
local Net_Event049Up_reliable_98: Net_Event049Up_reliable_ClientApi = {} :: Net_Event049Up_reliable_ClientApi
local MESSAGE_ID_Net_Event049Up_reliable_98 = 98

local Handler_Net_Event049Up_reliable_98: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event049Up_reliable_98 = 0

function Net_Event049Up_reliable_98.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event049Up_reliable_98)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event049Up_reliable_98
    return true
end

APIs[98] = Net_Event049Up_reliable_98
end
do
local Net_Event050Down_reliable_99: Net_Event050Down_reliable_ClientApi = {} :: Net_Event050Down_reliable_ClientApi
local MESSAGE_ID_Net_Event050Down_reliable_99 = 99

local function Decode_Net_Event050Down_reliable_99(payload, payloadLength, offset, decodeBudget)
    local decoded_v1
    local decoded_v2
    local fixedBlock_1 = offset
    local fixedBlockNext_2 = fixedBlock_1 + 6
    if fixedBlockNext_2 > payloadLength then
        error(ERR_BOUNDS)
    end
    offset = fixedBlockNext_2
    decoded_v1 = (readu16(payload, fixedBlock_1) :: u16)
    decoded_v2 = (readf32(payload, fixedBlock_1 + 2) :: f32)
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event050Down_reliable_99: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event050Down_reliable_99 = 0

function Net_Event050Down_reliable_99.On(callback: Net_Event050Down_reliable_ClientEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event050Down_reliable_99 += 1
    local token = HandlerToken_Net_Event050Down_reliable_99
    Handler_Net_Event050Down_reliable_99 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event050Down_reliable_99 == token then
            HandlerToken_Net_Event050Down_reliable_99 += 1
            Handler_Net_Event050Down_reliable_99 = nil
        end
    end)
end

RELIABLE_DISPATCH[99] = function(payload, payloadLength, offset)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event050Down_reliable_99(payload, payloadLength, offset)
    local callback = Handler_Net_Event050Down_reliable_99
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[99] = Net_Event050Down_reliable_99
end
do
local Net_Event050Up_reliable_100: Net_Event050Up_reliable_ClientApi = {} :: Net_Event050Up_reliable_ClientApi
local MESSAGE_ID_Net_Event050Up_reliable_100 = 100

local Handler_Net_Event050Up_reliable_100: ((v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event050Up_reliable_100 = 0

function Net_Event050Up_reliable_100.Fire(p_v1: u16, p_v2: f32): boolean
    if not (p_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (p_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    local __nr_totalSize = 7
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event050Up_reliable_100)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event050Up_reliable_100
    return true
end

APIs[100] = Net_Event050Up_reliable_100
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
Event001Down = APIs[1],
Event001Up = APIs[2],
Event002Down = APIs[3],
Event002Up = APIs[4],
Event003Down = APIs[5],
Event003Up = APIs[6],
Event004Down = APIs[7],
Event004Up = APIs[8],
Event005Down = APIs[9],
Event005Up = APIs[10],
Event006Down = APIs[11],
Event006Up = APIs[12],
Event007Down = APIs[13],
Event007Up = APIs[14],
Event008Down = APIs[15],
Event008Up = APIs[16],
Event009Down = APIs[17],
Event009Up = APIs[18],
Event010Down = APIs[19],
Event010Up = APIs[20],
Event011Down = APIs[21],
Event011Up = APIs[22],
Event012Down = APIs[23],
Event012Up = APIs[24],
Event013Down = APIs[25],
Event013Up = APIs[26],
Event014Down = APIs[27],
Event014Up = APIs[28],
Event015Down = APIs[29],
Event015Up = APIs[30],
Event016Down = APIs[31],
Event016Up = APIs[32],
Event017Down = APIs[33],
Event017Up = APIs[34],
Event018Down = APIs[35],
Event018Up = APIs[36],
Event019Down = APIs[37],
Event019Up = APIs[38],
Event020Down = APIs[39],
Event020Up = APIs[40],
Event021Down = APIs[41],
Event021Up = APIs[42],
Event022Down = APIs[43],
Event022Up = APIs[44],
Event023Down = APIs[45],
Event023Up = APIs[46],
Event024Down = APIs[47],
Event024Up = APIs[48],
Event025Down = APIs[49],
Event025Up = APIs[50],
Event026Down = APIs[51],
Event026Up = APIs[52],
Event027Down = APIs[53],
Event027Up = APIs[54],
Event028Down = APIs[55],
Event028Up = APIs[56],
Event029Down = APIs[57],
Event029Up = APIs[58],
Event030Down = APIs[59],
Event030Up = APIs[60],
Event031Down = APIs[61],
Event031Up = APIs[62],
Event032Down = APIs[63],
Event032Up = APIs[64],
Event033Down = APIs[65],
Event033Up = APIs[66],
Event034Down = APIs[67],
Event034Up = APIs[68],
Event035Down = APIs[69],
Event035Up = APIs[70],
Event036Down = APIs[71],
Event036Up = APIs[72],
Event037Down = APIs[73],
Event037Up = APIs[74],
Event038Down = APIs[75],
Event038Up = APIs[76],
Event039Down = APIs[77],
Event039Up = APIs[78],
Event040Down = APIs[79],
Event040Up = APIs[80],
Event041Down = APIs[81],
Event041Up = APIs[82],
Event042Down = APIs[83],
Event042Up = APIs[84],
Event043Down = APIs[85],
Event043Up = APIs[86],
Event044Down = APIs[87],
Event044Up = APIs[88],
Event045Down = APIs[89],
Event045Up = APIs[90],
Event046Down = APIs[91],
Event046Up = APIs[92],
Event047Down = APIs[93],
Event047Up = APIs[94],
Event048Down = APIs[95],
Event048Up = APIs[96],
Event049Down = APIs[97],
Event049Up = APIs[98],
Event050Down = APIs[99],
Event050Up = APIs[100],
}

Net.StepReplication = StepReplication
Net.Stats = Stats
local NetTyped: NetRoot = Net

return table.freeze(NetTyped)
