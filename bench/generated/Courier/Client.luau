--!nocheck
--!nolint ImplicitReturn
--!optimize 2

--[=[
	Client: the schema's events and functions as a client sends and receives them

	Made by the Courier compiler from a schema: change the schema and compile again rather than
	editing this file

	A stream is a buffer that holds a header of six 32-bit words, then the bits of the messages
	written so far, and the bytes of their strings and buffers, which grow down from its end. The
	words, by name:
		HEADER_CURSOR     the bit where the next message starts; HEADER_BITS in an empty stream
		HEADER_LIMIT      the bit a message may not reach: 4 bytes before the end while the stream has
		                  no string bytes, otherwise Top * 8 - GAP
		HEADER_TOP        the byte where the string bytes begin, which the writers hold as Top
		HEADER_INSTANCES  how many Instances the stream's list holds
		HEADER_MARK       0, or 1 + the bit, counted from the header's end, where the padding of the
		                  first padded list or aligned float starts, which the writers hold as Mark
		HEADER_END        the stream's length in bytes, which costs less to read than buffer.len
	Appending a stream to another moves the Lead bits before its Mark to the other's cursor, and
	copies the Rest, the bits after that padding, whole from the next byte boundary
--]=]

local Courier = require(game:GetService("ReplicatedStorage"):WaitForChild("Bench"):WaitForChild("Vendor"):WaitForChild("Courier"):WaitForChild("Courier"))

export type Future<T...> = Courier.Future<T...>

type function PickCall(Union: type, Name: type)
	local Variants = if Union:is("union") then Union:components() else { Union }
	for _, Variant in Variants do
		if Variant:readproperty(types.singleton("Name")) == Name then
			return Variant
		end
	end
	if Name:is("singleton") then
		error(`no event is named {Name:value()}`)
	end
	error("Call takes an event's name in quotes")
end

