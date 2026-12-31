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

export type TargetState = {
    hp: u8,
    pos: Vector3,
}

export type Net_Targets_reliable_Args = () -> (any, { TargetState })
export type Net_Targets_reliable_TupleHandler = (any, { TargetState }) -> ()
export type Net_Targets_reliable_ClientEventCallback = (v1: any, v2: { TargetState }) -> ()
export type Net_Targets_reliable_ServerEventCallback = (player: Player, v1: any, v2: { TargetState }) -> ()
export type Net_Targets_reliable_ClientApi = {
    On: (Net_Targets_reliable_ClientEventCallback) -> Connection,
}
export type Net_Targets_reliable_ServerApi = {
    Fire: (Player, any, { TargetState }) -> boolean,
    FireAll: (any, { TargetState }) -> boolean,
    FireList: ({ Player }, any, { TargetState }) -> boolean,
    FireExcept: (Player, any, { TargetState }) -> boolean,
}

export type Net_Hit_reliable_Args = () -> (Instance, Vector3, Vector3, u8)
export type Net_Hit_reliable_TupleHandler = (Instance, Vector3, Vector3, u8) -> ()
export type Net_Hit_reliable_ClientEventCallback = (v1: Instance, v2: Vector3, v3: Vector3, v4: u8) -> ()
export type Net_Hit_reliable_ServerEventCallback = (player: Player, v1: Instance, v2: Vector3, v3: Vector3, v4: u8) -> ()
export type Net_Hit_reliable_ClientApi = {
    Fire: (Instance, Vector3, Vector3, u8) -> boolean,
}
export type Net_Hit_reliable_ServerApi = {
    On: (Net_Hit_reliable_ServerEventCallback) -> Connection,
}

export type NetClient = {
Targets: Net_Targets_reliable_ClientApi,
Hit: Net_Hit_reliable_ClientApi,
StepReplication: () -> (),
Stats: NetStats,
}

export type NetServer = {
Targets: Net_Targets_reliable_ServerApi,
Hit: Net_Hit_reliable_ServerApi,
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
    TargetState = ({} :: any) :: TargetState,
    Net_Targets_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Targets_reliable_ClientEventCallback,
    Net_Targets_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Targets_reliable_ServerEventCallback,
    Net_Targets_reliable_ClientApi = ({} :: any) :: Net_Targets_reliable_ClientApi,
    Net_Targets_reliable_ServerApi = ({} :: any) :: Net_Targets_reliable_ServerApi,
    Net_Hit_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Hit_reliable_ClientEventCallback,
    Net_Hit_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Hit_reliable_ServerEventCallback,
    Net_Hit_reliable_ClientApi = ({} :: any) :: Net_Hit_reliable_ClientApi,
    Net_Hit_reliable_ServerApi = ({} :: any) :: Net_Hit_reliable_ServerApi,
    NetClient = ({} :: any) :: NetClient,
    NetServer = ({} :: any) :: NetServer,
    Net = ({} :: any) :: Net,
}

return table.freeze(Types)

