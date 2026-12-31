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

export type Net_Event051Down_reliable_Args = () -> (u16, f32)
export type Net_Event051Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event051Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event051Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event051Down_reliable_ClientApi = {
    On: (Net_Event051Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event051Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event051Up_reliable_Args = () -> (u16, f32)
export type Net_Event051Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event051Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event051Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event051Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event051Up_reliable_ServerApi = {
    On: (Net_Event051Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event052Down_reliable_Args = () -> (u16, f32)
export type Net_Event052Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event052Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event052Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event052Down_reliable_ClientApi = {
    On: (Net_Event052Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event052Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event052Up_reliable_Args = () -> (u16, f32)
export type Net_Event052Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event052Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event052Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event052Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event052Up_reliable_ServerApi = {
    On: (Net_Event052Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event053Down_reliable_Args = () -> (u16, f32)
export type Net_Event053Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event053Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event053Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event053Down_reliable_ClientApi = {
    On: (Net_Event053Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event053Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event053Up_reliable_Args = () -> (u16, f32)
export type Net_Event053Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event053Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event053Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event053Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event053Up_reliable_ServerApi = {
    On: (Net_Event053Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event054Down_reliable_Args = () -> (u16, f32)
export type Net_Event054Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event054Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event054Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event054Down_reliable_ClientApi = {
    On: (Net_Event054Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event054Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event054Up_reliable_Args = () -> (u16, f32)
export type Net_Event054Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event054Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event054Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event054Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event054Up_reliable_ServerApi = {
    On: (Net_Event054Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event055Down_reliable_Args = () -> (u16, f32)
export type Net_Event055Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event055Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event055Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event055Down_reliable_ClientApi = {
    On: (Net_Event055Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event055Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event055Up_reliable_Args = () -> (u16, f32)
export type Net_Event055Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event055Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event055Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event055Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event055Up_reliable_ServerApi = {
    On: (Net_Event055Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event056Down_reliable_Args = () -> (u16, f32)
export type Net_Event056Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event056Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event056Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event056Down_reliable_ClientApi = {
    On: (Net_Event056Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event056Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event056Up_reliable_Args = () -> (u16, f32)
export type Net_Event056Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event056Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event056Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event056Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event056Up_reliable_ServerApi = {
    On: (Net_Event056Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event057Down_reliable_Args = () -> (u16, f32)
export type Net_Event057Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event057Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event057Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event057Down_reliable_ClientApi = {
    On: (Net_Event057Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event057Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event057Up_reliable_Args = () -> (u16, f32)
export type Net_Event057Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event057Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event057Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event057Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event057Up_reliable_ServerApi = {
    On: (Net_Event057Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event058Down_reliable_Args = () -> (u16, f32)
export type Net_Event058Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event058Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event058Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event058Down_reliable_ClientApi = {
    On: (Net_Event058Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event058Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event058Up_reliable_Args = () -> (u16, f32)
export type Net_Event058Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event058Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event058Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event058Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event058Up_reliable_ServerApi = {
    On: (Net_Event058Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event059Down_reliable_Args = () -> (u16, f32)
export type Net_Event059Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event059Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event059Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event059Down_reliable_ClientApi = {
    On: (Net_Event059Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event059Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event059Up_reliable_Args = () -> (u16, f32)
export type Net_Event059Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event059Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event059Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event059Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event059Up_reliable_ServerApi = {
    On: (Net_Event059Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event060Down_reliable_Args = () -> (u16, f32)
export type Net_Event060Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event060Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event060Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event060Down_reliable_ClientApi = {
    On: (Net_Event060Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event060Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event060Up_reliable_Args = () -> (u16, f32)
export type Net_Event060Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event060Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event060Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event060Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event060Up_reliable_ServerApi = {
    On: (Net_Event060Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event061Down_reliable_Args = () -> (u16, f32)
export type Net_Event061Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event061Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event061Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event061Down_reliable_ClientApi = {
    On: (Net_Event061Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event061Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event061Up_reliable_Args = () -> (u16, f32)
export type Net_Event061Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event061Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event061Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event061Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event061Up_reliable_ServerApi = {
    On: (Net_Event061Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event062Down_reliable_Args = () -> (u16, f32)
export type Net_Event062Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event062Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event062Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event062Down_reliable_ClientApi = {
    On: (Net_Event062Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event062Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event062Up_reliable_Args = () -> (u16, f32)
export type Net_Event062Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event062Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event062Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event062Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event062Up_reliable_ServerApi = {
    On: (Net_Event062Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event063Down_reliable_Args = () -> (u16, f32)
export type Net_Event063Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event063Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event063Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event063Down_reliable_ClientApi = {
    On: (Net_Event063Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event063Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event063Up_reliable_Args = () -> (u16, f32)
export type Net_Event063Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event063Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event063Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event063Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event063Up_reliable_ServerApi = {
    On: (Net_Event063Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event064Down_reliable_Args = () -> (u16, f32)
export type Net_Event064Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event064Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event064Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event064Down_reliable_ClientApi = {
    On: (Net_Event064Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event064Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event064Up_reliable_Args = () -> (u16, f32)
export type Net_Event064Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event064Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event064Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event064Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event064Up_reliable_ServerApi = {
    On: (Net_Event064Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event065Down_reliable_Args = () -> (u16, f32)
export type Net_Event065Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event065Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event065Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event065Down_reliable_ClientApi = {
    On: (Net_Event065Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event065Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event065Up_reliable_Args = () -> (u16, f32)
export type Net_Event065Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event065Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event065Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event065Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event065Up_reliable_ServerApi = {
    On: (Net_Event065Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event066Down_reliable_Args = () -> (u16, f32)
export type Net_Event066Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event066Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event066Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event066Down_reliable_ClientApi = {
    On: (Net_Event066Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event066Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event066Up_reliable_Args = () -> (u16, f32)
export type Net_Event066Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event066Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event066Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event066Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event066Up_reliable_ServerApi = {
    On: (Net_Event066Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event067Down_reliable_Args = () -> (u16, f32)
export type Net_Event067Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event067Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event067Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event067Down_reliable_ClientApi = {
    On: (Net_Event067Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event067Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event067Up_reliable_Args = () -> (u16, f32)
export type Net_Event067Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event067Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event067Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event067Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event067Up_reliable_ServerApi = {
    On: (Net_Event067Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event068Down_reliable_Args = () -> (u16, f32)
export type Net_Event068Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event068Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event068Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event068Down_reliable_ClientApi = {
    On: (Net_Event068Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event068Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event068Up_reliable_Args = () -> (u16, f32)
export type Net_Event068Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event068Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event068Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event068Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event068Up_reliable_ServerApi = {
    On: (Net_Event068Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event069Down_reliable_Args = () -> (u16, f32)
export type Net_Event069Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event069Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event069Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event069Down_reliable_ClientApi = {
    On: (Net_Event069Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event069Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event069Up_reliable_Args = () -> (u16, f32)
export type Net_Event069Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event069Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event069Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event069Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event069Up_reliable_ServerApi = {
    On: (Net_Event069Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event070Down_reliable_Args = () -> (u16, f32)
export type Net_Event070Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event070Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event070Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event070Down_reliable_ClientApi = {
    On: (Net_Event070Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event070Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event070Up_reliable_Args = () -> (u16, f32)
export type Net_Event070Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event070Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event070Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event070Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event070Up_reliable_ServerApi = {
    On: (Net_Event070Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event071Down_reliable_Args = () -> (u16, f32)
export type Net_Event071Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event071Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event071Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event071Down_reliable_ClientApi = {
    On: (Net_Event071Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event071Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event071Up_reliable_Args = () -> (u16, f32)
export type Net_Event071Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event071Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event071Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event071Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event071Up_reliable_ServerApi = {
    On: (Net_Event071Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event072Down_reliable_Args = () -> (u16, f32)
export type Net_Event072Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event072Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event072Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event072Down_reliable_ClientApi = {
    On: (Net_Event072Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event072Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event072Up_reliable_Args = () -> (u16, f32)
export type Net_Event072Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event072Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event072Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event072Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event072Up_reliable_ServerApi = {
    On: (Net_Event072Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event073Down_reliable_Args = () -> (u16, f32)
export type Net_Event073Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event073Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event073Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event073Down_reliable_ClientApi = {
    On: (Net_Event073Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event073Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event073Up_reliable_Args = () -> (u16, f32)
export type Net_Event073Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event073Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event073Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event073Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event073Up_reliable_ServerApi = {
    On: (Net_Event073Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event074Down_reliable_Args = () -> (u16, f32)
export type Net_Event074Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event074Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event074Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event074Down_reliable_ClientApi = {
    On: (Net_Event074Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event074Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event074Up_reliable_Args = () -> (u16, f32)
export type Net_Event074Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event074Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event074Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event074Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event074Up_reliable_ServerApi = {
    On: (Net_Event074Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event075Down_reliable_Args = () -> (u16, f32)
export type Net_Event075Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event075Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event075Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event075Down_reliable_ClientApi = {
    On: (Net_Event075Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event075Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event075Up_reliable_Args = () -> (u16, f32)
export type Net_Event075Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event075Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event075Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event075Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event075Up_reliable_ServerApi = {
    On: (Net_Event075Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event076Down_reliable_Args = () -> (u16, f32)
export type Net_Event076Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event076Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event076Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event076Down_reliable_ClientApi = {
    On: (Net_Event076Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event076Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event076Up_reliable_Args = () -> (u16, f32)
export type Net_Event076Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event076Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event076Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event076Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event076Up_reliable_ServerApi = {
    On: (Net_Event076Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event077Down_reliable_Args = () -> (u16, f32)
export type Net_Event077Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event077Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event077Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event077Down_reliable_ClientApi = {
    On: (Net_Event077Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event077Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event077Up_reliable_Args = () -> (u16, f32)
export type Net_Event077Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event077Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event077Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event077Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event077Up_reliable_ServerApi = {
    On: (Net_Event077Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event078Down_reliable_Args = () -> (u16, f32)
export type Net_Event078Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event078Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event078Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event078Down_reliable_ClientApi = {
    On: (Net_Event078Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event078Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event078Up_reliable_Args = () -> (u16, f32)
export type Net_Event078Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event078Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event078Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event078Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event078Up_reliable_ServerApi = {
    On: (Net_Event078Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event079Down_reliable_Args = () -> (u16, f32)
export type Net_Event079Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event079Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event079Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event079Down_reliable_ClientApi = {
    On: (Net_Event079Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event079Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event079Up_reliable_Args = () -> (u16, f32)
export type Net_Event079Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event079Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event079Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event079Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event079Up_reliable_ServerApi = {
    On: (Net_Event079Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event080Down_reliable_Args = () -> (u16, f32)
export type Net_Event080Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event080Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event080Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event080Down_reliable_ClientApi = {
    On: (Net_Event080Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event080Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event080Up_reliable_Args = () -> (u16, f32)
export type Net_Event080Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event080Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event080Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event080Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event080Up_reliable_ServerApi = {
    On: (Net_Event080Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event081Down_reliable_Args = () -> (u16, f32)
export type Net_Event081Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event081Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event081Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event081Down_reliable_ClientApi = {
    On: (Net_Event081Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event081Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event081Up_reliable_Args = () -> (u16, f32)
export type Net_Event081Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event081Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event081Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event081Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event081Up_reliable_ServerApi = {
    On: (Net_Event081Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event082Down_reliable_Args = () -> (u16, f32)
export type Net_Event082Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event082Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event082Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event082Down_reliable_ClientApi = {
    On: (Net_Event082Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event082Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event082Up_reliable_Args = () -> (u16, f32)
export type Net_Event082Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event082Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event082Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event082Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event082Up_reliable_ServerApi = {
    On: (Net_Event082Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event083Down_reliable_Args = () -> (u16, f32)
export type Net_Event083Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event083Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event083Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event083Down_reliable_ClientApi = {
    On: (Net_Event083Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event083Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event083Up_reliable_Args = () -> (u16, f32)
export type Net_Event083Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event083Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event083Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event083Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event083Up_reliable_ServerApi = {
    On: (Net_Event083Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event084Down_reliable_Args = () -> (u16, f32)
export type Net_Event084Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event084Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event084Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event084Down_reliable_ClientApi = {
    On: (Net_Event084Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event084Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event084Up_reliable_Args = () -> (u16, f32)
export type Net_Event084Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event084Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event084Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event084Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event084Up_reliable_ServerApi = {
    On: (Net_Event084Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event085Down_reliable_Args = () -> (u16, f32)
export type Net_Event085Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event085Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event085Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event085Down_reliable_ClientApi = {
    On: (Net_Event085Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event085Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event085Up_reliable_Args = () -> (u16, f32)
export type Net_Event085Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event085Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event085Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event085Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event085Up_reliable_ServerApi = {
    On: (Net_Event085Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event086Down_reliable_Args = () -> (u16, f32)
export type Net_Event086Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event086Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event086Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event086Down_reliable_ClientApi = {
    On: (Net_Event086Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event086Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event086Up_reliable_Args = () -> (u16, f32)
export type Net_Event086Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event086Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event086Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event086Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event086Up_reliable_ServerApi = {
    On: (Net_Event086Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event087Down_reliable_Args = () -> (u16, f32)
export type Net_Event087Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event087Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event087Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event087Down_reliable_ClientApi = {
    On: (Net_Event087Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event087Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event087Up_reliable_Args = () -> (u16, f32)
export type Net_Event087Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event087Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event087Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event087Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event087Up_reliable_ServerApi = {
    On: (Net_Event087Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event088Down_reliable_Args = () -> (u16, f32)
export type Net_Event088Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event088Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event088Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event088Down_reliable_ClientApi = {
    On: (Net_Event088Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event088Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event088Up_reliable_Args = () -> (u16, f32)
export type Net_Event088Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event088Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event088Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event088Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event088Up_reliable_ServerApi = {
    On: (Net_Event088Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event089Down_reliable_Args = () -> (u16, f32)
export type Net_Event089Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event089Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event089Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event089Down_reliable_ClientApi = {
    On: (Net_Event089Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event089Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event089Up_reliable_Args = () -> (u16, f32)
export type Net_Event089Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event089Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event089Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event089Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event089Up_reliable_ServerApi = {
    On: (Net_Event089Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event090Down_reliable_Args = () -> (u16, f32)
export type Net_Event090Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event090Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event090Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event090Down_reliable_ClientApi = {
    On: (Net_Event090Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event090Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event090Up_reliable_Args = () -> (u16, f32)
export type Net_Event090Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event090Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event090Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event090Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event090Up_reliable_ServerApi = {
    On: (Net_Event090Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event091Down_reliable_Args = () -> (u16, f32)
export type Net_Event091Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event091Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event091Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event091Down_reliable_ClientApi = {
    On: (Net_Event091Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event091Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event091Up_reliable_Args = () -> (u16, f32)
export type Net_Event091Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event091Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event091Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event091Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event091Up_reliable_ServerApi = {
    On: (Net_Event091Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event092Down_reliable_Args = () -> (u16, f32)
export type Net_Event092Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event092Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event092Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event092Down_reliable_ClientApi = {
    On: (Net_Event092Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event092Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event092Up_reliable_Args = () -> (u16, f32)
export type Net_Event092Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event092Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event092Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event092Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event092Up_reliable_ServerApi = {
    On: (Net_Event092Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event093Down_reliable_Args = () -> (u16, f32)
export type Net_Event093Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event093Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event093Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event093Down_reliable_ClientApi = {
    On: (Net_Event093Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event093Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event093Up_reliable_Args = () -> (u16, f32)
export type Net_Event093Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event093Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event093Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event093Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event093Up_reliable_ServerApi = {
    On: (Net_Event093Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event094Down_reliable_Args = () -> (u16, f32)
export type Net_Event094Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event094Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event094Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event094Down_reliable_ClientApi = {
    On: (Net_Event094Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event094Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event094Up_reliable_Args = () -> (u16, f32)
export type Net_Event094Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event094Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event094Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event094Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event094Up_reliable_ServerApi = {
    On: (Net_Event094Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event095Down_reliable_Args = () -> (u16, f32)
export type Net_Event095Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event095Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event095Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event095Down_reliable_ClientApi = {
    On: (Net_Event095Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event095Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event095Up_reliable_Args = () -> (u16, f32)
export type Net_Event095Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event095Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event095Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event095Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event095Up_reliable_ServerApi = {
    On: (Net_Event095Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event096Down_reliable_Args = () -> (u16, f32)
export type Net_Event096Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event096Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event096Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event096Down_reliable_ClientApi = {
    On: (Net_Event096Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event096Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event096Up_reliable_Args = () -> (u16, f32)
export type Net_Event096Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event096Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event096Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event096Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event096Up_reliable_ServerApi = {
    On: (Net_Event096Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event097Down_reliable_Args = () -> (u16, f32)
export type Net_Event097Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event097Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event097Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event097Down_reliable_ClientApi = {
    On: (Net_Event097Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event097Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event097Up_reliable_Args = () -> (u16, f32)
export type Net_Event097Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event097Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event097Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event097Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event097Up_reliable_ServerApi = {
    On: (Net_Event097Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event098Down_reliable_Args = () -> (u16, f32)
export type Net_Event098Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event098Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event098Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event098Down_reliable_ClientApi = {
    On: (Net_Event098Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event098Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event098Up_reliable_Args = () -> (u16, f32)
export type Net_Event098Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event098Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event098Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event098Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event098Up_reliable_ServerApi = {
    On: (Net_Event098Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event099Down_reliable_Args = () -> (u16, f32)
export type Net_Event099Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event099Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event099Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event099Down_reliable_ClientApi = {
    On: (Net_Event099Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event099Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event099Up_reliable_Args = () -> (u16, f32)
export type Net_Event099Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event099Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event099Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event099Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event099Up_reliable_ServerApi = {
    On: (Net_Event099Up_reliable_ServerEventCallback) -> Connection,
}

export type Net_Event100Down_reliable_Args = () -> (u16, f32)
export type Net_Event100Down_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event100Down_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event100Down_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event100Down_reliable_ClientApi = {
    On: (Net_Event100Down_reliable_ClientEventCallback) -> Connection,
}
export type Net_Event100Down_reliable_ServerApi = {
    Fire: (Player, u16, f32) -> boolean,
    FireAll: (u16, f32) -> boolean,
    FireList: ({ Player }, u16, f32) -> boolean,
    FireExcept: (Player, u16, f32) -> boolean,
}

export type Net_Event100Up_reliable_Args = () -> (u16, f32)
export type Net_Event100Up_reliable_TupleHandler = (u16, f32) -> ()
export type Net_Event100Up_reliable_ClientEventCallback = (v1: u16, v2: f32) -> ()
export type Net_Event100Up_reliable_ServerEventCallback = (player: Player, v1: u16, v2: f32) -> ()
export type Net_Event100Up_reliable_ClientApi = {
    Fire: (u16, f32) -> boolean,
}
export type Net_Event100Up_reliable_ServerApi = {
    On: (Net_Event100Up_reliable_ServerEventCallback) -> Connection,
}

export type NetClient = {
Event051Down: Net_Event051Down_reliable_ClientApi,
Event051Up: Net_Event051Up_reliable_ClientApi,
Event052Down: Net_Event052Down_reliable_ClientApi,
Event052Up: Net_Event052Up_reliable_ClientApi,
Event053Down: Net_Event053Down_reliable_ClientApi,
Event053Up: Net_Event053Up_reliable_ClientApi,
Event054Down: Net_Event054Down_reliable_ClientApi,
Event054Up: Net_Event054Up_reliable_ClientApi,
Event055Down: Net_Event055Down_reliable_ClientApi,
Event055Up: Net_Event055Up_reliable_ClientApi,
Event056Down: Net_Event056Down_reliable_ClientApi,
Event056Up: Net_Event056Up_reliable_ClientApi,
Event057Down: Net_Event057Down_reliable_ClientApi,
Event057Up: Net_Event057Up_reliable_ClientApi,
Event058Down: Net_Event058Down_reliable_ClientApi,
Event058Up: Net_Event058Up_reliable_ClientApi,
Event059Down: Net_Event059Down_reliable_ClientApi,
Event059Up: Net_Event059Up_reliable_ClientApi,
Event060Down: Net_Event060Down_reliable_ClientApi,
Event060Up: Net_Event060Up_reliable_ClientApi,
Event061Down: Net_Event061Down_reliable_ClientApi,
Event061Up: Net_Event061Up_reliable_ClientApi,
Event062Down: Net_Event062Down_reliable_ClientApi,
Event062Up: Net_Event062Up_reliable_ClientApi,
Event063Down: Net_Event063Down_reliable_ClientApi,
Event063Up: Net_Event063Up_reliable_ClientApi,
Event064Down: Net_Event064Down_reliable_ClientApi,
Event064Up: Net_Event064Up_reliable_ClientApi,
Event065Down: Net_Event065Down_reliable_ClientApi,
Event065Up: Net_Event065Up_reliable_ClientApi,
Event066Down: Net_Event066Down_reliable_ClientApi,
Event066Up: Net_Event066Up_reliable_ClientApi,
Event067Down: Net_Event067Down_reliable_ClientApi,
Event067Up: Net_Event067Up_reliable_ClientApi,
Event068Down: Net_Event068Down_reliable_ClientApi,
Event068Up: Net_Event068Up_reliable_ClientApi,
Event069Down: Net_Event069Down_reliable_ClientApi,
Event069Up: Net_Event069Up_reliable_ClientApi,
Event070Down: Net_Event070Down_reliable_ClientApi,
Event070Up: Net_Event070Up_reliable_ClientApi,
Event071Down: Net_Event071Down_reliable_ClientApi,
Event071Up: Net_Event071Up_reliable_ClientApi,
Event072Down: Net_Event072Down_reliable_ClientApi,
Event072Up: Net_Event072Up_reliable_ClientApi,
Event073Down: Net_Event073Down_reliable_ClientApi,
Event073Up: Net_Event073Up_reliable_ClientApi,
Event074Down: Net_Event074Down_reliable_ClientApi,
Event074Up: Net_Event074Up_reliable_ClientApi,
Event075Down: Net_Event075Down_reliable_ClientApi,
Event075Up: Net_Event075Up_reliable_ClientApi,
Event076Down: Net_Event076Down_reliable_ClientApi,
Event076Up: Net_Event076Up_reliable_ClientApi,
Event077Down: Net_Event077Down_reliable_ClientApi,
Event077Up: Net_Event077Up_reliable_ClientApi,
Event078Down: Net_Event078Down_reliable_ClientApi,
Event078Up: Net_Event078Up_reliable_ClientApi,
Event079Down: Net_Event079Down_reliable_ClientApi,
Event079Up: Net_Event079Up_reliable_ClientApi,
Event080Down: Net_Event080Down_reliable_ClientApi,
Event080Up: Net_Event080Up_reliable_ClientApi,
Event081Down: Net_Event081Down_reliable_ClientApi,
Event081Up: Net_Event081Up_reliable_ClientApi,
Event082Down: Net_Event082Down_reliable_ClientApi,
Event082Up: Net_Event082Up_reliable_ClientApi,
Event083Down: Net_Event083Down_reliable_ClientApi,
Event083Up: Net_Event083Up_reliable_ClientApi,
Event084Down: Net_Event084Down_reliable_ClientApi,
Event084Up: Net_Event084Up_reliable_ClientApi,
Event085Down: Net_Event085Down_reliable_ClientApi,
Event085Up: Net_Event085Up_reliable_ClientApi,
Event086Down: Net_Event086Down_reliable_ClientApi,
Event086Up: Net_Event086Up_reliable_ClientApi,
Event087Down: Net_Event087Down_reliable_ClientApi,
Event087Up: Net_Event087Up_reliable_ClientApi,
Event088Down: Net_Event088Down_reliable_ClientApi,
Event088Up: Net_Event088Up_reliable_ClientApi,
Event089Down: Net_Event089Down_reliable_ClientApi,
Event089Up: Net_Event089Up_reliable_ClientApi,
Event090Down: Net_Event090Down_reliable_ClientApi,
Event090Up: Net_Event090Up_reliable_ClientApi,
Event091Down: Net_Event091Down_reliable_ClientApi,
Event091Up: Net_Event091Up_reliable_ClientApi,
Event092Down: Net_Event092Down_reliable_ClientApi,
Event092Up: Net_Event092Up_reliable_ClientApi,
Event093Down: Net_Event093Down_reliable_ClientApi,
Event093Up: Net_Event093Up_reliable_ClientApi,
Event094Down: Net_Event094Down_reliable_ClientApi,
Event094Up: Net_Event094Up_reliable_ClientApi,
Event095Down: Net_Event095Down_reliable_ClientApi,
Event095Up: Net_Event095Up_reliable_ClientApi,
Event096Down: Net_Event096Down_reliable_ClientApi,
Event096Up: Net_Event096Up_reliable_ClientApi,
Event097Down: Net_Event097Down_reliable_ClientApi,
Event097Up: Net_Event097Up_reliable_ClientApi,
Event098Down: Net_Event098Down_reliable_ClientApi,
Event098Up: Net_Event098Up_reliable_ClientApi,
Event099Down: Net_Event099Down_reliable_ClientApi,
Event099Up: Net_Event099Up_reliable_ClientApi,
Event100Down: Net_Event100Down_reliable_ClientApi,
Event100Up: Net_Event100Up_reliable_ClientApi,
StepReplication: () -> (),
Stats: NetStats,
}

export type NetServer = {
Event051Down: Net_Event051Down_reliable_ServerApi,
Event051Up: Net_Event051Up_reliable_ServerApi,
Event052Down: Net_Event052Down_reliable_ServerApi,
Event052Up: Net_Event052Up_reliable_ServerApi,
Event053Down: Net_Event053Down_reliable_ServerApi,
Event053Up: Net_Event053Up_reliable_ServerApi,
Event054Down: Net_Event054Down_reliable_ServerApi,
Event054Up: Net_Event054Up_reliable_ServerApi,
Event055Down: Net_Event055Down_reliable_ServerApi,
Event055Up: Net_Event055Up_reliable_ServerApi,
Event056Down: Net_Event056Down_reliable_ServerApi,
Event056Up: Net_Event056Up_reliable_ServerApi,
Event057Down: Net_Event057Down_reliable_ServerApi,
Event057Up: Net_Event057Up_reliable_ServerApi,
Event058Down: Net_Event058Down_reliable_ServerApi,
Event058Up: Net_Event058Up_reliable_ServerApi,
Event059Down: Net_Event059Down_reliable_ServerApi,
Event059Up: Net_Event059Up_reliable_ServerApi,
Event060Down: Net_Event060Down_reliable_ServerApi,
Event060Up: Net_Event060Up_reliable_ServerApi,
Event061Down: Net_Event061Down_reliable_ServerApi,
Event061Up: Net_Event061Up_reliable_ServerApi,
Event062Down: Net_Event062Down_reliable_ServerApi,
Event062Up: Net_Event062Up_reliable_ServerApi,
Event063Down: Net_Event063Down_reliable_ServerApi,
Event063Up: Net_Event063Up_reliable_ServerApi,
Event064Down: Net_Event064Down_reliable_ServerApi,
Event064Up: Net_Event064Up_reliable_ServerApi,
Event065Down: Net_Event065Down_reliable_ServerApi,
Event065Up: Net_Event065Up_reliable_ServerApi,
Event066Down: Net_Event066Down_reliable_ServerApi,
Event066Up: Net_Event066Up_reliable_ServerApi,
Event067Down: Net_Event067Down_reliable_ServerApi,
Event067Up: Net_Event067Up_reliable_ServerApi,
Event068Down: Net_Event068Down_reliable_ServerApi,
Event068Up: Net_Event068Up_reliable_ServerApi,
Event069Down: Net_Event069Down_reliable_ServerApi,
Event069Up: Net_Event069Up_reliable_ServerApi,
Event070Down: Net_Event070Down_reliable_ServerApi,
Event070Up: Net_Event070Up_reliable_ServerApi,
Event071Down: Net_Event071Down_reliable_ServerApi,
Event071Up: Net_Event071Up_reliable_ServerApi,
Event072Down: Net_Event072Down_reliable_ServerApi,
Event072Up: Net_Event072Up_reliable_ServerApi,
Event073Down: Net_Event073Down_reliable_ServerApi,
Event073Up: Net_Event073Up_reliable_ServerApi,
Event074Down: Net_Event074Down_reliable_ServerApi,
Event074Up: Net_Event074Up_reliable_ServerApi,
Event075Down: Net_Event075Down_reliable_ServerApi,
Event075Up: Net_Event075Up_reliable_ServerApi,
Event076Down: Net_Event076Down_reliable_ServerApi,
Event076Up: Net_Event076Up_reliable_ServerApi,
Event077Down: Net_Event077Down_reliable_ServerApi,
Event077Up: Net_Event077Up_reliable_ServerApi,
Event078Down: Net_Event078Down_reliable_ServerApi,
Event078Up: Net_Event078Up_reliable_ServerApi,
Event079Down: Net_Event079Down_reliable_ServerApi,
Event079Up: Net_Event079Up_reliable_ServerApi,
Event080Down: Net_Event080Down_reliable_ServerApi,
Event080Up: Net_Event080Up_reliable_ServerApi,
Event081Down: Net_Event081Down_reliable_ServerApi,
Event081Up: Net_Event081Up_reliable_ServerApi,
Event082Down: Net_Event082Down_reliable_ServerApi,
Event082Up: Net_Event082Up_reliable_ServerApi,
Event083Down: Net_Event083Down_reliable_ServerApi,
Event083Up: Net_Event083Up_reliable_ServerApi,
Event084Down: Net_Event084Down_reliable_ServerApi,
Event084Up: Net_Event084Up_reliable_ServerApi,
Event085Down: Net_Event085Down_reliable_ServerApi,
Event085Up: Net_Event085Up_reliable_ServerApi,
Event086Down: Net_Event086Down_reliable_ServerApi,
Event086Up: Net_Event086Up_reliable_ServerApi,
Event087Down: Net_Event087Down_reliable_ServerApi,
Event087Up: Net_Event087Up_reliable_ServerApi,
Event088Down: Net_Event088Down_reliable_ServerApi,
Event088Up: Net_Event088Up_reliable_ServerApi,
Event089Down: Net_Event089Down_reliable_ServerApi,
Event089Up: Net_Event089Up_reliable_ServerApi,
Event090Down: Net_Event090Down_reliable_ServerApi,
Event090Up: Net_Event090Up_reliable_ServerApi,
Event091Down: Net_Event091Down_reliable_ServerApi,
Event091Up: Net_Event091Up_reliable_ServerApi,
Event092Down: Net_Event092Down_reliable_ServerApi,
Event092Up: Net_Event092Up_reliable_ServerApi,
Event093Down: Net_Event093Down_reliable_ServerApi,
Event093Up: Net_Event093Up_reliable_ServerApi,
Event094Down: Net_Event094Down_reliable_ServerApi,
Event094Up: Net_Event094Up_reliable_ServerApi,
Event095Down: Net_Event095Down_reliable_ServerApi,
Event095Up: Net_Event095Up_reliable_ServerApi,
Event096Down: Net_Event096Down_reliable_ServerApi,
Event096Up: Net_Event096Up_reliable_ServerApi,
Event097Down: Net_Event097Down_reliable_ServerApi,
Event097Up: Net_Event097Up_reliable_ServerApi,
Event098Down: Net_Event098Down_reliable_ServerApi,
Event098Up: Net_Event098Up_reliable_ServerApi,
Event099Down: Net_Event099Down_reliable_ServerApi,
Event099Up: Net_Event099Up_reliable_ServerApi,
Event100Down: Net_Event100Down_reliable_ServerApi,
Event100Up: Net_Event100Up_reliable_ServerApi,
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
    Net_Event051Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event051Down_reliable_ClientEventCallback,
    Net_Event051Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event051Down_reliable_ServerEventCallback,
    Net_Event051Down_reliable_ClientApi = ({} :: any) :: Net_Event051Down_reliable_ClientApi,
    Net_Event051Down_reliable_ServerApi = ({} :: any) :: Net_Event051Down_reliable_ServerApi,
    Net_Event051Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event051Up_reliable_ClientEventCallback,
    Net_Event051Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event051Up_reliable_ServerEventCallback,
    Net_Event051Up_reliable_ClientApi = ({} :: any) :: Net_Event051Up_reliable_ClientApi,
    Net_Event051Up_reliable_ServerApi = ({} :: any) :: Net_Event051Up_reliable_ServerApi,
    Net_Event052Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event052Down_reliable_ClientEventCallback,
    Net_Event052Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event052Down_reliable_ServerEventCallback,
    Net_Event052Down_reliable_ClientApi = ({} :: any) :: Net_Event052Down_reliable_ClientApi,
    Net_Event052Down_reliable_ServerApi = ({} :: any) :: Net_Event052Down_reliable_ServerApi,
    Net_Event052Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event052Up_reliable_ClientEventCallback,
    Net_Event052Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event052Up_reliable_ServerEventCallback,
    Net_Event052Up_reliable_ClientApi = ({} :: any) :: Net_Event052Up_reliable_ClientApi,
    Net_Event052Up_reliable_ServerApi = ({} :: any) :: Net_Event052Up_reliable_ServerApi,
    Net_Event053Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event053Down_reliable_ClientEventCallback,
    Net_Event053Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event053Down_reliable_ServerEventCallback,
    Net_Event053Down_reliable_ClientApi = ({} :: any) :: Net_Event053Down_reliable_ClientApi,
    Net_Event053Down_reliable_ServerApi = ({} :: any) :: Net_Event053Down_reliable_ServerApi,
    Net_Event053Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event053Up_reliable_ClientEventCallback,
    Net_Event053Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event053Up_reliable_ServerEventCallback,
    Net_Event053Up_reliable_ClientApi = ({} :: any) :: Net_Event053Up_reliable_ClientApi,
    Net_Event053Up_reliable_ServerApi = ({} :: any) :: Net_Event053Up_reliable_ServerApi,
    Net_Event054Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event054Down_reliable_ClientEventCallback,
    Net_Event054Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event054Down_reliable_ServerEventCallback,
    Net_Event054Down_reliable_ClientApi = ({} :: any) :: Net_Event054Down_reliable_ClientApi,
    Net_Event054Down_reliable_ServerApi = ({} :: any) :: Net_Event054Down_reliable_ServerApi,
    Net_Event054Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event054Up_reliable_ClientEventCallback,
    Net_Event054Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event054Up_reliable_ServerEventCallback,
    Net_Event054Up_reliable_ClientApi = ({} :: any) :: Net_Event054Up_reliable_ClientApi,
    Net_Event054Up_reliable_ServerApi = ({} :: any) :: Net_Event054Up_reliable_ServerApi,
    Net_Event055Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event055Down_reliable_ClientEventCallback,
    Net_Event055Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event055Down_reliable_ServerEventCallback,
    Net_Event055Down_reliable_ClientApi = ({} :: any) :: Net_Event055Down_reliable_ClientApi,
    Net_Event055Down_reliable_ServerApi = ({} :: any) :: Net_Event055Down_reliable_ServerApi,
    Net_Event055Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event055Up_reliable_ClientEventCallback,
    Net_Event055Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event055Up_reliable_ServerEventCallback,
    Net_Event055Up_reliable_ClientApi = ({} :: any) :: Net_Event055Up_reliable_ClientApi,
    Net_Event055Up_reliable_ServerApi = ({} :: any) :: Net_Event055Up_reliable_ServerApi,
    Net_Event056Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event056Down_reliable_ClientEventCallback,
    Net_Event056Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event056Down_reliable_ServerEventCallback,
    Net_Event056Down_reliable_ClientApi = ({} :: any) :: Net_Event056Down_reliable_ClientApi,
    Net_Event056Down_reliable_ServerApi = ({} :: any) :: Net_Event056Down_reliable_ServerApi,
    Net_Event056Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event056Up_reliable_ClientEventCallback,
    Net_Event056Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event056Up_reliable_ServerEventCallback,
    Net_Event056Up_reliable_ClientApi = ({} :: any) :: Net_Event056Up_reliable_ClientApi,
    Net_Event056Up_reliable_ServerApi = ({} :: any) :: Net_Event056Up_reliable_ServerApi,
    Net_Event057Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event057Down_reliable_ClientEventCallback,
    Net_Event057Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event057Down_reliable_ServerEventCallback,
    Net_Event057Down_reliable_ClientApi = ({} :: any) :: Net_Event057Down_reliable_ClientApi,
    Net_Event057Down_reliable_ServerApi = ({} :: any) :: Net_Event057Down_reliable_ServerApi,
    Net_Event057Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event057Up_reliable_ClientEventCallback,
    Net_Event057Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event057Up_reliable_ServerEventCallback,
    Net_Event057Up_reliable_ClientApi = ({} :: any) :: Net_Event057Up_reliable_ClientApi,
    Net_Event057Up_reliable_ServerApi = ({} :: any) :: Net_Event057Up_reliable_ServerApi,
    Net_Event058Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event058Down_reliable_ClientEventCallback,
    Net_Event058Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event058Down_reliable_ServerEventCallback,
    Net_Event058Down_reliable_ClientApi = ({} :: any) :: Net_Event058Down_reliable_ClientApi,
    Net_Event058Down_reliable_ServerApi = ({} :: any) :: Net_Event058Down_reliable_ServerApi,
    Net_Event058Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event058Up_reliable_ClientEventCallback,
    Net_Event058Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event058Up_reliable_ServerEventCallback,
    Net_Event058Up_reliable_ClientApi = ({} :: any) :: Net_Event058Up_reliable_ClientApi,
    Net_Event058Up_reliable_ServerApi = ({} :: any) :: Net_Event058Up_reliable_ServerApi,
    Net_Event059Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event059Down_reliable_ClientEventCallback,
    Net_Event059Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event059Down_reliable_ServerEventCallback,
    Net_Event059Down_reliable_ClientApi = ({} :: any) :: Net_Event059Down_reliable_ClientApi,
    Net_Event059Down_reliable_ServerApi = ({} :: any) :: Net_Event059Down_reliable_ServerApi,
    Net_Event059Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event059Up_reliable_ClientEventCallback,
    Net_Event059Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event059Up_reliable_ServerEventCallback,
    Net_Event059Up_reliable_ClientApi = ({} :: any) :: Net_Event059Up_reliable_ClientApi,
    Net_Event059Up_reliable_ServerApi = ({} :: any) :: Net_Event059Up_reliable_ServerApi,
    Net_Event060Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event060Down_reliable_ClientEventCallback,
    Net_Event060Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event060Down_reliable_ServerEventCallback,
    Net_Event060Down_reliable_ClientApi = ({} :: any) :: Net_Event060Down_reliable_ClientApi,
    Net_Event060Down_reliable_ServerApi = ({} :: any) :: Net_Event060Down_reliable_ServerApi,
    Net_Event060Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event060Up_reliable_ClientEventCallback,
    Net_Event060Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event060Up_reliable_ServerEventCallback,
    Net_Event060Up_reliable_ClientApi = ({} :: any) :: Net_Event060Up_reliable_ClientApi,
    Net_Event060Up_reliable_ServerApi = ({} :: any) :: Net_Event060Up_reliable_ServerApi,
    Net_Event061Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event061Down_reliable_ClientEventCallback,
    Net_Event061Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event061Down_reliable_ServerEventCallback,
    Net_Event061Down_reliable_ClientApi = ({} :: any) :: Net_Event061Down_reliable_ClientApi,
    Net_Event061Down_reliable_ServerApi = ({} :: any) :: Net_Event061Down_reliable_ServerApi,
    Net_Event061Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event061Up_reliable_ClientEventCallback,
    Net_Event061Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event061Up_reliable_ServerEventCallback,
    Net_Event061Up_reliable_ClientApi = ({} :: any) :: Net_Event061Up_reliable_ClientApi,
    Net_Event061Up_reliable_ServerApi = ({} :: any) :: Net_Event061Up_reliable_ServerApi,
    Net_Event062Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event062Down_reliable_ClientEventCallback,
    Net_Event062Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event062Down_reliable_ServerEventCallback,
    Net_Event062Down_reliable_ClientApi = ({} :: any) :: Net_Event062Down_reliable_ClientApi,
    Net_Event062Down_reliable_ServerApi = ({} :: any) :: Net_Event062Down_reliable_ServerApi,
    Net_Event062Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event062Up_reliable_ClientEventCallback,
    Net_Event062Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event062Up_reliable_ServerEventCallback,
    Net_Event062Up_reliable_ClientApi = ({} :: any) :: Net_Event062Up_reliable_ClientApi,
    Net_Event062Up_reliable_ServerApi = ({} :: any) :: Net_Event062Up_reliable_ServerApi,
    Net_Event063Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event063Down_reliable_ClientEventCallback,
    Net_Event063Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event063Down_reliable_ServerEventCallback,
    Net_Event063Down_reliable_ClientApi = ({} :: any) :: Net_Event063Down_reliable_ClientApi,
    Net_Event063Down_reliable_ServerApi = ({} :: any) :: Net_Event063Down_reliable_ServerApi,
    Net_Event063Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event063Up_reliable_ClientEventCallback,
    Net_Event063Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event063Up_reliable_ServerEventCallback,
    Net_Event063Up_reliable_ClientApi = ({} :: any) :: Net_Event063Up_reliable_ClientApi,
    Net_Event063Up_reliable_ServerApi = ({} :: any) :: Net_Event063Up_reliable_ServerApi,
    Net_Event064Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event064Down_reliable_ClientEventCallback,
    Net_Event064Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event064Down_reliable_ServerEventCallback,
    Net_Event064Down_reliable_ClientApi = ({} :: any) :: Net_Event064Down_reliable_ClientApi,
    Net_Event064Down_reliable_ServerApi = ({} :: any) :: Net_Event064Down_reliable_ServerApi,
    Net_Event064Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event064Up_reliable_ClientEventCallback,
    Net_Event064Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event064Up_reliable_ServerEventCallback,
    Net_Event064Up_reliable_ClientApi = ({} :: any) :: Net_Event064Up_reliable_ClientApi,
    Net_Event064Up_reliable_ServerApi = ({} :: any) :: Net_Event064Up_reliable_ServerApi,
    Net_Event065Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event065Down_reliable_ClientEventCallback,
    Net_Event065Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event065Down_reliable_ServerEventCallback,
    Net_Event065Down_reliable_ClientApi = ({} :: any) :: Net_Event065Down_reliable_ClientApi,
    Net_Event065Down_reliable_ServerApi = ({} :: any) :: Net_Event065Down_reliable_ServerApi,
    Net_Event065Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event065Up_reliable_ClientEventCallback,
    Net_Event065Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event065Up_reliable_ServerEventCallback,
    Net_Event065Up_reliable_ClientApi = ({} :: any) :: Net_Event065Up_reliable_ClientApi,
    Net_Event065Up_reliable_ServerApi = ({} :: any) :: Net_Event065Up_reliable_ServerApi,
    Net_Event066Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event066Down_reliable_ClientEventCallback,
    Net_Event066Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event066Down_reliable_ServerEventCallback,
    Net_Event066Down_reliable_ClientApi = ({} :: any) :: Net_Event066Down_reliable_ClientApi,
    Net_Event066Down_reliable_ServerApi = ({} :: any) :: Net_Event066Down_reliable_ServerApi,
    Net_Event066Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event066Up_reliable_ClientEventCallback,
    Net_Event066Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event066Up_reliable_ServerEventCallback,
    Net_Event066Up_reliable_ClientApi = ({} :: any) :: Net_Event066Up_reliable_ClientApi,
    Net_Event066Up_reliable_ServerApi = ({} :: any) :: Net_Event066Up_reliable_ServerApi,
    Net_Event067Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event067Down_reliable_ClientEventCallback,
    Net_Event067Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event067Down_reliable_ServerEventCallback,
    Net_Event067Down_reliable_ClientApi = ({} :: any) :: Net_Event067Down_reliable_ClientApi,
    Net_Event067Down_reliable_ServerApi = ({} :: any) :: Net_Event067Down_reliable_ServerApi,
    Net_Event067Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event067Up_reliable_ClientEventCallback,
    Net_Event067Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event067Up_reliable_ServerEventCallback,
    Net_Event067Up_reliable_ClientApi = ({} :: any) :: Net_Event067Up_reliable_ClientApi,
    Net_Event067Up_reliable_ServerApi = ({} :: any) :: Net_Event067Up_reliable_ServerApi,
    Net_Event068Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event068Down_reliable_ClientEventCallback,
    Net_Event068Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event068Down_reliable_ServerEventCallback,
    Net_Event068Down_reliable_ClientApi = ({} :: any) :: Net_Event068Down_reliable_ClientApi,
    Net_Event068Down_reliable_ServerApi = ({} :: any) :: Net_Event068Down_reliable_ServerApi,
    Net_Event068Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event068Up_reliable_ClientEventCallback,
    Net_Event068Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event068Up_reliable_ServerEventCallback,
    Net_Event068Up_reliable_ClientApi = ({} :: any) :: Net_Event068Up_reliable_ClientApi,
    Net_Event068Up_reliable_ServerApi = ({} :: any) :: Net_Event068Up_reliable_ServerApi,
    Net_Event069Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event069Down_reliable_ClientEventCallback,
    Net_Event069Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event069Down_reliable_ServerEventCallback,
    Net_Event069Down_reliable_ClientApi = ({} :: any) :: Net_Event069Down_reliable_ClientApi,
    Net_Event069Down_reliable_ServerApi = ({} :: any) :: Net_Event069Down_reliable_ServerApi,
    Net_Event069Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event069Up_reliable_ClientEventCallback,
    Net_Event069Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event069Up_reliable_ServerEventCallback,
    Net_Event069Up_reliable_ClientApi = ({} :: any) :: Net_Event069Up_reliable_ClientApi,
    Net_Event069Up_reliable_ServerApi = ({} :: any) :: Net_Event069Up_reliable_ServerApi,
    Net_Event070Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event070Down_reliable_ClientEventCallback,
    Net_Event070Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event070Down_reliable_ServerEventCallback,
    Net_Event070Down_reliable_ClientApi = ({} :: any) :: Net_Event070Down_reliable_ClientApi,
    Net_Event070Down_reliable_ServerApi = ({} :: any) :: Net_Event070Down_reliable_ServerApi,
    Net_Event070Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event070Up_reliable_ClientEventCallback,
    Net_Event070Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event070Up_reliable_ServerEventCallback,
    Net_Event070Up_reliable_ClientApi = ({} :: any) :: Net_Event070Up_reliable_ClientApi,
    Net_Event070Up_reliable_ServerApi = ({} :: any) :: Net_Event070Up_reliable_ServerApi,
    Net_Event071Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event071Down_reliable_ClientEventCallback,
    Net_Event071Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event071Down_reliable_ServerEventCallback,
    Net_Event071Down_reliable_ClientApi = ({} :: any) :: Net_Event071Down_reliable_ClientApi,
    Net_Event071Down_reliable_ServerApi = ({} :: any) :: Net_Event071Down_reliable_ServerApi,
    Net_Event071Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event071Up_reliable_ClientEventCallback,
    Net_Event071Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event071Up_reliable_ServerEventCallback,
    Net_Event071Up_reliable_ClientApi = ({} :: any) :: Net_Event071Up_reliable_ClientApi,
    Net_Event071Up_reliable_ServerApi = ({} :: any) :: Net_Event071Up_reliable_ServerApi,
    Net_Event072Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event072Down_reliable_ClientEventCallback,
    Net_Event072Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event072Down_reliable_ServerEventCallback,
    Net_Event072Down_reliable_ClientApi = ({} :: any) :: Net_Event072Down_reliable_ClientApi,
    Net_Event072Down_reliable_ServerApi = ({} :: any) :: Net_Event072Down_reliable_ServerApi,
    Net_Event072Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event072Up_reliable_ClientEventCallback,
    Net_Event072Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event072Up_reliable_ServerEventCallback,
    Net_Event072Up_reliable_ClientApi = ({} :: any) :: Net_Event072Up_reliable_ClientApi,
    Net_Event072Up_reliable_ServerApi = ({} :: any) :: Net_Event072Up_reliable_ServerApi,
    Net_Event073Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event073Down_reliable_ClientEventCallback,
    Net_Event073Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event073Down_reliable_ServerEventCallback,
    Net_Event073Down_reliable_ClientApi = ({} :: any) :: Net_Event073Down_reliable_ClientApi,
    Net_Event073Down_reliable_ServerApi = ({} :: any) :: Net_Event073Down_reliable_ServerApi,
    Net_Event073Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event073Up_reliable_ClientEventCallback,
    Net_Event073Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event073Up_reliable_ServerEventCallback,
    Net_Event073Up_reliable_ClientApi = ({} :: any) :: Net_Event073Up_reliable_ClientApi,
    Net_Event073Up_reliable_ServerApi = ({} :: any) :: Net_Event073Up_reliable_ServerApi,
    Net_Event074Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event074Down_reliable_ClientEventCallback,
    Net_Event074Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event074Down_reliable_ServerEventCallback,
    Net_Event074Down_reliable_ClientApi = ({} :: any) :: Net_Event074Down_reliable_ClientApi,
    Net_Event074Down_reliable_ServerApi = ({} :: any) :: Net_Event074Down_reliable_ServerApi,
    Net_Event074Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event074Up_reliable_ClientEventCallback,
    Net_Event074Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event074Up_reliable_ServerEventCallback,
    Net_Event074Up_reliable_ClientApi = ({} :: any) :: Net_Event074Up_reliable_ClientApi,
    Net_Event074Up_reliable_ServerApi = ({} :: any) :: Net_Event074Up_reliable_ServerApi,
    Net_Event075Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event075Down_reliable_ClientEventCallback,
    Net_Event075Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event075Down_reliable_ServerEventCallback,
    Net_Event075Down_reliable_ClientApi = ({} :: any) :: Net_Event075Down_reliable_ClientApi,
    Net_Event075Down_reliable_ServerApi = ({} :: any) :: Net_Event075Down_reliable_ServerApi,
    Net_Event075Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event075Up_reliable_ClientEventCallback,
    Net_Event075Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event075Up_reliable_ServerEventCallback,
    Net_Event075Up_reliable_ClientApi = ({} :: any) :: Net_Event075Up_reliable_ClientApi,
    Net_Event075Up_reliable_ServerApi = ({} :: any) :: Net_Event075Up_reliable_ServerApi,
    Net_Event076Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event076Down_reliable_ClientEventCallback,
    Net_Event076Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event076Down_reliable_ServerEventCallback,
    Net_Event076Down_reliable_ClientApi = ({} :: any) :: Net_Event076Down_reliable_ClientApi,
    Net_Event076Down_reliable_ServerApi = ({} :: any) :: Net_Event076Down_reliable_ServerApi,
    Net_Event076Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event076Up_reliable_ClientEventCallback,
    Net_Event076Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event076Up_reliable_ServerEventCallback,
    Net_Event076Up_reliable_ClientApi = ({} :: any) :: Net_Event076Up_reliable_ClientApi,
    Net_Event076Up_reliable_ServerApi = ({} :: any) :: Net_Event076Up_reliable_ServerApi,
    Net_Event077Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event077Down_reliable_ClientEventCallback,
    Net_Event077Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event077Down_reliable_ServerEventCallback,
    Net_Event077Down_reliable_ClientApi = ({} :: any) :: Net_Event077Down_reliable_ClientApi,
    Net_Event077Down_reliable_ServerApi = ({} :: any) :: Net_Event077Down_reliable_ServerApi,
    Net_Event077Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event077Up_reliable_ClientEventCallback,
    Net_Event077Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event077Up_reliable_ServerEventCallback,
    Net_Event077Up_reliable_ClientApi = ({} :: any) :: Net_Event077Up_reliable_ClientApi,
    Net_Event077Up_reliable_ServerApi = ({} :: any) :: Net_Event077Up_reliable_ServerApi,
    Net_Event078Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event078Down_reliable_ClientEventCallback,
    Net_Event078Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event078Down_reliable_ServerEventCallback,
    Net_Event078Down_reliable_ClientApi = ({} :: any) :: Net_Event078Down_reliable_ClientApi,
    Net_Event078Down_reliable_ServerApi = ({} :: any) :: Net_Event078Down_reliable_ServerApi,
    Net_Event078Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event078Up_reliable_ClientEventCallback,
    Net_Event078Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event078Up_reliable_ServerEventCallback,
    Net_Event078Up_reliable_ClientApi = ({} :: any) :: Net_Event078Up_reliable_ClientApi,
    Net_Event078Up_reliable_ServerApi = ({} :: any) :: Net_Event078Up_reliable_ServerApi,
    Net_Event079Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event079Down_reliable_ClientEventCallback,
    Net_Event079Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event079Down_reliable_ServerEventCallback,
    Net_Event079Down_reliable_ClientApi = ({} :: any) :: Net_Event079Down_reliable_ClientApi,
    Net_Event079Down_reliable_ServerApi = ({} :: any) :: Net_Event079Down_reliable_ServerApi,
    Net_Event079Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event079Up_reliable_ClientEventCallback,
    Net_Event079Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event079Up_reliable_ServerEventCallback,
    Net_Event079Up_reliable_ClientApi = ({} :: any) :: Net_Event079Up_reliable_ClientApi,
    Net_Event079Up_reliable_ServerApi = ({} :: any) :: Net_Event079Up_reliable_ServerApi,
    Net_Event080Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event080Down_reliable_ClientEventCallback,
    Net_Event080Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event080Down_reliable_ServerEventCallback,
    Net_Event080Down_reliable_ClientApi = ({} :: any) :: Net_Event080Down_reliable_ClientApi,
    Net_Event080Down_reliable_ServerApi = ({} :: any) :: Net_Event080Down_reliable_ServerApi,
    Net_Event080Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event080Up_reliable_ClientEventCallback,
    Net_Event080Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event080Up_reliable_ServerEventCallback,
    Net_Event080Up_reliable_ClientApi = ({} :: any) :: Net_Event080Up_reliable_ClientApi,
    Net_Event080Up_reliable_ServerApi = ({} :: any) :: Net_Event080Up_reliable_ServerApi,
    Net_Event081Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event081Down_reliable_ClientEventCallback,
    Net_Event081Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event081Down_reliable_ServerEventCallback,
    Net_Event081Down_reliable_ClientApi = ({} :: any) :: Net_Event081Down_reliable_ClientApi,
    Net_Event081Down_reliable_ServerApi = ({} :: any) :: Net_Event081Down_reliable_ServerApi,
    Net_Event081Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event081Up_reliable_ClientEventCallback,
    Net_Event081Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event081Up_reliable_ServerEventCallback,
    Net_Event081Up_reliable_ClientApi = ({} :: any) :: Net_Event081Up_reliable_ClientApi,
    Net_Event081Up_reliable_ServerApi = ({} :: any) :: Net_Event081Up_reliable_ServerApi,
    Net_Event082Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event082Down_reliable_ClientEventCallback,
    Net_Event082Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event082Down_reliable_ServerEventCallback,
    Net_Event082Down_reliable_ClientApi = ({} :: any) :: Net_Event082Down_reliable_ClientApi,
    Net_Event082Down_reliable_ServerApi = ({} :: any) :: Net_Event082Down_reliable_ServerApi,
    Net_Event082Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event082Up_reliable_ClientEventCallback,
    Net_Event082Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event082Up_reliable_ServerEventCallback,
    Net_Event082Up_reliable_ClientApi = ({} :: any) :: Net_Event082Up_reliable_ClientApi,
    Net_Event082Up_reliable_ServerApi = ({} :: any) :: Net_Event082Up_reliable_ServerApi,
    Net_Event083Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event083Down_reliable_ClientEventCallback,
    Net_Event083Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event083Down_reliable_ServerEventCallback,
    Net_Event083Down_reliable_ClientApi = ({} :: any) :: Net_Event083Down_reliable_ClientApi,
    Net_Event083Down_reliable_ServerApi = ({} :: any) :: Net_Event083Down_reliable_ServerApi,
    Net_Event083Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event083Up_reliable_ClientEventCallback,
    Net_Event083Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event083Up_reliable_ServerEventCallback,
    Net_Event083Up_reliable_ClientApi = ({} :: any) :: Net_Event083Up_reliable_ClientApi,
    Net_Event083Up_reliable_ServerApi = ({} :: any) :: Net_Event083Up_reliable_ServerApi,
    Net_Event084Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event084Down_reliable_ClientEventCallback,
    Net_Event084Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event084Down_reliable_ServerEventCallback,
    Net_Event084Down_reliable_ClientApi = ({} :: any) :: Net_Event084Down_reliable_ClientApi,
    Net_Event084Down_reliable_ServerApi = ({} :: any) :: Net_Event084Down_reliable_ServerApi,
    Net_Event084Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event084Up_reliable_ClientEventCallback,
    Net_Event084Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event084Up_reliable_ServerEventCallback,
    Net_Event084Up_reliable_ClientApi = ({} :: any) :: Net_Event084Up_reliable_ClientApi,
    Net_Event084Up_reliable_ServerApi = ({} :: any) :: Net_Event084Up_reliable_ServerApi,
    Net_Event085Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event085Down_reliable_ClientEventCallback,
    Net_Event085Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event085Down_reliable_ServerEventCallback,
    Net_Event085Down_reliable_ClientApi = ({} :: any) :: Net_Event085Down_reliable_ClientApi,
    Net_Event085Down_reliable_ServerApi = ({} :: any) :: Net_Event085Down_reliable_ServerApi,
    Net_Event085Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event085Up_reliable_ClientEventCallback,
    Net_Event085Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event085Up_reliable_ServerEventCallback,
    Net_Event085Up_reliable_ClientApi = ({} :: any) :: Net_Event085Up_reliable_ClientApi,
    Net_Event085Up_reliable_ServerApi = ({} :: any) :: Net_Event085Up_reliable_ServerApi,
    Net_Event086Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event086Down_reliable_ClientEventCallback,
    Net_Event086Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event086Down_reliable_ServerEventCallback,
    Net_Event086Down_reliable_ClientApi = ({} :: any) :: Net_Event086Down_reliable_ClientApi,
    Net_Event086Down_reliable_ServerApi = ({} :: any) :: Net_Event086Down_reliable_ServerApi,
    Net_Event086Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event086Up_reliable_ClientEventCallback,
    Net_Event086Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event086Up_reliable_ServerEventCallback,
    Net_Event086Up_reliable_ClientApi = ({} :: any) :: Net_Event086Up_reliable_ClientApi,
    Net_Event086Up_reliable_ServerApi = ({} :: any) :: Net_Event086Up_reliable_ServerApi,
    Net_Event087Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event087Down_reliable_ClientEventCallback,
    Net_Event087Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event087Down_reliable_ServerEventCallback,
    Net_Event087Down_reliable_ClientApi = ({} :: any) :: Net_Event087Down_reliable_ClientApi,
    Net_Event087Down_reliable_ServerApi = ({} :: any) :: Net_Event087Down_reliable_ServerApi,
    Net_Event087Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event087Up_reliable_ClientEventCallback,
    Net_Event087Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event087Up_reliable_ServerEventCallback,
    Net_Event087Up_reliable_ClientApi = ({} :: any) :: Net_Event087Up_reliable_ClientApi,
    Net_Event087Up_reliable_ServerApi = ({} :: any) :: Net_Event087Up_reliable_ServerApi,
    Net_Event088Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event088Down_reliable_ClientEventCallback,
    Net_Event088Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event088Down_reliable_ServerEventCallback,
    Net_Event088Down_reliable_ClientApi = ({} :: any) :: Net_Event088Down_reliable_ClientApi,
    Net_Event088Down_reliable_ServerApi = ({} :: any) :: Net_Event088Down_reliable_ServerApi,
    Net_Event088Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event088Up_reliable_ClientEventCallback,
    Net_Event088Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event088Up_reliable_ServerEventCallback,
    Net_Event088Up_reliable_ClientApi = ({} :: any) :: Net_Event088Up_reliable_ClientApi,
    Net_Event088Up_reliable_ServerApi = ({} :: any) :: Net_Event088Up_reliable_ServerApi,
    Net_Event089Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event089Down_reliable_ClientEventCallback,
    Net_Event089Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event089Down_reliable_ServerEventCallback,
    Net_Event089Down_reliable_ClientApi = ({} :: any) :: Net_Event089Down_reliable_ClientApi,
    Net_Event089Down_reliable_ServerApi = ({} :: any) :: Net_Event089Down_reliable_ServerApi,
    Net_Event089Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event089Up_reliable_ClientEventCallback,
    Net_Event089Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event089Up_reliable_ServerEventCallback,
    Net_Event089Up_reliable_ClientApi = ({} :: any) :: Net_Event089Up_reliable_ClientApi,
    Net_Event089Up_reliable_ServerApi = ({} :: any) :: Net_Event089Up_reliable_ServerApi,
    Net_Event090Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event090Down_reliable_ClientEventCallback,
    Net_Event090Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event090Down_reliable_ServerEventCallback,
    Net_Event090Down_reliable_ClientApi = ({} :: any) :: Net_Event090Down_reliable_ClientApi,
    Net_Event090Down_reliable_ServerApi = ({} :: any) :: Net_Event090Down_reliable_ServerApi,
    Net_Event090Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event090Up_reliable_ClientEventCallback,
    Net_Event090Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event090Up_reliable_ServerEventCallback,
    Net_Event090Up_reliable_ClientApi = ({} :: any) :: Net_Event090Up_reliable_ClientApi,
    Net_Event090Up_reliable_ServerApi = ({} :: any) :: Net_Event090Up_reliable_ServerApi,
    Net_Event091Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event091Down_reliable_ClientEventCallback,
    Net_Event091Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event091Down_reliable_ServerEventCallback,
    Net_Event091Down_reliable_ClientApi = ({} :: any) :: Net_Event091Down_reliable_ClientApi,
    Net_Event091Down_reliable_ServerApi = ({} :: any) :: Net_Event091Down_reliable_ServerApi,
    Net_Event091Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event091Up_reliable_ClientEventCallback,
    Net_Event091Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event091Up_reliable_ServerEventCallback,
    Net_Event091Up_reliable_ClientApi = ({} :: any) :: Net_Event091Up_reliable_ClientApi,
    Net_Event091Up_reliable_ServerApi = ({} :: any) :: Net_Event091Up_reliable_ServerApi,
    Net_Event092Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event092Down_reliable_ClientEventCallback,
    Net_Event092Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event092Down_reliable_ServerEventCallback,
    Net_Event092Down_reliable_ClientApi = ({} :: any) :: Net_Event092Down_reliable_ClientApi,
    Net_Event092Down_reliable_ServerApi = ({} :: any) :: Net_Event092Down_reliable_ServerApi,
    Net_Event092Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event092Up_reliable_ClientEventCallback,
    Net_Event092Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event092Up_reliable_ServerEventCallback,
    Net_Event092Up_reliable_ClientApi = ({} :: any) :: Net_Event092Up_reliable_ClientApi,
    Net_Event092Up_reliable_ServerApi = ({} :: any) :: Net_Event092Up_reliable_ServerApi,
    Net_Event093Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event093Down_reliable_ClientEventCallback,
    Net_Event093Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event093Down_reliable_ServerEventCallback,
    Net_Event093Down_reliable_ClientApi = ({} :: any) :: Net_Event093Down_reliable_ClientApi,
    Net_Event093Down_reliable_ServerApi = ({} :: any) :: Net_Event093Down_reliable_ServerApi,
    Net_Event093Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event093Up_reliable_ClientEventCallback,
    Net_Event093Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event093Up_reliable_ServerEventCallback,
    Net_Event093Up_reliable_ClientApi = ({} :: any) :: Net_Event093Up_reliable_ClientApi,
    Net_Event093Up_reliable_ServerApi = ({} :: any) :: Net_Event093Up_reliable_ServerApi,
    Net_Event094Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event094Down_reliable_ClientEventCallback,
    Net_Event094Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event094Down_reliable_ServerEventCallback,
    Net_Event094Down_reliable_ClientApi = ({} :: any) :: Net_Event094Down_reliable_ClientApi,
    Net_Event094Down_reliable_ServerApi = ({} :: any) :: Net_Event094Down_reliable_ServerApi,
    Net_Event094Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event094Up_reliable_ClientEventCallback,
    Net_Event094Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event094Up_reliable_ServerEventCallback,
    Net_Event094Up_reliable_ClientApi = ({} :: any) :: Net_Event094Up_reliable_ClientApi,
    Net_Event094Up_reliable_ServerApi = ({} :: any) :: Net_Event094Up_reliable_ServerApi,
    Net_Event095Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event095Down_reliable_ClientEventCallback,
    Net_Event095Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event095Down_reliable_ServerEventCallback,
    Net_Event095Down_reliable_ClientApi = ({} :: any) :: Net_Event095Down_reliable_ClientApi,
    Net_Event095Down_reliable_ServerApi = ({} :: any) :: Net_Event095Down_reliable_ServerApi,
    Net_Event095Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event095Up_reliable_ClientEventCallback,
    Net_Event095Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event095Up_reliable_ServerEventCallback,
    Net_Event095Up_reliable_ClientApi = ({} :: any) :: Net_Event095Up_reliable_ClientApi,
    Net_Event095Up_reliable_ServerApi = ({} :: any) :: Net_Event095Up_reliable_ServerApi,
    Net_Event096Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event096Down_reliable_ClientEventCallback,
    Net_Event096Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event096Down_reliable_ServerEventCallback,
    Net_Event096Down_reliable_ClientApi = ({} :: any) :: Net_Event096Down_reliable_ClientApi,
    Net_Event096Down_reliable_ServerApi = ({} :: any) :: Net_Event096Down_reliable_ServerApi,
    Net_Event096Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event096Up_reliable_ClientEventCallback,
    Net_Event096Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event096Up_reliable_ServerEventCallback,
    Net_Event096Up_reliable_ClientApi = ({} :: any) :: Net_Event096Up_reliable_ClientApi,
    Net_Event096Up_reliable_ServerApi = ({} :: any) :: Net_Event096Up_reliable_ServerApi,
    Net_Event097Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event097Down_reliable_ClientEventCallback,
    Net_Event097Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event097Down_reliable_ServerEventCallback,
    Net_Event097Down_reliable_ClientApi = ({} :: any) :: Net_Event097Down_reliable_ClientApi,
    Net_Event097Down_reliable_ServerApi = ({} :: any) :: Net_Event097Down_reliable_ServerApi,
    Net_Event097Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event097Up_reliable_ClientEventCallback,
    Net_Event097Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event097Up_reliable_ServerEventCallback,
    Net_Event097Up_reliable_ClientApi = ({} :: any) :: Net_Event097Up_reliable_ClientApi,
    Net_Event097Up_reliable_ServerApi = ({} :: any) :: Net_Event097Up_reliable_ServerApi,
    Net_Event098Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event098Down_reliable_ClientEventCallback,
    Net_Event098Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event098Down_reliable_ServerEventCallback,
    Net_Event098Down_reliable_ClientApi = ({} :: any) :: Net_Event098Down_reliable_ClientApi,
    Net_Event098Down_reliable_ServerApi = ({} :: any) :: Net_Event098Down_reliable_ServerApi,
    Net_Event098Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event098Up_reliable_ClientEventCallback,
    Net_Event098Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event098Up_reliable_ServerEventCallback,
    Net_Event098Up_reliable_ClientApi = ({} :: any) :: Net_Event098Up_reliable_ClientApi,
    Net_Event098Up_reliable_ServerApi = ({} :: any) :: Net_Event098Up_reliable_ServerApi,
    Net_Event099Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event099Down_reliable_ClientEventCallback,
    Net_Event099Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event099Down_reliable_ServerEventCallback,
    Net_Event099Down_reliable_ClientApi = ({} :: any) :: Net_Event099Down_reliable_ClientApi,
    Net_Event099Down_reliable_ServerApi = ({} :: any) :: Net_Event099Down_reliable_ServerApi,
    Net_Event099Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event099Up_reliable_ClientEventCallback,
    Net_Event099Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event099Up_reliable_ServerEventCallback,
    Net_Event099Up_reliable_ClientApi = ({} :: any) :: Net_Event099Up_reliable_ClientApi,
    Net_Event099Up_reliable_ServerApi = ({} :: any) :: Net_Event099Up_reliable_ServerApi,
    Net_Event100Down_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event100Down_reliable_ClientEventCallback,
    Net_Event100Down_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event100Down_reliable_ServerEventCallback,
    Net_Event100Down_reliable_ClientApi = ({} :: any) :: Net_Event100Down_reliable_ClientApi,
    Net_Event100Down_reliable_ServerApi = ({} :: any) :: Net_Event100Down_reliable_ServerApi,
    Net_Event100Up_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Event100Up_reliable_ClientEventCallback,
    Net_Event100Up_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Event100Up_reliable_ServerEventCallback,
    Net_Event100Up_reliable_ClientApi = ({} :: any) :: Net_Event100Up_reliable_ClientApi,
    Net_Event100Up_reliable_ServerApi = ({} :: any) :: Net_Event100Up_reliable_ServerApi,
    NetClient = ({} :: any) :: NetClient,
    NetServer = ({} :: any) :: NetServer,
    Net = ({} :: any) :: Net,
}

return table.freeze(Types)

