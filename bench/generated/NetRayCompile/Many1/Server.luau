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
type Net_Event001Down_reliable_ServerApi = typeof(Types.Net_Event001Down_reliable_ServerApi)
type Net_Event001Down_reliable_ServerEventCallback = typeof(Types.Net_Event001Down_reliable_ServerEventCallback)
type Net_Event001Up_reliable_ServerApi = typeof(Types.Net_Event001Up_reliable_ServerApi)
type Net_Event001Up_reliable_ServerEventCallback = typeof(Types.Net_Event001Up_reliable_ServerEventCallback)
type Net_Event002Down_reliable_ServerApi = typeof(Types.Net_Event002Down_reliable_ServerApi)
type Net_Event002Down_reliable_ServerEventCallback = typeof(Types.Net_Event002Down_reliable_ServerEventCallback)
type Net_Event002Up_reliable_ServerApi = typeof(Types.Net_Event002Up_reliable_ServerApi)
type Net_Event002Up_reliable_ServerEventCallback = typeof(Types.Net_Event002Up_reliable_ServerEventCallback)
type Net_Event003Down_reliable_ServerApi = typeof(Types.Net_Event003Down_reliable_ServerApi)
type Net_Event003Down_reliable_ServerEventCallback = typeof(Types.Net_Event003Down_reliable_ServerEventCallback)
type Net_Event003Up_reliable_ServerApi = typeof(Types.Net_Event003Up_reliable_ServerApi)
type Net_Event003Up_reliable_ServerEventCallback = typeof(Types.Net_Event003Up_reliable_ServerEventCallback)
type Net_Event004Down_reliable_ServerApi = typeof(Types.Net_Event004Down_reliable_ServerApi)
type Net_Event004Down_reliable_ServerEventCallback = typeof(Types.Net_Event004Down_reliable_ServerEventCallback)
type Net_Event004Up_reliable_ServerApi = typeof(Types.Net_Event004Up_reliable_ServerApi)
type Net_Event004Up_reliable_ServerEventCallback = typeof(Types.Net_Event004Up_reliable_ServerEventCallback)
type Net_Event005Down_reliable_ServerApi = typeof(Types.Net_Event005Down_reliable_ServerApi)
type Net_Event005Down_reliable_ServerEventCallback = typeof(Types.Net_Event005Down_reliable_ServerEventCallback)
type Net_Event005Up_reliable_ServerApi = typeof(Types.Net_Event005Up_reliable_ServerApi)
type Net_Event005Up_reliable_ServerEventCallback = typeof(Types.Net_Event005Up_reliable_ServerEventCallback)
type Net_Event006Down_reliable_ServerApi = typeof(Types.Net_Event006Down_reliable_ServerApi)
type Net_Event006Down_reliable_ServerEventCallback = typeof(Types.Net_Event006Down_reliable_ServerEventCallback)
type Net_Event006Up_reliable_ServerApi = typeof(Types.Net_Event006Up_reliable_ServerApi)
type Net_Event006Up_reliable_ServerEventCallback = typeof(Types.Net_Event006Up_reliable_ServerEventCallback)
type Net_Event007Down_reliable_ServerApi = typeof(Types.Net_Event007Down_reliable_ServerApi)
type Net_Event007Down_reliable_ServerEventCallback = typeof(Types.Net_Event007Down_reliable_ServerEventCallback)
type Net_Event007Up_reliable_ServerApi = typeof(Types.Net_Event007Up_reliable_ServerApi)
type Net_Event007Up_reliable_ServerEventCallback = typeof(Types.Net_Event007Up_reliable_ServerEventCallback)
type Net_Event008Down_reliable_ServerApi = typeof(Types.Net_Event008Down_reliable_ServerApi)
type Net_Event008Down_reliable_ServerEventCallback = typeof(Types.Net_Event008Down_reliable_ServerEventCallback)
type Net_Event008Up_reliable_ServerApi = typeof(Types.Net_Event008Up_reliable_ServerApi)
type Net_Event008Up_reliable_ServerEventCallback = typeof(Types.Net_Event008Up_reliable_ServerEventCallback)
type Net_Event009Down_reliable_ServerApi = typeof(Types.Net_Event009Down_reliable_ServerApi)
type Net_Event009Down_reliable_ServerEventCallback = typeof(Types.Net_Event009Down_reliable_ServerEventCallback)
type Net_Event009Up_reliable_ServerApi = typeof(Types.Net_Event009Up_reliable_ServerApi)
type Net_Event009Up_reliable_ServerEventCallback = typeof(Types.Net_Event009Up_reliable_ServerEventCallback)
type Net_Event010Down_reliable_ServerApi = typeof(Types.Net_Event010Down_reliable_ServerApi)
type Net_Event010Down_reliable_ServerEventCallback = typeof(Types.Net_Event010Down_reliable_ServerEventCallback)
type Net_Event010Up_reliable_ServerApi = typeof(Types.Net_Event010Up_reliable_ServerApi)
type Net_Event010Up_reliable_ServerEventCallback = typeof(Types.Net_Event010Up_reliable_ServerEventCallback)
type Net_Event011Down_reliable_ServerApi = typeof(Types.Net_Event011Down_reliable_ServerApi)
type Net_Event011Down_reliable_ServerEventCallback = typeof(Types.Net_Event011Down_reliable_ServerEventCallback)
type Net_Event011Up_reliable_ServerApi = typeof(Types.Net_Event011Up_reliable_ServerApi)
type Net_Event011Up_reliable_ServerEventCallback = typeof(Types.Net_Event011Up_reliable_ServerEventCallback)
type Net_Event012Down_reliable_ServerApi = typeof(Types.Net_Event012Down_reliable_ServerApi)
type Net_Event012Down_reliable_ServerEventCallback = typeof(Types.Net_Event012Down_reliable_ServerEventCallback)
type Net_Event012Up_reliable_ServerApi = typeof(Types.Net_Event012Up_reliable_ServerApi)
type Net_Event012Up_reliable_ServerEventCallback = typeof(Types.Net_Event012Up_reliable_ServerEventCallback)
type Net_Event013Down_reliable_ServerApi = typeof(Types.Net_Event013Down_reliable_ServerApi)
type Net_Event013Down_reliable_ServerEventCallback = typeof(Types.Net_Event013Down_reliable_ServerEventCallback)
type Net_Event013Up_reliable_ServerApi = typeof(Types.Net_Event013Up_reliable_ServerApi)
type Net_Event013Up_reliable_ServerEventCallback = typeof(Types.Net_Event013Up_reliable_ServerEventCallback)
type Net_Event014Down_reliable_ServerApi = typeof(Types.Net_Event014Down_reliable_ServerApi)
type Net_Event014Down_reliable_ServerEventCallback = typeof(Types.Net_Event014Down_reliable_ServerEventCallback)
type Net_Event014Up_reliable_ServerApi = typeof(Types.Net_Event014Up_reliable_ServerApi)
type Net_Event014Up_reliable_ServerEventCallback = typeof(Types.Net_Event014Up_reliable_ServerEventCallback)
type Net_Event015Down_reliable_ServerApi = typeof(Types.Net_Event015Down_reliable_ServerApi)
type Net_Event015Down_reliable_ServerEventCallback = typeof(Types.Net_Event015Down_reliable_ServerEventCallback)
type Net_Event015Up_reliable_ServerApi = typeof(Types.Net_Event015Up_reliable_ServerApi)
type Net_Event015Up_reliable_ServerEventCallback = typeof(Types.Net_Event015Up_reliable_ServerEventCallback)
type Net_Event016Down_reliable_ServerApi = typeof(Types.Net_Event016Down_reliable_ServerApi)
type Net_Event016Down_reliable_ServerEventCallback = typeof(Types.Net_Event016Down_reliable_ServerEventCallback)
type Net_Event016Up_reliable_ServerApi = typeof(Types.Net_Event016Up_reliable_ServerApi)
type Net_Event016Up_reliable_ServerEventCallback = typeof(Types.Net_Event016Up_reliable_ServerEventCallback)
type Net_Event017Down_reliable_ServerApi = typeof(Types.Net_Event017Down_reliable_ServerApi)
type Net_Event017Down_reliable_ServerEventCallback = typeof(Types.Net_Event017Down_reliable_ServerEventCallback)
type Net_Event017Up_reliable_ServerApi = typeof(Types.Net_Event017Up_reliable_ServerApi)
type Net_Event017Up_reliable_ServerEventCallback = typeof(Types.Net_Event017Up_reliable_ServerEventCallback)
type Net_Event018Down_reliable_ServerApi = typeof(Types.Net_Event018Down_reliable_ServerApi)
type Net_Event018Down_reliable_ServerEventCallback = typeof(Types.Net_Event018Down_reliable_ServerEventCallback)
type Net_Event018Up_reliable_ServerApi = typeof(Types.Net_Event018Up_reliable_ServerApi)
type Net_Event018Up_reliable_ServerEventCallback = typeof(Types.Net_Event018Up_reliable_ServerEventCallback)
type Net_Event019Down_reliable_ServerApi = typeof(Types.Net_Event019Down_reliable_ServerApi)
type Net_Event019Down_reliable_ServerEventCallback = typeof(Types.Net_Event019Down_reliable_ServerEventCallback)
type Net_Event019Up_reliable_ServerApi = typeof(Types.Net_Event019Up_reliable_ServerApi)
type Net_Event019Up_reliable_ServerEventCallback = typeof(Types.Net_Event019Up_reliable_ServerEventCallback)
type Net_Event020Down_reliable_ServerApi = typeof(Types.Net_Event020Down_reliable_ServerApi)
type Net_Event020Down_reliable_ServerEventCallback = typeof(Types.Net_Event020Down_reliable_ServerEventCallback)
type Net_Event020Up_reliable_ServerApi = typeof(Types.Net_Event020Up_reliable_ServerApi)
type Net_Event020Up_reliable_ServerEventCallback = typeof(Types.Net_Event020Up_reliable_ServerEventCallback)
type Net_Event021Down_reliable_ServerApi = typeof(Types.Net_Event021Down_reliable_ServerApi)
type Net_Event021Down_reliable_ServerEventCallback = typeof(Types.Net_Event021Down_reliable_ServerEventCallback)
type Net_Event021Up_reliable_ServerApi = typeof(Types.Net_Event021Up_reliable_ServerApi)
type Net_Event021Up_reliable_ServerEventCallback = typeof(Types.Net_Event021Up_reliable_ServerEventCallback)
type Net_Event022Down_reliable_ServerApi = typeof(Types.Net_Event022Down_reliable_ServerApi)
type Net_Event022Down_reliable_ServerEventCallback = typeof(Types.Net_Event022Down_reliable_ServerEventCallback)
type Net_Event022Up_reliable_ServerApi = typeof(Types.Net_Event022Up_reliable_ServerApi)
type Net_Event022Up_reliable_ServerEventCallback = typeof(Types.Net_Event022Up_reliable_ServerEventCallback)
type Net_Event023Down_reliable_ServerApi = typeof(Types.Net_Event023Down_reliable_ServerApi)
type Net_Event023Down_reliable_ServerEventCallback = typeof(Types.Net_Event023Down_reliable_ServerEventCallback)
type Net_Event023Up_reliable_ServerApi = typeof(Types.Net_Event023Up_reliable_ServerApi)
type Net_Event023Up_reliable_ServerEventCallback = typeof(Types.Net_Event023Up_reliable_ServerEventCallback)
type Net_Event024Down_reliable_ServerApi = typeof(Types.Net_Event024Down_reliable_ServerApi)
type Net_Event024Down_reliable_ServerEventCallback = typeof(Types.Net_Event024Down_reliable_ServerEventCallback)
type Net_Event024Up_reliable_ServerApi = typeof(Types.Net_Event024Up_reliable_ServerApi)
type Net_Event024Up_reliable_ServerEventCallback = typeof(Types.Net_Event024Up_reliable_ServerEventCallback)
type Net_Event025Down_reliable_ServerApi = typeof(Types.Net_Event025Down_reliable_ServerApi)
type Net_Event025Down_reliable_ServerEventCallback = typeof(Types.Net_Event025Down_reliable_ServerEventCallback)
type Net_Event025Up_reliable_ServerApi = typeof(Types.Net_Event025Up_reliable_ServerApi)
type Net_Event025Up_reliable_ServerEventCallback = typeof(Types.Net_Event025Up_reliable_ServerEventCallback)
type Net_Event026Down_reliable_ServerApi = typeof(Types.Net_Event026Down_reliable_ServerApi)
type Net_Event026Down_reliable_ServerEventCallback = typeof(Types.Net_Event026Down_reliable_ServerEventCallback)
type Net_Event026Up_reliable_ServerApi = typeof(Types.Net_Event026Up_reliable_ServerApi)
type Net_Event026Up_reliable_ServerEventCallback = typeof(Types.Net_Event026Up_reliable_ServerEventCallback)
type Net_Event027Down_reliable_ServerApi = typeof(Types.Net_Event027Down_reliable_ServerApi)
type Net_Event027Down_reliable_ServerEventCallback = typeof(Types.Net_Event027Down_reliable_ServerEventCallback)
type Net_Event027Up_reliable_ServerApi = typeof(Types.Net_Event027Up_reliable_ServerApi)
type Net_Event027Up_reliable_ServerEventCallback = typeof(Types.Net_Event027Up_reliable_ServerEventCallback)
type Net_Event028Down_reliable_ServerApi = typeof(Types.Net_Event028Down_reliable_ServerApi)
type Net_Event028Down_reliable_ServerEventCallback = typeof(Types.Net_Event028Down_reliable_ServerEventCallback)
type Net_Event028Up_reliable_ServerApi = typeof(Types.Net_Event028Up_reliable_ServerApi)
type Net_Event028Up_reliable_ServerEventCallback = typeof(Types.Net_Event028Up_reliable_ServerEventCallback)
type Net_Event029Down_reliable_ServerApi = typeof(Types.Net_Event029Down_reliable_ServerApi)
type Net_Event029Down_reliable_ServerEventCallback = typeof(Types.Net_Event029Down_reliable_ServerEventCallback)
type Net_Event029Up_reliable_ServerApi = typeof(Types.Net_Event029Up_reliable_ServerApi)
type Net_Event029Up_reliable_ServerEventCallback = typeof(Types.Net_Event029Up_reliable_ServerEventCallback)
type Net_Event030Down_reliable_ServerApi = typeof(Types.Net_Event030Down_reliable_ServerApi)
type Net_Event030Down_reliable_ServerEventCallback = typeof(Types.Net_Event030Down_reliable_ServerEventCallback)
type Net_Event030Up_reliable_ServerApi = typeof(Types.Net_Event030Up_reliable_ServerApi)
type Net_Event030Up_reliable_ServerEventCallback = typeof(Types.Net_Event030Up_reliable_ServerEventCallback)
type Net_Event031Down_reliable_ServerApi = typeof(Types.Net_Event031Down_reliable_ServerApi)
type Net_Event031Down_reliable_ServerEventCallback = typeof(Types.Net_Event031Down_reliable_ServerEventCallback)
type Net_Event031Up_reliable_ServerApi = typeof(Types.Net_Event031Up_reliable_ServerApi)
type Net_Event031Up_reliable_ServerEventCallback = typeof(Types.Net_Event031Up_reliable_ServerEventCallback)
type Net_Event032Down_reliable_ServerApi = typeof(Types.Net_Event032Down_reliable_ServerApi)
type Net_Event032Down_reliable_ServerEventCallback = typeof(Types.Net_Event032Down_reliable_ServerEventCallback)
type Net_Event032Up_reliable_ServerApi = typeof(Types.Net_Event032Up_reliable_ServerApi)
type Net_Event032Up_reliable_ServerEventCallback = typeof(Types.Net_Event032Up_reliable_ServerEventCallback)
type Net_Event033Down_reliable_ServerApi = typeof(Types.Net_Event033Down_reliable_ServerApi)
type Net_Event033Down_reliable_ServerEventCallback = typeof(Types.Net_Event033Down_reliable_ServerEventCallback)
type Net_Event033Up_reliable_ServerApi = typeof(Types.Net_Event033Up_reliable_ServerApi)
type Net_Event033Up_reliable_ServerEventCallback = typeof(Types.Net_Event033Up_reliable_ServerEventCallback)
type Net_Event034Down_reliable_ServerApi = typeof(Types.Net_Event034Down_reliable_ServerApi)
type Net_Event034Down_reliable_ServerEventCallback = typeof(Types.Net_Event034Down_reliable_ServerEventCallback)
type Net_Event034Up_reliable_ServerApi = typeof(Types.Net_Event034Up_reliable_ServerApi)
type Net_Event034Up_reliable_ServerEventCallback = typeof(Types.Net_Event034Up_reliable_ServerEventCallback)
type Net_Event035Down_reliable_ServerApi = typeof(Types.Net_Event035Down_reliable_ServerApi)
type Net_Event035Down_reliable_ServerEventCallback = typeof(Types.Net_Event035Down_reliable_ServerEventCallback)
type Net_Event035Up_reliable_ServerApi = typeof(Types.Net_Event035Up_reliable_ServerApi)
type Net_Event035Up_reliable_ServerEventCallback = typeof(Types.Net_Event035Up_reliable_ServerEventCallback)
type Net_Event036Down_reliable_ServerApi = typeof(Types.Net_Event036Down_reliable_ServerApi)
type Net_Event036Down_reliable_ServerEventCallback = typeof(Types.Net_Event036Down_reliable_ServerEventCallback)
type Net_Event036Up_reliable_ServerApi = typeof(Types.Net_Event036Up_reliable_ServerApi)
type Net_Event036Up_reliable_ServerEventCallback = typeof(Types.Net_Event036Up_reliable_ServerEventCallback)
type Net_Event037Down_reliable_ServerApi = typeof(Types.Net_Event037Down_reliable_ServerApi)
type Net_Event037Down_reliable_ServerEventCallback = typeof(Types.Net_Event037Down_reliable_ServerEventCallback)
type Net_Event037Up_reliable_ServerApi = typeof(Types.Net_Event037Up_reliable_ServerApi)
type Net_Event037Up_reliable_ServerEventCallback = typeof(Types.Net_Event037Up_reliable_ServerEventCallback)
type Net_Event038Down_reliable_ServerApi = typeof(Types.Net_Event038Down_reliable_ServerApi)
type Net_Event038Down_reliable_ServerEventCallback = typeof(Types.Net_Event038Down_reliable_ServerEventCallback)
type Net_Event038Up_reliable_ServerApi = typeof(Types.Net_Event038Up_reliable_ServerApi)
type Net_Event038Up_reliable_ServerEventCallback = typeof(Types.Net_Event038Up_reliable_ServerEventCallback)
type Net_Event039Down_reliable_ServerApi = typeof(Types.Net_Event039Down_reliable_ServerApi)
type Net_Event039Down_reliable_ServerEventCallback = typeof(Types.Net_Event039Down_reliable_ServerEventCallback)
type Net_Event039Up_reliable_ServerApi = typeof(Types.Net_Event039Up_reliable_ServerApi)
type Net_Event039Up_reliable_ServerEventCallback = typeof(Types.Net_Event039Up_reliable_ServerEventCallback)
type Net_Event040Down_reliable_ServerApi = typeof(Types.Net_Event040Down_reliable_ServerApi)
type Net_Event040Down_reliable_ServerEventCallback = typeof(Types.Net_Event040Down_reliable_ServerEventCallback)
type Net_Event040Up_reliable_ServerApi = typeof(Types.Net_Event040Up_reliable_ServerApi)
type Net_Event040Up_reliable_ServerEventCallback = typeof(Types.Net_Event040Up_reliable_ServerEventCallback)
type Net_Event041Down_reliable_ServerApi = typeof(Types.Net_Event041Down_reliable_ServerApi)
type Net_Event041Down_reliable_ServerEventCallback = typeof(Types.Net_Event041Down_reliable_ServerEventCallback)
type Net_Event041Up_reliable_ServerApi = typeof(Types.Net_Event041Up_reliable_ServerApi)
type Net_Event041Up_reliable_ServerEventCallback = typeof(Types.Net_Event041Up_reliable_ServerEventCallback)
type Net_Event042Down_reliable_ServerApi = typeof(Types.Net_Event042Down_reliable_ServerApi)
type Net_Event042Down_reliable_ServerEventCallback = typeof(Types.Net_Event042Down_reliable_ServerEventCallback)
type Net_Event042Up_reliable_ServerApi = typeof(Types.Net_Event042Up_reliable_ServerApi)
type Net_Event042Up_reliable_ServerEventCallback = typeof(Types.Net_Event042Up_reliable_ServerEventCallback)
type Net_Event043Down_reliable_ServerApi = typeof(Types.Net_Event043Down_reliable_ServerApi)
type Net_Event043Down_reliable_ServerEventCallback = typeof(Types.Net_Event043Down_reliable_ServerEventCallback)
type Net_Event043Up_reliable_ServerApi = typeof(Types.Net_Event043Up_reliable_ServerApi)
type Net_Event043Up_reliable_ServerEventCallback = typeof(Types.Net_Event043Up_reliable_ServerEventCallback)
type Net_Event044Down_reliable_ServerApi = typeof(Types.Net_Event044Down_reliable_ServerApi)
type Net_Event044Down_reliable_ServerEventCallback = typeof(Types.Net_Event044Down_reliable_ServerEventCallback)
type Net_Event044Up_reliable_ServerApi = typeof(Types.Net_Event044Up_reliable_ServerApi)
type Net_Event044Up_reliable_ServerEventCallback = typeof(Types.Net_Event044Up_reliable_ServerEventCallback)
type Net_Event045Down_reliable_ServerApi = typeof(Types.Net_Event045Down_reliable_ServerApi)
type Net_Event045Down_reliable_ServerEventCallback = typeof(Types.Net_Event045Down_reliable_ServerEventCallback)
type Net_Event045Up_reliable_ServerApi = typeof(Types.Net_Event045Up_reliable_ServerApi)
type Net_Event045Up_reliable_ServerEventCallback = typeof(Types.Net_Event045Up_reliable_ServerEventCallback)
type Net_Event046Down_reliable_ServerApi = typeof(Types.Net_Event046Down_reliable_ServerApi)
type Net_Event046Down_reliable_ServerEventCallback = typeof(Types.Net_Event046Down_reliable_ServerEventCallback)
type Net_Event046Up_reliable_ServerApi = typeof(Types.Net_Event046Up_reliable_ServerApi)
type Net_Event046Up_reliable_ServerEventCallback = typeof(Types.Net_Event046Up_reliable_ServerEventCallback)
type Net_Event047Down_reliable_ServerApi = typeof(Types.Net_Event047Down_reliable_ServerApi)
type Net_Event047Down_reliable_ServerEventCallback = typeof(Types.Net_Event047Down_reliable_ServerEventCallback)
type Net_Event047Up_reliable_ServerApi = typeof(Types.Net_Event047Up_reliable_ServerApi)
type Net_Event047Up_reliable_ServerEventCallback = typeof(Types.Net_Event047Up_reliable_ServerEventCallback)
type Net_Event048Down_reliable_ServerApi = typeof(Types.Net_Event048Down_reliable_ServerApi)
type Net_Event048Down_reliable_ServerEventCallback = typeof(Types.Net_Event048Down_reliable_ServerEventCallback)
type Net_Event048Up_reliable_ServerApi = typeof(Types.Net_Event048Up_reliable_ServerApi)
type Net_Event048Up_reliable_ServerEventCallback = typeof(Types.Net_Event048Up_reliable_ServerEventCallback)
type Net_Event049Down_reliable_ServerApi = typeof(Types.Net_Event049Down_reliable_ServerApi)
type Net_Event049Down_reliable_ServerEventCallback = typeof(Types.Net_Event049Down_reliable_ServerEventCallback)
type Net_Event049Up_reliable_ServerApi = typeof(Types.Net_Event049Up_reliable_ServerApi)
type Net_Event049Up_reliable_ServerEventCallback = typeof(Types.Net_Event049Up_reliable_ServerEventCallback)
type Net_Event050Down_reliable_ServerApi = typeof(Types.Net_Event050Down_reliable_ServerApi)
type Net_Event050Down_reliable_ServerEventCallback = typeof(Types.Net_Event050Down_reliable_ServerEventCallback)
type Net_Event050Up_reliable_ServerApi = typeof(Types.Net_Event050Up_reliable_ServerApi)
type Net_Event050Up_reliable_ServerEventCallback = typeof(Types.Net_Event050Up_reliable_ServerEventCallback)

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