export type Calls = { read Name: "Entities", read Player: nil, Args: { List: { Entity } }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Bools", read Player: nil, Args: { List: { boolean } }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "MixedDown", read Player: nil, Args: { Value: Mixed }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event001Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event002Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event003Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event004Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event005Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event006Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event007Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event008Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event009Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event010Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event011Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event012Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event013Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event014Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event015Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event016Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event017Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event018Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event019Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event020Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event021Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event022Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event023Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event024Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event025Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event026Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event027Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event028Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event029Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event030Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event031Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event032Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event033Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event034Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event035Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event036Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event037Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event038Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event039Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event040Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event041Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event042Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event043Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event044Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event045Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event046Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event047Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event048Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event049Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event050Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event051Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event052Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event053Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event054Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event055Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event056Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event057Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event058Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event059Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event060Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event061Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event062Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event063Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event064Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event065Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event066Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event067Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event068Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event069Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event070Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event071Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event072Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event073Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event074Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event075Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event076Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event077Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event078Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event079Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event080Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event081Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event082Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event083Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event084Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event085Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event086Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event087Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event088Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event089Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event090Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event091Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event092Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event093Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event094Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event095Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event096Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event097Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event098Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event099Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event100Down", read Player: nil, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Inventory", read Player: nil, Args: { Value: InventoryState }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Targets", read Player: nil, Args: { List: { TargetState } }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Records", read Player: nil, Args: { List: { KeyedRecord } }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Snapshot", read Player: nil, Args: { List: { KeyedRecord } }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Crowd", read Player: nil, Args: { Id: number, Seq: number, Pos: Vector3, Yaw: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
export type Call<N> = PickCall<Calls, N>

export type Stream = buffer

export type Entity = {
	id: number,
	pos: Vector3,
	rot: Vector3,
	hp: number,
	alive: boolean,
	crouching: boolean,
	sprinting: boolean,
	grounded: boolean,
}

export type Guild = {
	name: string,
	rank: number,
	motto: string?,
}

export type Settings = {
	volume: number,
	sensitivity: number,
	language: string?,
}

export type Mixed = {
	name: string,
	title: string?,
	level: number,
	guild: Guild?,
	settings: Settings,
	lastMessage: string?,
}

export type Item = {
	id: number,
	count: number,
	name: string,
	rarity: number,
	equipped: boolean,
}

export type InventoryState = {
	rev: number,
	gold: number,
	items: { Item },
}

export type UploadState = {
	rev: number,
	gold: number,
	items: { Item },
}

export type TargetState = {
	target: Instance?,
	hp: number,
	pos: Vector3,
}

export type KeyedRecord = {
	id: number,
	count: number,
	level: number,
	equipped: boolean,
}

export type ClientHandlers = {
	Entities: ((List: { Entity }) -> ())?,
	Bools: ((List: { boolean }) -> ())?,
	MixedDown: ((Value: Mixed) -> ())?,
	Event001Down: ((A: number, B: number) -> ())?,
	Event002Down: ((A: number, B: number) -> ())?,
	Event003Down: ((A: number, B: number) -> ())?,
	Event004Down: ((A: number, B: number) -> ())?,
	Event005Down: ((A: number, B: number) -> ())?,
	Event006Down: ((A: number, B: number) -> ())?,
	Event007Down: ((A: number, B: number) -> ())?,
	Event008Down: ((A: number, B: number) -> ())?,
	Event009Down: ((A: number, B: number) -> ())?,
	Event010Down: ((A: number, B: number) -> ())?,
	Event011Down: ((A: number, B: number) -> ())?,
	Event012Down: ((A: number, B: number) -> ())?,
	Event013Down: ((A: number, B: number) -> ())?,
	Event014Down: ((A: number, B: number) -> ())?,
	Event015Down: ((A: number, B: number) -> ())?,
	Event016Down: ((A: number, B: number) -> ())?,
	Event017Down: ((A: number, B: number) -> ())?,
	Event018Down: ((A: number, B: number) -> ())?,
	Event019Down: ((A: number, B: number) -> ())?,
	Event020Down: ((A: number, B: number) -> ())?,
	Event021Down: ((A: number, B: number) -> ())?,
	Event022Down: ((A: number, B: number) -> ())?,
	Event023Down: ((A: number, B: number) -> ())?,
	Event024Down: ((A: number, B: number) -> ())?,
	Event025Down: ((A: number, B: number) -> ())?,
	Event026Down: ((A: number, B: number) -> ())?,
	Event027Down: ((A: number, B: number) -> ())?,
	Event028Down: ((A: number, B: number) -> ())?,
	Event029Down: ((A: number, B: number) -> ())?,
	Event030Down: ((A: number, B: number) -> ())?,
	Event031Down: ((A: number, B: number) -> ())?,
	Event032Down: ((A: number, B: number) -> ())?,
	Event033Down: ((A: number, B: number) -> ())?,
	Event034Down: ((A: number, B: number) -> ())?,
	Event035Down: ((A: number, B: number) -> ())?,
	Event036Down: ((A: number, B: number) -> ())?,
	Event037Down: ((A: number, B: number) -> ())?,
	Event038Down: ((A: number, B: number) -> ())?,
	Event039Down: ((A: number, B: number) -> ())?,
	Event040Down: ((A: number, B: number) -> ())?,
	Event041Down: ((A: number, B: number) -> ())?,
	Event042Down: ((A: number, B: number) -> ())?,
	Event043Down: ((A: number, B: number) -> ())?,
	Event044Down: ((A: number, B: number) -> ())?,
	Event045Down: ((A: number, B: number) -> ())?,
	Event046Down: ((A: number, B: number) -> ())?,
	Event047Down: ((A: number, B: number) -> ())?,
	Event048Down: ((A: number, B: number) -> ())?,
	Event049Down: ((A: number, B: number) -> ())?,
	Event050Down: ((A: number, B: number) -> ())?,
	Event051Down: ((A: number, B: number) -> ())?,
	Event052Down: ((A: number, B: number) -> ())?,
	Event053Down: ((A: number, B: number) -> ())?,
	Event054Down: ((A: number, B: number) -> ())?,
	Event055Down: ((A: number, B: number) -> ())?,
	Event056Down: ((A: number, B: number) -> ())?,
	Event057Down: ((A: number, B: number) -> ())?,
	Event058Down: ((A: number, B: number) -> ())?,
	Event059Down: ((A: number, B: number) -> ())?,
	Event060Down: ((A: number, B: number) -> ())?,
	Event061Down: ((A: number, B: number) -> ())?,
	Event062Down: ((A: number, B: number) -> ())?,
	Event063Down: ((A: number, B: number) -> ())?,
	Event064Down: ((A: number, B: number) -> ())?,
	Event065Down: ((A: number, B: number) -> ())?,
	Event066Down: ((A: number, B: number) -> ())?,
	Event067Down: ((A: number, B: number) -> ())?,
	Event068Down: ((A: number, B: number) -> ())?,
	Event069Down: ((A: number, B: number) -> ())?,
	Event070Down: ((A: number, B: number) -> ())?,
	Event071Down: ((A: number, B: number) -> ())?,
	Event072Down: ((A: number, B: number) -> ())?,
	Event073Down: ((A: number, B: number) -> ())?,
	Event074Down: ((A: number, B: number) -> ())?,
	Event075Down: ((A: number, B: number) -> ())?,
	Event076Down: ((A: number, B: number) -> ())?,
	Event077Down: ((A: number, B: number) -> ())?,
	Event078Down: ((A: number, B: number) -> ())?,
	Event079Down: ((A: number, B: number) -> ())?,
	Event080Down: ((A: number, B: number) -> ())?,
	Event081Down: ((A: number, B: number) -> ())?,
	Event082Down: ((A: number, B: number) -> ())?,
	Event083Down: ((A: number, B: number) -> ())?,
	Event084Down: ((A: number, B: number) -> ())?,
	Event085Down: ((A: number, B: number) -> ())?,
	Event086Down: ((A: number, B: number) -> ())?,
	Event087Down: ((A: number, B: number) -> ())?,
	Event088Down: ((A: number, B: number) -> ())?,
	Event089Down: ((A: number, B: number) -> ())?,
	Event090Down: ((A: number, B: number) -> ())?,
	Event091Down: ((A: number, B: number) -> ())?,
	Event092Down: ((A: number, B: number) -> ())?,
	Event093Down: ((A: number, B: number) -> ())?,
	Event094Down: ((A: number, B: number) -> ())?,
	Event095Down: ((A: number, B: number) -> ())?,
	Event096Down: ((A: number, B: number) -> ())?,
	Event097Down: ((A: number, B: number) -> ())?,
	Event098Down: ((A: number, B: number) -> ())?,
	Event099Down: ((A: number, B: number) -> ())?,
	Event100Down: ((A: number, B: number) -> ())?,
	Inventory: ((Value: InventoryState) -> ())?,
	Targets: ((List: { TargetState }) -> ())?,
	Crowd: ((Id: number, Seq: number, Pos: Vector3, Yaw: number) -> ())?,
	Records: ((List: { KeyedRecord }) -> ())?,
	Snapshot: ((List: { KeyedRecord }) -> ())?,
}
local CLIENT_HANDLERS: ClientHandlers = {}

local HEADER = 24
local HEADER_BITS = HEADER * 8
local HEADER_CURSOR = 0
local HEADER_LIMIT = 4
local HEADER_TOP = 8
local HEADER_INSTANCES = 12
local HEADER_MARK = 16
local HEADER_END = 20
local END_SLACK = 4
local GAP = 46
local READ_PAD = 20
local SENDER = 4
local EMPTY = buffer.create(0)
local READ_SCRATCH = buffer.create(1024)
local READ_SCRATCH_LEN = 1024
local KEPT_SCRATCH_FRAME = 1048576
local INLINE_COPY_MAX = 160

@native
local function Copy32(Target: buffer, TargetOffset: number, Source: buffer, SourceOffset: number): ()
	buffer.writef64(Target, TargetOffset, buffer.readf64(Source, SourceOffset))
	buffer.writef64(Target, TargetOffset + 8, buffer.readf64(Source, SourceOffset + 8))
	buffer.writef64(Target, TargetOffset + 16, buffer.readf64(Source, SourceOffset + 16))
	buffer.writef64(Target, TargetOffset + 24, buffer.readf64(Source, SourceOffset + 24))
end

local STREAM_INSTANCES: { [Stream]: { any } } = setmetatable({} :: { [Stream]: { any } }, { __mode = "k" })
local OnFull: ((Stream: Stream) -> ())? = nil

local function NewStream(Capacity: number): Stream
	local End = HEADER + math.max(Capacity, 16) + END_SLACK
	local Stream = buffer.create(End)
	buffer.writeu32(Stream, HEADER_CURSOR, HEADER_BITS)
	buffer.writeu32(Stream, HEADER_LIMIT, (End - END_SLACK) * 8)
	buffer.writeu32(Stream, HEADER_TOP, End)
	buffer.writeu32(Stream, HEADER_INSTANCES, 0)
	buffer.writeu32(Stream, HEADER_MARK, 0)
	buffer.writeu32(Stream, HEADER_END, End)
	return Stream
end

local function SetOnFull(Handler: (Stream: Stream) -> ())
	OnFull = Handler
end

@native
local function IsEmpty(Stream: Stream): boolean
	return buffer.readu32(Stream, HEADER_CURSOR) == HEADER_BITS
		and buffer.readu32(Stream, HEADER_TOP) == buffer.readu32(Stream, HEADER_END)
end

@native
local function Finish(Stream: Stream, Spare: buffer?): (buffer, { any }?)
	local Bits = buffer.readu32(Stream, HEADER_CURSOR) - HEADER_BITS
	local Top = buffer.readu32(Stream, HEADER_TOP)
	local End = buffer.readu32(Stream, HEADER_END)
	local Tail = End - Top
	local BitBytes = bit32.rshift(Bits + 7, 3)
	local Size = BitBytes + Tail
	local Frame = if Spare and buffer.len(Spare) == Size then Spare else buffer.create(Size)
	if BitBytes > INLINE_COPY_MAX then
		buffer.copy(Frame, 0, Stream, HEADER, BitBytes)
	elseif BitBytes >= 8 then
		local Offset = 0
		local End32 = BitBytes - 32
		while Offset <= End32 do
			Copy32(Frame, Offset, Stream, HEADER + Offset)
			Offset += 32
		end
		local End8 = BitBytes - 8
		while Offset <= End8 do
			buffer.writef64(Frame, Offset, buffer.readf64(Stream, HEADER + Offset))
			Offset += 8
		end
		if Offset < BitBytes then
			buffer.writef64(Frame, BitBytes - 8, buffer.readf64(Stream, HEADER + BitBytes - 8))
		end
	elseif BitBytes >= 4 then
		buffer.writeu32(Frame, 0, buffer.readu32(Stream, HEADER))
		buffer.writeu32(Frame, BitBytes - 4, buffer.readu32(Stream, HEADER + BitBytes - 4))
	elseif BitBytes >= 2 then
		buffer.writeu16(Frame, 0, buffer.readu16(Stream, HEADER))
		buffer.writeu8(Frame, BitBytes - 1, buffer.readu8(Stream, HEADER + BitBytes - 1))
	elseif BitBytes == 1 then
		buffer.writeu8(Frame, 0, buffer.readu8(Stream, HEADER))
	end
	local Last = bit32.rshift(Bits, 3)
	if Last < BitBytes then
		buffer.writeu8(Frame, Last, bit32.band(buffer.readu8(Frame, Last), bit32.rshift(255, 8 - bit32.band(Bits, 7))))
	end
	if Tail > 0 then
		if Tail > INLINE_COPY_MAX then
			buffer.copy(Frame, BitBytes, Stream, Top, Tail)
		elseif Tail >= 8 then
			local Offset = 0
			local End32 = Tail - 32
			while Offset <= End32 do
				Copy32(Frame, BitBytes + Offset, Stream, Top + Offset)
				Offset += 32
			end
			local End8 = Tail - 8
			while Offset <= End8 do
				buffer.writef64(Frame, BitBytes + Offset, buffer.readf64(Stream, Top + Offset))
				Offset += 8
			end
			if Offset < Tail then
				buffer.writef64(Frame, BitBytes + Tail - 8, buffer.readf64(Stream, Top + Tail - 8))
			end
		elseif Tail >= 4 then
			buffer.writeu32(Frame, BitBytes, buffer.readu32(Stream, Top))
			buffer.writeu32(Frame, BitBytes + Tail - 4, buffer.readu32(Stream, Top + Tail - 4))
		elseif Tail >= 2 then
			buffer.writeu16(Frame, BitBytes, buffer.readu16(Stream, Top))
			buffer.writeu8(Frame, BitBytes + Tail - 1, buffer.readu8(Stream, Top + Tail - 1))
		else
			buffer.writeu8(Frame, BitBytes, buffer.readu8(Stream, Top))
		end
	end
	buffer.writeu32(Stream, HEADER_CURSOR, HEADER_BITS)
	buffer.writeu32(Stream, HEADER_LIMIT, (End - END_SLACK) * 8)
	buffer.writeu32(Stream, HEADER_TOP, End)
	buffer.writeu32(Stream, HEADER_MARK, 0)
	local Count = buffer.readu32(Stream, HEADER_INSTANCES)
	if Count == 0 then
		return Frame, nil
	end
	buffer.writeu32(Stream, HEADER_INSTANCES, 0)
	local Instances = STREAM_INSTANCES[Stream]
	STREAM_INSTANCES[Stream] = nil
	for Index = #Instances, Count + 1, -1 do
		Instances[Index] = nil
	end
	return Frame, Instances
end

local function Fits(Stream: Stream, Lead: number, Rest: number, Aligned: boolean, Bytes: number): boolean
	local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
	local Ends = (if Aligned then bit32.band(Cursor + Lead + 7, 0xFFFFFFF8) else Cursor + Lead) + Rest
	if Bytes > 0 then
		return Ends <= (buffer.readu32(Stream, HEADER_TOP) - Bytes) * 8 - GAP
	end
	return Ends <= buffer.readu32(Stream, HEADER_LIMIT)
end

local function StreamCapacity(Stream: Stream): number
	return buffer.len(Stream) - HEADER - END_SLACK
end

local function StreamFullMessage(Stream: Stream): string
	return `Courier: a stream of {StreamCapacity(Stream)} bytes is full and no full handler is set, so the message is dropped; call SetOnFull or make the stream larger`
end

local function CannotFitMessage(Stream: Stream, Message: string): string
	return `Courier: {Message} cannot fit a stream of {StreamCapacity(Stream)} bytes even when empty, so it is dropped`
end

local function Full(Stream: Stream, Lead: number, Rest: number, Aligned: boolean, Bytes: number)
	if not IsEmpty(Stream) then
		local Handler = OnFull
		if Handler == nil then
			error(StreamFullMessage(Stream), SENDER)
		end
		Handler(Stream)
		if Fits(Stream, Lead, Rest, Aligned, Bytes) then
			return
		end
	end
	error(CannotFitMessage(Stream, `a message of {Lead + Rest} bits and {Bytes} bytes`), SENDER)
end

local function Overflow(Stream: Stream, Writer: (Stream, ...any) -> (), ...: any)
	if debug.info(3, "f") == Overflow then
		error(CannotFitMessage(Stream, "a message"), SENDER + 2)
	end
	if IsEmpty(Stream) then
		error(CannotFitMessage(Stream, "a message"), SENDER)
	end
	local Handler = OnFull
	if Handler == nil then
		error(StreamFullMessage(Stream), SENDER)
	end
	Handler(Stream)
	Writer(Stream, ...)
end

local function StreamInstances(Stream: Stream): { any }
	local Instances = STREAM_INSTANCES[Stream]
	if Instances == nil then
		Instances = table.create(64)
		STREAM_INSTANCES[Stream] = Instances
	end
	return Instances
end

local EMPTY_LIST: { any } = table.freeze({} :: { any })
local EMPTY_HANDLE = InstanceHandle.new(nil)
local HANDLES: { [any]: InstanceHandle } = setmetatable({} :: { [any]: InstanceHandle }, { __mode = "k" })

local function HandleFor(Value: Instance?): InstanceHandle
	if Value == nil then
		return EMPTY_HANDLE
	end
	local Handle = InstanceHandle.new(Value)
	HANDLES[Value] = Handle
	return Handle
end

local WINDOW_BITS = 25

@native
local function Peek(Source: buffer, Cursor: number): number
	return bit32.rshift(buffer.readu32(Source, bit32.rshift(Cursor, 3)), bit32.band(Cursor, 7))
end

@native
local function ReadCodedSlow(Source: buffer, Cursor: number, Order: number): (number, number)
	local Zeros = 0
	while true do
		local Run = bit32.countrz(Peek(Source, Cursor + Zeros))
		if Run < WINDOW_BITS then
			Zeros += Run
			break
		end
		Zeros += WINDOW_BITS
		if Zeros > 31 then
			return -1, Cursor
		end
	end
	local PayloadBits = Zeros + Order
	if PayloadBits > 31 then
		return -1, Cursor
	end
	Cursor += Zeros + 1
	local Value = 0
	local Got = 0
	while Got < PayloadBits do
		local Take = math.min(PayloadBits - Got, 16)
		Value = bit32.bor(Value, bit32.lshift(bit32.extract(Peek(Source, Cursor), 0, Take), Got))
		Cursor += Take
		Got += Take
	end
	return Value + bit32.lshift(1, PayloadBits) - bit32.lshift(1, Order), Cursor
end

@native
local function ReadCoded(Source: buffer, Cursor: number, Order: number): (number, number)
	local Window = Peek(Source, Cursor)
	local Zeros = bit32.countrz(Window)
	local PayloadBits = Zeros + Order
	local Total = Zeros + 1 + PayloadBits
	if Total <= WINDOW_BITS then
		return bit32.extract(Window, Zeros + 1, PayloadBits) + bit32.lshift(1, PayloadBits) - bit32.lshift(1, Order),
			Cursor + Total
	end
	return ReadCodedSlow(Source, Cursor, Order)
end

local ASCII_SCRATCH = buffer.create(64)
local ASCII_SCRATCH_LEN = 64

@native
local function PackAscii(Stream: buffer, At: number, Text: string, Length: number): boolean
	if Length == 0 then
		return true
	end
	local Scratch = ASCII_SCRATCH
	if ASCII_SCRATCH_LEN < Length + 8 then
		local Size = math.max(Length + 8, ASCII_SCRATCH_LEN * 2)
		Scratch = buffer.create(Size)
		ASCII_SCRATCH = Scratch
		ASCII_SCRATCH_LEN = Size
	end
	buffer.writestring(Scratch, 0, Text, Length)
	buffer.writef64(Scratch, Length, 0)
	local Seen = 0
	local Index = 0
	while Index + 8 <= Length do
		local W0 = buffer.readu32(Scratch, Index)
		local W1 = buffer.readu32(Scratch, Index + 4)
		Seen = bit32.bor(Seen, W0, W1)
		local Low = bit32.bor(
			bit32.band(W0, 0x7F),
			bit32.rshift(bit32.band(W0, 0x7F00), 1),
			bit32.rshift(bit32.band(W0, 0x7F0000), 2),
			bit32.rshift(bit32.band(W0, 0x7F000000), 3),
			bit32.lshift(W1, 28)
		)
		local High = bit32.bor(
			bit32.rshift(bit32.band(W1, 0x70), 4),
			bit32.rshift(bit32.band(W1, 0x7F00), 5),
			bit32.rshift(bit32.band(W1, 0x7F0000), 6),
			bit32.rshift(bit32.band(W1, 0x7F000000), 7)
		)
		buffer.writeu32(Stream, At, Low)
		buffer.writeu16(Stream, At + 4, High)
		buffer.writeu8(Stream, At + 6, bit32.rshift(High, 16))
		Index += 8
		At += 7
	end
	if Index < Length then
		local W0 = buffer.readu32(Scratch, Index)
		local W1 = buffer.readu32(Scratch, Index + 4)
		Seen = bit32.bor(Seen, W0, W1)
		local Low = bit32.bor(
			bit32.band(W0, 0x7F),
			bit32.rshift(bit32.band(W0, 0x7F00), 1),
			bit32.rshift(bit32.band(W0, 0x7F0000), 2),
			bit32.rshift(bit32.band(W0, 0x7F000000), 3),
			bit32.lshift(W1, 28)
		)
		local Rem = bit32.rshift(7 * (Length - Index) + 7, 3)
		if Rem >= 4 then
			buffer.writeu32(Stream, At, Low)
			if Rem > 4 then
				local High = bit32.bor(
					bit32.rshift(bit32.band(W1, 0x70), 4),
					bit32.rshift(bit32.band(W1, 0x7F00), 5),
					bit32.rshift(bit32.band(W1, 0x7F0000), 6),
					bit32.rshift(bit32.band(W1, 0x7F000000), 7)
				)
				if Rem >= 6 then
					buffer.writeu16(Stream, At + 4, High)
					if Rem == 7 then
						buffer.writeu8(Stream, At + 6, bit32.rshift(High, 16))
					end
				else
					buffer.writeu8(Stream, At + 4, High)
				end
			end
		elseif Rem >= 2 then
			buffer.writeu16(Stream, At, Low)
			if Rem == 3 then
				buffer.writeu8(Stream, At + 2, bit32.rshift(Low, 16))
			end
		else
			buffer.writeu8(Stream, At, Low)
		end
	end
	return bit32.band(Seen, 0x80808080) == 0
end

@native
local function UnpackAscii(Source: buffer, At: number, Length: number): string
	if Length == 0 then
		return ""
	end
	local Scratch = ASCII_SCRATCH
	if ASCII_SCRATCH_LEN < Length + 8 then
		local Size = math.max(Length + 8, ASCII_SCRATCH_LEN * 2)
		Scratch = buffer.create(Size)
		ASCII_SCRATCH = Scratch
		ASCII_SCRATCH_LEN = Size
	end
	local Out = 0
	for _ = 1, bit32.rshift(Length + 7, 3) do
		local Low = buffer.readu32(Source, At)
		local High = buffer.readu32(Source, At + 3)
		buffer.writeu32(
			Scratch,
			Out,
			bit32.bor(
				bit32.band(Low, 0x7F),
				bit32.lshift(bit32.band(Low, 0x3F80), 1),
				bit32.lshift(bit32.band(Low, 0x1FC000), 2),
				bit32.lshift(bit32.band(Low, 0xFE00000), 3)
			)
		)
		buffer.writeu32(
			Scratch,
			Out + 4,
			bit32.bor(
				bit32.band(bit32.rshift(High, 4), 0x7F),
				bit32.band(bit32.rshift(High, 3), 0x7F00),
				bit32.band(bit32.rshift(High, 2), 0x7F0000),
				bit32.band(bit32.rshift(High, 1), 0x7F000000)
			)
		)
		At += 7
		Out += 8
	end
	return buffer.readstring(Scratch, 0, Length)
end

local FLOAT_BITS = buffer.create(12)

@native
local function FloatToBits32(Value: number): number
	buffer.writef32(FLOAT_BITS, 0, Value)
	return buffer.readu32(FLOAT_BITS, 0)
end

@native
local function BitsToFloat32(Bits: number): number
	buffer.writeu32(FLOAT_BITS, 0, Bits)
	return buffer.readf32(FLOAT_BITS, 0)
end

local CLIENT_STREAMS = Courier.ClientStreams
local INVOKE = Courier.Invoke
local COMPLETE = Courier.Complete
local UNHANDLED = Courier.Unhandled
local function MakeEvent(Name: string, Fields: { string }?): Courier.Event
	if Fields == nil then
		return Courier.Event(Name, function(): { [string]: unknown }
			return {}
		end, function()
		end)
	end
	local Count = #Fields
	return Courier.Event(Name, function(...: any): { [string]: unknown }
		local Args: { [string]: unknown } = {}
		local Values = table.pack(...)
		for Index = 1, Count do
			Args[Fields[Index]] = Values[Index]
		end
		return Args
	end, function(Args: { [string]: unknown })
		local Values: { unknown } = table.create(Count)
		for Index = 1, Count do
			Values[Index] = Args[Fields[Index]]
		end
		return table.unpack(Values, 1, Count)
	end)
end
local EVENTS: { [string]: Courier.Event } = {}
local RECEIVED = {
	"Entities",
	"Bools",
	"MixedDown",
	"Event001Down",
	"Event002Down",
	"Event003Down",
	"Event004Down",
	"Event005Down",
	"Event006Down",
	"Event007Down",
	"Event008Down",
	"Event009Down",
	"Event010Down",
	"Event011Down",
	"Event012Down",
	"Event013Down",
	"Event014Down",
	"Event015Down",
	"Event016Down",
	"Event017Down",
	"Event018Down",
	"Event019Down",
	"Event020Down",
	"Event021Down",
	"Event022Down",
	"Event023Down",
	"Event024Down",
	"Event025Down",
	"Event026Down",
	"Event027Down",
	"Event028Down",
	"Event029Down",
	"Event030Down",
	"Event031Down",
	"Event032Down",
	"Event033Down",
	"Event034Down",
	"Event035Down",
	"Event036Down",
	"Event037Down",
	"Event038Down",
	"Event039Down",
	"Event040Down",
	"Event041Down",
	"Event042Down",
	"Event043Down",
	"Event044Down",
	"Event045Down",
	"Event046Down",
	"Event047Down",
	"Event048Down",
	"Event049Down",
	"Event050Down",
	"Event051Down",
	"Event052Down",
	"Event053Down",
	"Event054Down",
	"Event055Down",
	"Event056Down",
	"Event057Down",
	"Event058Down",
	"Event059Down",
	"Event060Down",
	"Event061Down",
	"Event062Down",
	"Event063Down",
	"Event064Down",
	"Event065Down",
	"Event066Down",
	"Event067Down",
	"Event068Down",
	"Event069Down",
	"Event070Down",
	"Event071Down",
	"Event072Down",
	"Event073Down",
	"Event074Down",
	"Event075Down",
	"Event076Down",
	"Event077Down",
	"Event078Down",
	"Event079Down",
	"Event080Down",
	"Event081Down",
	"Event082Down",
	"Event083Down",
	"Event084Down",
	"Event085Down",
	"Event086Down",
	"Event087Down",
	"Event088Down",
	"Event089Down",
	"Event090Down",
	"Event091Down",
	"Event092Down",
	"Event093Down",
	"Event094Down",
	"Event095Down",
	"Event096Down",
	"Event097Down",
	"Event098Down",
	"Event099Down",
	"Event100Down",
	"Inventory",
	"Targets",
	"Records",
	"Snapshot",
	"Crowd",
}
local function Receiver(Name: string, Fields: { string }?): any
	local Handlers: any = CLIENT_HANDLERS
	return {
		On = function(Handler: any): () -> ()
			Handlers[Name] = Handler
			return function()
				if Handlers[Name] == Handler then
					Handlers[Name] = nil
				end
			end
		end,
		AddMiddleware = function(Middleware: any): () -> ()
			local Record = EVENTS[Name]
			if Record == nil then
				Record = MakeEvent(Name, Fields)
				EVENTS[Name] = Record
			end
			return Record:AddMiddleware(Middleware)
		end,
	}
end

@native
local function ReadEntities(Source: buffer, Cursor: number, ByteCursor: number, Head: number): (number, number, number)
	if Cursor + 15 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local V1: number
	do
		local W0 = Head
		V1 = bit32.extract(W0, 7, 8)
	end
	Cursor += 15
	if V1 * 172 > ByteCursor * 8 - Cursor then
		return -1, 0, 0
	end
	local T2 = table.create(V1) :: any
	for I4 = 1, V1 do
		local Byte = Cursor // 8
		local Shift = bit32.band(Cursor, 7)
		local A0 = buffer.readu32(Source, Byte)
		local Back = 31 - Shift
		local A1 = buffer.readu32(Source, Byte + 4)
		local A2 = buffer.readu32(Source, Byte + 8)
		local A3 = buffer.readu32(Source, Byte + 12)
		local A4 = buffer.readu32(Source, Byte + 16)
		local A5 = buffer.readu32(Source, Byte + 20)
		local W0 = bit32.bor(bit32.rshift(A0, Shift), bit32.lshift(bit32.lshift(A1, Back), 1))
		local W1 = bit32.bor(bit32.rshift(A1, Shift), bit32.lshift(bit32.lshift(A2, Back), 1))
		local W2 = bit32.bor(bit32.rshift(A2, Shift), bit32.lshift(bit32.lshift(A3, Back), 1))
		local W3 = bit32.bor(bit32.rshift(A3, Shift), bit32.lshift(bit32.lshift(A4, Back), 1))
		local W4 = bit32.bor(bit32.rshift(A4, Shift), bit32.lshift(bit32.lshift(A5, Back), 1))
		local W5 = bit32.rshift(A5, Shift)
		local V5: number = bit32.rshift(W4, 16)
		local V6: number = BitsToFloat32(W0)
		local V7: number = BitsToFloat32(W1)
		local V8: number = BitsToFloat32(W2)
		local V9: number = bit32.band(W3, 0xFFFF) * 0.0001 - 3.1416
		local V10: number = bit32.rshift(W3, 16) * 0.0001 - 3.1416
		local V11: number = bit32.band(W4, 0xFFFF) * 0.0001 - 3.1416
		local V12: number = bit32.band(W5, 0xFF)
		local V13: boolean = bit32.btest(W5, 0x100)
		local V14: boolean = bit32.btest(W5, 0x200)
		local V15: boolean = bit32.btest(W5, 0x400)
		local V16: boolean = bit32.btest(W5, 0x800)
		Cursor += 172
		T2[I4] = { id = V5, pos = Vector3.new(V6, V7, V8), rot = Vector3.new(V9, V10, V11), hp = V12, alive = V13, crouching = V14, sprinting = V15, grounded = V16 }
	end
	local Handler = CLIENT_HANDLERS.Entities
	if Handler then
		local Record = EVENTS.Entities
		if Record then
			Record:HandleMessage(Handler, nil, T2)
		else
			Handler(T2)
		end
	else
		UNHANDLED("Entities")
	end
	return Cursor, ByteCursor, 0
end

@native
local function ReadBools(Source: buffer, Cursor: number, ByteCursor: number, Head: number): (number, number, number)
	if Cursor + 18 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local V1: number
	do
		local W0 = Head
		V1 = bit32.extract(W0, 7, 11)
	end
	Cursor += 18
	Cursor = bit32.band(Cursor + 7, 0xFFFFFFF8)
	if V1 > ByteCursor * 8 - Cursor then
		return -1, 0, 0
	end
	local T2 = table.create(V1) :: any
	local N4 = V1 // 8
	do
		local B5 = Cursor // 8 - 1
		for P9 = 1, N4 do
			local R7 = buffer.readu8(Source, B5 + P9)
			local E8 = P9 * 8
			T2[E8 - 7] = bit32.btest(R7, 0x1)
			T2[E8 - 6] = bit32.btest(R7, 0x2)
			T2[E8 - 5] = bit32.btest(R7, 0x4)
			T2[E8 - 4] = bit32.btest(R7, 0x8)
			T2[E8 - 3] = bit32.btest(R7, 0x10)
			T2[E8 - 2] = bit32.btest(R7, 0x20)
			T2[E8 - 1] = bit32.btest(R7, 0x40)
			T2[E8] = bit32.btest(R7, 0x80)
		end
	end
	Cursor += N4 * 8
	for I10 = N4 * 8 + 1, V1 do
		local V11: boolean
		do
			local Byte = Cursor // 8
			local Shift = bit32.band(Cursor, 7)
			local A0 = buffer.readu32(Source, Byte)
			local W0 = bit32.rshift(A0, Shift)
			V11 = bit32.btest(W0, 0x1)
		end
		Cursor += 1
		T2[I10] = V11
	end
	local Handler = CLIENT_HANDLERS.Bools
	if Handler then
		local Record = EVENTS.Bools
		if Record then
			Record:HandleMessage(Handler, nil, T2)
		else
			Handler(T2)
		end
	else
		UNHANDLED("Bools")
	end
	return Cursor, ByteCursor, 0
end

@native
local function ReadMixedDown(Source: buffer, Cursor: number, ByteCursor: number): (number, number, number)
	if Cursor + 73 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local V1: number, V2: boolean, V3: number, V4: boolean, V5: number, V6: number, V7: boolean, V8: boolean
	do
		local Byte = Cursor // 8
		local Shift = bit32.band(Cursor, 7)
		local A0 = buffer.readu32(Source, Byte)
		local Back = 31 - Shift
		local A1 = buffer.readu32(Source, Byte + 4)
		local A2 = buffer.readu32(Source, Byte + 8)
		local W0 = bit32.bor(bit32.rshift(A0, Shift), bit32.lshift(bit32.lshift(A1, Back), 1))
		local W1 = bit32.bor(bit32.rshift(A1, Shift), bit32.lshift(bit32.lshift(A2, Back), 1))
		local W2 = bit32.rshift(A2, Shift)
		V1 = bit32.band(W2, 0x3F)
		V2 = bit32.btest(W0, 0x80)
		V3 = bit32.rshift(W0, 16)
		V4 = bit32.btest(W2, 0x40)
		V5 = bit32.extract(W0, 8, 8)
		V6 = BitsToFloat32(W1)
		V7 = bit32.btest(W2, 0x80)
		V8 = bit32.btest(W2, 0x100)
	end
	Cursor += 73
	local B17 = bit32.rshift(V1 * 7 + 7, 3)
	if B17 > ByteCursor - (Cursor + 7) // 8 then
		return -1, 0, 0
	end
	ByteCursor -= B17
	local T9 = UnpackAscii(Source, ByteCursor, V1)
	local T10 = nil
	if V2 then
		if Cursor + 6 > ByteCursor * 8 then
			return -1, 0, 0
		end
		local V18: number
		do
			local Byte = Cursor // 8
			local Shift = bit32.band(Cursor, 7)
			local A0 = buffer.readu32(Source, Byte)
			local W0 = bit32.rshift(A0, Shift)
			V18 = bit32.band(W0, 0x3F)
		end
		Cursor += 6
		local B21 = bit32.rshift(V18 * 7 + 7, 3)
		if B21 > ByteCursor - (Cursor + 7) // 8 then
			return -1, 0, 0
		end
		ByteCursor -= B21
		local T19 = UnpackAscii(Source, ByteCursor, V18)
		T10 = T19
	end
	local T11 = nil
	if V4 then
		if Cursor + 15 > ByteCursor * 8 then
			return -1, 0, 0
		end
		local V22: number, V23: number, V24: boolean
		do
			local Byte = Cursor // 8
			local Shift = bit32.band(Cursor, 7)
			local A0 = buffer.readu32(Source, Byte)
			local W0 = bit32.rshift(A0, Shift)
			V22 = bit32.extract(W0, 8, 6)
			V23 = bit32.band(W0, 0xFF)
			V24 = bit32.btest(W0, 0x4000)
		end
		Cursor += 15
		if V22 > ByteCursor - (Cursor + 7) // 8 then
			return -1, 0, 0
		end
		ByteCursor -= V22
		local T25 = buffer.readstring(Source, ByteCursor, V22)
		local T26 = nil
		if V24 then
			if Cursor + 7 > ByteCursor * 8 then
				return -1, 0, 0
			end
			local V29: number
			do
				local Byte = Cursor // 8
				local Shift = bit32.band(Cursor, 7)
				local A0 = buffer.readu32(Source, Byte)
				local W0 = bit32.rshift(A0, Shift)
				V29 = bit32.band(W0, 0x7F)
			end
			Cursor += 7
			if V29 > ByteCursor - (Cursor + 7) // 8 then
				return -1, 0, 0
			end
			ByteCursor -= V29
			local T30 = buffer.readstring(Source, ByteCursor, V29)
			T26 = T30
		end
		T11 = { name = T25, rank = V23, motto = T26 }
	end
	local T12 = nil
	if V7 then
		if Cursor + 5 > ByteCursor * 8 then
			return -1, 0, 0
		end
		local V32: number
		do
			local Byte = Cursor // 8
			local Shift = bit32.band(Cursor, 7)
			local A0 = buffer.readu32(Source, Byte)
			local W0 = bit32.rshift(A0, Shift)
			V32 = bit32.band(W0, 0x1F)
		end
		Cursor += 5
		if V32 > ByteCursor - (Cursor + 7) // 8 then
			return -1, 0, 0
		end
		ByteCursor -= V32
		local T33 = buffer.readstring(Source, ByteCursor, V32)
		T12 = T33
	end
	local T13 = nil
	if V8 then
		if Cursor + 8 > ByteCursor * 8 then
			return -1, 0, 0
		end
		local V35: number
		do
			local Byte = Cursor // 8
			local Shift = bit32.band(Cursor, 7)
			local A0 = buffer.readu32(Source, Byte)
			local W0 = bit32.rshift(A0, Shift)
			V35 = bit32.band(W0, 0xFF)
		end
		Cursor += 8
		if V35 > ByteCursor - (Cursor + 7) // 8 then
			return -1, 0, 0
		end
		ByteCursor -= V35
		local T36 = buffer.readstring(Source, ByteCursor, V35)
		T13 = T36
	end
	local Handler = CLIENT_HANDLERS.MixedDown
	if Handler then
		local Record = EVENTS.MixedDown
		if Record then
			Record:HandleMessage(Handler, nil, { name = T9, title = T10, level = V3, guild = T11, settings = { volume = V5, sensitivity = V6, language = T12 }, lastMessage = T13 })
		else
			Handler({ name = T9, title = T10, level = V3, guild = T11, settings = { volume = V5, sensitivity = V6, language = T12 }, lastMessage = T13 })
		end
	else
		UNHANDLED("MixedDown")
	end
	return Cursor, ByteCursor, 0
end

@native
local function ReadInventory(Source: buffer, Cursor: number, ByteCursor: number): (number, number, number)
	if Cursor + 67 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local V1: number, V2: number, V3: number
	do
		local Byte = Cursor // 8
		local Shift = bit32.band(Cursor, 7)
		local A0 = buffer.readu32(Source, Byte)
		local A1 = buffer.readu32(Source, Byte + 4)
		local A2 = buffer.readu32(Source, Byte + 8)
		local W0 = bit32.rshift(A0, Shift)
		local O3 = Shift + 3
		local O22 = Shift + 22
		V1 = bit32.extract(W0, 6, 16)
		V2 = bit32.bor(bit32.rshift(A1, O3), bit32.lshift(A2, 32 - O3))
		V3 = bit32.band(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)), 0x1FFF)
	end
	Cursor += 67
	if V3 * 46 > ByteCursor * 8 - Cursor then
		return -1, 0, 0
	end
	local T4 = table.create(V3) :: any
	local H9 = (Cursor + V3 * 46 + 7) // 8
	for I8 = 1, V3 do
		local V10: number, V11: number, V12: number, V13: number, V14: boolean
		do
			local Byte = Cursor // 8
			local Shift = bit32.band(Cursor, 7)
			local A0 = buffer.readu32(Source, Byte)
			local Back = 31 - Shift
			local A1 = buffer.readu32(Source, Byte + 4)
			local W0 = bit32.bor(bit32.rshift(A0, Shift), bit32.lshift(bit32.lshift(A1, Back), 1))
			local W1 = bit32.rshift(A1, Shift)
			V10 = bit32.rshift(W0, 16)
			V11 = bit32.band(W0, 0xFFFF)
			V12 = bit32.extract(W1, 8, 5)
			V13 = bit32.band(W1, 0xFF)
			V14 = bit32.btest(W1, 0x2000)
		end
		Cursor += 46
		ByteCursor -= V12
		local T15 = buffer.readstring(Source, ByteCursor, V12)
		T4[I8] = { id = V10, count = V11, name = T15, rarity = V13, equipped = V14 }
	end
	if ByteCursor < H9 then
		return -1, 0, 0
	end
	local Handler = CLIENT_HANDLERS.Inventory
	if Handler then
		local Record = EVENTS.Inventory
		if Record then
			Record:HandleMessage(Handler, nil, { rev = V1, gold = V2, items = T4 })
		else
			Handler({ rev = V1, gold = V2, items = T4 })
		end
	else
		UNHANDLED("Inventory")
	end
	return Cursor, ByteCursor, 0
