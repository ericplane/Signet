--!strict
--!native
--!optimize 2
-- Name: Types
-- Purpose: Generated Luau types for NetRay schema
-- Generated-by: NetRay-Compiler

export type TypeBranding = "Off" | "On"
export type ActiveTypeBranding = "Off"
export type Brand<T, B> = T & { __brand: B }
export type u8 = number
export type i8 = number
export type u16 = number
export type i16 = number
export type u32 = number
export type i32 = number
export type f16 = number
export type f32 = number
export type f64 = number

export type Connection = {
    Connected: boolean,
    Disconnect: (self: Connection) -> (),
}

export type EventSender1<T> = {
    Fire: (T) -> boolean,
}
export type EventReceiver1<T> = {
    On: ((T) -> ()) -> Connection,
}
export type EventDuplex1<T> = EventSender1<T> & EventReceiver1<T>

export type NetStats = {
    GetReliableDropped: () -> number,
    GetUnreliableDropped: () -> number,
    GetReliableQueueSize: () -> number,
    GetUnreliableQueueSize: () -> number,
}

export type CrowdState = {
    id: u16,
    seq: u16,
    pos: Vector3,
    yaw: f16,
}

export type KeyedRecord = {
    id: u16,
    count: u16,
    level: u8,
    equipped: boolean,
}

export type Net_Crowd_unreliable_Args = () -> CrowdState
export type Net_Crowd_unreliable_TupleHandler = (CrowdState) -> ()
export type Net_Crowd_unreliable_ClientEventCallback = (data: CrowdState) -> ()
export type Net_Crowd_unreliable_ServerEventCallback = (player: Player, data: CrowdState) -> ()
export type Net_Crowd_unreliable_ClientApi = {
    On: (Net_Crowd_unreliable_ClientEventCallback) -> Connection,
}
export type Net_Crowd_unreliable_ServerApi = {
    Fire: (Player, CrowdState) -> boolean,
    FireAll: (CrowdState) -> boolean,
    FireList: ({ Player }, CrowdState) -> boolean,
    FireExcept: (Player, CrowdState) -> boolean,
}

export type Net_Records_reliable_Args = () -> { KeyedRecord }
export type Net_Records_reliable_TupleHandler = ({ KeyedRecord }) -> ()
export type Net_Records_reliable_ClientEventCallback = (data: { KeyedRecord }) -> ()
export type Net_Records_reliable_ServerEventCallback = (player: Player, data: { KeyedRecord }) -> ()
export type Net_Records_reliable_ClientApi = {
    On: (Net_Records_reliable_ClientEventCallback) -> Connection,
}
export type Net_Records_reliable_ServerApi = {
    Fire: (Player, { KeyedRecord }) -> boolean,
    FireAll: ({ KeyedRecord }) -> boolean,
    FireList: ({ Player }, { KeyedRecord }) -> boolean,
    FireExcept: (Player, { KeyedRecord }) -> boolean,
}

export type NetClient = {
Crowd: Net_Crowd_unreliable_ClientApi,
Records: Net_Records_reliable_ClientApi,
StepReplication: () -> (),
Stats: NetStats,
}

export type NetServer = {
Crowd: Net_Crowd_unreliable_ServerApi,
Records: Net_Records_reliable_ServerApi,
StepReplication: () -> (),
Stats: NetStats,
}

export type Net = NetClient | NetServer

local Types = {
    u8 = (0 :: any) :: u8,
    i8 = (0 :: any) :: i8,
    u16 = (0 :: any) :: u16,
    i16 = (0 :: any) :: i16,
    u32 = (0 :: any) :: u32,
    i32 = (0 :: any) :: i32,
    f16 = (0 :: any) :: f16,
    f32 = (0 :: any) :: f32,
    f64 = (0 :: any) :: f64,
    Connection = ({ Connected = true, Disconnect = function(_self) end } :: any) :: Connection,
    NetStats = ({ GetReliableDropped = function() return 0 end, GetUnreliableDropped = function() return 0 end, GetReliableQueueSize = function() return 0 end, GetUnreliableQueueSize = function() return 0 end } :: any) :: NetStats,
    CrowdState = ({} :: any) :: CrowdState,
    KeyedRecord = ({} :: any) :: KeyedRecord,
    Net_Crowd_unreliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Crowd_unreliable_ClientEventCallback,
    Net_Crowd_unreliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Crowd_unreliable_ServerEventCallback,
    Net_Crowd_unreliable_ClientApi = ({} :: any) :: Net_Crowd_unreliable_ClientApi,
    Net_Crowd_unreliable_ServerApi = ({} :: any) :: Net_Crowd_unreliable_ServerApi,
    Net_Records_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Records_reliable_ClientEventCallback,
    Net_Records_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Records_reliable_ServerEventCallback,
    Net_Records_reliable_ClientApi = ({} :: any) :: Net_Records_reliable_ClientApi,
    Net_Records_reliable_ServerApi = ({} :: any) :: Net_Records_reliable_ServerApi,
    NetClient = ({} :: any) :: NetClient,
    NetServer = ({} :: any) :: NetServer,
    Net = ({} :: any) :: Net,
}

return table.freeze(Types)

