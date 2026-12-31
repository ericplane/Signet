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

export type Entity = {
    id: u16,
    pos: Vector3,
    rot: Vector3,
    hp: u8,
    alive: boolean,
    crouching: boolean,
    sprinting: boolean,
    grounded: boolean,
}

export type Guild = {
    name: string, -- string<32>
    rank: u8,
    motto: string?,
}

export type Settings = {
    volume: u8,
    sensitivity: f32,
    language: string?,
}

export type Mixed = {
    name: string, -- string<32>
    title: string?,
    level: u16,
    guild: Guild?,
    settings: Settings,
    lastMessage: string?,
}

export type Item = {
    id: u16,
    count: u16,
    name: string, -- string<16>
    rarity: u8,
    equipped: boolean,
}

export type InventoryData = {
    rev: u16,
    gold: u32,
    items: { Item },
}

export type UploadData = {
    rev: u16,
    gold: u32,
    items: { Item },
}

export type Net_Entities_reliable_Args = () -> { Entity }
export type Net_Entities_reliable_TupleHandler = ({ Entity }) -> ()
export type Net_Entities_reliable_ClientEventCallback = (data: { Entity }) -> ()
export type Net_Entities_reliable_ServerEventCallback = (player: Player, data: { Entity }) -> ()
export type Net_Entities_reliable_ClientApi = {
    On: (Net_Entities_reliable_ClientEventCallback) -> Connection,
}
export type Net_Entities_reliable_ServerApi = {
    Fire: (Player, { Entity }) -> boolean,
    FireAll: ({ Entity }) -> boolean,
    FireList: ({ Player }, { Entity }) -> boolean,
    FireExcept: (Player, { Entity }) -> boolean,
}

export type Net_Bools_reliable_Args = () -> { boolean }
export type Net_Bools_reliable_TupleHandler = ({ boolean }) -> ()
export type Net_Bools_reliable_ClientEventCallback = (data: { boolean }) -> ()
export type Net_Bools_reliable_ServerEventCallback = (player: Player, data: { boolean }) -> ()
export type Net_Bools_reliable_ClientApi = {
    On: (Net_Bools_reliable_ClientEventCallback) -> Connection,
}
export type Net_Bools_reliable_ServerApi = {
    Fire: (Player, { boolean }) -> boolean,
    FireAll: ({ boolean }) -> boolean,
    FireList: ({ Player }, { boolean }) -> boolean,
    FireExcept: (Player, { boolean }) -> boolean,
}

export type Net_MixedDown_reliable_Args = () -> Mixed
export type Net_MixedDown_reliable_TupleHandler = (Mixed) -> ()
export type Net_MixedDown_reliable_ClientEventCallback = (data: Mixed) -> ()
export type Net_MixedDown_reliable_ServerEventCallback = (player: Player, data: Mixed) -> ()
export type Net_MixedDown_reliable_ClientApi = {
    On: (Net_MixedDown_reliable_ClientEventCallback) -> Connection,
}
export type Net_MixedDown_reliable_ServerApi = {
    Fire: (Player, Mixed) -> boolean,
    FireAll: (Mixed) -> boolean,
    FireList: ({ Player }, Mixed) -> boolean,
    FireExcept: (Player, Mixed) -> boolean,
}

export type Net_MixedUp_reliable_Args = () -> Mixed
export type Net_MixedUp_reliable_TupleHandler = (Mixed) -> ()
export type Net_MixedUp_reliable_ClientEventCallback = (data: Mixed) -> ()
export type Net_MixedUp_reliable_ServerEventCallback = (player: Player, data: Mixed) -> ()
export type Net_MixedUp_reliable_ClientApi = {
    Fire: (Mixed) -> boolean,
}
export type Net_MixedUp_reliable_ServerApi = {
    On: (Net_MixedUp_reliable_ServerEventCallback) -> Connection,
}

export type Net_Small_reliable_Args = () -> (u8, f32)
export type Net_Small_reliable_TupleHandler = (u8, f32) -> ()
export type Net_Small_reliable_ClientEventCallback = (v1: u8, v2: f32) -> ()
export type Net_Small_reliable_ServerEventCallback = (player: Player, v1: u8, v2: f32) -> ()
export type Net_Small_reliable_ClientApi = {
    Fire: (u8, f32) -> boolean,
}
export type Net_Small_reliable_ServerApi = {
    On: (Net_Small_reliable_ServerEventCallback) -> Connection,
}

export type Net_Echo_function_RequestTuple = () -> u32
export type Net_Echo_function_ResponseTuple = () -> u32
export type Net_Echo_function_ClientCall = (u32) -> u32
export type Net_Echo_function_ServerCall = (Player, u32) -> u32
export type Net_Echo_function_ClientHandler = (u32) -> u32
export type Net_Echo_function_ServerHandler = (Player, u32) -> u32
export type Net_Echo_function_ClientFunctionCallback = (v1: u32) -> u32
export type Net_Echo_function_ServerFunctionCallback = (player: Player, v1: u32) -> u32
export type Net_Echo_function_ClientApi = {
    On: (Net_Echo_function_ClientFunctionCallback) -> Connection,
    Call: Net_Echo_function_ClientCall,
}
export type Net_Echo_function_ServerApi = {
    On: (Net_Echo_function_ServerFunctionCallback) -> Connection,
    Call: Net_Echo_function_ServerCall,
}