end

@native
local function ReadTargets(Source: buffer, Cursor: number, ByteCursor: number, Head: number, Instances: { any }, InstanceCursor: number): (number, number, number)
	if Cursor + 12 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local V1: number
	do
		local W0 = Head
		V1 = bit32.extract(W0, 6, 6)
	end
	Cursor += 12
	if V1 * 104 > ByteCursor * 8 - Cursor then
		return -1, 0, 0
	end
	local T2 = table.create(V1) :: any
	for I4 = 1, V1 do
		if Cursor + 104 > ByteCursor * 8 then
			return -1, 0, 0
		end
		local V5: number, V6: number, V7: number, V8: number
		do
			local Byte = Cursor // 8
			local Shift = bit32.band(Cursor, 7)
			local A0 = buffer.readu32(Source, Byte)
			local Back = 31 - Shift
			local A1 = buffer.readu32(Source, Byte + 4)
			local A2 = buffer.readu32(Source, Byte + 8)
			local A3 = buffer.readu32(Source, Byte + 12)
			local W0 = bit32.bor(bit32.rshift(A0, Shift), bit32.lshift(bit32.lshift(A1, Back), 1))
			local W1 = bit32.bor(bit32.rshift(A1, Shift), bit32.lshift(bit32.lshift(A2, Back), 1))
			local W2 = bit32.bor(bit32.rshift(A2, Shift), bit32.lshift(bit32.lshift(A3, Back), 1))
			local W3 = bit32.rshift(A3, Shift)
			V5 = bit32.band(W3, 0xFF)
			V6 = BitsToFloat32(W0)
			V7 = BitsToFloat32(W1)
			V8 = BitsToFloat32(W2)
		end
		Cursor += 104
		InstanceCursor += 1
		local S11 = Instances[InstanceCursor]
		local T9: Instance? = if S11 then (S11 :: any):Get() else nil
		T2[I4] = { target = T9, hp = V5, pos = Vector3.new(V6, V7, V8) }
	end
	local Handler = CLIENT_HANDLERS.Targets
	if Handler then
		local Record = EVENTS.Targets
		if Record then
			Record:HandleMessage(Handler, nil, T2)
		else
			Handler(T2)
		end
	else
		UNHANDLED("Targets")
	end
	return Cursor, ByteCursor, InstanceCursor