local Reliable = FindOrCreateRemote("RemoteEvent", "BENCH_NETRAY_MANY1_RELIABLE") :: RemoteEvent
local Unreliable = FindOrCreateRemote("UnreliableRemoteEvent", "BENCH_NETRAY_MANY1_UNRELIABLE") :: UnreliableRemoteEvent
local FunctionRemote = FindOrCreateRemote("RemoteFunction", "BENCH_NETRAY_MANY1_FUNCTION") :: RemoteFunction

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
local Net_Event001Down_reliable_1: Net_Event001Down_reliable_ServerApi = {} :: Net_Event001Down_reliable_ServerApi
local MESSAGE_ID_Net_Event001Down_reliable_1 = 1

local function Encode_Net_Event001Down_reliable_1(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event001Down_reliable_1)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event001Down_reliable_1: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event001Down_reliable_1 = 0

function Net_Event001Down_reliable_1.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event001Down_reliable_1] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event001Down_reliable_1)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event001Down_reliable_1
    return true
end

function Net_Event001Down_reliable_1.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event001Down_reliable_1(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event001Down_reliable_1 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event001Down_reliable_1.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event001Down_reliable_1(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event001Down_reliable_1 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event001Down_reliable_1.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event001Down_reliable_1(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event001Down_reliable_1 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[1] = Net_Event001Down_reliable_1
end
do
local Net_Event001Up_reliable_2: Net_Event001Up_reliable_ServerApi = {} :: Net_Event001Up_reliable_ServerApi
local MESSAGE_ID_Net_Event001Up_reliable_2 = 2

local function Decode_Net_Event001Up_reliable_2(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event001Up_reliable_2: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event001Up_reliable_2 = 0

function Net_Event001Up_reliable_2.On(callback: Net_Event001Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event001Up_reliable_2 += 1
    local token = HandlerToken_Net_Event001Up_reliable_2
    Handler_Net_Event001Up_reliable_2 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event001Up_reliable_2 == token then
            HandlerToken_Net_Event001Up_reliable_2 += 1
            Handler_Net_Event001Up_reliable_2 = nil
        end
    end)
end

RELIABLE_DISPATCH[2] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event001Up_reliable_2(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event001Up_reliable_2
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[2] = Net_Event001Up_reliable_2
end
do
local Net_Event002Down_reliable_3: Net_Event002Down_reliable_ServerApi = {} :: Net_Event002Down_reliable_ServerApi
local MESSAGE_ID_Net_Event002Down_reliable_3 = 3

local function Encode_Net_Event002Down_reliable_3(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event002Down_reliable_3)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event002Down_reliable_3: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event002Down_reliable_3 = 0

function Net_Event002Down_reliable_3.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event002Down_reliable_3] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event002Down_reliable_3)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event002Down_reliable_3
    return true
end

function Net_Event002Down_reliable_3.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event002Down_reliable_3(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event002Down_reliable_3 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event002Down_reliable_3.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event002Down_reliable_3(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event002Down_reliable_3 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event002Down_reliable_3.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event002Down_reliable_3(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event002Down_reliable_3 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[3] = Net_Event002Down_reliable_3
end
do
local Net_Event002Up_reliable_4: Net_Event002Up_reliable_ServerApi = {} :: Net_Event002Up_reliable_ServerApi
local MESSAGE_ID_Net_Event002Up_reliable_4 = 4

local function Decode_Net_Event002Up_reliable_4(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event002Up_reliable_4: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event002Up_reliable_4 = 0

function Net_Event002Up_reliable_4.On(callback: Net_Event002Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event002Up_reliable_4 += 1
    local token = HandlerToken_Net_Event002Up_reliable_4
    Handler_Net_Event002Up_reliable_4 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event002Up_reliable_4 == token then
            HandlerToken_Net_Event002Up_reliable_4 += 1
            Handler_Net_Event002Up_reliable_4 = nil
        end
    end)
end

RELIABLE_DISPATCH[4] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event002Up_reliable_4(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event002Up_reliable_4
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[4] = Net_Event002Up_reliable_4
end
do
local Net_Event003Down_reliable_5: Net_Event003Down_reliable_ServerApi = {} :: Net_Event003Down_reliable_ServerApi
local MESSAGE_ID_Net_Event003Down_reliable_5 = 5

local function Encode_Net_Event003Down_reliable_5(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event003Down_reliable_5)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event003Down_reliable_5: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event003Down_reliable_5 = 0

function Net_Event003Down_reliable_5.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event003Down_reliable_5] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event003Down_reliable_5)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event003Down_reliable_5
    return true
end

function Net_Event003Down_reliable_5.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event003Down_reliable_5(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event003Down_reliable_5 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event003Down_reliable_5.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event003Down_reliable_5(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event003Down_reliable_5 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event003Down_reliable_5.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event003Down_reliable_5(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event003Down_reliable_5 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[5] = Net_Event003Down_reliable_5
end
do
local Net_Event003Up_reliable_6: Net_Event003Up_reliable_ServerApi = {} :: Net_Event003Up_reliable_ServerApi
local MESSAGE_ID_Net_Event003Up_reliable_6 = 6

local function Decode_Net_Event003Up_reliable_6(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event003Up_reliable_6: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event003Up_reliable_6 = 0

function Net_Event003Up_reliable_6.On(callback: Net_Event003Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event003Up_reliable_6 += 1
    local token = HandlerToken_Net_Event003Up_reliable_6
    Handler_Net_Event003Up_reliable_6 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event003Up_reliable_6 == token then
            HandlerToken_Net_Event003Up_reliable_6 += 1
            Handler_Net_Event003Up_reliable_6 = nil
        end
    end)
end

RELIABLE_DISPATCH[6] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event003Up_reliable_6(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event003Up_reliable_6
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[6] = Net_Event003Up_reliable_6
end
do
local Net_Event004Down_reliable_7: Net_Event004Down_reliable_ServerApi = {} :: Net_Event004Down_reliable_ServerApi
local MESSAGE_ID_Net_Event004Down_reliable_7 = 7

local function Encode_Net_Event004Down_reliable_7(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event004Down_reliable_7)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event004Down_reliable_7: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event004Down_reliable_7 = 0

function Net_Event004Down_reliable_7.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event004Down_reliable_7] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event004Down_reliable_7)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event004Down_reliable_7
    return true
end

function Net_Event004Down_reliable_7.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event004Down_reliable_7(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event004Down_reliable_7 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event004Down_reliable_7.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event004Down_reliable_7(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event004Down_reliable_7 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event004Down_reliable_7.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event004Down_reliable_7(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event004Down_reliable_7 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[7] = Net_Event004Down_reliable_7
end
do
local Net_Event004Up_reliable_8: Net_Event004Up_reliable_ServerApi = {} :: Net_Event004Up_reliable_ServerApi
local MESSAGE_ID_Net_Event004Up_reliable_8 = 8

local function Decode_Net_Event004Up_reliable_8(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event004Up_reliable_8: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event004Up_reliable_8 = 0

function Net_Event004Up_reliable_8.On(callback: Net_Event004Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event004Up_reliable_8 += 1
    local token = HandlerToken_Net_Event004Up_reliable_8
    Handler_Net_Event004Up_reliable_8 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event004Up_reliable_8 == token then
            HandlerToken_Net_Event004Up_reliable_8 += 1
            Handler_Net_Event004Up_reliable_8 = nil
        end
    end)
end

RELIABLE_DISPATCH[8] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event004Up_reliable_8(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event004Up_reliable_8
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[8] = Net_Event004Up_reliable_8
end
do
local Net_Event005Down_reliable_9: Net_Event005Down_reliable_ServerApi = {} :: Net_Event005Down_reliable_ServerApi
local MESSAGE_ID_Net_Event005Down_reliable_9 = 9

local function Encode_Net_Event005Down_reliable_9(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event005Down_reliable_9)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event005Down_reliable_9: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event005Down_reliable_9 = 0

function Net_Event005Down_reliable_9.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event005Down_reliable_9] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event005Down_reliable_9)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event005Down_reliable_9
    return true
end

function Net_Event005Down_reliable_9.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event005Down_reliable_9(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event005Down_reliable_9 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event005Down_reliable_9.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event005Down_reliable_9(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event005Down_reliable_9 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event005Down_reliable_9.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event005Down_reliable_9(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event005Down_reliable_9 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[9] = Net_Event005Down_reliable_9
end
do
local Net_Event005Up_reliable_10: Net_Event005Up_reliable_ServerApi = {} :: Net_Event005Up_reliable_ServerApi
local MESSAGE_ID_Net_Event005Up_reliable_10 = 10

local function Decode_Net_Event005Up_reliable_10(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event005Up_reliable_10: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event005Up_reliable_10 = 0

function Net_Event005Up_reliable_10.On(callback: Net_Event005Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event005Up_reliable_10 += 1
    local token = HandlerToken_Net_Event005Up_reliable_10
    Handler_Net_Event005Up_reliable_10 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event005Up_reliable_10 == token then
            HandlerToken_Net_Event005Up_reliable_10 += 1
            Handler_Net_Event005Up_reliable_10 = nil
        end
    end)
end

RELIABLE_DISPATCH[10] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event005Up_reliable_10(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event005Up_reliable_10
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[10] = Net_Event005Up_reliable_10
end
do
local Net_Event006Down_reliable_11: Net_Event006Down_reliable_ServerApi = {} :: Net_Event006Down_reliable_ServerApi
local MESSAGE_ID_Net_Event006Down_reliable_11 = 11

local function Encode_Net_Event006Down_reliable_11(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event006Down_reliable_11)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event006Down_reliable_11: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event006Down_reliable_11 = 0

function Net_Event006Down_reliable_11.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event006Down_reliable_11] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event006Down_reliable_11)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event006Down_reliable_11
    return true
end

function Net_Event006Down_reliable_11.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event006Down_reliable_11(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event006Down_reliable_11 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event006Down_reliable_11.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event006Down_reliable_11(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event006Down_reliable_11 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event006Down_reliable_11.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event006Down_reliable_11(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event006Down_reliable_11 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[11] = Net_Event006Down_reliable_11
end
do
local Net_Event006Up_reliable_12: Net_Event006Up_reliable_ServerApi = {} :: Net_Event006Up_reliable_ServerApi
local MESSAGE_ID_Net_Event006Up_reliable_12 = 12

local function Decode_Net_Event006Up_reliable_12(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event006Up_reliable_12: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event006Up_reliable_12 = 0

function Net_Event006Up_reliable_12.On(callback: Net_Event006Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event006Up_reliable_12 += 1
    local token = HandlerToken_Net_Event006Up_reliable_12
    Handler_Net_Event006Up_reliable_12 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event006Up_reliable_12 == token then
            HandlerToken_Net_Event006Up_reliable_12 += 1
            Handler_Net_Event006Up_reliable_12 = nil
        end
    end)
end

RELIABLE_DISPATCH[12] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event006Up_reliable_12(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event006Up_reliable_12
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[12] = Net_Event006Up_reliable_12
end
do
local Net_Event007Down_reliable_13: Net_Event007Down_reliable_ServerApi = {} :: Net_Event007Down_reliable_ServerApi
local MESSAGE_ID_Net_Event007Down_reliable_13 = 13

local function Encode_Net_Event007Down_reliable_13(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event007Down_reliable_13)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event007Down_reliable_13: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event007Down_reliable_13 = 0

function Net_Event007Down_reliable_13.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event007Down_reliable_13] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event007Down_reliable_13)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event007Down_reliable_13
    return true
end

function Net_Event007Down_reliable_13.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event007Down_reliable_13(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event007Down_reliable_13 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event007Down_reliable_13.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event007Down_reliable_13(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event007Down_reliable_13 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event007Down_reliable_13.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event007Down_reliable_13(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event007Down_reliable_13 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[13] = Net_Event007Down_reliable_13
end
do
local Net_Event007Up_reliable_14: Net_Event007Up_reliable_ServerApi = {} :: Net_Event007Up_reliable_ServerApi
local MESSAGE_ID_Net_Event007Up_reliable_14 = 14

local function Decode_Net_Event007Up_reliable_14(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event007Up_reliable_14: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event007Up_reliable_14 = 0

function Net_Event007Up_reliable_14.On(callback: Net_Event007Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event007Up_reliable_14 += 1
    local token = HandlerToken_Net_Event007Up_reliable_14
    Handler_Net_Event007Up_reliable_14 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event007Up_reliable_14 == token then
            HandlerToken_Net_Event007Up_reliable_14 += 1
            Handler_Net_Event007Up_reliable_14 = nil
        end
    end)
end

RELIABLE_DISPATCH[14] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event007Up_reliable_14(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event007Up_reliable_14
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[14] = Net_Event007Up_reliable_14
end
do
local Net_Event008Down_reliable_15: Net_Event008Down_reliable_ServerApi = {} :: Net_Event008Down_reliable_ServerApi
local MESSAGE_ID_Net_Event008Down_reliable_15 = 15

local function Encode_Net_Event008Down_reliable_15(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event008Down_reliable_15)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event008Down_reliable_15: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event008Down_reliable_15 = 0

function Net_Event008Down_reliable_15.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event008Down_reliable_15] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event008Down_reliable_15)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event008Down_reliable_15
    return true
end

function Net_Event008Down_reliable_15.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event008Down_reliable_15(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event008Down_reliable_15 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event008Down_reliable_15.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event008Down_reliable_15(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event008Down_reliable_15 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event008Down_reliable_15.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event008Down_reliable_15(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event008Down_reliable_15 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[15] = Net_Event008Down_reliable_15
end
do
local Net_Event008Up_reliable_16: Net_Event008Up_reliable_ServerApi = {} :: Net_Event008Up_reliable_ServerApi
local MESSAGE_ID_Net_Event008Up_reliable_16 = 16

local function Decode_Net_Event008Up_reliable_16(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event008Up_reliable_16: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event008Up_reliable_16 = 0

function Net_Event008Up_reliable_16.On(callback: Net_Event008Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event008Up_reliable_16 += 1
    local token = HandlerToken_Net_Event008Up_reliable_16
    Handler_Net_Event008Up_reliable_16 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event008Up_reliable_16 == token then
            HandlerToken_Net_Event008Up_reliable_16 += 1
            Handler_Net_Event008Up_reliable_16 = nil
        end
    end)
end

RELIABLE_DISPATCH[16] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event008Up_reliable_16(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event008Up_reliable_16
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[16] = Net_Event008Up_reliable_16
end
do
local Net_Event009Down_reliable_17: Net_Event009Down_reliable_ServerApi = {} :: Net_Event009Down_reliable_ServerApi
local MESSAGE_ID_Net_Event009Down_reliable_17 = 17

local function Encode_Net_Event009Down_reliable_17(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event009Down_reliable_17)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event009Down_reliable_17: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event009Down_reliable_17 = 0

function Net_Event009Down_reliable_17.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event009Down_reliable_17] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event009Down_reliable_17)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event009Down_reliable_17
    return true
end

function Net_Event009Down_reliable_17.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event009Down_reliable_17(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event009Down_reliable_17 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event009Down_reliable_17.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event009Down_reliable_17(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event009Down_reliable_17 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event009Down_reliable_17.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event009Down_reliable_17(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event009Down_reliable_17 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[17] = Net_Event009Down_reliable_17
end
do
local Net_Event009Up_reliable_18: Net_Event009Up_reliable_ServerApi = {} :: Net_Event009Up_reliable_ServerApi
local MESSAGE_ID_Net_Event009Up_reliable_18 = 18

local function Decode_Net_Event009Up_reliable_18(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event009Up_reliable_18: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event009Up_reliable_18 = 0

function Net_Event009Up_reliable_18.On(callback: Net_Event009Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event009Up_reliable_18 += 1
    local token = HandlerToken_Net_Event009Up_reliable_18
    Handler_Net_Event009Up_reliable_18 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event009Up_reliable_18 == token then
            HandlerToken_Net_Event009Up_reliable_18 += 1
            Handler_Net_Event009Up_reliable_18 = nil
        end
    end)
end

RELIABLE_DISPATCH[18] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event009Up_reliable_18(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event009Up_reliable_18
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[18] = Net_Event009Up_reliable_18
end
do
local Net_Event010Down_reliable_19: Net_Event010Down_reliable_ServerApi = {} :: Net_Event010Down_reliable_ServerApi
local MESSAGE_ID_Net_Event010Down_reliable_19 = 19

local function Encode_Net_Event010Down_reliable_19(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event010Down_reliable_19)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event010Down_reliable_19: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event010Down_reliable_19 = 0

function Net_Event010Down_reliable_19.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event010Down_reliable_19] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event010Down_reliable_19)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event010Down_reliable_19
    return true
end

function Net_Event010Down_reliable_19.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event010Down_reliable_19(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event010Down_reliable_19 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event010Down_reliable_19.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event010Down_reliable_19(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event010Down_reliable_19 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event010Down_reliable_19.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event010Down_reliable_19(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event010Down_reliable_19 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[19] = Net_Event010Down_reliable_19
end
do
local Net_Event010Up_reliable_20: Net_Event010Up_reliable_ServerApi = {} :: Net_Event010Up_reliable_ServerApi
local MESSAGE_ID_Net_Event010Up_reliable_20 = 20

local function Decode_Net_Event010Up_reliable_20(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event010Up_reliable_20: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event010Up_reliable_20 = 0

function Net_Event010Up_reliable_20.On(callback: Net_Event010Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event010Up_reliable_20 += 1
    local token = HandlerToken_Net_Event010Up_reliable_20
    Handler_Net_Event010Up_reliable_20 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event010Up_reliable_20 == token then
            HandlerToken_Net_Event010Up_reliable_20 += 1
            Handler_Net_Event010Up_reliable_20 = nil
        end
    end)
end

RELIABLE_DISPATCH[20] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event010Up_reliable_20(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event010Up_reliable_20
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[20] = Net_Event010Up_reliable_20
end
do
local Net_Event011Down_reliable_21: Net_Event011Down_reliable_ServerApi = {} :: Net_Event011Down_reliable_ServerApi
local MESSAGE_ID_Net_Event011Down_reliable_21 = 21

local function Encode_Net_Event011Down_reliable_21(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event011Down_reliable_21)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event011Down_reliable_21: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event011Down_reliable_21 = 0

function Net_Event011Down_reliable_21.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event011Down_reliable_21] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event011Down_reliable_21)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event011Down_reliable_21
    return true
end

function Net_Event011Down_reliable_21.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event011Down_reliable_21(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event011Down_reliable_21 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event011Down_reliable_21.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event011Down_reliable_21(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event011Down_reliable_21 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event011Down_reliable_21.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event011Down_reliable_21(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event011Down_reliable_21 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[21] = Net_Event011Down_reliable_21
end
do
local Net_Event011Up_reliable_22: Net_Event011Up_reliable_ServerApi = {} :: Net_Event011Up_reliable_ServerApi
local MESSAGE_ID_Net_Event011Up_reliable_22 = 22

local function Decode_Net_Event011Up_reliable_22(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event011Up_reliable_22: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event011Up_reliable_22 = 0

function Net_Event011Up_reliable_22.On(callback: Net_Event011Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event011Up_reliable_22 += 1
    local token = HandlerToken_Net_Event011Up_reliable_22
    Handler_Net_Event011Up_reliable_22 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event011Up_reliable_22 == token then
            HandlerToken_Net_Event011Up_reliable_22 += 1
            Handler_Net_Event011Up_reliable_22 = nil
        end
    end)
end

RELIABLE_DISPATCH[22] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event011Up_reliable_22(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event011Up_reliable_22
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[22] = Net_Event011Up_reliable_22
end
do
local Net_Event012Down_reliable_23: Net_Event012Down_reliable_ServerApi = {} :: Net_Event012Down_reliable_ServerApi
local MESSAGE_ID_Net_Event012Down_reliable_23 = 23

local function Encode_Net_Event012Down_reliable_23(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event012Down_reliable_23)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event012Down_reliable_23: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event012Down_reliable_23 = 0

function Net_Event012Down_reliable_23.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event012Down_reliable_23] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event012Down_reliable_23)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event012Down_reliable_23
    return true
end

function Net_Event012Down_reliable_23.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event012Down_reliable_23(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event012Down_reliable_23 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event012Down_reliable_23.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event012Down_reliable_23(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event012Down_reliable_23 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event012Down_reliable_23.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event012Down_reliable_23(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event012Down_reliable_23 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[23] = Net_Event012Down_reliable_23
end
do
local Net_Event012Up_reliable_24: Net_Event012Up_reliable_ServerApi = {} :: Net_Event012Up_reliable_ServerApi
local MESSAGE_ID_Net_Event012Up_reliable_24 = 24

local function Decode_Net_Event012Up_reliable_24(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event012Up_reliable_24: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event012Up_reliable_24 = 0

function Net_Event012Up_reliable_24.On(callback: Net_Event012Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event012Up_reliable_24 += 1
    local token = HandlerToken_Net_Event012Up_reliable_24
    Handler_Net_Event012Up_reliable_24 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event012Up_reliable_24 == token then
            HandlerToken_Net_Event012Up_reliable_24 += 1
            Handler_Net_Event012Up_reliable_24 = nil
        end
    end)
end

RELIABLE_DISPATCH[24] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event012Up_reliable_24(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event012Up_reliable_24
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[24] = Net_Event012Up_reliable_24
end
do
local Net_Event013Down_reliable_25: Net_Event013Down_reliable_ServerApi = {} :: Net_Event013Down_reliable_ServerApi
local MESSAGE_ID_Net_Event013Down_reliable_25 = 25

local function Encode_Net_Event013Down_reliable_25(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event013Down_reliable_25)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event013Down_reliable_25: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event013Down_reliable_25 = 0

function Net_Event013Down_reliable_25.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event013Down_reliable_25] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event013Down_reliable_25)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event013Down_reliable_25
    return true
end

function Net_Event013Down_reliable_25.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event013Down_reliable_25(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event013Down_reliable_25 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event013Down_reliable_25.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event013Down_reliable_25(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event013Down_reliable_25 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event013Down_reliable_25.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event013Down_reliable_25(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event013Down_reliable_25 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[25] = Net_Event013Down_reliable_25
end
do
local Net_Event013Up_reliable_26: Net_Event013Up_reliable_ServerApi = {} :: Net_Event013Up_reliable_ServerApi
local MESSAGE_ID_Net_Event013Up_reliable_26 = 26

local function Decode_Net_Event013Up_reliable_26(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event013Up_reliable_26: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event013Up_reliable_26 = 0

function Net_Event013Up_reliable_26.On(callback: Net_Event013Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event013Up_reliable_26 += 1
    local token = HandlerToken_Net_Event013Up_reliable_26
    Handler_Net_Event013Up_reliable_26 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event013Up_reliable_26 == token then
            HandlerToken_Net_Event013Up_reliable_26 += 1
            Handler_Net_Event013Up_reliable_26 = nil
        end
    end)
end

RELIABLE_DISPATCH[26] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event013Up_reliable_26(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event013Up_reliable_26
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[26] = Net_Event013Up_reliable_26
end
do
local Net_Event014Down_reliable_27: Net_Event014Down_reliable_ServerApi = {} :: Net_Event014Down_reliable_ServerApi
local MESSAGE_ID_Net_Event014Down_reliable_27 = 27

local function Encode_Net_Event014Down_reliable_27(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event014Down_reliable_27)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event014Down_reliable_27: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event014Down_reliable_27 = 0

function Net_Event014Down_reliable_27.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event014Down_reliable_27] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event014Down_reliable_27)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event014Down_reliable_27
    return true
end

function Net_Event014Down_reliable_27.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event014Down_reliable_27(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event014Down_reliable_27 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event014Down_reliable_27.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event014Down_reliable_27(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event014Down_reliable_27 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event014Down_reliable_27.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event014Down_reliable_27(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event014Down_reliable_27 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[27] = Net_Event014Down_reliable_27
end
do
local Net_Event014Up_reliable_28: Net_Event014Up_reliable_ServerApi = {} :: Net_Event014Up_reliable_ServerApi
local MESSAGE_ID_Net_Event014Up_reliable_28 = 28

local function Decode_Net_Event014Up_reliable_28(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event014Up_reliable_28: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event014Up_reliable_28 = 0

function Net_Event014Up_reliable_28.On(callback: Net_Event014Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event014Up_reliable_28 += 1
    local token = HandlerToken_Net_Event014Up_reliable_28
    Handler_Net_Event014Up_reliable_28 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event014Up_reliable_28 == token then
            HandlerToken_Net_Event014Up_reliable_28 += 1
            Handler_Net_Event014Up_reliable_28 = nil
        end
    end)
end

RELIABLE_DISPATCH[28] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event014Up_reliable_28(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event014Up_reliable_28
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[28] = Net_Event014Up_reliable_28
end
do
local Net_Event015Down_reliable_29: Net_Event015Down_reliable_ServerApi = {} :: Net_Event015Down_reliable_ServerApi
local MESSAGE_ID_Net_Event015Down_reliable_29 = 29

local function Encode_Net_Event015Down_reliable_29(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event015Down_reliable_29)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event015Down_reliable_29: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event015Down_reliable_29 = 0

function Net_Event015Down_reliable_29.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event015Down_reliable_29] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event015Down_reliable_29)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event015Down_reliable_29
    return true
end

function Net_Event015Down_reliable_29.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event015Down_reliable_29(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event015Down_reliable_29 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event015Down_reliable_29.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event015Down_reliable_29(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event015Down_reliable_29 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event015Down_reliable_29.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event015Down_reliable_29(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event015Down_reliable_29 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[29] = Net_Event015Down_reliable_29
end
do
local Net_Event015Up_reliable_30: Net_Event015Up_reliable_ServerApi = {} :: Net_Event015Up_reliable_ServerApi
local MESSAGE_ID_Net_Event015Up_reliable_30 = 30

local function Decode_Net_Event015Up_reliable_30(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event015Up_reliable_30: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event015Up_reliable_30 = 0

function Net_Event015Up_reliable_30.On(callback: Net_Event015Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event015Up_reliable_30 += 1
    local token = HandlerToken_Net_Event015Up_reliable_30
    Handler_Net_Event015Up_reliable_30 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event015Up_reliable_30 == token then
            HandlerToken_Net_Event015Up_reliable_30 += 1
            Handler_Net_Event015Up_reliable_30 = nil
        end
    end)
end

RELIABLE_DISPATCH[30] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event015Up_reliable_30(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event015Up_reliable_30
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[30] = Net_Event015Up_reliable_30
end
do
local Net_Event016Down_reliable_31: Net_Event016Down_reliable_ServerApi = {} :: Net_Event016Down_reliable_ServerApi
local MESSAGE_ID_Net_Event016Down_reliable_31 = 31

local function Encode_Net_Event016Down_reliable_31(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event016Down_reliable_31)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event016Down_reliable_31: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event016Down_reliable_31 = 0

function Net_Event016Down_reliable_31.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event016Down_reliable_31] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event016Down_reliable_31)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event016Down_reliable_31
    return true
end

function Net_Event016Down_reliable_31.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event016Down_reliable_31(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event016Down_reliable_31 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event016Down_reliable_31.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event016Down_reliable_31(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event016Down_reliable_31 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event016Down_reliable_31.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event016Down_reliable_31(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event016Down_reliable_31 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[31] = Net_Event016Down_reliable_31
end
do
local Net_Event016Up_reliable_32: Net_Event016Up_reliable_ServerApi = {} :: Net_Event016Up_reliable_ServerApi
local MESSAGE_ID_Net_Event016Up_reliable_32 = 32

local function Decode_Net_Event016Up_reliable_32(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event016Up_reliable_32: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event016Up_reliable_32 = 0

function Net_Event016Up_reliable_32.On(callback: Net_Event016Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event016Up_reliable_32 += 1
    local token = HandlerToken_Net_Event016Up_reliable_32
    Handler_Net_Event016Up_reliable_32 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event016Up_reliable_32 == token then
            HandlerToken_Net_Event016Up_reliable_32 += 1
            Handler_Net_Event016Up_reliable_32 = nil
        end
    end)
end

RELIABLE_DISPATCH[32] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event016Up_reliable_32(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event016Up_reliable_32
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[32] = Net_Event016Up_reliable_32
end
do
local Net_Event017Down_reliable_33: Net_Event017Down_reliable_ServerApi = {} :: Net_Event017Down_reliable_ServerApi
local MESSAGE_ID_Net_Event017Down_reliable_33 = 33

local function Encode_Net_Event017Down_reliable_33(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event017Down_reliable_33)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event017Down_reliable_33: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event017Down_reliable_33 = 0

function Net_Event017Down_reliable_33.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event017Down_reliable_33] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event017Down_reliable_33)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event017Down_reliable_33
    return true
end

function Net_Event017Down_reliable_33.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event017Down_reliable_33(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event017Down_reliable_33 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event017Down_reliable_33.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event017Down_reliable_33(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event017Down_reliable_33 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event017Down_reliable_33.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event017Down_reliable_33(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event017Down_reliable_33 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[33] = Net_Event017Down_reliable_33
end
do
local Net_Event017Up_reliable_34: Net_Event017Up_reliable_ServerApi = {} :: Net_Event017Up_reliable_ServerApi
local MESSAGE_ID_Net_Event017Up_reliable_34 = 34

local function Decode_Net_Event017Up_reliable_34(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event017Up_reliable_34: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event017Up_reliable_34 = 0

function Net_Event017Up_reliable_34.On(callback: Net_Event017Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event017Up_reliable_34 += 1
    local token = HandlerToken_Net_Event017Up_reliable_34
    Handler_Net_Event017Up_reliable_34 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event017Up_reliable_34 == token then
            HandlerToken_Net_Event017Up_reliable_34 += 1
            Handler_Net_Event017Up_reliable_34 = nil
        end
    end)
end

RELIABLE_DISPATCH[34] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event017Up_reliable_34(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event017Up_reliable_34
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[34] = Net_Event017Up_reliable_34
end
do
local Net_Event018Down_reliable_35: Net_Event018Down_reliable_ServerApi = {} :: Net_Event018Down_reliable_ServerApi
local MESSAGE_ID_Net_Event018Down_reliable_35 = 35

local function Encode_Net_Event018Down_reliable_35(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event018Down_reliable_35)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event018Down_reliable_35: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event018Down_reliable_35 = 0

function Net_Event018Down_reliable_35.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event018Down_reliable_35] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event018Down_reliable_35)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event018Down_reliable_35
    return true
end

function Net_Event018Down_reliable_35.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event018Down_reliable_35(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event018Down_reliable_35 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event018Down_reliable_35.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event018Down_reliable_35(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event018Down_reliable_35 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event018Down_reliable_35.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event018Down_reliable_35(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event018Down_reliable_35 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[35] = Net_Event018Down_reliable_35
end
do
local Net_Event018Up_reliable_36: Net_Event018Up_reliable_ServerApi = {} :: Net_Event018Up_reliable_ServerApi
local MESSAGE_ID_Net_Event018Up_reliable_36 = 36

local function Decode_Net_Event018Up_reliable_36(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event018Up_reliable_36: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event018Up_reliable_36 = 0

function Net_Event018Up_reliable_36.On(callback: Net_Event018Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event018Up_reliable_36 += 1
    local token = HandlerToken_Net_Event018Up_reliable_36
    Handler_Net_Event018Up_reliable_36 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event018Up_reliable_36 == token then
            HandlerToken_Net_Event018Up_reliable_36 += 1
            Handler_Net_Event018Up_reliable_36 = nil
        end
    end)
end

RELIABLE_DISPATCH[36] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event018Up_reliable_36(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event018Up_reliable_36
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[36] = Net_Event018Up_reliable_36
end
do
local Net_Event019Down_reliable_37: Net_Event019Down_reliable_ServerApi = {} :: Net_Event019Down_reliable_ServerApi
local MESSAGE_ID_Net_Event019Down_reliable_37 = 37

local function Encode_Net_Event019Down_reliable_37(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event019Down_reliable_37)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event019Down_reliable_37: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event019Down_reliable_37 = 0

function Net_Event019Down_reliable_37.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event019Down_reliable_37] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event019Down_reliable_37)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event019Down_reliable_37
    return true
end

function Net_Event019Down_reliable_37.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event019Down_reliable_37(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event019Down_reliable_37 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event019Down_reliable_37.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event019Down_reliable_37(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event019Down_reliable_37 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event019Down_reliable_37.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event019Down_reliable_37(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event019Down_reliable_37 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[37] = Net_Event019Down_reliable_37
end
do
local Net_Event019Up_reliable_38: Net_Event019Up_reliable_ServerApi = {} :: Net_Event019Up_reliable_ServerApi
local MESSAGE_ID_Net_Event019Up_reliable_38 = 38

local function Decode_Net_Event019Up_reliable_38(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event019Up_reliable_38: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event019Up_reliable_38 = 0

function Net_Event019Up_reliable_38.On(callback: Net_Event019Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event019Up_reliable_38 += 1
    local token = HandlerToken_Net_Event019Up_reliable_38
    Handler_Net_Event019Up_reliable_38 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event019Up_reliable_38 == token then
            HandlerToken_Net_Event019Up_reliable_38 += 1
            Handler_Net_Event019Up_reliable_38 = nil
        end
    end)
end

RELIABLE_DISPATCH[38] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event019Up_reliable_38(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event019Up_reliable_38
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[38] = Net_Event019Up_reliable_38
end
do
local Net_Event020Down_reliable_39: Net_Event020Down_reliable_ServerApi = {} :: Net_Event020Down_reliable_ServerApi
local MESSAGE_ID_Net_Event020Down_reliable_39 = 39

local function Encode_Net_Event020Down_reliable_39(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event020Down_reliable_39)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event020Down_reliable_39: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event020Down_reliable_39 = 0

function Net_Event020Down_reliable_39.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event020Down_reliable_39] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event020Down_reliable_39)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event020Down_reliable_39
    return true
end

function Net_Event020Down_reliable_39.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event020Down_reliable_39(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event020Down_reliable_39 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event020Down_reliable_39.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event020Down_reliable_39(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event020Down_reliable_39 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event020Down_reliable_39.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event020Down_reliable_39(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event020Down_reliable_39 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[39] = Net_Event020Down_reliable_39
end
do
local Net_Event020Up_reliable_40: Net_Event020Up_reliable_ServerApi = {} :: Net_Event020Up_reliable_ServerApi
local MESSAGE_ID_Net_Event020Up_reliable_40 = 40

local function Decode_Net_Event020Up_reliable_40(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event020Up_reliable_40: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event020Up_reliable_40 = 0

function Net_Event020Up_reliable_40.On(callback: Net_Event020Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event020Up_reliable_40 += 1
    local token = HandlerToken_Net_Event020Up_reliable_40
    Handler_Net_Event020Up_reliable_40 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event020Up_reliable_40 == token then
            HandlerToken_Net_Event020Up_reliable_40 += 1
            Handler_Net_Event020Up_reliable_40 = nil
        end
    end)
end

RELIABLE_DISPATCH[40] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event020Up_reliable_40(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event020Up_reliable_40
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[40] = Net_Event020Up_reliable_40
end
do
local Net_Event021Down_reliable_41: Net_Event021Down_reliable_ServerApi = {} :: Net_Event021Down_reliable_ServerApi
local MESSAGE_ID_Net_Event021Down_reliable_41 = 41

local function Encode_Net_Event021Down_reliable_41(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event021Down_reliable_41)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event021Down_reliable_41: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event021Down_reliable_41 = 0

function Net_Event021Down_reliable_41.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event021Down_reliable_41] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event021Down_reliable_41)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event021Down_reliable_41
    return true
end

function Net_Event021Down_reliable_41.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event021Down_reliable_41(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event021Down_reliable_41 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event021Down_reliable_41.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event021Down_reliable_41(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event021Down_reliable_41 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event021Down_reliable_41.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event021Down_reliable_41(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event021Down_reliable_41 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[41] = Net_Event021Down_reliable_41
end
do
local Net_Event021Up_reliable_42: Net_Event021Up_reliable_ServerApi = {} :: Net_Event021Up_reliable_ServerApi
local MESSAGE_ID_Net_Event021Up_reliable_42 = 42

local function Decode_Net_Event021Up_reliable_42(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event021Up_reliable_42: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event021Up_reliable_42 = 0

function Net_Event021Up_reliable_42.On(callback: Net_Event021Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event021Up_reliable_42 += 1
    local token = HandlerToken_Net_Event021Up_reliable_42
    Handler_Net_Event021Up_reliable_42 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event021Up_reliable_42 == token then
            HandlerToken_Net_Event021Up_reliable_42 += 1
            Handler_Net_Event021Up_reliable_42 = nil
        end
    end)
end

RELIABLE_DISPATCH[42] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event021Up_reliable_42(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event021Up_reliable_42
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[42] = Net_Event021Up_reliable_42
end
do
local Net_Event022Down_reliable_43: Net_Event022Down_reliable_ServerApi = {} :: Net_Event022Down_reliable_ServerApi
local MESSAGE_ID_Net_Event022Down_reliable_43 = 43

local function Encode_Net_Event022Down_reliable_43(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event022Down_reliable_43)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event022Down_reliable_43: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event022Down_reliable_43 = 0

function Net_Event022Down_reliable_43.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event022Down_reliable_43] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event022Down_reliable_43)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event022Down_reliable_43
    return true
end

function Net_Event022Down_reliable_43.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event022Down_reliable_43(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event022Down_reliable_43 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event022Down_reliable_43.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event022Down_reliable_43(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event022Down_reliable_43 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event022Down_reliable_43.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event022Down_reliable_43(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event022Down_reliable_43 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[43] = Net_Event022Down_reliable_43
end
do
local Net_Event022Up_reliable_44: Net_Event022Up_reliable_ServerApi = {} :: Net_Event022Up_reliable_ServerApi
local MESSAGE_ID_Net_Event022Up_reliable_44 = 44

local function Decode_Net_Event022Up_reliable_44(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event022Up_reliable_44: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event022Up_reliable_44 = 0

function Net_Event022Up_reliable_44.On(callback: Net_Event022Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event022Up_reliable_44 += 1
    local token = HandlerToken_Net_Event022Up_reliable_44
    Handler_Net_Event022Up_reliable_44 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event022Up_reliable_44 == token then
            HandlerToken_Net_Event022Up_reliable_44 += 1
            Handler_Net_Event022Up_reliable_44 = nil
        end
    end)
end

RELIABLE_DISPATCH[44] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event022Up_reliable_44(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event022Up_reliable_44
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[44] = Net_Event022Up_reliable_44
end
do
local Net_Event023Down_reliable_45: Net_Event023Down_reliable_ServerApi = {} :: Net_Event023Down_reliable_ServerApi
local MESSAGE_ID_Net_Event023Down_reliable_45 = 45

local function Encode_Net_Event023Down_reliable_45(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event023Down_reliable_45)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event023Down_reliable_45: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event023Down_reliable_45 = 0

function Net_Event023Down_reliable_45.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event023Down_reliable_45] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event023Down_reliable_45)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event023Down_reliable_45
    return true
end

function Net_Event023Down_reliable_45.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event023Down_reliable_45(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event023Down_reliable_45 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event023Down_reliable_45.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event023Down_reliable_45(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event023Down_reliable_45 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event023Down_reliable_45.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event023Down_reliable_45(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event023Down_reliable_45 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[45] = Net_Event023Down_reliable_45
end
do
local Net_Event023Up_reliable_46: Net_Event023Up_reliable_ServerApi = {} :: Net_Event023Up_reliable_ServerApi
local MESSAGE_ID_Net_Event023Up_reliable_46 = 46

local function Decode_Net_Event023Up_reliable_46(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event023Up_reliable_46: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event023Up_reliable_46 = 0

function Net_Event023Up_reliable_46.On(callback: Net_Event023Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event023Up_reliable_46 += 1
    local token = HandlerToken_Net_Event023Up_reliable_46
    Handler_Net_Event023Up_reliable_46 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event023Up_reliable_46 == token then
            HandlerToken_Net_Event023Up_reliable_46 += 1
            Handler_Net_Event023Up_reliable_46 = nil
        end
    end)
end

RELIABLE_DISPATCH[46] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event023Up_reliable_46(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event023Up_reliable_46
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[46] = Net_Event023Up_reliable_46
end
do
local Net_Event024Down_reliable_47: Net_Event024Down_reliable_ServerApi = {} :: Net_Event024Down_reliable_ServerApi
local MESSAGE_ID_Net_Event024Down_reliable_47 = 47

local function Encode_Net_Event024Down_reliable_47(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event024Down_reliable_47)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event024Down_reliable_47: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event024Down_reliable_47 = 0

function Net_Event024Down_reliable_47.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event024Down_reliable_47] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event024Down_reliable_47)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event024Down_reliable_47
    return true
end

function Net_Event024Down_reliable_47.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event024Down_reliable_47(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event024Down_reliable_47 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event024Down_reliable_47.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event024Down_reliable_47(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event024Down_reliable_47 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event024Down_reliable_47.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event024Down_reliable_47(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event024Down_reliable_47 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[47] = Net_Event024Down_reliable_47
end
do
local Net_Event024Up_reliable_48: Net_Event024Up_reliable_ServerApi = {} :: Net_Event024Up_reliable_ServerApi
local MESSAGE_ID_Net_Event024Up_reliable_48 = 48

local function Decode_Net_Event024Up_reliable_48(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event024Up_reliable_48: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event024Up_reliable_48 = 0

function Net_Event024Up_reliable_48.On(callback: Net_Event024Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event024Up_reliable_48 += 1
    local token = HandlerToken_Net_Event024Up_reliable_48
    Handler_Net_Event024Up_reliable_48 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event024Up_reliable_48 == token then
            HandlerToken_Net_Event024Up_reliable_48 += 1
            Handler_Net_Event024Up_reliable_48 = nil
        end
    end)
end

RELIABLE_DISPATCH[48] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event024Up_reliable_48(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event024Up_reliable_48
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[48] = Net_Event024Up_reliable_48
end
do
local Net_Event025Down_reliable_49: Net_Event025Down_reliable_ServerApi = {} :: Net_Event025Down_reliable_ServerApi
local MESSAGE_ID_Net_Event025Down_reliable_49 = 49

local function Encode_Net_Event025Down_reliable_49(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event025Down_reliable_49)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event025Down_reliable_49: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event025Down_reliable_49 = 0

function Net_Event025Down_reliable_49.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event025Down_reliable_49] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event025Down_reliable_49)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event025Down_reliable_49
    return true
end

function Net_Event025Down_reliable_49.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event025Down_reliable_49(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event025Down_reliable_49 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event025Down_reliable_49.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event025Down_reliable_49(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event025Down_reliable_49 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event025Down_reliable_49.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event025Down_reliable_49(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event025Down_reliable_49 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[49] = Net_Event025Down_reliable_49
end
do
local Net_Event025Up_reliable_50: Net_Event025Up_reliable_ServerApi = {} :: Net_Event025Up_reliable_ServerApi
local MESSAGE_ID_Net_Event025Up_reliable_50 = 50

local function Decode_Net_Event025Up_reliable_50(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event025Up_reliable_50: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event025Up_reliable_50 = 0

function Net_Event025Up_reliable_50.On(callback: Net_Event025Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event025Up_reliable_50 += 1
    local token = HandlerToken_Net_Event025Up_reliable_50
    Handler_Net_Event025Up_reliable_50 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event025Up_reliable_50 == token then
            HandlerToken_Net_Event025Up_reliable_50 += 1
            Handler_Net_Event025Up_reliable_50 = nil
        end
    end)
end

RELIABLE_DISPATCH[50] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event025Up_reliable_50(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event025Up_reliable_50
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[50] = Net_Event025Up_reliable_50
end
do
local Net_Event026Down_reliable_51: Net_Event026Down_reliable_ServerApi = {} :: Net_Event026Down_reliable_ServerApi
local MESSAGE_ID_Net_Event026Down_reliable_51 = 51

local function Encode_Net_Event026Down_reliable_51(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event026Down_reliable_51)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event026Down_reliable_51: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event026Down_reliable_51 = 0

function Net_Event026Down_reliable_51.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event026Down_reliable_51] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event026Down_reliable_51)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event026Down_reliable_51
    return true
end

function Net_Event026Down_reliable_51.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event026Down_reliable_51(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event026Down_reliable_51 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event026Down_reliable_51.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event026Down_reliable_51(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event026Down_reliable_51 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event026Down_reliable_51.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event026Down_reliable_51(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event026Down_reliable_51 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[51] = Net_Event026Down_reliable_51
end
do
local Net_Event026Up_reliable_52: Net_Event026Up_reliable_ServerApi = {} :: Net_Event026Up_reliable_ServerApi
local MESSAGE_ID_Net_Event026Up_reliable_52 = 52

local function Decode_Net_Event026Up_reliable_52(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event026Up_reliable_52: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event026Up_reliable_52 = 0

function Net_Event026Up_reliable_52.On(callback: Net_Event026Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event026Up_reliable_52 += 1
    local token = HandlerToken_Net_Event026Up_reliable_52
    Handler_Net_Event026Up_reliable_52 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event026Up_reliable_52 == token then
            HandlerToken_Net_Event026Up_reliable_52 += 1
            Handler_Net_Event026Up_reliable_52 = nil
        end
    end)
end

RELIABLE_DISPATCH[52] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event026Up_reliable_52(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event026Up_reliable_52
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[52] = Net_Event026Up_reliable_52
end
do
local Net_Event027Down_reliable_53: Net_Event027Down_reliable_ServerApi = {} :: Net_Event027Down_reliable_ServerApi
local MESSAGE_ID_Net_Event027Down_reliable_53 = 53

local function Encode_Net_Event027Down_reliable_53(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event027Down_reliable_53)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event027Down_reliable_53: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event027Down_reliable_53 = 0

function Net_Event027Down_reliable_53.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event027Down_reliable_53] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event027Down_reliable_53)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event027Down_reliable_53
    return true
end

function Net_Event027Down_reliable_53.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event027Down_reliable_53(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event027Down_reliable_53 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event027Down_reliable_53.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event027Down_reliable_53(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event027Down_reliable_53 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event027Down_reliable_53.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event027Down_reliable_53(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event027Down_reliable_53 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[53] = Net_Event027Down_reliable_53
end
do
local Net_Event027Up_reliable_54: Net_Event027Up_reliable_ServerApi = {} :: Net_Event027Up_reliable_ServerApi
local MESSAGE_ID_Net_Event027Up_reliable_54 = 54

local function Decode_Net_Event027Up_reliable_54(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event027Up_reliable_54: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event027Up_reliable_54 = 0

function Net_Event027Up_reliable_54.On(callback: Net_Event027Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event027Up_reliable_54 += 1
    local token = HandlerToken_Net_Event027Up_reliable_54
    Handler_Net_Event027Up_reliable_54 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event027Up_reliable_54 == token then
            HandlerToken_Net_Event027Up_reliable_54 += 1
            Handler_Net_Event027Up_reliable_54 = nil
        end
    end)
end

RELIABLE_DISPATCH[54] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event027Up_reliable_54(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event027Up_reliable_54
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[54] = Net_Event027Up_reliable_54
end
do
local Net_Event028Down_reliable_55: Net_Event028Down_reliable_ServerApi = {} :: Net_Event028Down_reliable_ServerApi
local MESSAGE_ID_Net_Event028Down_reliable_55 = 55

local function Encode_Net_Event028Down_reliable_55(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event028Down_reliable_55)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event028Down_reliable_55: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event028Down_reliable_55 = 0

function Net_Event028Down_reliable_55.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event028Down_reliable_55] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event028Down_reliable_55)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event028Down_reliable_55
    return true
end

function Net_Event028Down_reliable_55.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event028Down_reliable_55(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event028Down_reliable_55 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event028Down_reliable_55.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event028Down_reliable_55(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event028Down_reliable_55 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event028Down_reliable_55.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event028Down_reliable_55(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event028Down_reliable_55 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[55] = Net_Event028Down_reliable_55
end
do
local Net_Event028Up_reliable_56: Net_Event028Up_reliable_ServerApi = {} :: Net_Event028Up_reliable_ServerApi
local MESSAGE_ID_Net_Event028Up_reliable_56 = 56

local function Decode_Net_Event028Up_reliable_56(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event028Up_reliable_56: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event028Up_reliable_56 = 0

function Net_Event028Up_reliable_56.On(callback: Net_Event028Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event028Up_reliable_56 += 1
    local token = HandlerToken_Net_Event028Up_reliable_56
    Handler_Net_Event028Up_reliable_56 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event028Up_reliable_56 == token then
            HandlerToken_Net_Event028Up_reliable_56 += 1
            Handler_Net_Event028Up_reliable_56 = nil
        end
    end)
end

RELIABLE_DISPATCH[56] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event028Up_reliable_56(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event028Up_reliable_56
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[56] = Net_Event028Up_reliable_56
end
do
local Net_Event029Down_reliable_57: Net_Event029Down_reliable_ServerApi = {} :: Net_Event029Down_reliable_ServerApi
local MESSAGE_ID_Net_Event029Down_reliable_57 = 57

local function Encode_Net_Event029Down_reliable_57(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event029Down_reliable_57)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event029Down_reliable_57: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event029Down_reliable_57 = 0

function Net_Event029Down_reliable_57.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event029Down_reliable_57] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event029Down_reliable_57)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event029Down_reliable_57
    return true
end

function Net_Event029Down_reliable_57.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event029Down_reliable_57(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event029Down_reliable_57 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event029Down_reliable_57.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event029Down_reliable_57(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event029Down_reliable_57 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event029Down_reliable_57.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event029Down_reliable_57(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event029Down_reliable_57 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[57] = Net_Event029Down_reliable_57
end
do
local Net_Event029Up_reliable_58: Net_Event029Up_reliable_ServerApi = {} :: Net_Event029Up_reliable_ServerApi
local MESSAGE_ID_Net_Event029Up_reliable_58 = 58

local function Decode_Net_Event029Up_reliable_58(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event029Up_reliable_58: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event029Up_reliable_58 = 0

function Net_Event029Up_reliable_58.On(callback: Net_Event029Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event029Up_reliable_58 += 1
    local token = HandlerToken_Net_Event029Up_reliable_58
    Handler_Net_Event029Up_reliable_58 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event029Up_reliable_58 == token then
            HandlerToken_Net_Event029Up_reliable_58 += 1
            Handler_Net_Event029Up_reliable_58 = nil
        end
    end)
end

RELIABLE_DISPATCH[58] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event029Up_reliable_58(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event029Up_reliable_58
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[58] = Net_Event029Up_reliable_58
end
do
local Net_Event030Down_reliable_59: Net_Event030Down_reliable_ServerApi = {} :: Net_Event030Down_reliable_ServerApi
local MESSAGE_ID_Net_Event030Down_reliable_59 = 59

local function Encode_Net_Event030Down_reliable_59(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event030Down_reliable_59)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event030Down_reliable_59: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event030Down_reliable_59 = 0

function Net_Event030Down_reliable_59.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event030Down_reliable_59] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event030Down_reliable_59)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event030Down_reliable_59
    return true
end

function Net_Event030Down_reliable_59.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event030Down_reliable_59(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event030Down_reliable_59 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event030Down_reliable_59.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event030Down_reliable_59(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event030Down_reliable_59 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event030Down_reliable_59.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event030Down_reliable_59(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event030Down_reliable_59 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[59] = Net_Event030Down_reliable_59
end
do
local Net_Event030Up_reliable_60: Net_Event030Up_reliable_ServerApi = {} :: Net_Event030Up_reliable_ServerApi
local MESSAGE_ID_Net_Event030Up_reliable_60 = 60

local function Decode_Net_Event030Up_reliable_60(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event030Up_reliable_60: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event030Up_reliable_60 = 0

function Net_Event030Up_reliable_60.On(callback: Net_Event030Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event030Up_reliable_60 += 1
    local token = HandlerToken_Net_Event030Up_reliable_60
    Handler_Net_Event030Up_reliable_60 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event030Up_reliable_60 == token then
            HandlerToken_Net_Event030Up_reliable_60 += 1
            Handler_Net_Event030Up_reliable_60 = nil
        end
    end)
end

RELIABLE_DISPATCH[60] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event030Up_reliable_60(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event030Up_reliable_60
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[60] = Net_Event030Up_reliable_60
end
do
local Net_Event031Down_reliable_61: Net_Event031Down_reliable_ServerApi = {} :: Net_Event031Down_reliable_ServerApi
local MESSAGE_ID_Net_Event031Down_reliable_61 = 61

local function Encode_Net_Event031Down_reliable_61(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event031Down_reliable_61)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event031Down_reliable_61: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event031Down_reliable_61 = 0

function Net_Event031Down_reliable_61.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event031Down_reliable_61] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event031Down_reliable_61)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event031Down_reliable_61
    return true
end

function Net_Event031Down_reliable_61.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event031Down_reliable_61(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event031Down_reliable_61 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event031Down_reliable_61.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event031Down_reliable_61(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event031Down_reliable_61 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event031Down_reliable_61.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event031Down_reliable_61(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event031Down_reliable_61 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[61] = Net_Event031Down_reliable_61
end
do
local Net_Event031Up_reliable_62: Net_Event031Up_reliable_ServerApi = {} :: Net_Event031Up_reliable_ServerApi
local MESSAGE_ID_Net_Event031Up_reliable_62 = 62

local function Decode_Net_Event031Up_reliable_62(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event031Up_reliable_62: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event031Up_reliable_62 = 0

function Net_Event031Up_reliable_62.On(callback: Net_Event031Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event031Up_reliable_62 += 1
    local token = HandlerToken_Net_Event031Up_reliable_62
    Handler_Net_Event031Up_reliable_62 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event031Up_reliable_62 == token then
            HandlerToken_Net_Event031Up_reliable_62 += 1
            Handler_Net_Event031Up_reliable_62 = nil
        end
    end)
end

RELIABLE_DISPATCH[62] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event031Up_reliable_62(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event031Up_reliable_62
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[62] = Net_Event031Up_reliable_62
end
do
local Net_Event032Down_reliable_63: Net_Event032Down_reliable_ServerApi = {} :: Net_Event032Down_reliable_ServerApi
local MESSAGE_ID_Net_Event032Down_reliable_63 = 63

local function Encode_Net_Event032Down_reliable_63(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event032Down_reliable_63)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event032Down_reliable_63: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event032Down_reliable_63 = 0

function Net_Event032Down_reliable_63.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event032Down_reliable_63] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event032Down_reliable_63)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event032Down_reliable_63
    return true
end

function Net_Event032Down_reliable_63.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event032Down_reliable_63(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event032Down_reliable_63 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event032Down_reliable_63.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event032Down_reliable_63(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event032Down_reliable_63 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event032Down_reliable_63.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event032Down_reliable_63(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event032Down_reliable_63 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[63] = Net_Event032Down_reliable_63
end
do
local Net_Event032Up_reliable_64: Net_Event032Up_reliable_ServerApi = {} :: Net_Event032Up_reliable_ServerApi
local MESSAGE_ID_Net_Event032Up_reliable_64 = 64

local function Decode_Net_Event032Up_reliable_64(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event032Up_reliable_64: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event032Up_reliable_64 = 0

function Net_Event032Up_reliable_64.On(callback: Net_Event032Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event032Up_reliable_64 += 1
    local token = HandlerToken_Net_Event032Up_reliable_64
    Handler_Net_Event032Up_reliable_64 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event032Up_reliable_64 == token then
            HandlerToken_Net_Event032Up_reliable_64 += 1
            Handler_Net_Event032Up_reliable_64 = nil
        end
    end)
end

RELIABLE_DISPATCH[64] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event032Up_reliable_64(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event032Up_reliable_64
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[64] = Net_Event032Up_reliable_64
end
do
local Net_Event033Down_reliable_65: Net_Event033Down_reliable_ServerApi = {} :: Net_Event033Down_reliable_ServerApi
local MESSAGE_ID_Net_Event033Down_reliable_65 = 65

local function Encode_Net_Event033Down_reliable_65(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event033Down_reliable_65)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event033Down_reliable_65: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event033Down_reliable_65 = 0

function Net_Event033Down_reliable_65.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event033Down_reliable_65] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event033Down_reliable_65)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event033Down_reliable_65
    return true
end

function Net_Event033Down_reliable_65.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event033Down_reliable_65(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event033Down_reliable_65 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event033Down_reliable_65.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event033Down_reliable_65(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event033Down_reliable_65 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event033Down_reliable_65.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event033Down_reliable_65(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event033Down_reliable_65 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[65] = Net_Event033Down_reliable_65
end
do
local Net_Event033Up_reliable_66: Net_Event033Up_reliable_ServerApi = {} :: Net_Event033Up_reliable_ServerApi
local MESSAGE_ID_Net_Event033Up_reliable_66 = 66

local function Decode_Net_Event033Up_reliable_66(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event033Up_reliable_66: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event033Up_reliable_66 = 0

function Net_Event033Up_reliable_66.On(callback: Net_Event033Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event033Up_reliable_66 += 1
    local token = HandlerToken_Net_Event033Up_reliable_66
    Handler_Net_Event033Up_reliable_66 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event033Up_reliable_66 == token then
            HandlerToken_Net_Event033Up_reliable_66 += 1
            Handler_Net_Event033Up_reliable_66 = nil
        end
    end)
end

RELIABLE_DISPATCH[66] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event033Up_reliable_66(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event033Up_reliable_66
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[66] = Net_Event033Up_reliable_66
end
do
local Net_Event034Down_reliable_67: Net_Event034Down_reliable_ServerApi = {} :: Net_Event034Down_reliable_ServerApi
local MESSAGE_ID_Net_Event034Down_reliable_67 = 67

local function Encode_Net_Event034Down_reliable_67(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event034Down_reliable_67)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event034Down_reliable_67: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event034Down_reliable_67 = 0

function Net_Event034Down_reliable_67.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event034Down_reliable_67] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event034Down_reliable_67)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event034Down_reliable_67
    return true
end

function Net_Event034Down_reliable_67.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event034Down_reliable_67(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event034Down_reliable_67 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event034Down_reliable_67.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event034Down_reliable_67(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event034Down_reliable_67 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event034Down_reliable_67.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event034Down_reliable_67(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event034Down_reliable_67 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[67] = Net_Event034Down_reliable_67
end
do
local Net_Event034Up_reliable_68: Net_Event034Up_reliable_ServerApi = {} :: Net_Event034Up_reliable_ServerApi
local MESSAGE_ID_Net_Event034Up_reliable_68 = 68

local function Decode_Net_Event034Up_reliable_68(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event034Up_reliable_68: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event034Up_reliable_68 = 0

function Net_Event034Up_reliable_68.On(callback: Net_Event034Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event034Up_reliable_68 += 1
    local token = HandlerToken_Net_Event034Up_reliable_68
    Handler_Net_Event034Up_reliable_68 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event034Up_reliable_68 == token then
            HandlerToken_Net_Event034Up_reliable_68 += 1
            Handler_Net_Event034Up_reliable_68 = nil
        end
    end)
end

RELIABLE_DISPATCH[68] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event034Up_reliable_68(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event034Up_reliable_68
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[68] = Net_Event034Up_reliable_68
end
do
local Net_Event035Down_reliable_69: Net_Event035Down_reliable_ServerApi = {} :: Net_Event035Down_reliable_ServerApi
local MESSAGE_ID_Net_Event035Down_reliable_69 = 69

local function Encode_Net_Event035Down_reliable_69(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event035Down_reliable_69)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event035Down_reliable_69: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event035Down_reliable_69 = 0

function Net_Event035Down_reliable_69.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event035Down_reliable_69] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event035Down_reliable_69)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event035Down_reliable_69
    return true
end

function Net_Event035Down_reliable_69.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event035Down_reliable_69(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event035Down_reliable_69 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event035Down_reliable_69.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event035Down_reliable_69(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event035Down_reliable_69 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event035Down_reliable_69.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event035Down_reliable_69(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event035Down_reliable_69 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[69] = Net_Event035Down_reliable_69
end
do
local Net_Event035Up_reliable_70: Net_Event035Up_reliable_ServerApi = {} :: Net_Event035Up_reliable_ServerApi
local MESSAGE_ID_Net_Event035Up_reliable_70 = 70

local function Decode_Net_Event035Up_reliable_70(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event035Up_reliable_70: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event035Up_reliable_70 = 0

function Net_Event035Up_reliable_70.On(callback: Net_Event035Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event035Up_reliable_70 += 1
    local token = HandlerToken_Net_Event035Up_reliable_70
    Handler_Net_Event035Up_reliable_70 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event035Up_reliable_70 == token then
            HandlerToken_Net_Event035Up_reliable_70 += 1
            Handler_Net_Event035Up_reliable_70 = nil
        end
    end)
end

RELIABLE_DISPATCH[70] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event035Up_reliable_70(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event035Up_reliable_70
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[70] = Net_Event035Up_reliable_70
end
do
local Net_Event036Down_reliable_71: Net_Event036Down_reliable_ServerApi = {} :: Net_Event036Down_reliable_ServerApi
local MESSAGE_ID_Net_Event036Down_reliable_71 = 71

local function Encode_Net_Event036Down_reliable_71(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event036Down_reliable_71)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event036Down_reliable_71: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event036Down_reliable_71 = 0

function Net_Event036Down_reliable_71.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event036Down_reliable_71] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event036Down_reliable_71)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event036Down_reliable_71
    return true
end

function Net_Event036Down_reliable_71.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event036Down_reliable_71(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event036Down_reliable_71 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event036Down_reliable_71.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event036Down_reliable_71(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event036Down_reliable_71 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event036Down_reliable_71.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event036Down_reliable_71(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event036Down_reliable_71 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[71] = Net_Event036Down_reliable_71
end
do
local Net_Event036Up_reliable_72: Net_Event036Up_reliable_ServerApi = {} :: Net_Event036Up_reliable_ServerApi
local MESSAGE_ID_Net_Event036Up_reliable_72 = 72

local function Decode_Net_Event036Up_reliable_72(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event036Up_reliable_72: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event036Up_reliable_72 = 0

function Net_Event036Up_reliable_72.On(callback: Net_Event036Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event036Up_reliable_72 += 1
    local token = HandlerToken_Net_Event036Up_reliable_72
    Handler_Net_Event036Up_reliable_72 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event036Up_reliable_72 == token then
            HandlerToken_Net_Event036Up_reliable_72 += 1
            Handler_Net_Event036Up_reliable_72 = nil
        end
    end)
end

RELIABLE_DISPATCH[72] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event036Up_reliable_72(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event036Up_reliable_72
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[72] = Net_Event036Up_reliable_72
end
do
local Net_Event037Down_reliable_73: Net_Event037Down_reliable_ServerApi = {} :: Net_Event037Down_reliable_ServerApi
local MESSAGE_ID_Net_Event037Down_reliable_73 = 73

local function Encode_Net_Event037Down_reliable_73(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event037Down_reliable_73)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event037Down_reliable_73: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event037Down_reliable_73 = 0

function Net_Event037Down_reliable_73.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event037Down_reliable_73] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event037Down_reliable_73)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event037Down_reliable_73
    return true
end

function Net_Event037Down_reliable_73.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event037Down_reliable_73(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event037Down_reliable_73 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event037Down_reliable_73.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event037Down_reliable_73(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event037Down_reliable_73 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event037Down_reliable_73.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event037Down_reliable_73(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event037Down_reliable_73 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[73] = Net_Event037Down_reliable_73
end
do
local Net_Event037Up_reliable_74: Net_Event037Up_reliable_ServerApi = {} :: Net_Event037Up_reliable_ServerApi
local MESSAGE_ID_Net_Event037Up_reliable_74 = 74

local function Decode_Net_Event037Up_reliable_74(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event037Up_reliable_74: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event037Up_reliable_74 = 0

function Net_Event037Up_reliable_74.On(callback: Net_Event037Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event037Up_reliable_74 += 1
    local token = HandlerToken_Net_Event037Up_reliable_74
    Handler_Net_Event037Up_reliable_74 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event037Up_reliable_74 == token then
            HandlerToken_Net_Event037Up_reliable_74 += 1
            Handler_Net_Event037Up_reliable_74 = nil
        end
    end)
end

RELIABLE_DISPATCH[74] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event037Up_reliable_74(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event037Up_reliable_74
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[74] = Net_Event037Up_reliable_74
end
do
local Net_Event038Down_reliable_75: Net_Event038Down_reliable_ServerApi = {} :: Net_Event038Down_reliable_ServerApi
local MESSAGE_ID_Net_Event038Down_reliable_75 = 75

local function Encode_Net_Event038Down_reliable_75(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event038Down_reliable_75)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event038Down_reliable_75: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event038Down_reliable_75 = 0

function Net_Event038Down_reliable_75.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event038Down_reliable_75] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event038Down_reliable_75)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event038Down_reliable_75
    return true
end

function Net_Event038Down_reliable_75.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event038Down_reliable_75(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event038Down_reliable_75 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event038Down_reliable_75.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event038Down_reliable_75(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event038Down_reliable_75 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event038Down_reliable_75.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event038Down_reliable_75(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event038Down_reliable_75 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[75] = Net_Event038Down_reliable_75
end
do
local Net_Event038Up_reliable_76: Net_Event038Up_reliable_ServerApi = {} :: Net_Event038Up_reliable_ServerApi
local MESSAGE_ID_Net_Event038Up_reliable_76 = 76

local function Decode_Net_Event038Up_reliable_76(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event038Up_reliable_76: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event038Up_reliable_76 = 0

function Net_Event038Up_reliable_76.On(callback: Net_Event038Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event038Up_reliable_76 += 1
    local token = HandlerToken_Net_Event038Up_reliable_76
    Handler_Net_Event038Up_reliable_76 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event038Up_reliable_76 == token then
            HandlerToken_Net_Event038Up_reliable_76 += 1
            Handler_Net_Event038Up_reliable_76 = nil
        end
    end)
end

RELIABLE_DISPATCH[76] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event038Up_reliable_76(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event038Up_reliable_76
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[76] = Net_Event038Up_reliable_76
end
do
local Net_Event039Down_reliable_77: Net_Event039Down_reliable_ServerApi = {} :: Net_Event039Down_reliable_ServerApi
local MESSAGE_ID_Net_Event039Down_reliable_77 = 77

local function Encode_Net_Event039Down_reliable_77(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event039Down_reliable_77)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event039Down_reliable_77: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event039Down_reliable_77 = 0

function Net_Event039Down_reliable_77.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event039Down_reliable_77] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event039Down_reliable_77)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event039Down_reliable_77
    return true
end

function Net_Event039Down_reliable_77.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event039Down_reliable_77(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event039Down_reliable_77 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event039Down_reliable_77.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event039Down_reliable_77(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event039Down_reliable_77 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event039Down_reliable_77.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event039Down_reliable_77(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event039Down_reliable_77 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[77] = Net_Event039Down_reliable_77
end
do
local Net_Event039Up_reliable_78: Net_Event039Up_reliable_ServerApi = {} :: Net_Event039Up_reliable_ServerApi
local MESSAGE_ID_Net_Event039Up_reliable_78 = 78

local function Decode_Net_Event039Up_reliable_78(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event039Up_reliable_78: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event039Up_reliable_78 = 0

function Net_Event039Up_reliable_78.On(callback: Net_Event039Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event039Up_reliable_78 += 1
    local token = HandlerToken_Net_Event039Up_reliable_78
    Handler_Net_Event039Up_reliable_78 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event039Up_reliable_78 == token then
            HandlerToken_Net_Event039Up_reliable_78 += 1
            Handler_Net_Event039Up_reliable_78 = nil
        end
    end)
end

RELIABLE_DISPATCH[78] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event039Up_reliable_78(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event039Up_reliable_78
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[78] = Net_Event039Up_reliable_78
end
do
local Net_Event040Down_reliable_79: Net_Event040Down_reliable_ServerApi = {} :: Net_Event040Down_reliable_ServerApi
local MESSAGE_ID_Net_Event040Down_reliable_79 = 79

local function Encode_Net_Event040Down_reliable_79(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event040Down_reliable_79)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event040Down_reliable_79: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event040Down_reliable_79 = 0

function Net_Event040Down_reliable_79.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event040Down_reliable_79] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event040Down_reliable_79)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event040Down_reliable_79
    return true
end

function Net_Event040Down_reliable_79.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event040Down_reliable_79(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event040Down_reliable_79 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event040Down_reliable_79.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event040Down_reliable_79(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event040Down_reliable_79 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event040Down_reliable_79.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event040Down_reliable_79(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event040Down_reliable_79 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[79] = Net_Event040Down_reliable_79
end
do
local Net_Event040Up_reliable_80: Net_Event040Up_reliable_ServerApi = {} :: Net_Event040Up_reliable_ServerApi
local MESSAGE_ID_Net_Event040Up_reliable_80 = 80

local function Decode_Net_Event040Up_reliable_80(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event040Up_reliable_80: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event040Up_reliable_80 = 0

function Net_Event040Up_reliable_80.On(callback: Net_Event040Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event040Up_reliable_80 += 1
    local token = HandlerToken_Net_Event040Up_reliable_80
    Handler_Net_Event040Up_reliable_80 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event040Up_reliable_80 == token then
            HandlerToken_Net_Event040Up_reliable_80 += 1
            Handler_Net_Event040Up_reliable_80 = nil
        end
    end)
end

RELIABLE_DISPATCH[80] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event040Up_reliable_80(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event040Up_reliable_80
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[80] = Net_Event040Up_reliable_80
end
do
local Net_Event041Down_reliable_81: Net_Event041Down_reliable_ServerApi = {} :: Net_Event041Down_reliable_ServerApi
local MESSAGE_ID_Net_Event041Down_reliable_81 = 81

local function Encode_Net_Event041Down_reliable_81(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event041Down_reliable_81)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event041Down_reliable_81: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event041Down_reliable_81 = 0

function Net_Event041Down_reliable_81.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event041Down_reliable_81] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event041Down_reliable_81)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event041Down_reliable_81
    return true
end

function Net_Event041Down_reliable_81.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event041Down_reliable_81(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event041Down_reliable_81 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event041Down_reliable_81.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event041Down_reliable_81(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event041Down_reliable_81 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event041Down_reliable_81.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event041Down_reliable_81(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event041Down_reliable_81 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[81] = Net_Event041Down_reliable_81
end
do
local Net_Event041Up_reliable_82: Net_Event041Up_reliable_ServerApi = {} :: Net_Event041Up_reliable_ServerApi
local MESSAGE_ID_Net_Event041Up_reliable_82 = 82

local function Decode_Net_Event041Up_reliable_82(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event041Up_reliable_82: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event041Up_reliable_82 = 0

function Net_Event041Up_reliable_82.On(callback: Net_Event041Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event041Up_reliable_82 += 1
    local token = HandlerToken_Net_Event041Up_reliable_82
    Handler_Net_Event041Up_reliable_82 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event041Up_reliable_82 == token then
            HandlerToken_Net_Event041Up_reliable_82 += 1
            Handler_Net_Event041Up_reliable_82 = nil
        end
    end)
end

RELIABLE_DISPATCH[82] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event041Up_reliable_82(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event041Up_reliable_82
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[82] = Net_Event041Up_reliable_82
end
do
local Net_Event042Down_reliable_83: Net_Event042Down_reliable_ServerApi = {} :: Net_Event042Down_reliable_ServerApi
local MESSAGE_ID_Net_Event042Down_reliable_83 = 83

local function Encode_Net_Event042Down_reliable_83(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event042Down_reliable_83)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event042Down_reliable_83: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event042Down_reliable_83 = 0

function Net_Event042Down_reliable_83.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event042Down_reliable_83] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event042Down_reliable_83)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event042Down_reliable_83
    return true
end

function Net_Event042Down_reliable_83.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event042Down_reliable_83(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event042Down_reliable_83 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event042Down_reliable_83.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event042Down_reliable_83(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event042Down_reliable_83 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event042Down_reliable_83.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event042Down_reliable_83(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event042Down_reliable_83 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[83] = Net_Event042Down_reliable_83
end
do
local Net_Event042Up_reliable_84: Net_Event042Up_reliable_ServerApi = {} :: Net_Event042Up_reliable_ServerApi
local MESSAGE_ID_Net_Event042Up_reliable_84 = 84

local function Decode_Net_Event042Up_reliable_84(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event042Up_reliable_84: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event042Up_reliable_84 = 0

function Net_Event042Up_reliable_84.On(callback: Net_Event042Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event042Up_reliable_84 += 1
    local token = HandlerToken_Net_Event042Up_reliable_84
    Handler_Net_Event042Up_reliable_84 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event042Up_reliable_84 == token then
            HandlerToken_Net_Event042Up_reliable_84 += 1
            Handler_Net_Event042Up_reliable_84 = nil
        end
    end)
end

RELIABLE_DISPATCH[84] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event042Up_reliable_84(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event042Up_reliable_84
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[84] = Net_Event042Up_reliable_84
end
do
local Net_Event043Down_reliable_85: Net_Event043Down_reliable_ServerApi = {} :: Net_Event043Down_reliable_ServerApi
local MESSAGE_ID_Net_Event043Down_reliable_85 = 85

local function Encode_Net_Event043Down_reliable_85(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event043Down_reliable_85)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event043Down_reliable_85: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event043Down_reliable_85 = 0

function Net_Event043Down_reliable_85.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event043Down_reliable_85] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event043Down_reliable_85)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event043Down_reliable_85
    return true
end

function Net_Event043Down_reliable_85.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event043Down_reliable_85(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event043Down_reliable_85 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event043Down_reliable_85.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event043Down_reliable_85(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event043Down_reliable_85 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event043Down_reliable_85.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event043Down_reliable_85(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event043Down_reliable_85 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[85] = Net_Event043Down_reliable_85
end
do
local Net_Event043Up_reliable_86: Net_Event043Up_reliable_ServerApi = {} :: Net_Event043Up_reliable_ServerApi
local MESSAGE_ID_Net_Event043Up_reliable_86 = 86

local function Decode_Net_Event043Up_reliable_86(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event043Up_reliable_86: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event043Up_reliable_86 = 0

function Net_Event043Up_reliable_86.On(callback: Net_Event043Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event043Up_reliable_86 += 1
    local token = HandlerToken_Net_Event043Up_reliable_86
    Handler_Net_Event043Up_reliable_86 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event043Up_reliable_86 == token then
            HandlerToken_Net_Event043Up_reliable_86 += 1
            Handler_Net_Event043Up_reliable_86 = nil
        end
    end)
end

RELIABLE_DISPATCH[86] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event043Up_reliable_86(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event043Up_reliable_86
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[86] = Net_Event043Up_reliable_86
end
do
local Net_Event044Down_reliable_87: Net_Event044Down_reliable_ServerApi = {} :: Net_Event044Down_reliable_ServerApi
local MESSAGE_ID_Net_Event044Down_reliable_87 = 87

local function Encode_Net_Event044Down_reliable_87(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event044Down_reliable_87)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event044Down_reliable_87: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event044Down_reliable_87 = 0

function Net_Event044Down_reliable_87.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event044Down_reliable_87] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event044Down_reliable_87)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event044Down_reliable_87
    return true
end

function Net_Event044Down_reliable_87.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event044Down_reliable_87(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event044Down_reliable_87 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event044Down_reliable_87.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event044Down_reliable_87(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event044Down_reliable_87 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event044Down_reliable_87.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event044Down_reliable_87(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event044Down_reliable_87 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[87] = Net_Event044Down_reliable_87
end
do
local Net_Event044Up_reliable_88: Net_Event044Up_reliable_ServerApi = {} :: Net_Event044Up_reliable_ServerApi
local MESSAGE_ID_Net_Event044Up_reliable_88 = 88

local function Decode_Net_Event044Up_reliable_88(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event044Up_reliable_88: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event044Up_reliable_88 = 0

function Net_Event044Up_reliable_88.On(callback: Net_Event044Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event044Up_reliable_88 += 1
    local token = HandlerToken_Net_Event044Up_reliable_88
    Handler_Net_Event044Up_reliable_88 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event044Up_reliable_88 == token then
            HandlerToken_Net_Event044Up_reliable_88 += 1
            Handler_Net_Event044Up_reliable_88 = nil
        end
    end)
end

RELIABLE_DISPATCH[88] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event044Up_reliable_88(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event044Up_reliable_88
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[88] = Net_Event044Up_reliable_88
end
do
local Net_Event045Down_reliable_89: Net_Event045Down_reliable_ServerApi = {} :: Net_Event045Down_reliable_ServerApi
local MESSAGE_ID_Net_Event045Down_reliable_89 = 89

local function Encode_Net_Event045Down_reliable_89(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event045Down_reliable_89)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event045Down_reliable_89: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event045Down_reliable_89 = 0

function Net_Event045Down_reliable_89.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event045Down_reliable_89] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event045Down_reliable_89)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event045Down_reliable_89
    return true
end

function Net_Event045Down_reliable_89.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event045Down_reliable_89(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event045Down_reliable_89 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event045Down_reliable_89.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event045Down_reliable_89(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event045Down_reliable_89 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event045Down_reliable_89.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event045Down_reliable_89(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event045Down_reliable_89 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[89] = Net_Event045Down_reliable_89
end
do
local Net_Event045Up_reliable_90: Net_Event045Up_reliable_ServerApi = {} :: Net_Event045Up_reliable_ServerApi
local MESSAGE_ID_Net_Event045Up_reliable_90 = 90

local function Decode_Net_Event045Up_reliable_90(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event045Up_reliable_90: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event045Up_reliable_90 = 0

function Net_Event045Up_reliable_90.On(callback: Net_Event045Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event045Up_reliable_90 += 1
    local token = HandlerToken_Net_Event045Up_reliable_90
    Handler_Net_Event045Up_reliable_90 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event045Up_reliable_90 == token then
            HandlerToken_Net_Event045Up_reliable_90 += 1
            Handler_Net_Event045Up_reliable_90 = nil
        end
    end)
end

RELIABLE_DISPATCH[90] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event045Up_reliable_90(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event045Up_reliable_90
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[90] = Net_Event045Up_reliable_90
end
do
local Net_Event046Down_reliable_91: Net_Event046Down_reliable_ServerApi = {} :: Net_Event046Down_reliable_ServerApi
local MESSAGE_ID_Net_Event046Down_reliable_91 = 91

local function Encode_Net_Event046Down_reliable_91(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event046Down_reliable_91)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event046Down_reliable_91: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event046Down_reliable_91 = 0

function Net_Event046Down_reliable_91.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event046Down_reliable_91] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event046Down_reliable_91)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event046Down_reliable_91
    return true
end

function Net_Event046Down_reliable_91.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event046Down_reliable_91(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event046Down_reliable_91 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event046Down_reliable_91.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event046Down_reliable_91(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event046Down_reliable_91 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event046Down_reliable_91.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event046Down_reliable_91(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event046Down_reliable_91 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[91] = Net_Event046Down_reliable_91
end
do
local Net_Event046Up_reliable_92: Net_Event046Up_reliable_ServerApi = {} :: Net_Event046Up_reliable_ServerApi
local MESSAGE_ID_Net_Event046Up_reliable_92 = 92

local function Decode_Net_Event046Up_reliable_92(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event046Up_reliable_92: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event046Up_reliable_92 = 0

function Net_Event046Up_reliable_92.On(callback: Net_Event046Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event046Up_reliable_92 += 1
    local token = HandlerToken_Net_Event046Up_reliable_92
    Handler_Net_Event046Up_reliable_92 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event046Up_reliable_92 == token then
            HandlerToken_Net_Event046Up_reliable_92 += 1
            Handler_Net_Event046Up_reliable_92 = nil
        end
    end)
end

RELIABLE_DISPATCH[92] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event046Up_reliable_92(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event046Up_reliable_92
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[92] = Net_Event046Up_reliable_92
end
do
local Net_Event047Down_reliable_93: Net_Event047Down_reliable_ServerApi = {} :: Net_Event047Down_reliable_ServerApi
local MESSAGE_ID_Net_Event047Down_reliable_93 = 93

local function Encode_Net_Event047Down_reliable_93(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event047Down_reliable_93)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event047Down_reliable_93: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event047Down_reliable_93 = 0

function Net_Event047Down_reliable_93.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event047Down_reliable_93] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event047Down_reliable_93)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event047Down_reliable_93
    return true
end

function Net_Event047Down_reliable_93.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event047Down_reliable_93(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event047Down_reliable_93 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event047Down_reliable_93.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event047Down_reliable_93(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event047Down_reliable_93 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event047Down_reliable_93.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event047Down_reliable_93(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event047Down_reliable_93 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[93] = Net_Event047Down_reliable_93
end
do
local Net_Event047Up_reliable_94: Net_Event047Up_reliable_ServerApi = {} :: Net_Event047Up_reliable_ServerApi
local MESSAGE_ID_Net_Event047Up_reliable_94 = 94

local function Decode_Net_Event047Up_reliable_94(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event047Up_reliable_94: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event047Up_reliable_94 = 0

function Net_Event047Up_reliable_94.On(callback: Net_Event047Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event047Up_reliable_94 += 1
    local token = HandlerToken_Net_Event047Up_reliable_94
    Handler_Net_Event047Up_reliable_94 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event047Up_reliable_94 == token then
            HandlerToken_Net_Event047Up_reliable_94 += 1
            Handler_Net_Event047Up_reliable_94 = nil
        end
    end)
end

RELIABLE_DISPATCH[94] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event047Up_reliable_94(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event047Up_reliable_94
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[94] = Net_Event047Up_reliable_94
end
do
local Net_Event048Down_reliable_95: Net_Event048Down_reliable_ServerApi = {} :: Net_Event048Down_reliable_ServerApi
local MESSAGE_ID_Net_Event048Down_reliable_95 = 95

local function Encode_Net_Event048Down_reliable_95(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event048Down_reliable_95)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event048Down_reliable_95: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event048Down_reliable_95 = 0

function Net_Event048Down_reliable_95.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event048Down_reliable_95] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event048Down_reliable_95)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event048Down_reliable_95
    return true
end

function Net_Event048Down_reliable_95.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event048Down_reliable_95(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event048Down_reliable_95 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event048Down_reliable_95.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event048Down_reliable_95(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event048Down_reliable_95 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event048Down_reliable_95.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event048Down_reliable_95(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event048Down_reliable_95 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[95] = Net_Event048Down_reliable_95
end
do
local Net_Event048Up_reliable_96: Net_Event048Up_reliable_ServerApi = {} :: Net_Event048Up_reliable_ServerApi
local MESSAGE_ID_Net_Event048Up_reliable_96 = 96

local function Decode_Net_Event048Up_reliable_96(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event048Up_reliable_96: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event048Up_reliable_96 = 0

function Net_Event048Up_reliable_96.On(callback: Net_Event048Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event048Up_reliable_96 += 1
    local token = HandlerToken_Net_Event048Up_reliable_96
    Handler_Net_Event048Up_reliable_96 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event048Up_reliable_96 == token then
            HandlerToken_Net_Event048Up_reliable_96 += 1
            Handler_Net_Event048Up_reliable_96 = nil
        end
    end)
end

RELIABLE_DISPATCH[96] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event048Up_reliable_96(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event048Up_reliable_96
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[96] = Net_Event048Up_reliable_96
end
do
local Net_Event049Down_reliable_97: Net_Event049Down_reliable_ServerApi = {} :: Net_Event049Down_reliable_ServerApi
local MESSAGE_ID_Net_Event049Down_reliable_97 = 97

local function Encode_Net_Event049Down_reliable_97(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event049Down_reliable_97)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event049Down_reliable_97: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event049Down_reliable_97 = 0

function Net_Event049Down_reliable_97.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event049Down_reliable_97] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event049Down_reliable_97)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event049Down_reliable_97
    return true
end

function Net_Event049Down_reliable_97.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event049Down_reliable_97(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event049Down_reliable_97 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event049Down_reliable_97.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event049Down_reliable_97(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event049Down_reliable_97 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event049Down_reliable_97.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event049Down_reliable_97(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event049Down_reliable_97 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[97] = Net_Event049Down_reliable_97
end
do
local Net_Event049Up_reliable_98: Net_Event049Up_reliable_ServerApi = {} :: Net_Event049Up_reliable_ServerApi
local MESSAGE_ID_Net_Event049Up_reliable_98 = 98

local function Decode_Net_Event049Up_reliable_98(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event049Up_reliable_98: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event049Up_reliable_98 = 0

function Net_Event049Up_reliable_98.On(callback: Net_Event049Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event049Up_reliable_98 += 1
    local token = HandlerToken_Net_Event049Up_reliable_98
    Handler_Net_Event049Up_reliable_98 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event049Up_reliable_98 == token then
            HandlerToken_Net_Event049Up_reliable_98 += 1
            Handler_Net_Event049Up_reliable_98 = nil
        end
    end)
end

RELIABLE_DISPATCH[98] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event049Up_reliable_98(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event049Up_reliable_98
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[98] = Net_Event049Up_reliable_98
end
do
local Net_Event050Down_reliable_99: Net_Event050Down_reliable_ServerApi = {} :: Net_Event050Down_reliable_ServerApi
local MESSAGE_ID_Net_Event050Down_reliable_99 = 99

local function Encode_Net_Event050Down_reliable_99(p_v1, p_v2)
    local totalSize = 7
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Event050Down_reliable_99)
    local offset = 1
    local fixedWriteBase_1 = offset
    writeu16(payload, fixedWriteBase_1, p_v1)
    writef32(payload, fixedWriteBase_1 + 2, p_v2)
    return payload
end

local Handler_Net_Event050Down_reliable_99: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event050Down_reliable_99 = 0

function Net_Event050Down_reliable_99.FireAll(p_v1: u16, p_v2: f32): boolean
    local __nr_totalSize = 7
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Event050Down_reliable_99] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Event050Down_reliable_99)
    local __nr_p = __nr_base + 1
    local fixedWriteBase_1 = __nr_p
    writeu16(__nr_payload, fixedWriteBase_1, p_v1)
    writef32(__nr_payload, fixedWriteBase_1 + 2, p_v2)
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Event050Down_reliable_99
    return true
end

function Net_Event050Down_reliable_99.Fire(player: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event050Down_reliable_99(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event050Down_reliable_99 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Event050Down_reliable_99.FireList(players: { Player }, p_v1: u16, p_v2: f32): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event050Down_reliable_99(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event050Down_reliable_99 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Event050Down_reliable_99.FireExcept(excludedPlayer: Player, p_v1: u16, p_v2: f32): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Event050Down_reliable_99(p_v1, p_v2)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Event050Down_reliable_99 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[99] = Net_Event050Down_reliable_99
end
do
local Net_Event050Up_reliable_100: Net_Event050Up_reliable_ServerApi = {} :: Net_Event050Up_reliable_ServerApi
local MESSAGE_ID_Net_Event050Up_reliable_100 = 100

local function Decode_Net_Event050Up_reliable_100(payload, payloadLength, offset, decodeBudget)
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
    if not (decoded_v2 >= -3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    if not (decoded_v2 <= 3.4028234663852886e+38) then
        error(ERR_SCHEMA)
    end
    return decoded_v1, decoded_v2, offset
end

local Handler_Net_Event050Up_reliable_100: ((player: Player, v1: u16, v2: f32) -> ())? = nil
local HandlerToken_Net_Event050Up_reliable_100 = 0

function Net_Event050Up_reliable_100.On(callback: Net_Event050Up_reliable_ServerEventCallback): Connection
    if type(callback) ~= "function" then error(ERR_TYPE) end
    HandlerToken_Net_Event050Up_reliable_100 += 1
    local token = HandlerToken_Net_Event050Up_reliable_100
    Handler_Net_Event050Up_reliable_100 = callback
    return CreateConnection(function()
        if HandlerToken_Net_Event050Up_reliable_100 == token then
            HandlerToken_Net_Event050Up_reliable_100 += 1
            Handler_Net_Event050Up_reliable_100 = nil
        end
    end)
end

RELIABLE_DISPATCH[100] = function(player, payload, payloadLength, offset, decodeBudget)
    local decoded_v1, decoded_v2, nextOffset = Decode_Net_Event050Up_reliable_100(payload, payloadLength, offset, decodeBudget)
    local callback = Handler_Net_Event050Up_reliable_100
    if callback == nil then
        return nextOffset
    end
    xpcall(callback, ReportError, player, decoded_v1, decoded_v2)
    return nextOffset
end

APIs[100] = Net_Event050Up_reliable_100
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