export type Net_Inventory_reliable_Args = () -> InventoryData
export type Net_Inventory_reliable_TupleHandler = (InventoryData) -> ()
export type Net_Inventory_reliable_ClientEventCallback = (data: InventoryData) -> ()
export type Net_Inventory_reliable_ServerEventCallback = (player: Player, data: InventoryData) -> ()
export type Net_Inventory_reliable_ClientApi = {
    On: (Net_Inventory_reliable_ClientEventCallback) -> Connection,
}
export type Net_Inventory_reliable_ServerApi = {
    Fire: (Player, InventoryData) -> boolean,
    FireAll: (InventoryData) -> boolean,
    FireList: ({ Player }, InventoryData) -> boolean,
    FireExcept: (Player, InventoryData) -> boolean,
}

export type Net_Upload_reliable_Args = () -> UploadData
export type Net_Upload_reliable_TupleHandler = (UploadData) -> ()
export type Net_Upload_reliable_ClientEventCallback = (data: UploadData) -> ()
export type Net_Upload_reliable_ServerEventCallback = (player: Player, data: UploadData) -> ()
export type Net_Upload_reliable_ClientApi = {
    Fire: (UploadData) -> boolean,
}
export type Net_Upload_reliable_ServerApi = {
    On: (Net_Upload_reliable_ServerEventCallback) -> Connection,
}

export type NetClient = {
Entities: Net_Entities_reliable_ClientApi,
Bools: Net_Bools_reliable_ClientApi,
MixedDown: Net_MixedDown_reliable_ClientApi,
MixedUp: Net_MixedUp_reliable_ClientApi,
Small: Net_Small_reliable_ClientApi,
Echo: Net_Echo_function_ClientApi,
Inventory: Net_Inventory_reliable_ClientApi,
Upload: Net_Upload_reliable_ClientApi,
StepReplication: () -> (),
Stats: NetStats,
}

export type NetServer = {
Entities: Net_Entities_reliable_ServerApi,
Bools: Net_Bools_reliable_ServerApi,
MixedDown: Net_MixedDown_reliable_ServerApi,
MixedUp: Net_MixedUp_reliable_ServerApi,
Small: Net_Small_reliable_ServerApi,
Echo: Net_Echo_function_ServerApi,
Inventory: Net_Inventory_reliable_ServerApi,
Upload: Net_Upload_reliable_ServerApi,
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
    Entity = ({} :: any) :: Entity,
    Guild = ({} :: any) :: Guild,
    Settings = ({} :: any) :: Settings,
    Mixed = ({} :: any) :: Mixed,
    Item = ({} :: any) :: Item,
    InventoryData = ({} :: any) :: InventoryData,
    UploadData = ({} :: any) :: UploadData,
    Net_Entities_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Entities_reliable_ClientEventCallback,
    Net_Entities_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Entities_reliable_ServerEventCallback,
    Net_Entities_reliable_ClientApi = ({} :: any) :: Net_Entities_reliable_ClientApi,
    Net_Entities_reliable_ServerApi = ({} :: any) :: Net_Entities_reliable_ServerApi,
    Net_Bools_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Bools_reliable_ClientEventCallback,
    Net_Bools_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Bools_reliable_ServerEventCallback,
    Net_Bools_reliable_ClientApi = ({} :: any) :: Net_Bools_reliable_ClientApi,
    Net_Bools_reliable_ServerApi = ({} :: any) :: Net_Bools_reliable_ServerApi,
    Net_MixedDown_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_MixedDown_reliable_ClientEventCallback,
    Net_MixedDown_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_MixedDown_reliable_ServerEventCallback,
    Net_MixedDown_reliable_ClientApi = ({} :: any) :: Net_MixedDown_reliable_ClientApi,
    Net_MixedDown_reliable_ServerApi = ({} :: any) :: Net_MixedDown_reliable_ServerApi,
    Net_MixedUp_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_MixedUp_reliable_ClientEventCallback,
    Net_MixedUp_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_MixedUp_reliable_ServerEventCallback,
    Net_MixedUp_reliable_ClientApi = ({} :: any) :: Net_MixedUp_reliable_ClientApi,
    Net_MixedUp_reliable_ServerApi = ({} :: any) :: Net_MixedUp_reliable_ServerApi,
    Net_Small_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Small_reliable_ClientEventCallback,
    Net_Small_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Small_reliable_ServerEventCallback,
    Net_Small_reliable_ClientApi = ({} :: any) :: Net_Small_reliable_ClientApi,
    Net_Small_reliable_ServerApi = ({} :: any) :: Net_Small_reliable_ServerApi,
    Net_Echo_function_ClientFunctionCallback = ((function(...) end) :: any) :: Net_Echo_function_ClientFunctionCallback,
    Net_Echo_function_ServerFunctionCallback = ((function(...) end) :: any) :: Net_Echo_function_ServerFunctionCallback,
    Net_Echo_function_ClientApi = ({} :: any) :: Net_Echo_function_ClientApi,
    Net_Echo_function_ServerApi = ({} :: any) :: Net_Echo_function_ServerApi,
    Net_Inventory_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Inventory_reliable_ClientEventCallback,
    Net_Inventory_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Inventory_reliable_ServerEventCallback,
    Net_Inventory_reliable_ClientApi = ({} :: any) :: Net_Inventory_reliable_ClientApi,
    Net_Inventory_reliable_ServerApi = ({} :: any) :: Net_Inventory_reliable_ServerApi,
    Net_Upload_reliable_ClientEventCallback = ((function(...) end) :: any) :: Net_Upload_reliable_ClientEventCallback,
    Net_Upload_reliable_ServerEventCallback = ((function(...) end) :: any) :: Net_Upload_reliable_ServerEventCallback,
    Net_Upload_reliable_ClientApi = ({} :: any) :: Net_Upload_reliable_ClientApi,
    Net_Upload_reliable_ServerApi = ({} :: any) :: Net_Upload_reliable_ServerApi,
    NetClient = ({} :: any) :: NetClient,
    NetServer = ({} :: any) :: NetServer,
    Net = ({} :: any) :: Net,
}

return table.freeze(Types)