end

@native
local function ReadRecords(Source: buffer, Cursor: number, ByteCursor: number, Head: number): (number, number, number)
	if Cursor + 15 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local V1: number
	do
		local W0 = Head
		V1 = bit32.extract(W0, 6, 9)
	end
	Cursor += 15
	if V1 * 41 > ByteCursor * 8 - Cursor then
		return -1, 0, 0
	end
	local T2 = table.create(V1) :: any
	for I4 = 1, V1 do
		local Byte = Cursor // 8
		local Shift = bit32.band(Cursor, 7)
		local A0 = buffer.readu32(Source, Byte)
		local Back = 31 - Shift
		local A1 = buffer.readu32(Source, Byte + 4)
		local W0 = bit32.bor(bit32.rshift(A0, Shift), bit32.lshift(bit32.lshift(A1, Back), 1))
		local W1 = bit32.rshift(A1, Shift)
		local V5: number = bit32.rshift(W0, 16)
		local V6: number = bit32.band(W0, 0xFFFF)
		local V7: number = bit32.band(W1, 0xFF)
		local V8: boolean = bit32.btest(W1, 0x100)
		Cursor += 41
		T2[I4] = { id = V5, count = V6, level = V7, equipped = V8 }
	end
	local Handler = CLIENT_HANDLERS.Records
	if Handler then
		local Record = EVENTS.Records
		if Record then
			Record:HandleMessage(Handler, nil, T2)
		else
			Handler(T2)
		end
	else
		UNHANDLED("Records")
	end
	return Cursor, ByteCursor, 0
end

@native
local function ReadSnapshot(Source: buffer, Cursor: number, ByteCursor: number, Head: number): (number, number, number)
	if Cursor + 19 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local V1: number
	do
		local W0 = Head
		V1 = bit32.extract(W0, 6, 13)
	end
	Cursor += 19
	if V1 * 41 > ByteCursor * 8 - Cursor then
		return -1, 0, 0
	end
	local T2 = table.create(V1) :: any
	for I4 = 1, V1 do
		local Byte = Cursor // 8
		local Shift = bit32.band(Cursor, 7)
		local A0 = buffer.readu32(Source, Byte)
		local Back = 31 - Shift
		local A1 = buffer.readu32(Source, Byte + 4)
		local W0 = bit32.bor(bit32.rshift(A0, Shift), bit32.lshift(bit32.lshift(A1, Back), 1))
		local W1 = bit32.rshift(A1, Shift)
		local V5: number = bit32.rshift(W0, 16)
		local V6: number = bit32.band(W0, 0xFFFF)
		local V7: number = bit32.band(W1, 0xFF)
		local V8: boolean = bit32.btest(W1, 0x100)
		Cursor += 41
		T2[I4] = { id = V5, count = V6, level = V7, equipped = V8 }
	end
	local Handler = CLIENT_HANDLERS.Snapshot
	if Handler then
		local Record = EVENTS.Snapshot
		if Record then
			Record:HandleMessage(Handler, nil, T2)
		else
			Handler(T2)
		end
	else
		UNHANDLED("Snapshot")
	end
	return Cursor, ByteCursor, 0
end

@native
local function ReadEchoReply(Source: buffer, Cursor: number, ByteCursor: number, Head: number): (number, number, number)
	if Cursor + 23 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local V1: number, V2: number
	do
		local W0 = Head
		V1 = bit32.extract(W0, 7, 16)
		V2 = bit32.extract(W0, 6, 1)
	end
	Cursor += 23
	if V2 == 0 then
		if Cursor + 32 > ByteCursor * 8 then
			return -1, 0, 0
		end
		local V6: number
		do
			local Byte = Cursor // 8
			local Shift = bit32.band(Cursor, 7)
			local A0 = buffer.readu32(Source, Byte)
			local Back = 31 - Shift
			local A1 = buffer.readu8(Source, Byte + 4)
			local W0 = bit32.bor(bit32.rshift(A0, Shift), bit32.lshift(bit32.lshift(A1, Back), 1))
			V6 = W0
		end
		Cursor += 32
		COMPLETE(nil, V1, true, V6)
	elseif V2 == 1 then
		if Cursor + 8 > ByteCursor * 8 then
			return -1, 0, 0
		end
		local V8: number
		do
			local Byte = Cursor // 8
			local Shift = bit32.band(Cursor, 7)
			local A0 = buffer.readu32(Source, Byte)
			local W0 = bit32.rshift(A0, Shift)
			V8 = bit32.band(W0, 0xFF)
		end
		Cursor += 8
		if V8 > ByteCursor - (Cursor + 7) // 8 then
			return -1, 0, 0
		end
		ByteCursor -= V8
		local T9 = buffer.readstring(Source, ByteCursor, V8)
		COMPLETE(nil, V1, false, T9)
	end
	return Cursor, ByteCursor, 0
end

local RELIABLE_ON_CLIENT_IDS: { number } = { 0, 27, 106, 59, 98, 43, 11, 75, 94, 35, 3, 67, 102, 51, 19, 83, 92, 31, 108, 63, 100, 47, 15, 79, 96, 39, 7, 71, 104, 55, 23, 87, 91, 29, 107, 61, 99, 45, 13, 77, 95, 37, 5, 69, 103, 53, 21, 85, 93, 33, 1, 65, 101, 49, 17, 81, 97, 41, 9, 73, 105, 57, 25, 89, 0, 28, 106, 60, 98, 44, 12, 76, 94, 36, 4, 68, 102, 52, 20, 84, 92, 32, 108, 64, 100, 48, 16, 80, 96, 40, 8, 72, 104, 56, 24, 88, 91, 30, 107, 62, 99, 46, 14, 78, 95, 38, 6, 70, 103, 54, 22, 86, 93, 34, 2, 66, 101, 50, 18, 82, 97, 42, 10, 74, 105, 58, 26, 90 }

