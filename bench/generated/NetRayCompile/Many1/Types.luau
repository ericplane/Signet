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

export type Net_Event001Down_reliable_Args = () -> (u16, f32)
export type Net_Event001Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event001Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event001Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event001Down_reliable_ClientApi = {
    On: (Net_Event001Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event001Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event001Up_reliable_Args = () -> (u16, f32)
export type Net_Event001Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event001Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event001Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event001Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event001Up_reliable_ServerApi = {
    On: (Net_Event001Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event002Down_reliable_Args = () -> (u16, f32)
export type Net_Event002Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event002Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event002Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event002Down_reliable_ClientApi = {
    On: (Net_Event002Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event002Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event002Up_reliable_Args = () -> (u16, f32)
export type Net_Event002Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event002Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event002Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event002Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event002Up_reliable_ServerApi = {
    On: (Net_Event002Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event003Down_reliable_Args = () -> (u16, f32)
export type Net_Event003Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event003Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event003Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event003Down_reliable_ClientApi = {
    On: (Net_Event003Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event003Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event003Up_reliable_Args = () -> (u16, f32)
export type Net_Event003Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event003Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event003Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event003Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event003Up_reliable_ServerApi = {
    On: (Net_Event003Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event004Down_reliable_Args = () -> (u16, f32)
export type Net_Event004Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event004Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event004Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event004Down_reliable_ClientApi = {
    On: (Net_Event004Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event004Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event004Up_reliable_Args = () -> (u16, f32)
export type Net_Event004Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event004Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event004Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event004Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event004Up_reliable_ServerApi = {
    On: (Net_Event004Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event005Down_reliable_Args = () -> (u16, f32)
export type Net_Event005Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event005Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event005Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event005Down_reliable_ClientApi = {
    On: (Net_Event005Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event005Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event005Up_reliable_Args = () -> (u16, f32)
export type Net_Event005Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event005Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event005Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event005Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event005Up_reliable_ServerApi = {
    On: (Net_Event005Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event006Down_reliable_Args = () -> (u16, f32)
export type Net_Event006Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event006Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event006Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event006Down_reliable_ClientApi = {
    On: (Net_Event006Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event006Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event006Up_reliable_Args = () -> (u16, f32)
export type Net_Event006Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event006Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event006Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event006Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event006Up_reliable_ServerApi = {
    On: (Net_Event006Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event007Down_reliable_Args = () -> (u16, f32)
export type Net_Event007Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event007Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event007Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event007Down_reliable_ClientApi = {
    On: (Net_Event007Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event007Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event007Up_reliable_Args = () -> (u16, f32)
export type Net_Event007Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event007Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event007Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event007Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event007Up_reliable_ServerApi = {
    On: (Net_Event007Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event008Down_reliable_Args = () -> (u16, f32)
export type Net_Event008Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event008Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event008Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event008Down_reliable_ClientApi = {
    On: (Net_Event008Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event008Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event008Up_reliable_Args = () -> (u16, f32)
export type Net_Event008Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event008Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event008Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event008Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event008Up_reliable_ServerApi = {
    On: (Net_Event008Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event009Down_reliable_Args = () -> (u16, f32)
export type Net_Event009Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event009Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event009Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event009Down_reliable_ClientApi = {
    On: (Net_Event009Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event009Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event009Up_reliable_Args = () -> (u16, f32)
export type Net_Event009Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event009Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event009Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event009Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event009Up_reliable_ServerApi = {
    On: (Net_Event009Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event010Down_reliable_Args = () -> (u16, f32)
export type Net_Event010Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event010Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event010Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event010Down_reliable_ClientApi = {
    On: (Net_Event010Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event010Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event010Up_reliable_Args = () -> (u16, f32)
export type Net_Event010Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event010Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event010Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event010Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event010Up_reliable_ServerApi = {
    On: (Net_Event010Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event011Down_reliable_Args = () -> (u16, f32)
export type Net_Event011Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event011Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event011Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event011Down_reliable_ClientApi = {
    On: (Net_Event011Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event011Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event011Up_reliable_Args = () -> (u16, f32)
export type Net_Event011Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event011Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event011Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event011Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event011Up_reliable_ServerApi = {
    On: (Net_Event011Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event012Down_reliable_Args = () -> (u16, f32)
export type Net_Event012Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event012Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event012Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event012Down_reliable_ClientApi = {
    On: (Net_Event012Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event012Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event012Up_reliable_Args = () -> (u16, f32)
export type Net_Event012Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event012Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event012Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event012Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event012Up_reliable_ServerApi = {
    On: (Net_Event012Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event013Down_reliable_Args = () -> (u16, f32)
export type Net_Event013Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event013Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event013Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event013Down_reliable_ClientApi = {
    On: (Net_Event013Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event013Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event013Up_reliable_Args = () -> (u16, f32)
export type Net_Event013Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event013Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event013Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event013Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event013Up_reliable_ServerApi = {
    On: (Net_Event013Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event014Down_reliable_Args = () -> (u16, f32)
export type Net_Event014Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event014Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event014Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event014Down_reliable_ClientApi = {
    On: (Net_Event014Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event014Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event014Up_reliable_Args = () -> (u16, f32)
export type Net_Event014Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event014Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event014Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event014Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event014Up_reliable_ServerApi = {
    On: (Net_Event014Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event015Down_reliable_Args = () -> (u16, f32)
export type Net_Event015Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event015Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event015Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event015Down_reliable_ClientApi = {
    On: (Net_Event015Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event015Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event015Up_reliable_Args = () -> (u16, f32)
export type Net_Event015Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event015Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event015Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event015Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event015Up_reliable_ServerApi = {
    On: (Net_Event015Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event016Down_reliable_Args = () -> (u16, f32)
export type Net_Event016Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event016Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event016Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event016Down_reliable_ClientApi = {
    On: (Net_Event016Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event016Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event016Up_reliable_Args = () -> (u16, f32)
export type Net_Event016Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event016Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event016Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event016Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event016Up_reliable_ServerApi = {
    On: (Net_Event016Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event017Down_reliable_Args = () -> (u16, f32)
export type Net_Event017Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event017Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event017Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event017Down_reliable_ClientApi = {
    On: (Net_Event017Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event017Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event017Up_reliable_Args = () -> (u16, f32)
export type Net_Event017Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event017Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event017Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event017Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event017Up_reliable_ServerApi = {
    On: (Net_Event017Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event018Down_reliable_Args = () -> (u16, f32)
export type Net_Event018Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event018Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event018Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event018Down_reliable_ClientApi = {
    On: (Net_Event018Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event018Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event018Up_reliable_Args = () -> (u16, f32)
export type Net_Event018Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event018Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event018Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event018Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event018Up_reliable_ServerApi = {
    On: (Net_Event018Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event019Down_reliable_Args = () -> (u16, f32)
export type Net_Event019Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event019Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event019Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event019Down_reliable_ClientApi = {
    On: (Net_Event019Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event019Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event019Up_reliable_Args = () -> (u16, f32)
export type Net_Event019Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event019Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event019Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event019Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event019Up_reliable_ServerApi = {
    On: (Net_Event019Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event020Down_reliable_Args = () -> (u16, f32)
export type Net_Event020Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event020Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event020Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event020Down_reliable_ClientApi = {
    On: (Net_Event020Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event020Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event020Up_reliable_Args = () -> (u16, f32)
export type Net_Event020Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event020Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event020Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event020Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event020Up_reliable_ServerApi = {
    On: (Net_Event020Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event021Down_reliable_Args = () -> (u16, f32)
export type Net_Event021Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event021Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event021Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event021Down_reliable_ClientApi = {
    On: (Net_Event021Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event021Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event021Up_reliable_Args = () -> (u16, f32)
export type Net_Event021Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event021Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event021Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event021Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event021Up_reliable_ServerApi = {
    On: (Net_Event021Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event022Down_reliable_Args = () -> (u16, f32)
export type Net_Event022Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event022Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event022Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event022Down_reliable_ClientApi = {
    On: (Net_Event022Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event022Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event022Up_reliable_Args = () -> (u16, f32)
export type Net_Event022Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event022Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event022Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event022Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event022Up_reliable_ServerApi = {
    On: (Net_Event022Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event023Down_reliable_Args = () -> (u16, f32)
export type Net_Event023Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event023Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event023Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event023Down_reliable_ClientApi = {
    On: (Net_Event023Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event023Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event023Up_reliable_Args = () -> (u16, f32)
export type Net_Event023Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event023Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event023Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event023Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event023Up_reliable_ServerApi = {
    On: (Net_Event023Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event024Down_reliable_Args = () -> (u16, f32)
export type Net_Event024Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event024Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event024Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event024Down_reliable_ClientApi = {
    On: (Net_Event024Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event024Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event024Up_reliable_Args = () -> (u16, f32)
export type Net_Event024Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event024Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event024Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event024Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event024Up_reliable_ServerApi = {
    On: (Net_Event024Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event025Down_reliable_Args = () -> (u16, f32)
export type Net_Event025Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event025Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event025Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event025Down_reliable_ClientApi = {
    On: (Net_Event025Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event025Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event025Up_reliable_Args = () -> (u16, f32)
export type Net_Event025Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event025Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event025Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event025Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event025Up_reliable_ServerApi = {
    On: (Net_Event025Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event026Down_reliable_Args = () -> (u16, f32)
export type Net_Event026Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event026Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event026Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event026Down_reliable_ClientApi = {
    On: (Net_Event026Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event026Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event026Up_reliable_Args = () -> (u16, f32)
export type Net_Event026Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event026Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event026Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event026Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event026Up_reliable_ServerApi = {
    On: (Net_Event026Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event027Down_reliable_Args = () -> (u16, f32)
export type Net_Event027Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event027Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event027Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event027Down_reliable_ClientApi = {
    On: (Net_Event027Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event027Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event027Up_reliable_Args = () -> (u16, f32)
export type Net_Event027Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event027Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event027Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event027Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event027Up_reliable_ServerApi = {
    On: (Net_Event027Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event028Down_reliable_Args = () -> (u16, f32)
export type Net_Event028Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event028Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event028Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event028Down_reliable_ClientApi = {
    On: (Net_Event028Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event028Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event028Up_reliable_Args = () -> (u16, f32)
export type Net_Event028Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event028Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event028Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event028Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event028Up_reliable_ServerApi = {
    On: (Net_Event028Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event029Down_reliable_Args = () -> (u16, f32)
export type Net_Event029Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event029Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event029Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event029Down_reliable_ClientApi = {
    On: (Net_Event029Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event029Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event029Up_reliable_Args = () -> (u16, f32)
export type Net_Event029Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event029Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event029Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event029Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event029Up_reliable_ServerApi = {
    On: (Net_Event029Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event030Down_reliable_Args = () -> (u16, f32)
export type Net_Event030Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event030Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event030Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event030Down_reliable_ClientApi = {
    On: (Net_Event030Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event030Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event030Up_reliable_Args = () -> (u16, f32)
export type Net_Event030Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event030Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event030Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event030Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event030Up_reliable_ServerApi = {
    On: (Net_Event030Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event031Down_reliable_Args = () -> (u16, f32)
export type Net_Event031Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event031Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event031Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event031Down_reliable_ClientApi = {
    On: (Net_Event031Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event031Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event031Up_reliable_Args = () -> (u16, f32)
export type Net_Event031Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event031Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event031Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event031Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event031Up_reliable_ServerApi = {
    On: (Net_Event031Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event032Down_reliable_Args = () -> (u16, f32)
export type Net_Event032Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event032Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event032Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event032Down_reliable_ClientApi = {
    On: (Net_Event032Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event032Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event032Up_reliable_Args = () -> (u16, f32)
export type Net_Event032Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event032Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event032Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event032Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event032Up_reliable_ServerApi = {
    On: (Net_Event032Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event033Down_reliable_Args = () -> (u16, f32)
export type Net_Event033Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event033Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event033Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event033Down_reliable_ClientApi = {
    On: (Net_Event033Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event033Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event033Up_reliable_Args = () -> (u16, f32)
export type Net_Event033Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event033Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event033Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event033Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event033Up_reliable_ServerApi = {
    On: (Net_Event033Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event034Down_reliable_Args = () -> (u16, f32)
export type Net_Event034Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event034Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event034Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event034Down_reliable_ClientApi = {
    On: (Net_Event034Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event034Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event034Up_reliable_Args = () -> (u16, f32)
export type Net_Event034Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event034Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event034Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event034Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event034Up_reliable_ServerApi = {
    On: (Net_Event034Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event035Down_reliable_Args = () -> (u16, f32)
export type Net_Event035Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event035Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event035Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event035Down_reliable_ClientApi = {
    On: (Net_Event035Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event035Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event035Up_reliable_Args = () -> (u16, f32)
export type Net_Event035Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event035Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event035Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event035Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event035Up_reliable_ServerApi = {
    On: (Net_Event035Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event036Down_reliable_Args = () -> (u16, f32)
export type Net_Event036Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event036Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event036Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event036Down_reliable_ClientApi = {
    On: (Net_Event036Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event036Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event036Up_reliable_Args = () -> (u16, f32)
export type Net_Event036Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event036Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event036Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event036Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event036Up_reliable_ServerApi = {
    On: (Net_Event036Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event037Down_reliable_Args = () -> (u16, f32)
export type Net_Event037Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event037Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event037Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event037Down_reliable_ClientApi = {
    On: (Net_Event037Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event037Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event037Up_reliable_Args = () -> (u16, f32)
export type Net_Event037Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event037Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event037Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event037Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event037Up_reliable_ServerApi = {
    On: (Net_Event037Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event038Down_reliable_Args = () -> (u16, f32)
export type Net_Event038Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event038Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event038Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event038Down_reliable_ClientApi = {
    On: (Net_Event038Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event038Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event038Up_reliable_Args = () -> (u16, f32)
export type Net_Event038Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event038Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event038Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event038Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event038Up_reliable_ServerApi = {
    On: (Net_Event038Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event039Down_reliable_Args = () -> (u16, f32)
export type Net_Event039Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event039Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event039Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event039Down_reliable_ClientApi = {
    On: (Net_Event039Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event039Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event039Up_reliable_Args = () -> (u16, f32)
export type Net_Event039Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event039Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event039Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event039Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event039Up_reliable_ServerApi = {
    On: (Net_Event039Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event040Down_reliable_Args = () -> (u16, f32)
export type Net_Event040Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event040Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event040Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event040Down_reliable_ClientApi = {
    On: (Net_Event040Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event040Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event040Up_reliable_Args = () -> (u16, f32)
export type Net_Event040Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event040Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event040Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event040Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event040Up_reliable_ServerApi = {
    On: (Net_Event040Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event041Down_reliable_Args = () -> (u16, f32)
export type Net_Event041Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event041Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event041Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event041Down_reliable_ClientApi = {
    On: (Net_Event041Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event041Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event041Up_reliable_Args = () -> (u16, f32)
export type Net_Event041Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event041Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event041Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event041Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event041Up_reliable_ServerApi = {
    On: (Net_Event041Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event042Down_reliable_Args = () -> (u16, f32)
export type Net_Event042Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event042Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event042Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event042Down_reliable_ClientApi = {
    On: (Net_Event042Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event042Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event042Up_reliable_Args = () -> (u16, f32)
export type Net_Event042Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event042Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event042Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event042Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event042Up_reliable_ServerApi = {
    On: (Net_Event042Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event043Down_reliable_Args = () -> (u16, f32)
export type Net_Event043Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event043Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event043Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event043Down_reliable_ClientApi = {
    On: (Net_Event043Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event043Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event043Up_reliable_Args = () -> (u16, f32)
export type Net_Event043Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event043Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event043Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event043Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event043Up_reliable_ServerApi = {
    On: (Net_Event043Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event044Down_reliable_Args = () -> (u16, f32)
export type Net_Event044Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event044Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event044Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event044Down_reliable_ClientApi = {
    On: (Net_Event044Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event044Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event044Up_reliable_Args = () -> (u16, f32)
export type Net_Event044Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event044Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event044Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event044Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event044Up_reliable_ServerApi = {
    On: (Net_Event044Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event045Down_reliable_Args = () -> (u16, f32)
export type Net_Event045Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event045Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event045Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event045Down_reliable_ClientApi = {
    On: (Net_Event045Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event045Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event045Up_reliable_Args = () -> (u16, f32)
export type Net_Event045Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event045Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event045Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event045Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event045Up_reliable_ServerApi = {
    On: (Net_Event045Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event046Down_reliable_Args = () -> (u16, f32)
export type Net_Event046Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event046Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event046Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event046Down_reliable_ClientApi = {
    On: (Net_Event046Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event046Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event046Up_reliable_Args = () -> (u16, f32)
export type Net_Event046Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event046Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event046Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event046Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event046Up_reliable_ServerApi = {
    On: (Net_Event046Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event047Down_reliable_Args = () -> (u16, f32)
export type Net_Event047Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event047Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event047Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event047Down_reliable_ClientApi = {
    On: (Net_Event047Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event047Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event047Up_reliable_Args = () -> (u16, f32)
export type Net_Event047Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event047Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event047Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event047Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event047Up_reliable_ServerApi = {
    On: (Net_Event047Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event048Down_reliable_Args = () -> (u16, f32)
export type Net_Event048Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event048Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event048Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event048Down_reliable_ClientApi = {
    On: (Net_Event048Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event048Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event048Up_reliable_Args = () -> (u16, f32)
export type Net_Event048Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event048Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event048Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event048Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event048Up_reliable_ServerApi = {
    On: (Net_Event048Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event049Down_reliable_Args = () -> (u16, f32)
export type Net_Event049Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event049Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event049Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event049Down_reliable_ClientApi = {
    On: (Net_Event049Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event049Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event049Up_reliable_Args = () -> (u16, f32)
export type Net_Event049Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event049Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event049Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event049Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event049Up_reliable_ServerApi = {
    On: (Net_Event049Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event050Down_reliable_Args = () -> (u16, f32)
export type Net_Event050Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event050Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event050Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event050Down_reliable_ClientApi = {
    On: (Net_Event050Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event050Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event050Up_reliable_Args = () -> (u16, f32)
export type Net_Event050Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event050Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event050Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event050Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event050Up_reliable_ServerApi = {
    On: (Net_Event050Up_reliable_ServerEventCallback) -> Connection,
}

export type NetClient = {
Event001Down: Net_Event001Down_reliable_ClientApi,
Event001Up: Net_Event001Up_reliable_ClientApi,
Event002Down: Net_Event002Down_reliable_ClientApi,
Event002Up: Net_Event002Up_reliable_ClientApi,
Event003Down: Net_Event003Down_reliable_ClientApi,
Event003Up: Net_Event003Up_reliable_ClientApi,
Event004Down: Net_Event004Down_reliable_ClientApi,
Event004Up: Net_Event004Up_reliable_ClientApi,
Event005Down: Net_Event005Down_reliable_ClientApi,
Event005Up: Net_Event005Up_reliable_ClientApi,
Event006Down: Net_Event006Down_reliable_ClientApi,
Event006Up: Net_Event006Up_reliable_ClientApi,
Event007Down: Net_Event007Down_reliable_ClientApi,
Event007Up: Net_Event007Up_reliable_ClientApi,
Event008Down: Net_Event008Down_reliable_ClientApi,
Event008Up: Net_Event008Up_reliable_ClientApi,
Event009Down: Net_Event009Down_reliable_ClientApi,
Event009Up: Net_Event009Up_reliable_ClientApi,
Event010Down: Net_Event010Down_reliable_ClientApi,
Event010Up: Net_Event010Up_reliable_ClientApi,
Event011Down: Net_Event011Down_reliable_ClientApi,
Event011Up: Net_Event011Up_reliable_ClientApi,
Event012Down: Net_Event012Down_reliable_ClientApi,
Event012Up: Net_Event012Up_reliable_ClientApi,
Event013Down: Net_Event013Down_reliable_ClientApi,
Event013Up: Net_Event013Up_reliable_ClientApi,
Event014Down: Net_Event014Down_reliable_ClientApi,
Event014Up: Net_Event014Up_reliable_ClientApi,
Event015Down: Net_Event015Down_reliable_ClientApi,
Event015Up: Net_Event015Up_reliable_ClientApi,
Event016Down: Net_Event016Down_reliable_ClientApi,
Event016Up: Net_Event016Up_reliable_ClientApi,
Event017Down: Net_Event017Down_reliable_ClientApi,
Event017Up: Net_Event017Up_reliable_ClientApi,
Event018Down: Net_Event018Down_reliable_ClientApi,
Event018Up: Net_Event018Up_reliable_ClientApi,
Event019Down: Net_Event019Down_reliable_ClientApi,
Event019Up: Net_Event019Up_reliable_ClientApi,
Event020Down: Net_Event020Down_reliable_ClientApi,
Event020Up: Net_Event020Up_reliable_ClientApi,
Event021Down: Net_Event021Down_reliable_ClientApi,
Event021Up: Net_Event021Up_reliable_ClientApi,
Event022Down: Net_Event022Down_reliable_ClientApi,
Event022Up: Net_Event022Up_reliable_ClientApi,
Event023Down: Net_Event023Down_reliable_ClientApi,
Event023Up: Net_Event023Up_reliable_ClientApi,
Event024Down: Net_Event024Down_reliable_ClientApi,
Event024Up: Net_Event024Up_reliable_ClientApi,
Event025Down: Net_Event025Down_reliable_ClientApi,
Event025Up: Net_Event025Up_reliable_ClientApi,
Event026Down: Net_Event026Down_reliable_ClientApi,
Event026Up: Net_Event026Up_reliable_ClientApi,
Event027Down: Net_Event027Down_reliable_ClientApi,
Event027Up: Net_Event027Up_reliable_ClientApi,
Event028Down: Net_Event028Down_reliable_ClientApi,
Event028Up: Net_Event028Up_reliable_ClientApi,
Event029Down: Net_Event029Down_reliable_ClientApi,
Event029Up: Net_Event029Up_reliable_ClientApi,
Event030Down: Net_Event030Down_reliable_ClientApi,
Event030Up: Net_Event030Up_reliable_ClientApi,
Event031Down: Net_Event031Down_reliable_ClientApi,
Event031Up: Net_Event031Up_reliable_ClientApi,
Event032Down: Net_Event032Down_reliable_ClientApi,
Event032Up: Net_Event032Up_reliable_ClientApi,
Event033Down: Net_Event033Down_reliable_ClientApi,
Event033Up: Net_Event033Up_reliable_ClientApi,
Event034Down: Net_Event034Down_reliable_ClientApi,
Event034Up: Net_Event034Up_reliable_ClientApi,
Event035Down: Net_Event035Down_reliable_ClientApi,
Event035Up: Net_Event035Up_reliable_ClientApi,
Event036Down: Net_Event036Down_reliable_ClientApi,
Event036Up: Net_Event036Up_reliable_ClientApi,
Event037Down: Net_Event037Down_reliable_ClientApi,
Event037Up: Net_Event037Up_reliable_ClientApi,
Event038Down: Net_Event038Down_reliable_ClientApi,
Event038Up: Net_Event038Up_reliable_ClientApi,
Event039Down: Net_Event039Down_reliable_ClientApi,
Event039Up: Net_Event039Up_reliable_ClientApi,
Event040Down: Net_Event040Down_reliable_ClientApi,
Event040Up: Net_Event040Up_reliable_ClientApi,
Event041Down: Net_Event041Down_reliable_ClientApi,
Event041Up: Net_Event041Up_reliable_ClientApi,
Event042Down: Net_Event042Down_reliable_ClientApi,
Event042Up: Net_Event042Up_reliable_ClientApi,
Event043Down: Net_Event043Down_reliable_ClientApi,
Event043Up: Net_Event043Up_reliable_ClientApi,
Event044Down: Net_Event044Down_reliable_ClientApi,
Event044Up: Net_Event044Up_reliable_ClientApi,
Event045Down: Net_Event045Down_reliable_ClientApi,
Event045Up: Net_Event045Up_reliable_ClientApi,
Event046Down: Net_Event046Down_reliable_ClientApi,
Event046Up: Net_Event046Up_reliable_ClientApi,
Event047Down: Net_Event047Down_reliable_ClientApi,
Event047Up: Net_Event047Up_reliable_ClientApi,
Event048Down: Net_Event048Down_reliable_ClientApi,
Event048Up: Net_Event048Up_reliable_ClientApi,
Event049Down: Net_Event049Down_reliable_ClientApi,
Event049Up: Net_Event049Up_reliable_ClientApi,
Event050Down: Net_Event050Down_reliable_ClientApi,
Event050Up: Net_Event050Up_reliable_ClientApi,
StepReplication: () -> (),
Stats: NetStats,
}

export type NetServer = {
Event001Down: Net_Event001Down_reliable_ServerApi,
Event001Up: Net_Event001Up_reliable_ServerApi,
Event002Down: Net_Event002Down_reliable_ServerApi,
Event002Up: Net_Event002Up_reliable_ServerApi,
Event003Down: Net_Event003Down_reliable_ServerApi,
Event003Up: Net_Event003Up_reliable_ServerApi,
Event004Down: Net_Event004Down_reliable_ServerApi,
Event004Up: Net_Event004Up_reliable_ServerApi,
Event005Down: Net_Event005Down_reliable_ServerApi,
Event005Up: Net_Event005Up_reliable_ServerApi,
Event006Down: Net_Event006Down_reliable_ServerApi,
Event006Up: Net_Event006Up_reliable_ServerApi,
Event007Down: Net_Event007Down_reliable_ServerApi,
Event007Up: Net_Event007Up_reliable_ServerApi,
Event008Down: Net_Event008Down_reliable_ServerApi,
Event008Up: Net_Event008Up_reliable_ServerApi,
Event009Down: Net_Event009Down_reliable_ServerApi,
Event009Up: Net_Event009Up_reliable_ServerApi,
Event010Down: Net_Event010Down_reliable_ServerApi,
Event010Up: Net_Event010Up_reliable_ServerApi,
Event011Down: Net_Event011Down_reliable_ServerApi,
Event011Up: Net_Event011Up_reliable_ServerApi,
Event012Down: Net_Event012Down_reliable_ServerApi,
Event012Up: Net_Event012Up_reliable_ServerApi,
Event013Down: Net_Event013Down_reliable_ServerApi,
Event013Up: Net_Event013Up_reliable_ServerApi,
Event014Down: Net_Event014Down_reliable_ServerApi,
Event014Up: Net_Event014Up_reliable_ServerApi,
Event015Down: Net_Event015Down_reliable_ServerApi,
Event015Up: Net_Event015Up_reliable_ServerApi,
Event016Down: Net_Event016Down_reliable_ServerApi,
Event016Up: Net_Event016Up_reliable_ServerApi,
Event017Down: Net_Event017Down_reliable_ServerApi,
Event017Up: Net_Event017Up_reliable_ServerApi,
Event018Down: Net_Event018Down_reliable_ServerApi,
Event018Up: Net_Event018Up_reliable_ServerApi,
Event019Down: Net_Event019Down_reliable_ServerApi,
Event019Up: Net_Event019Up_reliable_ServerApi,
Event020Down: Net_Event020Down_reliable_ServerApi,
Event020Up: Net_Event020Up_reliable_ServerApi,
Event021Down: Net_Event021Down_reliable_ServerApi,
Event021Up: Net_Event021Up_reliable_ServerApi,
Event022Down: Net_Event022Down_reliable_ServerApi,
Event022Up: Net_Event022Up_reliable_ServerApi,
Event023Down: Net_Event023Down_reliable_ServerApi,
Event023Up: Net_Event023Up_reliable_ServerApi,
Event024Down: Net_Event024Down_reliable_ServerApi,
Event024Up: Net_Event024Up_reliable_ServerApi,
Event025Down: Net_Event025Down_reliable_ServerApi,
Event025Up: Net_Event025Up_reliable_ServerApi,
Event026Down: Net_Event026Down_reliable_ServerApi,
Event026Up: Net_Event026Up_reliable_ServerApi,
Event027Down: Net_Event027Down_reliable_ServerApi,
Event027Up: Net_Event027Up_reliable_ServerApi,
Event028Down: Net_Event028Down_reliable_ServerApi,
Event028Up: Net_Event028Up_reliable_ServerApi,
Event029Down: Net_Event029Down_reliable_ServerApi,
Event029Up: Net_Event029Up_reliable_ServerApi,
Event030Down: Net_Event030Down_reliable_ServerApi,
Event030Up: Net_Event030Up_reliable_ServerApi,
Event031Down: Net_Event031Down_reliable_ServerApi,
Event031Up: Net_Event031Up_reliable_ServerApi,
Event032Down: Net_Event032Down_reliable_ServerApi,
Event032Up: Net_Event032Up_reliable_ServerApi,
Event033Down: Net_Event033Down_reliable_ServerApi,
Event033Up: Net_Event033Up_reliable_ServerApi,
Event034Down: Net_Event034Down_reliable_ServerApi,
Event034Up: Net_Event034Up_reliable_ServerApi,
Event035Down: Net_Event035Down_reliable_ServerApi,
Event035Up: Net_Event035Up_reliable_ServerApi,
Event036Down: Net_Event036Down_reliable_ServerApi,
Event036Up: Net_Event036Up_reliable_ServerApi,
Event037Down: Net_Event037Down_reliable_ServerApi,
Event037Up: Net_Event037Up_reliable_ServerApi,
Event038Down: Net_Event038Down_reliable_ServerApi,
Event038Up: Net_Event038Up_reliable_ServerApi,
Event039Down: Net_Event039Down_reliable_ServerApi,
Event039Up: Net_Event039Up_reliable_ServerApi,
Event040Down: Net_Event040Down_reliable_ServerApi,
Event040Up: Net_Event040Up_reliable_ServerApi,
Event041Down: Net_Event041Down_reliable_ServerApi,
Event041Up: Net_Event041Up_reliable_ServerApi,
Event042Down: Net_Event042Down_reliable_ServerApi,
Event042Up: Net_Event042Up_reliable_ServerApi,
Event043Down: Net_Event043Down_reliable_ServerApi,
Event043Up: Net_Event043Up_reliable_ServerApi,
Event044Down: Net_Event044Down_reliable_ServerApi,
Event044Up: Net_Event044Up_reliable_ServerApi,
Event045Down: Net_Event045Down_reliable_ServerApi,
Event045Up: Net_Event045Up_reliable_ServerApi,
Event046Down: Net_Event046Down_reliable_ServerApi,
Event046Up: Net_Event046Up_reliable_ServerApi,
Event047Down: Net_Event047Down_reliable_ServerApi,
Event047Up: Net_Event047Up_reliable_ServerApi,
Event048Down: Net_Event048Down_reliable_ServerApi,
Event048Up: Net_Event048Up_reliable_ServerApi,
Event049Down: Net_Event049Down_reliable_ServerApi,
Event049Up: Net_Event049Up_reliable_ServerApi,
Event050Down: Net_Event050Down_reliable_ServerApi,
Event050Up: Net_Event050Up_reliable_ServerApi,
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
    Net_Event001Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event001Down_reliable_ClientEventCallback,
    Net_Event001Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event001Down_reliable_ServerEventCallback,
    Net_Event001Down_reliable_ClientApi = ({} :: any) :: Net_Event001Down_reliable_ClientApi,
    Net_Event001Down_reliable_ServerApi = ({} :: any) :: Net_Event001Down_reliable_ServerApi,
    Net_Event001Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event001Up_reliable_ClientEventCallback,
    Net_Event001Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event001Up_reliable_ServerEventCallback,
    Net_Event001Up_reliable_ClientApi = ({} :: any) :: Net_Event001Up_reliable_ClientApi,
    Net_Event001Up_reliable_ServerApi = ({} :: any) :: Net_Event001Up_reliable_ServerApi,
    Net_Event002Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event002Down_reliable_ClientEventCallback,
    Net_Event002Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event002Down_reliable_ServerEventCallback,
    Net_Event002Down_reliable_ClientApi = ({} :: any) :: Net_Event002Down_reliable_ClientApi,
    Net_Event002Down_reliable_ServerApi = ({} :: any) :: Net_Event002Down_reliable_ServerApi,
    Net_Event002Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event002Up_reliable_ClientEventCallback,
    Net_Event002Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event002Up_reliable_ServerEventCallback,
    Net_Event002Up_reliable_ClientApi = ({} :: any) :: Net_Event002Up_reliable_ClientApi,
    Net_Event002Up_reliable_ServerApi = ({} :: any) :: Net_Event002Up_reliable_ServerApi,
    Net_Event003Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event003Down_reliable_ClientEventCallback,
    Net_Event003Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event003Down_reliable_ServerEventCallback,
    Net_Event003Down_reliable_ClientApi = ({} :: any) :: Net_Event003Down_reliable_ClientApi,
    Net_Event003Down_reliable_ServerApi = ({} :: any) :: Net_Event003Down_reliable_ServerApi,
    Net_Event003Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event003Up_reliable_ClientEventCallback,
    Net_Event003Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event003Up_reliable_ServerEventCallback,
    Net_Event003Up_reliable_ClientApi = ({} :: any) :: Net_Event003Up_reliable_ClientApi,
    Net_Event003Up_reliable_ServerApi = ({} :: any) :: Net_Event003Up_reliable_ServerApi,
    Net_Event004Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event004Down_reliable_ClientEventCallback,
    Net_Event004Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event004Down_reliable_ServerEventCallback,
    Net_Event004Down_reliable_ClientApi = ({} :: any) :: Net_Event004Down_reliable_ClientApi,
    Net_Event004Down_reliable_ServerApi = ({} :: any) :: Net_Event004Down_reliable_ServerApi,
    Net_Event004Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event004Up_reliable_ClientEventCallback,
    Net_Event004Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event004Up_reliable_ServerEventCallback,
    Net_Event004Up_reliable_ClientApi = ({} :: any) :: Net_Event004Up_reliable_ClientApi,
    Net_Event004Up_reliable_ServerApi = ({} :: any) :: Net_Event004Up_reliable_ServerApi,
    Net_Event005Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event005Down_reliable_ClientEventCallback,
    Net_Event005Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event005Down_reliable_ServerEventCallback,
    Net_Event005Down_reliable_ClientApi = ({} :: any) :: Net_Event005Down_reliable_ClientApi,
    Net_Event005Down_reliable_ServerApi = ({} :: any) :: Net_Event005Down_reliable_ServerApi,
    Net_Event005Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event005Up_reliable_ClientEventCallback,
    Net_Event005Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event005Up_reliable_ServerEventCallback,
    Net_Event005Up_reliable_ClientApi = ({} :: any) :: Net_Event005Up_reliable_ClientApi,
    Net_Event005Up_reliable_ServerApi = ({} :: any) :: Net_Event005Up_reliable_ServerApi,
    Net_Event006Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event006Down_reliable_ClientEventCallback,
    Net_Event006Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event006Down_reliable_ServerEventCallback,
    Net_Event006Down_reliable_ClientApi = ({} :: any) :: Net_Event006Down_reliable_ClientApi,
    Net_Event006Down_reliable_ServerApi = ({} :: any) :: Net_Event006Down_reliable_ServerApi,
    Net_Event006Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event006Up_reliable_ClientEventCallback,
    Net_Event006Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event006Up_reliable_ServerEventCallback,
    Net_Event006Up_reliable_ClientApi = ({} :: any) :: Net_Event006Up_reliable_ClientApi,
    Net_Event006Up_reliable_ServerApi = ({} :: any) :: Net_Event006Up_reliable_ServerApi,
    Net_Event007Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event007Down_reliable_ClientEventCallback,
    Net_Event007Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event007Down_reliable_ServerEventCallback,
    Net_Event007Down_reliable_ClientApi = ({} :: any) :: Net_Event007Down_reliable_ClientApi,
    Net_Event007Down_reliable_ServerApi = ({} :: any) :: Net_Event007Down_reliable_ServerApi,
    Net_Event007Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event007Up_reliable_ClientEventCallback,
    Net_Event007Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event007Up_reliable_ServerEventCallback,
    Net_Event007Up_reliable_ClientApi = ({} :: any) :: Net_Event007Up_reliable_ClientApi,
    Net_Event007Up_reliable_ServerApi = ({} :: any) :: Net_Event007Up_reliable_ServerApi,
    Net_Event008Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event008Down_reliable_ClientEventCallback,
    Net_Event008Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event008Down_reliable_ServerEventCallback,
    Net_Event008Down_reliable_ClientApi = ({} :: any) :: Net_Event008Down_reliable_ClientApi,
    Net_Event008Down_reliable_ServerApi = ({} :: any) :: Net_Event008Down_reliable_ServerApi,
    Net_Event008Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event008Up_reliable_ClientEventCallback,
    Net_Event008Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event008Up_reliable_ServerEventCallback,
    Net_Event008Up_reliable_ClientApi = ({} :: any) :: Net_Event008Up_reliable_ClientApi,
    Net_Event008Up_reliable_ServerApi = ({} :: any) :: Net_Event008Up_reliable_ServerApi,
    Net_Event009Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event009Down_reliable_ClientEventCallback,
    Net_Event009Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event009Down_reliable_ServerEventCallback,
    Net_Event009Down_reliable_ClientApi = ({} :: any) :: Net_Event009Down_reliable_ClientApi,
    Net_Event009Down_reliable_ServerApi = ({} :: any) :: Net_Event009Down_reliable_ServerApi,
    Net_Event009Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event009Up_reliable_ClientEventCallback,
    Net_Event009Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event009Up_reliable_ServerEventCallback,
    Net_Event009Up_reliable_ClientApi = ({} :: any) :: Net_Event009Up_reliable_ClientApi,
    Net_Event009Up_reliable_ServerApi = ({} :: any) :: Net_Event009Up_reliable_ServerApi,
    Net_Event010Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event010Down_reliable_ClientEventCallback,
    Net_Event010Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event010Down_reliable_ServerEventCallback,
    Net_Event010Down_reliable_ClientApi = ({} :: any) :: Net_Event010Down_reliable_ClientApi,
    Net_Event010Down_reliable_ServerApi = ({} :: any) :: Net_Event010Down_reliable_ServerApi,
    Net_Event010Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event010Up_reliable_ClientEventCallback,
    Net_Event010Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event010Up_reliable_ServerEventCallback,
    Net_Event010Up_reliable_ClientApi = ({} :: any) :: Net_Event010Up_reliable_ClientApi,
    Net_Event010Up_reliable_ServerApi = ({} :: any) :: Net_Event010Up_reliable_ServerApi,
    Net_Event011Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event011Down_reliable_ClientEventCallback,
    Net_Event011Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event011Down_reliable_ServerEventCallback,
    Net_Event011Down_reliable_ClientApi = ({} :: any) :: Net_Event011Down_reliable_ClientApi,
    Net_Event011Down_reliable_ServerApi = ({} :: any) :: Net_Event011Down_reliable_ServerApi,
    Net_Event011Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event011Up_reliable_ClientEventCallback,
    Net_Event011Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event011Up_reliable_ServerEventCallback,
    Net_Event011Up_reliable_ClientApi = ({} :: any) :: Net_Event011Up_reliable_ClientApi,
    Net_Event011Up_reliable_ServerApi = ({} :: any) :: Net_Event011Up_reliable_ServerApi,
    Net_Event012Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event012Down_reliable_ClientEventCallback,
    Net_Event012Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event012Down_reliable_ServerEventCallback,
    Net_Event012Down_reliable_ClientApi = ({} :: any) :: Net_Event012Down_reliable_ClientApi,
    Net_Event012Down_reliable_ServerApi = ({} :: any) :: Net_Event012Down_reliable_ServerApi,
    Net_Event012Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event012Up_reliable_ClientEventCallback,
    Net_Event012Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event012Up_reliable_ServerEventCallback,
    Net_Event012Up_reliable_ClientApi = ({} :: any) :: Net_Event012Up_reliable_ClientApi,
    Net_Event012Up_reliable_ServerApi = ({} :: any) :: Net_Event012Up_reliable_ServerApi,
    Net_Event013Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event013Down_reliable_ClientEventCallback,
    Net_Event013Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event013Down_reliable_ServerEventCallback,
    Net_Event013Down_reliable_ClientApi = ({} :: any) :: Net_Event013Down_reliable_ClientApi,
    Net_Event013Down_reliable_ServerApi = ({} :: any) :: Net_Event013Down_reliable_ServerApi,
    Net_Event013Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event013Up_reliable_ClientEventCallback,
    Net_Event013Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event013Up_reliable_ServerEventCallback,
    Net_Event013Up_reliable_ClientApi = ({} :: any) :: Net_Event013Up_reliable_ClientApi,
    Net_Event013Up_reliable_ServerApi = ({} :: any) :: Net_Event013Up_reliable_ServerApi,
    Net_Event014Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event014Down_reliable_ClientEventCallback,
    Net_Event014Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event014Down_reliable_ServerEventCallback,
    Net_Event014Down_reliable_ClientApi = ({} :: any) :: Net_Event014Down_reliable_ClientApi,
    Net_Event014Down_reliable_ServerApi = ({} :: any) :: Net_Event014Down_reliable_ServerApi,
    Net_Event014Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event014Up_reliable_ClientEventCallback,
    Net_Event014Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event014Up_reliable_ServerEventCallback,
    Net_Event014Up_reliable_ClientApi = ({} :: any) :: Net_Event014Up_reliable_ClientApi,
    Net_Event014Up_reliable_ServerApi = ({} :: any) :: Net_Event014Up_reliable_ServerApi,
    Net_Event015Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event015Down_reliable_ClientEventCallback,
    Net_Event015Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event015Down_reliable_ServerEventCallback,
    Net_Event015Down_reliable_ClientApi = ({} :: any) :: Net_Event015Down_reliable_ClientApi,
    Net_Event015Down_reliable_ServerApi = ({} :: any) :: Net_Event015Down_reliable_ServerApi,
    Net_Event015Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event015Up_reliable_ClientEventCallback,
    Net_Event015Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event015Up_reliable_ServerEventCallback,
    Net_Event015Up_reliable_ClientApi = ({} :: any) :: Net_Event015Up_reliable_ClientApi,
    Net_Event015Up_reliable_ServerApi = ({} :: any) :: Net_Event015Up_reliable_ServerApi,
    Net_Event016Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event016Down_reliable_ClientEventCallback,
    Net_Event016Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event016Down_reliable_ServerEventCallback,
    Net_Event016Down_reliable_ClientApi = ({} :: any) :: Net_Event016Down_reliable_ClientApi,
    Net_Event016Down_reliable_ServerApi = ({} :: any) :: Net_Event016Down_reliable_ServerApi,
    Net_Event016Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event016Up_reliable_ClientEventCallback,
    Net_Event016Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event016Up_reliable_ServerEventCallback,
    Net_Event016Up_reliable_ClientApi = ({} :: any) :: Net_Event016Up_reliable_ClientApi,
    Net_Event016Up_reliable_ServerApi = ({} :: any) :: Net_Event016Up_reliable_ServerApi,
    Net_Event017Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event017Down_reliable_ClientEventCallback,
    Net_Event017Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event017Down_reliable_ServerEventCallback,
    Net_Event017Down_reliable_ClientApi = ({} :: any) :: Net_Event017Down_reliable_ClientApi,
    Net_Event017Down_reliable_ServerApi = ({} :: any) :: Net_Event017Down_reliable_ServerApi,
    Net_Event017Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event017Up_reliable_ClientEventCallback,
    Net_Event017Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event017Up_reliable_ServerEventCallback,
    Net_Event017Up_reliable_ClientApi = ({} :: any) :: Net_Event017Up_reliable_ClientApi,
    Net_Event017Up_reliable_ServerApi = ({} :: any) :: Net_Event017Up_reliable_ServerApi,
    Net_Event018Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event018Down_reliable_ClientEventCallback,
    Net_Event018Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event018Down_reliable_ServerEventCallback,
    Net_Event018Down_reliable_ClientApi = ({} :: any) :: Net_Event018Down_reliable_ClientApi,
    Net_Event018Down_reliable_ServerApi = ({} :: any) :: Net_Event018Down_reliable_ServerApi,
    Net_Event018Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event018Up_reliable_ClientEventCallback,
    Net_Event018Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event018Up_reliable_ServerEventCallback,
    Net_Event018Up_reliable_ClientApi = ({} :: any) :: Net_Event018Up_reliable_ClientApi,
    Net_Event018Up_reliable_ServerApi = ({} :: any) :: Net_Event018Up_reliable_ServerApi,
    Net_Event019Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event019Down_reliable_ClientEventCallback,
    Net_Event019Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event019Down_reliable_ServerEventCallback,
    Net_Event019Down_reliable_ClientApi = ({} :: any) :: Net_Event019Down_reliable_ClientApi,
    Net_Event019Down_reliable_ServerApi = ({} :: any) :: Net_Event019Down_reliable_ServerApi,
    Net_Event019Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event019Up_reliable_ClientEventCallback,
    Net_Event019Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event019Up_reliable_ServerEventCallback,
    Net_Event019Up_reliable_ClientApi = ({} :: any) :: Net_Event019Up_reliable_ClientApi,
    Net_Event019Up_reliable_ServerApi = ({} :: any) :: Net_Event019Up_reliable_ServerApi,
    Net_Event020Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event020Down_reliable_ClientEventCallback,
    Net_Event020Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event020Down_reliable_ServerEventCallback,
    Net_Event020Down_reliable_ClientApi = ({} :: any) :: Net_Event020Down_reliable_ClientApi,
    Net_Event020Down_reliable_ServerApi = ({} :: any) :: Net_Event020Down_reliable_ServerApi,
    Net_Event020Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event020Up_reliable_ClientEventCallback,
    Net_Event020Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event020Up_reliable_ServerEventCallback,
    Net_Event020Up_reliable_ClientApi = ({} :: any) :: Net_Event020Up_reliable_ClientApi,
    Net_Event020Up_reliable_ServerApi = ({} :: any) :: Net_Event020Up_reliable_ServerApi,
    Net_Event021Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event021Down_reliable_ClientEventCallback,
    Net_Event021Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event021Down_reliable_ServerEventCallback,
    Net_Event021Down_reliable_ClientApi = ({} :: any) :: Net_Event021Down_reliable_ClientApi,
    Net_Event021Down_reliable_ServerApi = ({} :: any) :: Net_Event021Down_reliable_ServerApi,
    Net_Event021Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event021Up_reliable_ClientEventCallback,
    Net_Event021Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event021Up_reliable_ServerEventCallback,
    Net_Event021Up_reliable_ClientApi = ({} :: any) :: Net_Event021Up_reliable_ClientApi,
    Net_Event021Up_reliable_ServerApi = ({} :: any) :: Net_Event021Up_reliable_ServerApi,
    Net_Event022Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event022Down_reliable_ClientEventCallback,
    Net_Event022Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event022Down_reliable_ServerEventCallback,
    Net_Event022Down_reliable_ClientApi = ({} :: any) :: Net_Event022Down_reliable_ClientApi,
    Net_Event022Down_reliable_ServerApi = ({} :: any) :: Net_Event022Down_reliable_ServerApi,
    Net_Event022Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event022Up_reliable_ClientEventCallback,
    Net_Event022Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event022Up_reliable_ServerEventCallback,
    Net_Event022Up_reliable_ClientApi = ({} :: any) :: Net_Event022Up_reliable_ClientApi,
    Net_Event022Up_reliable_ServerApi = ({} :: any) :: Net_Event022Up_reliable_ServerApi,
    Net_Event023Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event023Down_reliable_ClientEventCallback,
    Net_Event023Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event023Down_reliable_ServerEventCallback,
    Net_Event023Down_reliable_ClientApi = ({} :: any) :: Net_Event023Down_reliable_ClientApi,
    Net_Event023Down_reliable_ServerApi = ({} :: any) :: Net_Event023Down_reliable_ServerApi,
    Net_Event023Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event023Up_reliable_ClientEventCallback,
    Net_Event023Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event023Up_reliable_ServerEventCallback,
    Net_Event023Up_reliable_ClientApi = ({} :: any) :: Net_Event023Up_reliable_ClientApi,
    Net_Event023Up_reliable_ServerApi = ({} :: any) :: Net_Event023Up_reliable_ServerApi,
    Net_Event024Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event024Down_reliable_ClientEventCallback,
    Net_Event024Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event024Down_reliable_ServerEventCallback,
    Net_Event024Down_reliable_ClientApi = ({} :: any) :: Net_Event024Down_reliable_ClientApi,
    Net_Event024Down_reliable_ServerApi = ({} :: any) :: Net_Event024Down_reliable_ServerApi,
    Net_Event024Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event024Up_reliable_ClientEventCallback,
    Net_Event024Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event024Up_reliable_ServerEventCallback,
    Net_Event024Up_reliable_ClientApi = ({} :: any) :: Net_Event024Up_reliable_ClientApi,
    Net_Event024Up_reliable_ServerApi = ({} :: any) :: Net_Event024Up_reliable_ServerApi,
    Net_Event025Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event025Down_reliable_ClientEventCallback,
    Net_Event025Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event025Down_reliable_ServerEventCallback,
    Net_Event025Down_reliable_ClientApi = ({} :: any) :: Net_Event025Down_reliable_ClientApi,
    Net_Event025Down_reliable_ServerApi = ({} :: any) :: Net_Event025Down_reliable_ServerApi,
    Net_Event025Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event025Up_reliable_ClientEventCallback,
    Net_Event025Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event025Up_reliable_ServerEventCallback,
    Net_Event025Up_reliable_ClientApi = ({} :: any) :: Net_Event025Up_reliable_ClientApi,
    Net_Event025Up_reliable_ServerApi = ({} :: any) :: Net_Event025Up_reliable_ServerApi,
    Net_Event026Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event026Down_reliable_ClientEventCallback,
    Net_Event026Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event026Down_reliable_ServerEventCallback,
    Net_Event026Down_reliable_ClientApi = ({} :: any) :: Net_Event026Down_reliable_ClientApi,
    Net_Event026Down_reliable_ServerApi = ({} :: any) :: Net_Event026Down_reliable_ServerApi,
    Net_Event026Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event026Up_reliable_ClientEventCallback,
    Net_Event026Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event026Up_reliable_ServerEventCallback,
    Net_Event026Up_reliable_ClientApi = ({} :: any) :: Net_Event026Up_reliable_ClientApi,
    Net_Event026Up_reliable_ServerApi = ({} :: any) :: Net_Event026Up_reliable_ServerApi,
    Net_Event027Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event027Down_reliable_ClientEventCallback,
    Net_Event027Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event027Down_reliable_ServerEventCallback,
    Net_Event027Down_reliable_ClientApi = ({} :: any) :: Net_Event027Down_reliable_ClientApi,
    Net_Event027Down_reliable_ServerApi = ({} :: any) :: Net_Event027Down_reliable_ServerApi,
    Net_Event027Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event027Up_reliable_ClientEventCallback,
    Net_Event027Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event027Up_reliable_ServerEventCallback,
    Net_Event027Up_reliable_ClientApi = ({} :: any) :: Net_Event027Up_reliable_ClientApi,
    Net_Event027Up_reliable_ServerApi = ({} :: any) :: Net_Event027Up_reliable_ServerApi,
    Net_Event028Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event028Down_reliable_ClientEventCallback,
    Net_Event028Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event028Down_reliable_ServerEventCallback,
    Net_Event028Down_reliable_ClientApi = ({} :: any) :: Net_Event028Down_reliable_ClientApi,
    Net_Event028Down_reliable_ServerApi = ({} :: any) :: Net_Event028Down_reliable_ServerApi,
    Net_Event028Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event028Up_reliable_ClientEventCallback,
    Net_Event028Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event028Up_reliable_ServerEventCallback,
    Net_Event028Up_reliable_ClientApi = ({} :: any) :: Net_Event028Up_reliable_ClientApi,
    Net_Event028Up_reliable_ServerApi = ({} :: any) :: Net_Event028Up_reliable_ServerApi,
    Net_Event029Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event029Down_reliable_ClientEventCallback,
    Net_Event029Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event029Down_reliable_ServerEventCallback,
    Net_Event029Down_reliable_ClientApi = ({} :: any) :: Net_Event029Down_reliable_ClientApi,
    Net_Event029Down_reliable_ServerApi = ({} :: any) :: Net_Event029Down_reliable_ServerApi,
    Net_Event029Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event029Up_reliable_ClientEventCallback,
    Net_Event029Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event029Up_reliable_ServerEventCallback,
    Net_Event029Up_reliable_ClientApi = ({} :: any) :: Net_Event029Up_reliable_ClientApi,
    Net_Event029Up_reliable_ServerApi = ({} :: any) :: Net_Event029Up_reliable_ServerApi,
    Net_Event030Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event030Down_reliable_ClientEventCallback,
    Net_Event030Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event030Down_reliable_ServerEventCallback,
    Net_Event030Down_reliable_ClientApi = ({} :: any) :: Net_Event030Down_reliable_ClientApi,
    Net_Event030Down_reliable_ServerApi = ({} :: any) :: Net_Event030Down_reliable_ServerApi,
    Net_Event030Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event030Up_reliable_ClientEventCallback,
    Net_Event030Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event030Up_reliable_ServerEventCallback,
    Net_Event030Up_reliable_ClientApi = ({} :: any) :: Net_Event030Up_reliable_ClientApi,
    Net_Event030Up_reliable_ServerApi = ({} :: any) :: Net_Event030Up_reliable_ServerApi,
    Net_Event031Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event031Down_reliable_ClientEventCallback,
    Net_Event031Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event031Down_reliable_ServerEventCallback,
    Net_Event031Down_reliable_ClientApi = ({} :: any) :: Net_Event031Down_reliable_ClientApi,
    Net_Event031Down_reliable_ServerApi = ({} :: any) :: Net_Event031Down_reliable_ServerApi,
    Net_Event031Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event031Up_reliable_ClientEventCallback,
    Net_Event031Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event031Up_reliable_ServerEventCallback,
    Net_Event031Up_reliable_ClientApi = ({} :: any) :: Net_Event031Up_reliable_ClientApi,
    Net_Event031Up_reliable_ServerApi = ({} :: any) :: Net_Event031Up_reliable_ServerApi,
    Net_Event032Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event032Down_reliable_ClientEventCallback,
    Net_Event032Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event032Down_reliable_ServerEventCallback,
    Net_Event032Down_reliable_ClientApi = ({} :: any) :: Net_Event032Down_reliable_ClientApi,
    Net_Event032Down_reliable_ServerApi = ({} :: any) :: Net_Event032Down_reliable_ServerApi,
    Net_Event032Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event032Up_reliable_ClientEventCallback,
    Net_Event032Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event032Up_reliable_ServerEventCallback,
    Net_Event032Up_reliable_ClientApi = ({} :: any) :: Net_Event032Up_reliable_ClientApi,
    Net_Event032Up_reliable_ServerApi = ({} :: any) :: Net_Event032Up_reliable_ServerApi,
    Net_Event033Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event033Down_reliable_ClientEventCallback,
    Net_Event033Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event033Down_reliable_ServerEventCallback,
    Net_Event033Down_reliable_ClientApi = ({} :: any) :: Net_Event033Down_reliable_ClientApi,
    Net_Event033Down_reliable_ServerApi = ({} :: any) :: Net_Event033Down_reliable_ServerApi,
    Net_Event033Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event033Up_reliable_ClientEventCallback,
    Net_Event033Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event033Up_reliable_ServerEventCallback,
    Net_Event033Up_reliable_ClientApi = ({} :: any) :: Net_Event033Up_reliable_ClientApi,
    Net_Event033Up_reliable_ServerApi = ({} :: any) :: Net_Event033Up_reliable_ServerApi,
    Net_Event034Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event034Down_reliable_ClientEventCallback,
    Net_Event034Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event034Down_reliable_ServerEventCallback,
    Net_Event034Down_reliable_ClientApi = ({} :: any) :: Net_Event034Down_reliable_ClientApi,
    Net_Event034Down_reliable_ServerApi = ({} :: any) :: Net_Event034Down_reliable_ServerApi,
    Net_Event034Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event034Up_reliable_ClientEventCallback,
    Net_Event034Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event034Up_reliable_ServerEventCallback,
    Net_Event034Up_reliable_ClientApi = ({} :: any) :: Net_Event034Up_reliable_ClientApi,
    Net_Event034Up_reliable_ServerApi = ({} :: any) :: Net_Event034Up_reliable_ServerApi,
    Net_Event035Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event035Down_reliable_ClientEventCallback,
    Net_Event035Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event035Down_reliable_ServerEventCallback,
    Net_Event035Down_reliable_ClientApi = ({} :: any) :: Net_Event035Down_reliable_ClientApi,
    Net_Event035Down_reliable_ServerApi = ({} :: any) :: Net_Event035Down_reliable_ServerApi,
    Net_Event035Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event035Up_reliable_ClientEventCallback,
    Net_Event035Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event035Up_reliable_ServerEventCallback,
    Net_Event035Up_reliable_ClientApi = ({} :: any) :: Net_Event035Up_reliable_ClientApi,
    Net_Event035Up_reliable_ServerApi = ({} :: any) :: Net_Event035Up_reliable_ServerApi,
    Net_Event036Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event036Down_reliable_ClientEventCallback,
    Net_Event036Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event036Down_reliable_ServerEventCallback,
    Net_Event036Down_reliable_ClientApi = ({} :: any) :: Net_Event036Down_reliable_ClientApi,
    Net_Event036Down_reliable_ServerApi = ({} :: any) :: Net_Event036Down_reliable_ServerApi,
    Net_Event036Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event036Up_reliable_ClientEventCallback,
    Net_Event036Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event036Up_reliable_ServerEventCallback,
    Net_Event036Up_reliable_ClientApi = ({} :: any) :: Net_Event036Up_reliable_ClientApi,
    Net_Event036Up_reliable_ServerApi = ({} :: any) :: Net_Event036Up_reliable_ServerApi,
    Net_Event037Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event037Down_reliable_ClientEventCallback,
    Net_Event037Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event037Down_reliable_ServerEventCallback,
    Net_Event037Down_reliable_ClientApi = ({} :: any) :: Net_Event037Down_reliable_ClientApi,
    Net_Event037Down_reliable_ServerApi = ({} :: any) :: Net_Event037Down_reliable_ServerApi,
    Net_Event037Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event037Up_reliable_ClientEventCallback,
    Net_Event037Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event037Up_reliable_ServerEventCallback,
    Net_Event037Up_reliable_ClientApi = ({} :: any) :: Net_Event037Up_reliable_ClientApi,
    Net_Event037Up_reliable_ServerApi = ({} :: any) :: Net_Event037Up_reliable_ServerApi,
    Net_Event038Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event038Down_reliable_ClientEventCallback,
    Net_Event038Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event038Down_reliable_ServerEventCallback,
    Net_Event038Down_reliable_ClientApi = ({} :: any) :: Net_Event038Down_reliable_ClientApi,
    Net_Event038Down_reliable_ServerApi = ({} :: any) :: Net_Event038Down_reliable_ServerApi,
    Net_Event038Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event038Up_reliable_ClientEventCallback,
    Net_Event038Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event038Up_reliable_ServerEventCallback,
    Net_Event038Up_reliable_ClientApi = ({} :: any) :: Net_Event038Up_reliable_ClientApi,
    Net_Event038Up_reliable_ServerApi = ({} :: any) :: Net_Event038Up_reliable_ServerApi,
    Net_Event039Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event039Down_reliable_ClientEventCallback,
    Net_Event039Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event039Down_reliable_ServerEventCallback,
    Net_Event039Down_reliable_ClientApi = ({} :: any) :: Net_Event039Down_reliable_ClientApi,
    Net_Event039Down_reliable_ServerApi = ({} :: any) :: Net_Event039Down_reliable_ServerApi,
    Net_Event039Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event039Up_reliable_ClientEventCallback,
    Net_Event039Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event039Up_reliable_ServerEventCallback,
    Net_Event039Up_reliable_ClientApi = ({} :: any) :: Net_Event039Up_reliable_ClientApi,
    Net_Event039Up_reliable_ServerApi = ({} :: any) :: Net_Event039Up_reliable_ServerApi,
    Net_Event040Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event040Down_reliable_ClientEventCallback,
    Net_Event040Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event040Down_reliable_ServerEventCallback,
    Net_Event040Down_reliable_ClientApi = ({} :: any) :: Net_Event040Down_reliable_ClientApi,
    Net_Event040Down_reliable_ServerApi = ({} :: any) :: Net_Event040Down_reliable_ServerApi,
    Net_Event040Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event040Up_reliable_ClientEventCallback,
    Net_Event040Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event040Up_reliable_ServerEventCallback,
    Net_Event040Up_reliable_ClientApi = ({} :: any) :: Net_Event040Up_reliable_ClientApi,
    Net_Event040Up_reliable_ServerApi = ({} :: any) :: Net_Event040Up_reliable_ServerApi,
    Net_Event041Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event041Down_reliable_ClientEventCallback,
    Net_Event041Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event041Down_reliable_ServerEventCallback,
    Net_Event041Down_reliable_ClientApi = ({} :: any) :: Net_Event041Down_reliable_ClientApi,
    Net_Event041Down_reliable_ServerApi = ({} :: any) :: Net_Event041Down_reliable_ServerApi,
    Net_Event041Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event041Up_reliable_ClientEventCallback,
    Net_Event041Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event041Up_reliable_ServerEventCallback,
    Net_Event041Up_reliable_ClientApi = ({} :: any) :: Net_Event041Up_reliable_ClientApi,
    Net_Event041Up_reliable_ServerApi = ({} :: any) :: Net_Event041Up_reliable_ServerApi,
    Net_Event042Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event042Down_reliable_ClientEventCallback,
    Net_Event042Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event042Down_reliable_ServerEventCallback,
    Net_Event042Down_reliable_ClientApi = ({} :: any) :: Net_Event042Down_reliable_ClientApi,
    Net_Event042Down_reliable_ServerApi = ({} :: any) :: Net_Event042Down_reliable_ServerApi,
    Net_Event042Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event042Up_reliable_ClientEventCallback,
    Net_Event042Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event042Up_reliable_ServerEventCallback,
    Net_Event042Up_reliable_ClientApi = ({} :: any) :: Net_Event042Up_reliable_ClientApi,
    Net_Event042Up_reliable_ServerApi = ({} :: any) :: Net_Event042Up_reliable_ServerApi,
    Net_Event043Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event043Down_reliable_ClientEventCallback,
    Net_Event043Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event043Down_reliable_ServerEventCallback,
    Net_Event043Down_reliable_ClientApi = ({} :: any) :: Net_Event043Down_reliable_ClientApi,
    Net_Event043Down_reliable_ServerApi = ({} :: any) :: Net_Event043Down_reliable_ServerApi,
    Net_Event043Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event043Up_reliable_ClientEventCallback,
    Net_Event043Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event043Up_reliable_ServerEventCallback,
    Net_Event043Up_reliable_ClientApi = ({} :: any) :: Net_Event043Up_reliable_ClientApi,
    Net_Event043Up_reliable_ServerApi = ({} :: any) :: Net_Event043Up_reliable_ServerApi,
    Net_Event044Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event044Down_reliable_ClientEventCallback,
    Net_Event044Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event044Down_reliable_ServerEventCallback,
    Net_Event044Down_reliable_ClientApi = ({} :: any) :: Net_Event044Down_reliable_ClientApi,
    Net_Event044Down_reliable_ServerApi = ({} :: any) :: Net_Event044Down_reliable_ServerApi,
    Net_Event044Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event044Up_reliable_ClientEventCallback,
    Net_Event044Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event044Up_reliable_ServerEventCallback,
    Net_Event044Up_reliable_ClientApi = ({} :: any) :: Net_Event044Up_reliable_ClientApi,
    Net_Event044Up_reliable_ServerApi = ({} :: any) :: Net_Event044Up_reliable_ServerApi,
    Net_Event045Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event045Down_reliable_ClientEventCallback,
    Net_Event045Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event045Down_reliable_ServerEventCallback,
    Net_Event045Down_reliable_ClientApi = ({} :: any) :: Net_Event045Down_reliable_ClientApi,
    Net_Event045Down_reliable_ServerApi = ({} :: any) :: Net_Event045Down_reliable_ServerApi,
    Net_Event045Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event045Up_reliable_ClientEventCallback,
    Net_Event045Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event045Up_reliable_ServerEventCallback,
    Net_Event045Up_reliable_ClientApi = ({} :: any) :: Net_Event045Up_reliable_ClientApi,
    Net_Event045Up_reliable_ServerApi = ({} :: any) :: Net_Event045Up_reliable_ServerApi,
    Net_Event046Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event046Down_reliable_ClientEventCallback,
    Net_Event046Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event046Down_reliable_ServerEventCallback,
    Net_Event046Down_reliable_ClientApi = ({} :: any) :: Net_Event046Down_reliable_ClientApi,
    Net_Event046Down_reliable_ServerApi = ({} :: any) :: Net_Event046Down_reliable_ServerApi,
    Net_Event046Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event046Up_reliable_ClientEventCallback,
    Net_Event046Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event046Up_reliable_ServerEventCallback,
    Net_Event046Up_reliable_ClientApi = ({} :: any) :: Net_Event046Up_reliable_ClientApi,
    Net_Event046Up_reliable_ServerApi = ({} :: any) :: Net_Event046Up_reliable_ServerApi,
    Net_Event047Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event047Down_reliable_ClientEventCallback,
    Net_Event047Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event047Down_reliable_ServerEventCallback,
    Net_Event047Down_reliable_ClientApi = ({} :: any) :: Net_Event047Down_reliable_ClientApi,
    Net_Event047Down_reliable_ServerApi = ({} :: any) :: Net_Event047Down_reliable_ServerApi,
    Net_Event047Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event047Up_reliable_ClientEventCallback,
    Net_Event047Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event047Up_reliable_ServerEventCallback,
    Net_Event047Up_reliable_ClientApi = ({} :: any) :: Net_Event047Up_reliable_ClientApi,
    Net_Event047Up_reliable_ServerApi = ({} :: any) :: Net_Event047Up_reliable_ServerApi,
    Net_Event048Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event048Down_reliable_ClientEventCallback,
    Net_Event048Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event048Down_reliable_ServerEventCallback,
    Net_Event048Down_reliable_ClientApi = ({} :: any) :: Net_Event048Down_reliable_ClientApi,
    Net_Event048Down_reliable_ServerApi = ({} :: any) :: Net_Event048Down_reliable_ServerApi,
    Net_Event048Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event048Up_reliable_ClientEventCallback,
    Net_Event048Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event048Up_reliable_ServerEventCallback,
    Net_Event048Up_reliable_ClientApi = ({} :: any) :: Net_Event048Up_reliable_ClientApi,
    Net_Event048Up_reliable_ServerApi = ({} :: any) :: Net_Event048Up_reliable_ServerApi,
    Net_Event049Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event049Down_reliable_ClientEventCallback,
    Net_Event049Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event049Down_reliable_ServerEventCallback,
    Net_Event049Down_reliable_ClientApi = ({} :: any) :: Net_Event049Down_reliable_ClientApi,
    Net_Event049Down_reliable_ServerApi = ({} :: any) :: Net_Event049Down_reliable_ServerApi,
    Net_Event049Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event049Up_reliable_ClientEventCallback,
    Net_Event049Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event049Up_reliable_ServerEventCallback,
    Net_Event049Up_reliable_ClientApi = ({} :: any) :: Net_Event049Up_reliable_ClientApi,
    Net_Event049Up_reliable_ServerApi = ({} :: any) :: Net_Event049Up_reliable_ServerApi,
    Net_Event050Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event050Down_reliable_ClientEventCallback,
    Net_Event050Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event050Down_reliable_ServerEventCallback,
    Net_Event050Down_reliable_ClientApi = ({} :: any) :: Net_Event050Down_reliable_ClientApi,
    Net_Event050Down_reliable_ServerApi = ({} :: any) :: Net_Event050Down_reliable_ServerApi,
    Net_Event050Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event050Up_reliable_ClientEventCallback,
    Net_Event050Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event050Up_reliable_ServerEventCallback,
    Net_Event050Up_reliable_ClientApi = ({} :: any) :: Net_Event050Up_reliable_ClientApi,
    Net_Event050Up_reliable_ServerApi = ({} :: any) :: Net_Event050Up_reliable_ServerApi,
    NetClient = ({} :: any) :: NetClient,
    NetServer = ({} :: any) :: NetServer,
    Net = ({} :: any) :: Net,
}

return table.freeze(Types)

