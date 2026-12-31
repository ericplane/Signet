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
type CrowdState = typeof(Types.CrowdState)
type KeyedRecord = typeof(Types.KeyedRecord)
type Net_Crowd_unreliable_ServerApi = typeof(Types.Net_Crowd_unreliable_ServerApi)
type Net_Crowd_unreliable_ServerEventCallback = typeof(Types.Net_Crowd_unreliable_ServerEventCallback)
type Net_Records_reliable_ServerApi = typeof(Types.Net_Records_reliable_ServerApi)
type Net_Records_reliable_ServerEventCallback = typeof(Types.Net_Records_reliable_ServerEventCallback)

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

local Reliable = FindOrCreateRemote("RemoteEvent", "BENCH_NETRAY_STATE_RELIABLE") :: RemoteEvent
local Unreliable = FindOrCreateRemote("UnreliableRemoteEvent", "BENCH_NETRAY_STATE_UNRELIABLE") :: UnreliableRemoteEvent
local FunctionRemote = FindOrCreateRemote("RemoteFunction", "BENCH_NETRAY_STATE_FUNCTION") :: RemoteFunction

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
local readu8 = buffer.readu8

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
local Net_Crowd_unreliable_1: Net_Crowd_unreliable_ServerApi = {} :: Net_Crowd_unreliable_ServerApi
local MESSAGE_ID_Net_Crowd_unreliable_1 = 1

local function Encode_Net_Crowd_unreliable_1(p_data)
    local totalSize = 1
    totalSize += 2
    totalSize += 2
    local vectorValue_1 = p_data.pos
    totalSize += 12
    totalSize += 2
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Crowd_unreliable_1)
    local offset = 1
    writeu16(payload, offset, p_data.id)
    offset += 2
    writeu16(payload, offset, p_data.seq)
    offset += 2
    local vectorValue_2 = p_data.pos
    writef32(payload, offset, vectorValue_2.X)
    offset += 4
    writef32(payload, offset, vectorValue_2.Y)
    offset += 4
    writef32(payload, offset, vectorValue_2.Z)
    offset += 4
    writef16(payload, offset, p_data.yaw)
    offset += 2
    return payload
end

local Handler_Net_Crowd_unreliable_1: ((player: Player, data: CrowdState) -> ())? = nil
local HandlerToken_Net_Crowd_unreliable_1 = 0

function Net_Crowd_unreliable_1.FireAll(p_data: CrowdState): boolean
    local __nr_totalSize = 1
    __nr_totalSize += 2
    __nr_totalSize += 2
    local vectorValue_1 = p_data.pos
    __nr_totalSize += 12
    __nr_totalSize += 2
    if __nr_totalSize > MaxUnreliableBytes then UNRELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if UNRELIABLE_TARGET_IDS[MESSAGE_ID_Net_Crowd_unreliable_1] then FlushUnreliable(); FlushUnreliableTargets() end
    if UNRELIABLE_QUEUE_SIZE >= MAX_BATCH_MESSAGES or UNRELIABLE_CURSOR + __nr_totalSize > MaxUnreliableBytes then FlushUnreliable() end
    local __nr_base = UNRELIABLE_CURSOR
    local __nr_required = __nr_base + __nr_totalSize
    if __nr_required > UNRELIABLE_ARENA_CAPACITY then
        local nextCapacity = math.max(DEFAULT_ARENA_CAPACITY, UNRELIABLE_ARENA_CAPACITY)
        while nextCapacity < __nr_required do
            nextCapacity *= 2
        end
        nextCapacity = math.min(nextCapacity, MaxUnreliableBytes)
        local nextArena = create(nextCapacity)
        if UNRELIABLE_CURSOR > 0 then
            copy(nextArena, 0, UNRELIABLE_ARENA, 0, UNRELIABLE_CURSOR)
        end
        UNRELIABLE_ARENA = nextArena
        UNRELIABLE_ARENA_CAPACITY = nextCapacity
    end
    local __nr_payload = UNRELIABLE_ARENA
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Crowd_unreliable_1)
    local __nr_p = __nr_base + 1
    writeu16(__nr_payload, __nr_p, p_data.id)
    __nr_p += 2
    writeu16(__nr_payload, __nr_p, p_data.seq)
    __nr_p += 2
    local vectorValue_2 = p_data.pos
    writef32(__nr_payload, __nr_p, vectorValue_2.X)
    __nr_p += 4
    writef32(__nr_payload, __nr_p, vectorValue_2.Y)
    __nr_p += 4
    writef32(__nr_payload, __nr_p, vectorValue_2.Z)
    __nr_p += 4
    writef16(__nr_payload, __nr_p, p_data.yaw)
    __nr_p += 2
    UNRELIABLE_CURSOR = __nr_required
    UNRELIABLE_QUEUE_SIZE += 1
    UNRELIABLE_ENDS[UNRELIABLE_QUEUE_SIZE] = __nr_required
    UNRELIABLE_IDS[UNRELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Crowd_unreliable_1
    return true
end

function Net_Crowd_unreliable_1.Fire(player: Player, p_data: CrowdState): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Crowd_unreliable_1(p_data)
    if len(__nr_payload) > MaxUnreliableBytes then UNRELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Crowd_unreliable_1 }
    QueueUnreliableTarget(player, __nr_record)
    return true
end

function Net_Crowd_unreliable_1.FireList(players: { Player }, p_data: CrowdState): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Crowd_unreliable_1(p_data)
    if len(__nr_payload) > MaxUnreliableBytes then UNRELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Crowd_unreliable_1 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueUnreliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Crowd_unreliable_1.FireExcept(excludedPlayer: Player, p_data: CrowdState): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Crowd_unreliable_1(p_data)
    if len(__nr_payload) > MaxUnreliableBytes then UNRELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Crowd_unreliable_1 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueUnreliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[1] = Net_Crowd_unreliable_1