@native
local function ReadReliableOnClient(Frame: buffer, Received: { any }?): boolean
	local Length = buffer.len(Frame)
	if Length == 0 then
		return true
	end
	local Source = READ_SCRATCH
	local ScratchLen = READ_SCRATCH_LEN
	READ_SCRATCH = EMPTY
	READ_SCRATCH_LEN = 0
	if Length + READ_PAD > ScratchLen then
		ScratchLen = math.max(Length + READ_PAD, ScratchLen * 2)
		Source = buffer.create(ScratchLen)
	end
	if Length > INLINE_COPY_MAX then
		buffer.copy(Source, 0, Frame, 0, Length)
	elseif Length > 7 then
		local C1 = 0
		local C2 = Length - 32
		while C1 <= C2 do
			Copy32(Source, C1, Frame, C1)
			C1 += 32
		end
		local C3 = Length - 8
		while C1 <= C3 do
			buffer.writef64(Source, C1, buffer.readf64(Frame, C1))
			C1 += 8
		end
		if C1 < Length then
			buffer.writef64(Source, Length - 8, buffer.readf64(Frame, Length - 8))
		end
	elseif Length > 3 then
		buffer.writeu32(Source, 0, buffer.readu32(Frame, 0))
		buffer.writeu32(Source, Length - 4, buffer.readu32(Frame, Length - 4))
	elseif Length > 1 then
		buffer.writeu16(Source, 0, buffer.readu16(Frame, 0))
		buffer.writeu8(Source, Length - 1, buffer.readu8(Frame, Length - 1))
	else
		buffer.writeu8(Source, 0, buffer.readu8(Frame, 0))
	end
	buffer.writef64(Source, Length, 0)
	buffer.writef64(Source, Length + 8, 0)
	buffer.writeu32(Source, Length + 16, 0)
	local Cursor = 0
	local ByteCursor = Length
	local Instances = Received or EMPTY_LIST
	local InstanceCursor = 0
	local Ids = RELIABLE_ON_CLIENT_IDS
	local Valid = true
	while Cursor + 6 <= ByteCursor * 8 do
		local Byte = Cursor // 8
		local Shift = bit32.band(Cursor, 7)
		local A0 = buffer.readu32(Source, Byte)
		local W0 = bit32.rshift(A0, Shift)
		local Tag: number = Ids[bit32.band(W0, 0x7F) + 1]
		if Tag == 0 then
			break
		end
		if Tag <= 54 then
			if Tag <= 27 then
				if Tag <= 14 then
					if Tag <= 7 then
						if Tag <= 4 then
							if Tag == 1 then
								Cursor, ByteCursor = ReadEntities(Source, Cursor, ByteCursor, W0)
								if Cursor < 0 then
									Valid = false
									break
								end
							elseif Tag == 2 then
								Cursor, ByteCursor = ReadBools(Source, Cursor, ByteCursor, W0)
								if Cursor < 0 then
									Valid = false
									break
								end
							elseif Tag == 3 then
								Cursor, ByteCursor = ReadMixedDown(Source, Cursor, ByteCursor)
								if Cursor < 0 then
									Valid = false
									break
								end
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event001Down
								if Handler then
									local Record = EVENTS.Event001Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event001Down")
								end
								Cursor += 55
							end
						else
							if Tag == 5 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event002Down
								if Handler then
									local Record = EVENTS.Event002Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event002Down")
								end
								Cursor += 55
							elseif Tag == 6 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event003Down
								if Handler then
									local Record = EVENTS.Event003Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event003Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event004Down
								if Handler then
									local Record = EVENTS.Event004Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event004Down")
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 11 then
							if Tag == 8 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event005Down
								if Handler then
									local Record = EVENTS.Event005Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event005Down")
								end
								Cursor += 55
							elseif Tag == 9 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event006Down
								if Handler then
									local Record = EVENTS.Event006Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event006Down")
								end
								Cursor += 55
							elseif Tag == 10 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event007Down
								if Handler then
									local Record = EVENTS.Event007Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event007Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event008Down
								if Handler then
									local Record = EVENTS.Event008Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event008Down")
								end
								Cursor += 55
							end
						else
							if Tag == 12 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event009Down
								if Handler then
									local Record = EVENTS.Event009Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event009Down")
								end
								Cursor += 55
							elseif Tag == 13 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event010Down
								if Handler then
									local Record = EVENTS.Event010Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event010Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event011Down
								if Handler then
									local Record = EVENTS.Event011Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event011Down")
								end
								Cursor += 55
							end
						end
					end
				else
					if Tag <= 21 then
						if Tag <= 18 then
							if Tag == 15 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event012Down
								if Handler then
									local Record = EVENTS.Event012Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event012Down")
								end
								Cursor += 55
							elseif Tag == 16 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event013Down
								if Handler then
									local Record = EVENTS.Event013Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event013Down")
								end
								Cursor += 55
							elseif Tag == 17 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event014Down
								if Handler then
									local Record = EVENTS.Event014Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event014Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event015Down
								if Handler then
									local Record = EVENTS.Event015Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event015Down")
								end
								Cursor += 55
							end
						else
							if Tag == 19 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event016Down
								if Handler then
									local Record = EVENTS.Event016Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event016Down")
								end
								Cursor += 55
							elseif Tag == 20 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event017Down
								if Handler then
									local Record = EVENTS.Event017Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event017Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event018Down
								if Handler then
									local Record = EVENTS.Event018Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event018Down")
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 24 then
							if Tag == 22 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event019Down
								if Handler then
									local Record = EVENTS.Event019Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event019Down")
								end
								Cursor += 55
							elseif Tag == 23 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event020Down
								if Handler then
									local Record = EVENTS.Event020Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event020Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event021Down
								if Handler then
									local Record = EVENTS.Event021Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event021Down")
								end
								Cursor += 55
							end
						else
							if Tag == 25 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event022Down
								if Handler then
									local Record = EVENTS.Event022Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event022Down")
								end
								Cursor += 55
							elseif Tag == 26 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event023Down
								if Handler then
									local Record = EVENTS.Event023Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event023Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event024Down
								if Handler then
									local Record = EVENTS.Event024Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event024Down")
								end
								Cursor += 55
							end
						end
					end
				end
			else
				if Tag <= 41 then
					if Tag <= 34 then
						if Tag <= 31 then
							if Tag == 28 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event025Down
								if Handler then
									local Record = EVENTS.Event025Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event025Down")
								end
								Cursor += 55
							elseif Tag == 29 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event026Down
								if Handler then
									local Record = EVENTS.Event026Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event026Down")
								end
								Cursor += 55
							elseif Tag == 30 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event027Down
								if Handler then
									local Record = EVENTS.Event027Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event027Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event028Down
								if Handler then
									local Record = EVENTS.Event028Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event028Down")
								end
								Cursor += 55
							end
						else
							if Tag == 32 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event029Down
								if Handler then
									local Record = EVENTS.Event029Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event029Down")
								end
								Cursor += 55
							elseif Tag == 33 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event030Down
								if Handler then
									local Record = EVENTS.Event030Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event030Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event031Down
								if Handler then
									local Record = EVENTS.Event031Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event031Down")
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 38 then
							if Tag == 35 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event032Down
								if Handler then
									local Record = EVENTS.Event032Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event032Down")
								end
								Cursor += 55
							elseif Tag == 36 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event033Down
								if Handler then
									local Record = EVENTS.Event033Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event033Down")
								end
								Cursor += 55
							elseif Tag == 37 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event034Down
								if Handler then
									local Record = EVENTS.Event034Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event034Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event035Down
								if Handler then
									local Record = EVENTS.Event035Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event035Down")
								end
								Cursor += 55
							end
						else
							if Tag == 39 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event036Down
								if Handler then
									local Record = EVENTS.Event036Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event036Down")
								end
								Cursor += 55
							elseif Tag == 40 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event037Down
								if Handler then
									local Record = EVENTS.Event037Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event037Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event038Down
								if Handler then
									local Record = EVENTS.Event038Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event038Down")
								end
								Cursor += 55
							end
						end
					end
				else
					if Tag <= 48 then
						if Tag <= 45 then
							if Tag == 42 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event039Down
								if Handler then
									local Record = EVENTS.Event039Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event039Down")
								end
								Cursor += 55
							elseif Tag == 43 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event040Down
								if Handler then
									local Record = EVENTS.Event040Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event040Down")
								end
								Cursor += 55
							elseif Tag == 44 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event041Down
								if Handler then
									local Record = EVENTS.Event041Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event041Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event042Down
								if Handler then
									local Record = EVENTS.Event042Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event042Down")
								end
								Cursor += 55
							end
						else
							if Tag == 46 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event043Down
								if Handler then
									local Record = EVENTS.Event043Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event043Down")
								end
								Cursor += 55
							elseif Tag == 47 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event044Down
								if Handler then
									local Record = EVENTS.Event044Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event044Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event045Down
								if Handler then
									local Record = EVENTS.Event045Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event045Down")
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 51 then
							if Tag == 49 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event046Down
								if Handler then
									local Record = EVENTS.Event046Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event046Down")
								end
								Cursor += 55
							elseif Tag == 50 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event047Down
								if Handler then
									local Record = EVENTS.Event047Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event047Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event048Down
								if Handler then
									local Record = EVENTS.Event048Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event048Down")
								end
								Cursor += 55
							end
						else
							if Tag == 52 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event049Down
								if Handler then
									local Record = EVENTS.Event049Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event049Down")
								end
								Cursor += 55
							elseif Tag == 53 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event050Down
								if Handler then
									local Record = EVENTS.Event050Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event050Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event051Down
								if Handler then
									local Record = EVENTS.Event051Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event051Down")
								end
								Cursor += 55
							end
						end
					end
				end
			end
		else
			if Tag <= 81 then
				if Tag <= 68 then
					if Tag <= 61 then
						if Tag <= 58 then
							if Tag == 55 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event052Down
								if Handler then
									local Record = EVENTS.Event052Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event052Down")
								end
								Cursor += 55
							elseif Tag == 56 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event053Down
								if Handler then
									local Record = EVENTS.Event053Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event053Down")
								end
								Cursor += 55
							elseif Tag == 57 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event054Down
								if Handler then
									local Record = EVENTS.Event054Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event054Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event055Down
								if Handler then
									local Record = EVENTS.Event055Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event055Down")
								end
								Cursor += 55
							end
						else
							if Tag == 59 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event056Down
								if Handler then
									local Record = EVENTS.Event056Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event056Down")
								end
								Cursor += 55
							elseif Tag == 60 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event057Down
								if Handler then
									local Record = EVENTS.Event057Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event057Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event058Down
								if Handler then
									local Record = EVENTS.Event058Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event058Down")
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 65 then
							if Tag == 62 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event059Down
								if Handler then
									local Record = EVENTS.Event059Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event059Down")
								end
								Cursor += 55
							elseif Tag == 63 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event060Down
								if Handler then
									local Record = EVENTS.Event060Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event060Down")
								end
								Cursor += 55
							elseif Tag == 64 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event061Down
								if Handler then
									local Record = EVENTS.Event061Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event061Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event062Down
								if Handler then
									local Record = EVENTS.Event062Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event062Down")
								end
								Cursor += 55
							end
						else
							if Tag == 66 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event063Down
								if Handler then
									local Record = EVENTS.Event063Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event063Down")
								end
								Cursor += 55
							elseif Tag == 67 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event064Down
								if Handler then
									local Record = EVENTS.Event064Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event064Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event065Down
								if Handler then
									local Record = EVENTS.Event065Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event065Down")
								end
								Cursor += 55
							end
						end
					end
				else
					if Tag <= 75 then
						if Tag <= 72 then
							if Tag == 69 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event066Down
								if Handler then
									local Record = EVENTS.Event066Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event066Down")
								end
								Cursor += 55
							elseif Tag == 70 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event067Down
								if Handler then
									local Record = EVENTS.Event067Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event067Down")
								end
								Cursor += 55
							elseif Tag == 71 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event068Down
								if Handler then
									local Record = EVENTS.Event068Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event068Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event069Down
								if Handler then
									local Record = EVENTS.Event069Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event069Down")
								end
								Cursor += 55
							end
						else
							if Tag == 73 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event070Down
								if Handler then
									local Record = EVENTS.Event070Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event070Down")
								end
								Cursor += 55
							elseif Tag == 74 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event071Down
								if Handler then
									local Record = EVENTS.Event071Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event071Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event072Down
								if Handler then
									local Record = EVENTS.Event072Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event072Down")
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 78 then
							if Tag == 76 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event073Down
								if Handler then
									local Record = EVENTS.Event073Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event073Down")
								end
								Cursor += 55
							elseif Tag == 77 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event074Down
								if Handler then
									local Record = EVENTS.Event074Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event074Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event075Down
								if Handler then
									local Record = EVENTS.Event075Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event075Down")
								end
								Cursor += 55
							end
						else
							if Tag == 79 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event076Down
								if Handler then
									local Record = EVENTS.Event076Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event076Down")
								end
								Cursor += 55
							elseif Tag == 80 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event077Down
								if Handler then
									local Record = EVENTS.Event077Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event077Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event078Down
								if Handler then
									local Record = EVENTS.Event078Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event078Down")
								end
								Cursor += 55
							end
						end
					end
				end
			else
				if Tag <= 95 then
					if Tag <= 88 then
						if Tag <= 85 then
							if Tag == 82 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event079Down
								if Handler then
									local Record = EVENTS.Event079Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event079Down")
								end
								Cursor += 55
							elseif Tag == 83 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event080Down
								if Handler then
									local Record = EVENTS.Event080Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event080Down")
								end
								Cursor += 55
							elseif Tag == 84 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event081Down
								if Handler then
									local Record = EVENTS.Event081Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event081Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event082Down
								if Handler then
									local Record = EVENTS.Event082Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event082Down")
								end
								Cursor += 55
							end
						else
							if Tag == 86 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event083Down
								if Handler then
									local Record = EVENTS.Event083Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event083Down")
								end
								Cursor += 55
							elseif Tag == 87 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event084Down
								if Handler then
									local Record = EVENTS.Event084Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event084Down")
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event085Down
								if Handler then
									local Record = EVENTS.Event085Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event085Down")
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 92 then
							if Tag == 89 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event086Down
								if Handler then
									local Record = EVENTS.Event086Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event086Down")
								end
								Cursor += 55
							elseif Tag == 90 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local Handler = CLIENT_HANDLERS.Event087Down
								if Handler then
									local Record = EVENTS.Event087Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									else
										Handler(
											bit32.extract(W0, 7, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
										)
									end
								else
									UNHANDLED("Event087Down")
								end
								Cursor += 55
							elseif Tag == 91 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event088Down
								if Handler then
									local Record = EVENTS.Event088Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event088Down")
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event089Down
								if Handler then
									local Record = EVENTS.Event089Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event089Down")
								end
								Cursor += 54
							end
						else
							if Tag == 93 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event090Down
								if Handler then
									local Record = EVENTS.Event090Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event090Down")
								end
								Cursor += 54
							elseif Tag == 94 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event091Down
								if Handler then
									local Record = EVENTS.Event091Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event091Down")
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event092Down
								if Handler then
									local Record = EVENTS.Event092Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event092Down")
								end
								Cursor += 54
							end
						end
					end
				else
					if Tag <= 102 then
						if Tag <= 99 then
							if Tag == 96 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event093Down
								if Handler then
									local Record = EVENTS.Event093Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event093Down")
								end
								Cursor += 54
							elseif Tag == 97 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event094Down
								if Handler then
									local Record = EVENTS.Event094Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event094Down")
								end
								Cursor += 54
							elseif Tag == 98 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event095Down
								if Handler then
									local Record = EVENTS.Event095Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event095Down")
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event096Down
								if Handler then
									local Record = EVENTS.Event096Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event096Down")
								end
								Cursor += 54
							end
						else
							if Tag == 100 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event097Down
								if Handler then
									local Record = EVENTS.Event097Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event097Down")
								end
								Cursor += 54
							elseif Tag == 101 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event098Down
								if Handler then
									local Record = EVENTS.Event098Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event098Down")
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event099Down
								if Handler then
									local Record = EVENTS.Event099Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event099Down")
								end
								Cursor += 54
							end
						end
					else
						if Tag <= 105 then
							if Tag == 103 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Handler = CLIENT_HANDLERS.Event100Down
								if Handler then
									local Record = EVENTS.Event100Down
									if Record then
										Record:HandleMessage(
											Handler,
											nil,
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									else
										Handler(
											bit32.extract(W0, 6, 16),
											BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
										)
									end
								else
									UNHANDLED("Event100Down")
								end
								Cursor += 54
							elseif Tag == 104 then
								Cursor, ByteCursor = ReadInventory(Source, Cursor, ByteCursor)
								if Cursor < 0 then
									Valid = false
									break
								end
							else
								Cursor, ByteCursor, InstanceCursor = ReadTargets(Source, Cursor, ByteCursor, W0, Instances, InstanceCursor)
								if Cursor < 0 then
									Valid = false
									break
								end
							end
						else
							if Tag == 106 then
								Cursor, ByteCursor = ReadRecords(Source, Cursor, ByteCursor, W0)
								if Cursor < 0 then
									Valid = false
									break
								end
							elseif Tag == 107 then
								Cursor, ByteCursor = ReadSnapshot(Source, Cursor, ByteCursor, W0)
								if Cursor < 0 then
									Valid = false
									break
								end
							else
								Cursor, ByteCursor = ReadEchoReply(Source, Cursor, ByteCursor, W0)
								if Cursor < 0 then
									Valid = false
									break
								end
							end
						end
					end
				end
			end
		end
	end
	if Length <= KEPT_SCRATCH_FRAME then
		READ_SCRATCH = Source
		READ_SCRATCH_LEN = ScratchLen
	end
	return Valid
end

local UNRELIABLE_ON_CLIENT_IDS: { number } = { 0, 1, 0, 2 }

@native
local function ReadUnreliableOnClient(Frame: buffer, Received: { any }?): boolean
	local Length = buffer.len(Frame)
	if Length == 0 then
		return true
	end
	local Source = READ_SCRATCH
	local ScratchLen = READ_SCRATCH_LEN
	READ_SCRATCH = EMPTY
	READ_SCRATCH_LEN = 0
	if Length + READ_PAD > ScratchLen then
		ScratchLen = math.max(Length + READ_PAD, ScratchLen * 2)
		Source = buffer.create(ScratchLen)
	end
	if Length > INLINE_COPY_MAX then
		buffer.copy(Source, 0, Frame, 0, Length)
	elseif Length > 7 then
		local C1 = 0
		local C2 = Length - 32
		while C1 <= C2 do
			Copy32(Source, C1, Frame, C1)
			C1 += 32
		end
		local C3 = Length - 8
		while C1 <= C3 do
			buffer.writef64(Source, C1, buffer.readf64(Frame, C1))
			C1 += 8
		end
		if C1 < Length then
			buffer.writef64(Source, Length - 8, buffer.readf64(Frame, Length - 8))
		end
	elseif Length > 3 then
		buffer.writeu32(Source, 0, buffer.readu32(Frame, 0))
		buffer.writeu32(Source, Length - 4, buffer.readu32(Frame, Length - 4))
	elseif Length > 1 then
		buffer.writeu16(Source, 0, buffer.readu16(Frame, 0))
		buffer.writeu8(Source, Length - 1, buffer.readu8(Frame, Length - 1))
	else
		buffer.writeu8(Source, 0, buffer.readu8(Frame, 0))
	end
	buffer.writef64(Source, Length, 0)
	buffer.writef64(Source, Length + 8, 0)
	buffer.writeu32(Source, Length + 16, 0)
	local Cursor = 0
	local ByteCursor = Length
	local Ids = UNRELIABLE_ON_CLIENT_IDS
	local Valid = true
	while Cursor + 1 <= ByteCursor * 8 do
		local Byte = Cursor // 8
		local Shift = bit32.band(Cursor, 7)
		local A0 = buffer.readu32(Source, Byte)
		local W0 = bit32.rshift(A0, Shift)
		local Tag: number = Ids[bit32.band(W0, 0x3) + 1]
		if Tag == 0 then
			break
		end
		if Tag == 1 then
			local S4 = bit32.band(Cursor + 57, 0xFFFFFFF8)
			if S4 + 96 > ByteCursor * 8 then
				Valid = false
				break
			end
			local A1 = buffer.readu32(Source, Byte + 4)
			local W1 = bit32.rshift(A1, Shift)
			local O18 = Shift + 18
			local B5 = S4 // 8
			local V6: Vector3 = buffer.readvectorf32x3(Source, B5)
			local Handler = CLIENT_HANDLERS.Crowd
			if Handler then
				local Record = EVENTS.Crowd
				if Record then
					Record:HandleMessage(
						Handler,
						nil,
						bit32.extract(W0, 2, 16),
						bit32.band(bit32.bor(bit32.rshift(A0, O18), bit32.lshift(A1, 32 - O18)), 0xFFFF),
						V6,
						bit32.extract(W1, 2, 16) * 0.0001 - 3.1416
					)
				else
					Handler(
						bit32.extract(W0, 2, 16),
						bit32.band(bit32.bor(bit32.rshift(A0, O18), bit32.lshift(A1, 32 - O18)), 0xFFFF),
						V6,
						bit32.extract(W1, 2, 16) * 0.0001 - 3.1416
					)
				end
			else
				UNHANDLED("Crowd")
			end
			Cursor = S4 + 96
		else
			Cursor += 2
			local N7 = 0
			N7, Cursor = ReadCoded(Source, Cursor, 2)
			if N7 < 0 or Cursor > ByteCursor * 8 then
				Valid = false
				break
			end
			local C8 = N7 + 1
			local S9 = (Cursor + 7) // 8
			local E13 = S9 + C8 * 18
			if E13 > ByteCursor then
				Valid = false
				break
			end
			local B10 = S9
			for I11 = 1, C8 do
				local V12: Vector3 = buffer.readvectorf32x3(Source, B10)
				local Handler = CLIENT_HANDLERS.Crowd
				if Handler then
					local Record = EVENTS.Crowd
					if Record then
						Record:HandleMessage(Handler, nil, buffer.readu16(Source, B10 + 14), buffer.readu16(Source, B10 + 12), V12, buffer.readu16(Source, B10 + 16) * 0.0001 - 3.1416)
					else
						Handler(buffer.readu16(Source, B10 + 14), buffer.readu16(Source, B10 + 12), V12, buffer.readu16(Source, B10 + 16) * 0.0001 - 3.1416)
					end
				else
					UNHANDLED("Crowd")
				end
				B10 += 18
			end
			Cursor = E13 * 8
		end
	end
	if Length <= KEPT_SCRATCH_FRAME then
		READ_SCRATCH = Source
		READ_SCRATCH_LEN = ScratchLen
	end
	return Valid
end

export type Api = {
	Entities: { On: (Handler: (List: { Entity }) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Entities">) -> ()) -> () -> () },
	Bools: { On: (Handler: (List: { boolean }) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Bools">) -> ()) -> () -> () },
	MixedDown: { On: (Handler: (Value: Mixed) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"MixedDown">) -> ()) -> () -> () },
	Event001Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event001Down">) -> ()) -> () -> () },
	Event002Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event002Down">) -> ()) -> () -> () },
	Event003Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event003Down">) -> ()) -> () -> () },
	Event004Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event004Down">) -> ()) -> () -> () },
	Event005Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event005Down">) -> ()) -> () -> () },
	Event006Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event006Down">) -> ()) -> () -> () },
	Event007Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event007Down">) -> ()) -> () -> () },
	Event008Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event008Down">) -> ()) -> () -> () },
	Event009Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event009Down">) -> ()) -> () -> () },
	Event010Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event010Down">) -> ()) -> () -> () },
	Event011Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event011Down">) -> ()) -> () -> () },
	Event012Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event012Down">) -> ()) -> () -> () },
	Event013Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event013Down">) -> ()) -> () -> () },
	Event014Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event014Down">) -> ()) -> () -> () },
	Event015Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event015Down">) -> ()) -> () -> () },
	Event016Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event016Down">) -> ()) -> () -> () },
	Event017Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event017Down">) -> ()) -> () -> () },
	Event018Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event018Down">) -> ()) -> () -> () },
	Event019Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event019Down">) -> ()) -> () -> () },
	Event020Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event020Down">) -> ()) -> () -> () },
	Event021Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event021Down">) -> ()) -> () -> () },
	Event022Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event022Down">) -> ()) -> () -> () },
	Event023Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event023Down">) -> ()) -> () -> () },
	Event024Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event024Down">) -> ()) -> () -> () },
	Event025Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event025Down">) -> ()) -> () -> () },
	Event026Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event026Down">) -> ()) -> () -> () },
	Event027Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event027Down">) -> ()) -> () -> () },
	Event028Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event028Down">) -> ()) -> () -> () },
	Event029Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event029Down">) -> ()) -> () -> () },
	Event030Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event030Down">) -> ()) -> () -> () },
	Event031Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event031Down">) -> ()) -> () -> () },
	Event032Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event032Down">) -> ()) -> () -> () },
	Event033Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event033Down">) -> ()) -> () -> () },
	Event034Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event034Down">) -> ()) -> () -> () },
	Event035Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event035Down">) -> ()) -> () -> () },
	Event036Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event036Down">) -> ()) -> () -> () },
	Event037Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event037Down">) -> ()) -> () -> () },
	Event038Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event038Down">) -> ()) -> () -> () },
	Event039Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event039Down">) -> ()) -> () -> () },
	Event040Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event040Down">) -> ()) -> () -> () },
	Event041Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event041Down">) -> ()) -> () -> () },
	Event042Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event042Down">) -> ()) -> () -> () },
	Event043Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event043Down">) -> ()) -> () -> () },
	Event044Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event044Down">) -> ()) -> () -> () },
	Event045Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event045Down">) -> ()) -> () -> () },
	Event046Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event046Down">) -> ()) -> () -> () },
	Event047Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event047Down">) -> ()) -> () -> () },
	Event048Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event048Down">) -> ()) -> () -> () },
	Event049Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event049Down">) -> ()) -> () -> () },
	Event050Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event050Down">) -> ()) -> () -> () },
	Event051Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event051Down">) -> ()) -> () -> () },
	Event052Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event052Down">) -> ()) -> () -> () },
	Event053Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event053Down">) -> ()) -> () -> () },
	Event054Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event054Down">) -> ()) -> () -> () },
	Event055Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event055Down">) -> ()) -> () -> () },
	Event056Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event056Down">) -> ()) -> () -> () },
	Event057Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event057Down">) -> ()) -> () -> () },
	Event058Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event058Down">) -> ()) -> () -> () },
	Event059Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event059Down">) -> ()) -> () -> () },
	Event060Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event060Down">) -> ()) -> () -> () },
	Event061Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event061Down">) -> ()) -> () -> () },
	Event062Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event062Down">) -> ()) -> () -> () },
	Event063Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event063Down">) -> ()) -> () -> () },
	Event064Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event064Down">) -> ()) -> () -> () },
	Event065Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event065Down">) -> ()) -> () -> () },
	Event066Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event066Down">) -> ()) -> () -> () },
	Event067Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event067Down">) -> ()) -> () -> () },
	Event068Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event068Down">) -> ()) -> () -> () },
	Event069Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event069Down">) -> ()) -> () -> () },
	Event070Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event070Down">) -> ()) -> () -> () },
	Event071Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event071Down">) -> ()) -> () -> () },
	Event072Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event072Down">) -> ()) -> () -> () },
	Event073Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event073Down">) -> ()) -> () -> () },
	Event074Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event074Down">) -> ()) -> () -> () },
	Event075Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event075Down">) -> ()) -> () -> () },
	Event076Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event076Down">) -> ()) -> () -> () },
	Event077Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event077Down">) -> ()) -> () -> () },
	Event078Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event078Down">) -> ()) -> () -> () },
	Event079Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event079Down">) -> ()) -> () -> () },
	Event080Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event080Down">) -> ()) -> () -> () },
	Event081Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event081Down">) -> ()) -> () -> () },
	Event082Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event082Down">) -> ()) -> () -> () },
	Event083Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event083Down">) -> ()) -> () -> () },
	Event084Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event084Down">) -> ()) -> () -> () },
	Event085Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event085Down">) -> ()) -> () -> () },
	Event086Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event086Down">) -> ()) -> () -> () },
	Event087Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event087Down">) -> ()) -> () -> () },
	Event088Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event088Down">) -> ()) -> () -> () },
	Event089Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event089Down">) -> ()) -> () -> () },
	Event090Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event090Down">) -> ()) -> () -> () },
	Event091Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event091Down">) -> ()) -> () -> () },
	Event092Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event092Down">) -> ()) -> () -> () },
	Event093Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event093Down">) -> ()) -> () -> () },
	Event094Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event094Down">) -> ()) -> () -> () },
	Event095Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event095Down">) -> ()) -> () -> () },
	Event096Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event096Down">) -> ()) -> () -> () },
	Event097Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event097Down">) -> ()) -> () -> () },
	Event098Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event098Down">) -> ()) -> () -> () },
	Event099Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event099Down">) -> ()) -> () -> () },
	Event100Down: { On: (Handler: (A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event100Down">) -> ()) -> () -> () },
	Inventory: { On: (Handler: (Value: InventoryState) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Inventory">) -> ()) -> () -> () },
	Targets: { On: (Handler: (List: { TargetState }) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Targets">) -> ()) -> () -> () },
	Records: { On: (Handler: (List: { KeyedRecord }) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Records">) -> ()) -> () -> () },
	Snapshot: { On: (Handler: (List: { KeyedRecord }) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Snapshot">) -> ()) -> () -> () },
	Crowd: { On: (Handler: (Id: number, Seq: number, Pos: Vector3, Yaw: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Crowd">) -> ()) -> () -> () },
	MixedUp: { Fire: (Value: Mixed) -> () },
	Small: { Fire: (Code: number, Value: number) -> () },
	Event001Up: { Fire: (A: number, B: number) -> () },
	Event002Up: { Fire: (A: number, B: number) -> () },
	Event003Up: { Fire: (A: number, B: number) -> () },
	Event004Up: { Fire: (A: number, B: number) -> () },
	Event005Up: { Fire: (A: number, B: number) -> () },
	Event006Up: { Fire: (A: number, B: number) -> () },
	Event007Up: { Fire: (A: number, B: number) -> () },
	Event008Up: { Fire: (A: number, B: number) -> () },
	Event009Up: { Fire: (A: number, B: number) -> () },
	Event010Up: { Fire: (A: number, B: number) -> () },
	Event011Up: { Fire: (A: number, B: number) -> () },
	Event012Up: { Fire: (A: number, B: number) -> () },
	Event013Up: { Fire: (A: number, B: number) -> () },
	Event014Up: { Fire: (A: number, B: number) -> () },
	Event015Up: { Fire: (A: number, B: number) -> () },
	Event016Up: { Fire: (A: number, B: number) -> () },
	Event017Up: { Fire: (A: number, B: number) -> () },
	Event018Up: { Fire: (A: number, B: number) -> () },
	Event019Up: { Fire: (A: number, B: number) -> () },
	Event020Up: { Fire: (A: number, B: number) -> () },
	Event021Up: { Fire: (A: number, B: number) -> () },
	Event022Up: { Fire: (A: number, B: number) -> () },
	Event023Up: { Fire: (A: number, B: number) -> () },
	Event024Up: { Fire: (A: number, B: number) -> () },
	Event025Up: { Fire: (A: number, B: number) -> () },
	Event026Up: { Fire: (A: number, B: number) -> () },
	Event027Up: { Fire: (A: number, B: number) -> () },
	Event028Up: { Fire: (A: number, B: number) -> () },
	Event029Up: { Fire: (A: number, B: number) -> () },
	Event030Up: { Fire: (A: number, B: number) -> () },
	Event031Up: { Fire: (A: number, B: number) -> () },
	Event032Up: { Fire: (A: number, B: number) -> () },
	Event033Up: { Fire: (A: number, B: number) -> () },
	Event034Up: { Fire: (A: number, B: number) -> () },
	Event035Up: { Fire: (A: number, B: number) -> () },
	Event036Up: { Fire: (A: number, B: number) -> () },
	Event037Up: { Fire: (A: number, B: number) -> () },
	Event038Up: { Fire: (A: number, B: number) -> () },
	Event039Up: { Fire: (A: number, B: number) -> () },
	Event040Up: { Fire: (A: number, B: number) -> () },
	Event041Up: { Fire: (A: number, B: number) -> () },
	Event042Up: { Fire: (A: number, B: number) -> () },
	Event043Up: { Fire: (A: number, B: number) -> () },
	Event044Up: { Fire: (A: number, B: number) -> () },
	Event045Up: { Fire: (A: number, B: number) -> () },
	Event046Up: { Fire: (A: number, B: number) -> () },
	Event047Up: { Fire: (A: number, B: number) -> () },
	Event048Up: { Fire: (A: number, B: number) -> () },
	Event049Up: { Fire: (A: number, B: number) -> () },
	Event050Up: { Fire: (A: number, B: number) -> () },
	Event051Up: { Fire: (A: number, B: number) -> () },
	Event052Up: { Fire: (A: number, B: number) -> () },
	Event053Up: { Fire: (A: number, B: number) -> () },
	Event054Up: { Fire: (A: number, B: number) -> () },
	Event055Up: { Fire: (A: number, B: number) -> () },
	Event056Up: { Fire: (A: number, B: number) -> () },
	Event057Up: { Fire: (A: number, B: number) -> () },
	Event058Up: { Fire: (A: number, B: number) -> () },
	Event059Up: { Fire: (A: number, B: number) -> () },
	Event060Up: { Fire: (A: number, B: number) -> () },
	Event061Up: { Fire: (A: number, B: number) -> () },
	Event062Up: { Fire: (A: number, B: number) -> () },
	Event063Up: { Fire: (A: number, B: number) -> () },
	Event064Up: { Fire: (A: number, B: number) -> () },
	Event065Up: { Fire: (A: number, B: number) -> () },
	Event066Up: { Fire: (A: number, B: number) -> () },
	Event067Up: { Fire: (A: number, B: number) -> () },
	Event068Up: { Fire: (A: number, B: number) -> () },
	Event069Up: { Fire: (A: number, B: number) -> () },
	Event070Up: { Fire: (A: number, B: number) -> () },
	Event071Up: { Fire: (A: number, B: number) -> () },
	Event072Up: { Fire: (A: number, B: number) -> () },
	Event073Up: { Fire: (A: number, B: number) -> () },
	Event074Up: { Fire: (A: number, B: number) -> () },
	Event075Up: { Fire: (A: number, B: number) -> () },
	Event076Up: { Fire: (A: number, B: number) -> () },
	Event077Up: { Fire: (A: number, B: number) -> () },
	Event078Up: { Fire: (A: number, B: number) -> () },
	Event079Up: { Fire: (A: number, B: number) -> () },
	Event080Up: { Fire: (A: number, B: number) -> () },
	Event081Up: { Fire: (A: number, B: number) -> () },
	Event082Up: { Fire: (A: number, B: number) -> () },
	Event083Up: { Fire: (A: number, B: number) -> () },
	Event084Up: { Fire: (A: number, B: number) -> () },
	Event085Up: { Fire: (A: number, B: number) -> () },
	Event086Up: { Fire: (A: number, B: number) -> () },
	Event087Up: { Fire: (A: number, B: number) -> () },
	Event088Up: { Fire: (A: number, B: number) -> () },
	Event089Up: { Fire: (A: number, B: number) -> () },
	Event090Up: { Fire: (A: number, B: number) -> () },
	Event091Up: { Fire: (A: number, B: number) -> () },
	Event092Up: { Fire: (A: number, B: number) -> () },
	Event093Up: { Fire: (A: number, B: number) -> () },
	Event094Up: { Fire: (A: number, B: number) -> () },
	Event095Up: { Fire: (A: number, B: number) -> () },
	Event096Up: { Fire: (A: number, B: number) -> () },
	Event097Up: { Fire: (A: number, B: number) -> () },
	Event098Up: { Fire: (A: number, B: number) -> () },
	Event099Up: { Fire: (A: number, B: number) -> () },
	Event100Up: { Fire: (A: number, B: number) -> () },
	Upload: { Fire: (Value: UploadState) -> () },
	Hit: { Fire: (Target: Instance, Position: Vector3, Normal: Vector3, Weapon: number) -> () },
	Echo: { Invoke: (N: number) -> Future<(number)> },
	AddMiddleware: (Middleware: (Call: Calls) -> ()) -> () -> (),
}

local API: Api = {} :: any
API.Entities = Receiver("Entities", { "List" })
API.Bools = Receiver("Bools", { "List" })
API.MixedDown = Receiver("MixedDown", { "Value" })
API.Event001Down = Receiver("Event001Down", { "A", "B" })
API.Event002Down = Receiver("Event002Down", { "A", "B" })
API.Event003Down = Receiver("Event003Down", { "A", "B" })
API.Event004Down = Receiver("Event004Down", { "A", "B" })
API.Event005Down = Receiver("Event005Down", { "A", "B" })
API.Event006Down = Receiver("Event006Down", { "A", "B" })
API.Event007Down = Receiver("Event007Down", { "A", "B" })
API.Event008Down = Receiver("Event008Down", { "A", "B" })
API.Event009Down = Receiver("Event009Down", { "A", "B" })
API.Event010Down = Receiver("Event010Down", { "A", "B" })
API.Event011Down = Receiver("Event011Down", { "A", "B" })
API.Event012Down = Receiver("Event012Down", { "A", "B" })
API.Event013Down = Receiver("Event013Down", { "A", "B" })
API.Event014Down = Receiver("Event014Down", { "A", "B" })
API.Event015Down = Receiver("Event015Down", { "A", "B" })
API.Event016Down = Receiver("Event016Down", { "A", "B" })
API.Event017Down = Receiver("Event017Down", { "A", "B" })
API.Event018Down = Receiver("Event018Down", { "A", "B" })
API.Event019Down = Receiver("Event019Down", { "A", "B" })
API.Event020Down = Receiver("Event020Down", { "A", "B" })
API.Event021Down = Receiver("Event021Down", { "A", "B" })
API.Event022Down = Receiver("Event022Down", { "A", "B" })
API.Event023Down = Receiver("Event023Down", { "A", "B" })
API.Event024Down = Receiver("Event024Down", { "A", "B" })
API.Event025Down = Receiver("Event025Down", { "A", "B" })
API.Event026Down = Receiver("Event026Down", { "A", "B" })
API.Event027Down = Receiver("Event027Down", { "A", "B" })
API.Event028Down = Receiver("Event028Down", { "A", "B" })
API.Event029Down = Receiver("Event029Down", { "A", "B" })
API.Event030Down = Receiver("Event030Down", { "A", "B" })
API.Event031Down = Receiver("Event031Down", { "A", "B" })
API.Event032Down = Receiver("Event032Down", { "A", "B" })
API.Event033Down = Receiver("Event033Down", { "A", "B" })
API.Event034Down = Receiver("Event034Down", { "A", "B" })
API.Event035Down = Receiver("Event035Down", { "A", "B" })
API.Event036Down = Receiver("Event036Down", { "A", "B" })
API.Event037Down = Receiver("Event037Down", { "A", "B" })
API.Event038Down = Receiver("Event038Down", { "A", "B" })
API.Event039Down = Receiver("Event039Down", { "A", "B" })
API.Event040Down = Receiver("Event040Down", { "A", "B" })
API.Event041Down = Receiver("Event041Down", { "A", "B" })
API.Event042Down = Receiver("Event042Down", { "A", "B" })
API.Event043Down = Receiver("Event043Down", { "A", "B" })
API.Event044Down = Receiver("Event044Down", { "A", "B" })
API.Event045Down = Receiver("Event045Down", { "A", "B" })
API.Event046Down = Receiver("Event046Down", { "A", "B" })
API.Event047Down = Receiver("Event047Down", { "A", "B" })
API.Event048Down = Receiver("Event048Down", { "A", "B" })
API.Event049Down = Receiver("Event049Down", { "A", "B" })
API.Event050Down = Receiver("Event050Down", { "A", "B" })
API.Event051Down = Receiver("Event051Down", { "A", "B" })
API.Event052Down = Receiver("Event052Down", { "A", "B" })
API.Event053Down = Receiver("Event053Down", { "A", "B" })
API.Event054Down = Receiver("Event054Down", { "A", "B" })
API.Event055Down = Receiver("Event055Down", { "A", "B" })
API.Event056Down = Receiver("Event056Down", { "A", "B" })
API.Event057Down = Receiver("Event057Down", { "A", "B" })
API.Event058Down = Receiver("Event058Down", { "A", "B" })
API.Event059Down = Receiver("Event059Down", { "A", "B" })
API.Event060Down = Receiver("Event060Down", { "A", "B" })
API.Event061Down = Receiver("Event061Down", { "A", "B" })
API.Event062Down = Receiver("Event062Down", { "A", "B" })
API.Event063Down = Receiver("Event063Down", { "A", "B" })
API.Event064Down = Receiver("Event064Down", { "A", "B" })
API.Event065Down = Receiver("Event065Down", { "A", "B" })
API.Event066Down = Receiver("Event066Down", { "A", "B" })
API.Event067Down = Receiver("Event067Down", { "A", "B" })
API.Event068Down = Receiver("Event068Down", { "A", "B" })
API.Event069Down = Receiver("Event069Down", { "A", "B" })
API.Event070Down = Receiver("Event070Down", { "A", "B" })
API.Event071Down = Receiver("Event071Down", { "A", "B" })
API.Event072Down = Receiver("Event072Down", { "A", "B" })
API.Event073Down = Receiver("Event073Down", { "A", "B" })
API.Event074Down = Receiver("Event074Down", { "A", "B" })
API.Event075Down = Receiver("Event075Down", { "A", "B" })
API.Event076Down = Receiver("Event076Down", { "A", "B" })
API.Event077Down = Receiver("Event077Down", { "A", "B" })
API.Event078Down = Receiver("Event078Down", { "A", "B" })
API.Event079Down = Receiver("Event079Down", { "A", "B" })
API.Event080Down = Receiver("Event080Down", { "A", "B" })
API.Event081Down = Receiver("Event081Down", { "A", "B" })
API.Event082Down = Receiver("Event082Down", { "A", "B" })
API.Event083Down = Receiver("Event083Down", { "A", "B" })
API.Event084Down = Receiver("Event084Down", { "A", "B" })
API.Event085Down = Receiver("Event085Down", { "A", "B" })
API.Event086Down = Receiver("Event086Down", { "A", "B" })
API.Event087Down = Receiver("Event087Down", { "A", "B" })
API.Event088Down = Receiver("Event088Down", { "A", "B" })
API.Event089Down = Receiver("Event089Down", { "A", "B" })
API.Event090Down = Receiver("Event090Down", { "A", "B" })
API.Event091Down = Receiver("Event091Down", { "A", "B" })
API.Event092Down = Receiver("Event092Down", { "A", "B" })
API.Event093Down = Receiver("Event093Down", { "A", "B" })
API.Event094Down = Receiver("Event094Down", { "A", "B" })
API.Event095Down = Receiver("Event095Down", { "A", "B" })
API.Event096Down = Receiver("Event096Down", { "A", "B" })
API.Event097Down = Receiver("Event097Down", { "A", "B" })
API.Event098Down = Receiver("Event098Down", { "A", "B" })
API.Event099Down = Receiver("Event099Down", { "A", "B" })
API.Event100Down = Receiver("Event100Down", { "A", "B" })
API.Inventory = Receiver("Inventory", { "Value" })
API.Targets = Receiver("Targets", { "List" })
API.Records = Receiver("Records", { "List" })
API.Snapshot = Receiver("Snapshot", { "List" })
API.Crowd = Receiver("Crowd", { "Id", "Seq", "Pos", "Yaw" })
API.MixedUp = (function()
	@native
	local function WriteMixedUp(Stream: Stream, Value_1: Mixed): ()
		local F1 = Value_1.guild
		if F1 ~= nil then
			local F2 = F1.name
			if utf8.len(F2) == nil then
				error("Courier: MixedUp.Value.guild.name must be UTF-8", 3)
			end
			local F3 = F1.motto
			if F3 ~= nil then
				if utf8.len(F3) == nil then
					error("Courier: MixedUp.Value.guild.motto must be UTF-8", 3)
				end
			end
		end
		local F4 = Value_1.settings
		local F5: number = F4.sensitivity
		if not (math.abs(F5) < 3.4028235677973366e38) then
			error("Courier: MixedUp.Value.settings.sensitivity must be a finite number, not NaN or infinity", 3)
		end
		local F6 = F4.language
		if F6 ~= nil then
			if utf8.len(F6) == nil then
				error("Courier: MixedUp.Value.settings.language must be UTF-8", 3)
			end
		end
		local F7 = Value_1.lastMessage
		if F7 ~= nil then
			if utf8.len(F7) == nil then
				error("Courier: MixedUp.Value.lastMessage must be UTF-8", 3)
			end
		end
		local R29 = Value_1.title
		local R30 = Value_1.name
		local V9: number = if R29 ~= nil then 0x80 else 0
		local V11: number = if F1 ~= nil then 0x40 else 0
		local V14: number = if F6 ~= nil then 0x80 else 0
		local V15: number = if F7 ~= nil then 0x100 else 0
		local C16 = string.len(R30)
		if C16 > 32 then
			error("Courier: MixedUp.Value.name has more bytes than its schema maximum of 32", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Top = buffer.readu32(Stream, HEADER_TOP)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 73 > Limit then
			return Overflow(Stream, WriteMixedUp, Value_1)
		end
		local V10: number = bit32.band(Value_1.level, 0xFFFF)
		local V12: number = bit32.band(F4.volume, 0xFF)
		local V13: number = FloatToBits32(F5)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (26 + V9 + V10 * 65536 + V12 * 256) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = V13 * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
			M0 = (C16 + V11 + V14 + V15) * P
			buffer.writeu32(Stream, Byte + 8, M0 + math.floor(M1 * 2.3283064365386963e-10))
		end
		Cursor += 73
		if C16 > 0 then
			Top -= bit32.rshift(C16 * 7 + 7, 3)
			Limit = Top * 8 - GAP
		end
		if Cursor > Limit then
			return Overflow(Stream, WriteMixedUp, Value_1)
		end
		if not PackAscii(Stream, Top, R30, C16) then
			error("Courier: MixedUp.Value.name must be ASCII, every byte below 128", 3)
		end
		if R29 ~= nil then
			local C18 = string.len(R29)
			if C18 > 32 then
				error("Courier: MixedUp.Value.title has more bytes than its schema maximum of 32", 3)
			end
			if Cursor + 6 > Limit then
				return Overflow(Stream, WriteMixedUp, Value_1)
			end
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = C18 * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			end
			Cursor += 6
			if C18 > 0 then
				Top -= bit32.rshift(C18 * 7 + 7, 3)
				Limit = Top * 8 - GAP
			end
			if Cursor > Limit then
				return Overflow(Stream, WriteMixedUp, Value_1)
			end
			if not PackAscii(Stream, Top, R29, C18) then
				error("Courier: MixedUp.Value.title must be ASCII, every byte below 128", 3)
			end
		end
		if F1 ~= nil then
			local R31 = F1.motto
			local R32 = F1.name
			local V21: number = if R31 ~= nil then 0x4000 else 0
			local C22 = string.len(R32)
			if C22 > 32 then
				error("Courier: MixedUp.Value.guild.name has more bytes than its schema maximum of 32", 3)
			end
			if Cursor + 15 > Limit then
				return Overflow(Stream, WriteMixedUp, Value_1)
			end
			local V20: number = bit32.band(F1.rank, 0xFF)
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = (C22 * 256 + V20 + V21) * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			end
			Cursor += 15
			if C22 > 0 then
				Top -= C22
				Limit = Top * 8 - GAP
			end
			if Cursor > Limit then
				return Overflow(Stream, WriteMixedUp, Value_1)
			end
			buffer.writestring(Stream, Top, R32, C22)
			if R31 ~= nil then
				local C24 = string.len(R31)
				if C24 > 64 then
					error("Courier: MixedUp.Value.guild.motto has more bytes than its schema maximum of 64", 3)
				end
				if Cursor + 7 > Limit then
					return Overflow(Stream, WriteMixedUp, Value_1)
				end
				do
					local P = bit32.lshift(1, bit32.band(Cursor, 7))
					local Byte = Cursor // 8
					local M0 = C24 * P
					buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
				end
				Cursor += 7
				if C24 > 0 then
					Top -= C24
					Limit = Top * 8 - GAP
				end
				if Cursor > Limit then
					return Overflow(Stream, WriteMixedUp, Value_1)
				end
				buffer.writestring(Stream, Top, R31, C24)
			end
		end
		if F6 ~= nil then
			local C26 = string.len(F6)
			if C26 > 16 then
				error("Courier: MixedUp.Value.settings.language has more bytes than its schema maximum of 16", 3)
			end
			if Cursor + 5 > Limit then
				return Overflow(Stream, WriteMixedUp, Value_1)
			end
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = C26 * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			end
			Cursor += 5
			if C26 > 0 then
				Top -= C26
				Limit = Top * 8 - GAP
			end
			if Cursor > Limit then
				return Overflow(Stream, WriteMixedUp, Value_1)
			end
			buffer.writestring(Stream, Top, F6, C26)
		end
		if F7 ~= nil then
			local C28 = string.len(F7)
			if C28 > 128 then
				error("Courier: MixedUp.Value.lastMessage has more bytes than its schema maximum of 128", 3)
			end
			if Cursor + 8 > Limit then
				return Overflow(Stream, WriteMixedUp, Value_1)
			end
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = C28 * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			end
			Cursor += 8
			if C28 > 0 then
				Top -= C28
				Limit = Top * 8 - GAP
			end
			if Cursor > Limit then
				return Overflow(Stream, WriteMixedUp, Value_1)
			end
			buffer.writestring(Stream, Top, F7, C28)
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		buffer.writeu32(Stream, HEADER_TOP, Top)
		buffer.writeu32(Stream, HEADER_LIMIT, Limit)
	end
	return {
		Fire = function(Value_1: Mixed)
			WriteMixedUp(CLIENT_STREAMS[1], Value_1)
		end,
	}
end)()
API.Small = (function()
	@native
	local function WriteSmall(Stream: Stream, Code: number, Value_1: number): ()
		if not (math.abs(Value_1) < 3.4028235677973366e38) then
			error("Courier: Small.Value must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 47 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 47, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(Code, 0xFF)
		local V2: number = FloatToBits32(Value_1)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (90 + V1 * 128 + bit32.lshift(V2, 15)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 17) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 47
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(Code: number, Value_1: number)
			WriteSmall(CLIENT_STREAMS[1], Code, Value_1)
		end,
	}
end)()
API.Event001Up = (function()
	@native
	local function WriteEvent001Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event001Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (58 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent001Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event002Up = (function()
	@native
	local function WriteEvent002Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event002Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (122 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent002Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event003Up = (function()
	@native
	local function WriteEvent003Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event003Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (6 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent003Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event004Up = (function()
	@native
	local function WriteEvent004Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event004Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (70 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent004Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event005Up = (function()
	@native
	local function WriteEvent005Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event005Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (38 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent005Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event006Up = (function()
	@native
	local function WriteEvent006Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event006Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (102 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent006Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event007Up = (function()
	@native
	local function WriteEvent007Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event007Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (22 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent007Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event008Up = (function()
	@native
	local function WriteEvent008Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event008Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (86 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent008Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event009Up = (function()
	@native
	local function WriteEvent009Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event009Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (54 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent009Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event010Up = (function()
	@native
	local function WriteEvent010Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event010Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (118 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent010Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event011Up = (function()
	@native
	local function WriteEvent011Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event011Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (14 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent011Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event012Up = (function()
	@native
	local function WriteEvent012Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event012Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (78 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent012Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event013Up = (function()
	@native
	local function WriteEvent013Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event013Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (46 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent013Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event014Up = (function()
	@native
	local function WriteEvent014Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event014Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (110 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent014Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event015Up = (function()
	@native
	local function WriteEvent015Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event015Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (30 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent015Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event016Up = (function()
	@native
	local function WriteEvent016Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event016Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (94 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent016Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event017Up = (function()
	@native
	local function WriteEvent017Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event017Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (62 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent017Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event018Up = (function()
	@native
	local function WriteEvent018Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event018Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (126 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent018Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event019Up = (function()
	@native
	local function WriteEvent019Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event019Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (1 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent019Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event020Up = (function()
	@native
	local function WriteEvent020Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event020Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (65 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent020Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event021Up = (function()
	@native
	local function WriteEvent021Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event021Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (33 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent021Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event022Up = (function()
	@native
	local function WriteEvent022Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event022Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (97 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent022Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event023Up = (function()
	@native
	local function WriteEvent023Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event023Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (17 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent023Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event024Up = (function()
	@native
	local function WriteEvent024Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event024Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (81 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent024Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event025Up = (function()
	@native
	local function WriteEvent025Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event025Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (49 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent025Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event026Up = (function()
	@native
	local function WriteEvent026Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event026Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (113 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent026Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event027Up = (function()
	@native
	local function WriteEvent027Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event027Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (9 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent027Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event028Up = (function()
	@native
	local function WriteEvent028Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event028Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (73 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent028Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event029Up = (function()
	@native
	local function WriteEvent029Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event029Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (41 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent029Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event030Up = (function()
	@native
	local function WriteEvent030Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event030Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (105 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent030Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event031Up = (function()
	@native
	local function WriteEvent031Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event031Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (25 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent031Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event032Up = (function()
	@native
	local function WriteEvent032Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event032Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (89 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent032Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event033Up = (function()
	@native
	local function WriteEvent033Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event033Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (57 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent033Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event034Up = (function()
	@native
	local function WriteEvent034Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event034Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (121 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent034Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event035Up = (function()
	@native
	local function WriteEvent035Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event035Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (5 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent035Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event036Up = (function()
	@native
	local function WriteEvent036Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event036Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (69 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent036Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event037Up = (function()
	@native
	local function WriteEvent037Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event037Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (37 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent037Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event038Up = (function()
	@native
	local function WriteEvent038Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event038Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (101 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent038Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event039Up = (function()
	@native
	local function WriteEvent039Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event039Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (21 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent039Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event040Up = (function()
	@native
	local function WriteEvent040Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event040Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (85 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent040Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event041Up = (function()
	@native
	local function WriteEvent041Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event041Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (53 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent041Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event042Up = (function()
	@native
	local function WriteEvent042Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event042Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (117 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent042Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event043Up = (function()
	@native
	local function WriteEvent043Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event043Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (13 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent043Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event044Up = (function()
	@native
	local function WriteEvent044Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event044Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (77 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent044Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event045Up = (function()
	@native
	local function WriteEvent045Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event045Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (45 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent045Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event046Up = (function()
	@native
	local function WriteEvent046Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event046Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (109 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent046Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event047Up = (function()
	@native
	local function WriteEvent047Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event047Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (29 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent047Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event048Up = (function()
	@native
	local function WriteEvent048Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event048Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (93 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent048Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event049Up = (function()
	@native
	local function WriteEvent049Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event049Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (61 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent049Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event050Up = (function()
	@native
	local function WriteEvent050Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event050Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (125 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent050Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event051Up = (function()
	@native
	local function WriteEvent051Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event051Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (3 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent051Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event052Up = (function()
	@native
	local function WriteEvent052Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event052Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (67 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent052Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event053Up = (function()
	@native
	local function WriteEvent053Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event053Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (35 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent053Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event054Up = (function()
	@native
	local function WriteEvent054Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event054Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (99 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent054Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event055Up = (function()
	@native
	local function WriteEvent055Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event055Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (19 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent055Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event056Up = (function()
	@native
	local function WriteEvent056Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event056Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (83 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent056Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event057Up = (function()
	@native
	local function WriteEvent057Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event057Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (51 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent057Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event058Up = (function()
	@native
	local function WriteEvent058Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event058Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (115 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent058Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event059Up = (function()
	@native
	local function WriteEvent059Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event059Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (11 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent059Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event060Up = (function()
	@native
	local function WriteEvent060Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event060Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (75 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent060Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event061Up = (function()
	@native
	local function WriteEvent061Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event061Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (43 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent061Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event062Up = (function()
	@native
	local function WriteEvent062Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event062Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (107 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent062Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event063Up = (function()
	@native
	local function WriteEvent063Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event063Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (27 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent063Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event064Up = (function()
	@native
	local function WriteEvent064Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event064Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (91 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent064Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event065Up = (function()
	@native
	local function WriteEvent065Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event065Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (59 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent065Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event066Up = (function()
	@native
	local function WriteEvent066Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event066Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (123 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent066Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event067Up = (function()
	@native
	local function WriteEvent067Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event067Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (7 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent067Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event068Up = (function()
	@native
	local function WriteEvent068Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event068Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (71 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent068Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event069Up = (function()
	@native
	local function WriteEvent069Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event069Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (39 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent069Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event070Up = (function()
	@native
	local function WriteEvent070Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event070Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (103 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent070Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event071Up = (function()
	@native
	local function WriteEvent071Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event071Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (23 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent071Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event072Up = (function()
	@native
	local function WriteEvent072Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event072Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (87 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent072Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event073Up = (function()
	@native
	local function WriteEvent073Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event073Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (55 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent073Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event074Up = (function()
	@native
	local function WriteEvent074Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event074Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (119 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent074Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event075Up = (function()
	@native
	local function WriteEvent075Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event075Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (15 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent075Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event076Up = (function()
	@native
	local function WriteEvent076Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event076Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (79 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent076Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event077Up = (function()
	@native
	local function WriteEvent077Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event077Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (47 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent077Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event078Up = (function()
	@native
	local function WriteEvent078Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event078Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (111 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent078Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event079Up = (function()
	@native
	local function WriteEvent079Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event079Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (31 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent079Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event080Up = (function()
	@native
	local function WriteEvent080Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event080Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (95 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent080Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event081Up = (function()
	@native
	local function WriteEvent081Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event081Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (63 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent081Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event082Up = (function()
	@native
	local function WriteEvent082Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event082Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 55 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 55, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (127 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent082Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event083Up = (function()
	@native
	local function WriteEvent083Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event083Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (32 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent083Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event084Up = (function()
	@native
	local function WriteEvent084Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event084Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (16 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent084Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event085Up = (function()
	@native
	local function WriteEvent085Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event085Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (48 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent085Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event086Up = (function()
	@native
	local function WriteEvent086Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event086Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (8 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent086Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event087Up = (function()
	@native
	local function WriteEvent087Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event087Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (40 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent087Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event088Up = (function()
	@native
	local function WriteEvent088Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event088Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (24 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent088Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event089Up = (function()
	@native
	local function WriteEvent089Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event089Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (56 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent089Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event090Up = (function()
	@native
	local function WriteEvent090Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event090Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (4 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent090Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event091Up = (function()
	@native
	local function WriteEvent091Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event091Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (36 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent091Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event092Up = (function()
	@native
	local function WriteEvent092Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event092Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (20 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent092Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event093Up = (function()
	@native
	local function WriteEvent093Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event093Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (52 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent093Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event094Up = (function()
	@native
	local function WriteEvent094Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event094Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (12 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent094Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event095Up = (function()
	@native
	local function WriteEvent095Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event095Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (44 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent095Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event096Up = (function()
	@native
	local function WriteEvent096Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event096Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (28 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent096Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event097Up = (function()
	@native
	local function WriteEvent097Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event097Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (60 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent097Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event098Up = (function()
	@native
	local function WriteEvent098Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event098Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (2 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent098Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event099Up = (function()
	@native
	local function WriteEvent099Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event099Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (34 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent099Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Event100Up = (function()
	@native
	local function WriteEvent100Up(Stream: Stream, A_1: number, B: number): ()
		if not (math.abs(B) < 3.4028235677973366e38) then
			error("Courier: Event100Up.B must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(A_1, 0xFFFF)
		local V2: number = FloatToBits32(B)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (18 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(A_1: number, B: number)
			WriteEvent100Up(CLIENT_STREAMS[1], A_1, B)
		end,
	}
end)()
API.Upload = (function()
	@native
	local function WriteUpload(Stream: Stream, Value_1: UploadState): ()
		local F1 = Value_1.items
		for I2 = 1, #F1 do
			local V3 = F1[I2]
			local F4 = V3.name
			if utf8.len(F4) == nil then
				error("Courier: Upload.Value.items[].name must be UTF-8", 3)
			end
		end
		local C8 = #F1
		if C8 > 1024 then
			error("Courier: Upload.Value.items has more items than its schema maximum of 1024", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Top = buffer.readu32(Stream, HEADER_TOP)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 65 > Limit then
			return Overflow(Stream, WriteUpload, Value_1)
		end
		local V5: number = bit32.band(Value_1.rev, 0xFFFF)
		local V6: number = bit32.band(Value_1.gold, 0xFFFFFFFF)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (50 + V5 * 64 + bit32.lshift(C8, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = (bit32.lshift(V6, 1) + bit32.rshift(C8, 10)) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
			M0 = bit32.rshift(V6, 31) * P
			buffer.writeu32(Stream, Byte + 8, M0 + math.floor(M1 * 2.3283064365386963e-10))
		end
		Cursor += 65
		for I9 = 1, C8 do
			local X10 = F1[I9]
			local R17 = X10.equipped
			local R18 = X10.name
			local V15: number = if R17 then 0x2000 else 0
			local C16 = string.len(R18)
			if C16 > 16 then
				error("Courier: Upload.Value.items[].name has more bytes than its schema maximum of 16", 3)
			end
			if Cursor + 46 > Limit then
				return Overflow(Stream, WriteUpload, Value_1)
			end
			local V11: number = bit32.band(X10.id, 0xFFFF)
			local V12: number = bit32.band(X10.count, 0xFFFF)
			local V14: number = bit32.band(X10.rarity, 0xFF)
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = (V11 * 65536 + V12) * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
				local M1 = (C16 * 256 + V14 + V15) * P
				buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
			end
			Cursor += 46
			if C16 > 0 then
				Top -= C16
				Limit = Top * 8 - GAP
			end
			if Cursor > Limit then
				return Overflow(Stream, WriteUpload, Value_1)
			end
			buffer.writestring(Stream, Top, R18, C16)
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		buffer.writeu32(Stream, HEADER_TOP, Top)
		buffer.writeu32(Stream, HEADER_LIMIT, Limit)
	end
	return {
		Fire = function(Value_1: UploadState)
			WriteUpload(CLIENT_STREAMS[1], Value_1)
		end,
	}
end)()
API.Hit = (function()
	@native
	local function WriteHit(Stream: Stream, Target_1: Instance, Position: Vector3, Normal: Vector3, Weapon: number): ()
		if (Position.X + Position.Y + Position.Z) * 0 ~= 0 then
			error("Courier: Hit.Position must be a finite number, not NaN or infinity", 3)
		end
		if (Normal.X + Normal.Y + Normal.Z) * 0 ~= 0 then
			error("Courier: Hit.Normal must be a finite number, not NaN or infinity", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 14 > Limit then
			return Overflow(Stream, WriteHit, Target_1, Position, Normal, Weapon)
		end
		local Instances = STREAM_INSTANCES[Stream] or StreamInstances(Stream)
		local InstanceCount = buffer.readu32(Stream, HEADER_INSTANCES)
		local V1: number = bit32.band(Weapon, 0xFF)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (10 + V1 * 64) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
		end
		Cursor += 14
		InstanceCount += 1
		Instances[InstanceCount] = HANDLES[Target_1] or HandleFor(Target_1)
		local Mark = Cursor - (HEADER_BITS - 1)
		Cursor = bit32.band(Cursor + 7, 0xFFFFFFF8)
		if Cursor + 192 > Limit then
			return Overflow(Stream, WriteHit, Target_1, Position, Normal, Weapon)
		end
		do
			local B2 = Cursor // 8
			buffer.writevectorf32x3(Stream, B2, Position)
			buffer.writevectorf32x3(Stream, B2 + 12, Normal)
		end
		Cursor += 192
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		if buffer.readu32(Stream, HEADER_MARK) == 0 then
			buffer.writeu32(Stream, HEADER_MARK, Mark)
		end
		buffer.writeu32(Stream, HEADER_INSTANCES, InstanceCount)
	end
	return {
		Fire = function(Target_1: Instance, Position: Vector3, Normal: Vector3, Weapon: number)
			WriteHit(CLIENT_STREAMS[1], Target_1, Position, Normal, Weapon)
		end,
	}
end)()
API.Echo = (function()
	@native
	local function WriteEcho(Stream: Stream, CallId: number, N: number): ()
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 54 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 54, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(CallId, 0xFFFF)
		local V2: number = bit32.band(N, 0xFFFFFFFF)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (42 + V1 * 64 + bit32.lshift(V2, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 10) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 54
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Invoke = function(N: number): Future<(number)>
			return INVOKE(nil, WriteEcho, N) :: any
		end,
	}
end)()
API.AddMiddleware = function(Middleware: (Call: Calls) -> ()): () -> ()
	local Removers: { () -> () } = {}
	for Index, Name in RECEIVED do
		Removers[Index] = (API :: any)[Name].AddMiddleware(Middleware)
	end
	return function()
		for Index = 1, #Removers do
			Removers[Index]()
		end
	end
end

Courier.BindClient({
	NewStream = NewStream,
	IsEmpty = IsEmpty,
	Finish = Finish,
	SetOnFull = SetOnFull,
	ReadReliableOnClient = ReadReliableOnClient,
	ReadUnreliableOnClient = ReadUnreliableOnClient,
	SchemaHash = 0x64E067DB,
})

return API