end
do
local Net_Records_reliable_1: Net_Records_reliable_ServerApi = {} :: Net_Records_reliable_ServerApi
local MESSAGE_ID_Net_Records_reliable_1 = 1

local function Encode_Net_Records_reliable_1(p_data)
    local prefixSize = 0
    local varSize = 0
    local arrayLen_1 = #p_data
    if arrayLen_1 > 4096 then error(ERR_SCHEMA) end
    if arrayLen_1 > 4096 then
        error(ERR_SCHEMA)
    end
    prefixSize += 2
    varSize += arrayLen_1 * 6
    local totalSize = 1 + prefixSize + varSize
    if totalSize > MaxBatchBytes then error(ERR_BOUNDS) end
    local payload = create(totalSize)
    writeu8(payload, 0, MESSAGE_ID_Net_Records_reliable_1)
    local prefixOffset = 1
    local fixedOffset = prefixOffset + prefixSize
    local varOffset = fixedOffset
    writeu16(payload, prefixOffset, arrayLen_1)
    prefixOffset += 2
    for arrayIndex_4 = 1, arrayLen_1 do
        writeu16(payload, varOffset, p_data[arrayIndex_4].id)
        varOffset += 2
        writeu16(payload, varOffset, p_data[arrayIndex_4].count)
        varOffset += 2
        writeu8(payload, varOffset, p_data[arrayIndex_4].level)
        varOffset += 1
        writeu8(payload, varOffset, p_data[arrayIndex_4].equipped and 1 or 0)
        varOffset += 1
    end
    return payload
end

local Handler_Net_Records_reliable_1: ((player: Player, data: { KeyedRecord }) -> ())? = nil
local HandlerToken_Net_Records_reliable_1 = 0

function Net_Records_reliable_1.FireAll(p_data: { KeyedRecord }): boolean
    local __nr_prefixSize = 0
    local __nr_varSize = 0
    local arrayLen_1 = #p_data
    if arrayLen_1 > 4096 then error(ERR_SCHEMA) end
    if arrayLen_1 > 4096 then
        error(ERR_SCHEMA)
    end
    __nr_prefixSize += 2
    __nr_varSize += arrayLen_1 * 6
    local __nr_totalSize = 1 + __nr_prefixSize + __nr_varSize
    if __nr_totalSize > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    if RELIABLE_TARGET_IDS[MESSAGE_ID_Net_Records_reliable_1] then FlushReliable(); FlushReliableTargets() end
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
    writeu8(__nr_payload, __nr_base, MESSAGE_ID_Net_Records_reliable_1)
    local __nr_prefix = __nr_base + 1
    local __nr_fixed = __nr_prefix + __nr_prefixSize
    local __nr_var = __nr_fixed
    writeu16(__nr_payload, __nr_prefix, arrayLen_1)
    __nr_prefix += 2
    for arrayIndex_4 = 1, arrayLen_1 do
        writeu16(__nr_payload, __nr_var, p_data[arrayIndex_4].id)
        __nr_var += 2
        writeu16(__nr_payload, __nr_var, p_data[arrayIndex_4].count)
        __nr_var += 2
        writeu8(__nr_payload, __nr_var, p_data[arrayIndex_4].level)
        __nr_var += 1
        writeu8(__nr_payload, __nr_var, p_data[arrayIndex_4].equipped and 1 or 0)
        __nr_var += 1
    end
    RELIABLE_CURSOR = __nr_required
    RELIABLE_QUEUE_SIZE += 1
    RELIABLE_ENDS[RELIABLE_QUEUE_SIZE] = __nr_required
    RELIABLE_IDS[RELIABLE_QUEUE_SIZE] = MESSAGE_ID_Net_Records_reliable_1
    return true
end

function Net_Records_reliable_1.Fire(player: Player, p_data: { KeyedRecord }): boolean
    if typeof(player) ~= "Instance" or not player:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Records_reliable_1(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Records_reliable_1 }
    QueueReliableTarget(player, __nr_record)
    return true
end

function Net_Records_reliable_1.FireList(players: { Player }, p_data: { KeyedRecord }): boolean
    if type(players) ~= "table" then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Records_reliable_1(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Records_reliable_1 }
    for __nr_index = 1, #players do
        local __nr_target = players[__nr_index]
        if typeof(__nr_target) ~= "Instance" or not __nr_target:IsA("Player") then
            error(ERR_TYPE)
        end
        QueueReliableTarget(__nr_target, __nr_record)
    end
    return true
end

function Net_Records_reliable_1.FireExcept(excludedPlayer: Player, p_data: { KeyedRecord }): boolean
    if typeof(excludedPlayer) ~= "Instance" or not excludedPlayer:IsA("Player") then
        error(ERR_TYPE)
    end
    local __nr_payload = Encode_Net_Records_reliable_1(p_data)
    if len(__nr_payload) > MaxBatchBytes then RELIABLE_DROPPED += 1; ReportError("NetRay outgoing message exceeds byte limit"); return false end
    local __nr_record = { __nr_payload, MESSAGE_ID_Net_Records_reliable_1 }
    for _, __nr_target in Players:GetPlayers() do
        if __nr_target ~= excludedPlayer then
            QueueReliableTarget(__nr_target, __nr_record)
        end
    end
    return true
end

APIs[2] = Net_Records_reliable_1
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
Crowd = APIs[1],
Records = APIs[2],
}

Net.StepReplication = StepReplication
Net.Stats = Stats
local NetTyped: NetRoot = Net

return table.freeze(NetTyped)
