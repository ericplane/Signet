--!nocheck
--!nolint ImplicitReturn
--!optimize 2

--[=[
	Server: the schema's events and functions as the server sends and receives them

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

export type Calls = { read Name: "MixedUp", read Player: Player, Args: { Value: Mixed }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Small", read Player: Player, Args: { Code: number, Value: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event001Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event002Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event003Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event004Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event005Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event006Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event007Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event008Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event009Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event010Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event011Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event012Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event013Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event014Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event015Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event016Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event017Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event018Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event019Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event020Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event021Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event022Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event023Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event024Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event025Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event026Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event027Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event028Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event029Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event030Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event031Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event032Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event033Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event034Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event035Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event036Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event037Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event038Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event039Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event040Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event041Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event042Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event043Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event044Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event045Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event046Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event047Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event048Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event049Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event050Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event051Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event052Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event053Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event054Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event055Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event056Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event057Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event058Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event059Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event060Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event061Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event062Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event063Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event064Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event065Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event066Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event067Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event068Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event069Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event070Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event071Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event072Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event073Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event074Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event075Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event076Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event077Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event078Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event079Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event080Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event081Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event082Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event083Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event084Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event085Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event086Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event087Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event088Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event089Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event090Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event091Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event092Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event093Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event094Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event095Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event096Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event097Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event098Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event099Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Event100Up", read Player: Player, Args: { A: number, B: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Upload", read Player: Player, Args: { Value: UploadState }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Hit", read Player: Player, Args: { Target: Instance?, Position: Vector3, Normal: Vector3, Weapon: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
	| { read Name: "Echo", read Player: Player, Args: { N: number }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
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

export type ServerHandlers = {
	MixedUp: ((Sender: Player, Value: Mixed) -> ())?,
	Small: ((Sender: Player, Code: number, Value: number) -> ())?,
	Event001Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event002Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event003Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event004Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event005Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event006Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event007Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event008Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event009Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event010Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event011Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event012Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event013Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event014Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event015Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event016Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event017Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event018Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event019Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event020Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event021Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event022Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event023Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event024Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event025Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event026Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event027Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event028Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event029Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event030Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event031Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event032Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event033Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event034Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event035Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event036Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event037Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event038Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event039Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event040Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event041Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event042Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event043Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event044Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event045Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event046Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event047Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event048Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event049Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event050Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event051Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event052Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event053Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event054Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event055Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event056Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event057Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event058Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event059Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event060Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event061Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event062Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event063Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event064Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event065Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event066Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event067Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event068Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event069Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event070Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event071Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event072Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event073Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event074Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event075Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event076Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event077Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event078Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event079Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event080Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event081Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event082Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event083Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event084Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event085Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event086Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event087Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event088Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event089Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event090Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event091Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event092Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event093Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event094Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event095Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event096Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event097Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event098Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event099Up: ((Sender: Player, A: number, B: number) -> ())?,
	Event100Up: ((Sender: Player, A: number, B: number) -> ())?,
	Upload: ((Sender: Player, Value: UploadState) -> ())?,
	Hit: ((Sender: Player, Target: Instance?, Position: Vector3, Normal: Vector3, Weapon: number) -> ())?,
	Echo: ((Sender: Player, N: number) -> (number))?,
}
local SERVER_HANDLERS: ServerHandlers = {}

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

local BROADCAST = buffer.create(0)

@native
local function Broadcast(Like: Stream): Stream
	local Scratch = BROADCAST
	if buffer.len(Scratch) < buffer.len(Like) then
		Scratch = NewStream(StreamCapacity(Like))
		BROADCAST = Scratch
	end
	local End = buffer.len(Scratch)
	buffer.writeu32(Scratch, HEADER_CURSOR, HEADER_BITS)
	buffer.writeu32(Scratch, HEADER_LIMIT, (End - END_SLACK) * 8)
	buffer.writeu32(Scratch, HEADER_TOP, End)
	buffer.writeu32(Scratch, HEADER_INSTANCES, 0)
	buffer.writeu32(Scratch, HEADER_MARK, 0)
	return Scratch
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

@native
local function AppendTo(Stream: Stream, From: Stream)
	local Bits = buffer.readu32(From, HEADER_CURSOR) - HEADER_BITS
	local Mark = buffer.readu32(From, HEADER_MARK)
	local Lead = if Mark > 0 then Mark - 1 else Bits
	local Rest = if Mark > 0 then Bits - bit32.band(Lead + 7, 0xFFFFFFF8) else 0
	local FromTop = buffer.readu32(From, HEADER_TOP)
	local Bytes = buffer.readu32(From, HEADER_END) - FromTop
	local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
	local Top = buffer.readu32(Stream, HEADER_TOP)
	local Body = if Mark > 0 then bit32.band(Cursor + Lead + 7, 0xFFFFFFF8) else Cursor + Bits
	if Body + Rest > (if Bytes > 0 then (Top - Bytes) * 8 - GAP else buffer.readu32(Stream, HEADER_LIMIT)) then
		Full(Stream, Lead, Rest, Mark > 0, Bytes)
		Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		Top = buffer.readu32(Stream, HEADER_TOP)
		Body = if Mark > 0 then bit32.band(Cursor + Lead + 7, 0xFFFFFFF8) else Cursor + Bits
	end
	local Byte = Cursor // 8
	local Shift = bit32.band(Cursor, 7)
	local Multiplier = bit32.lshift(1, Shift)
	local Carry = bit32.band(buffer.readu8(Stream, Byte), Multiplier - 1)
	local Words = bit32.rshift(Lead + 31, 5)
	for Index = 0, Words - 1 do
		local Scaled = buffer.readu32(From, HEADER + Index * 4) * Multiplier
		local High = math.floor(Scaled * 2 ^ -32)
		buffer.writeu32(Stream, Byte + Index * 4, Scaled - High * 2 ^ 32 + Carry)
		Carry = High
	end
	if Shift + Lead > Words * 32 then
		buffer.writeu8(Stream, Byte + Words * 4, Carry)
	end
	if Mark > 0 then
		local Ended = Cursor + Lead
		local Kept = bit32.band(Ended, 7)
		if Kept > 0 then
			local Last = Ended // 8
			buffer.writeu8(Stream, Last, bit32.band(buffer.readu8(Stream, Last), bit32.lshift(1, Kept) - 1))
		end
		if Rest > 0 then
			local To8 = Body // 8
			local From8 = (HEADER_BITS + Bits - Rest) // 8
			local RestBytes = bit32.rshift(Rest + 7, 3)
			if RestBytes > INLINE_COPY_MAX then
				buffer.copy(Stream, To8, From, From8, RestBytes)
			elseif RestBytes >= 8 then
				local Offset = 0
				local End32 = RestBytes - 32
				while Offset <= End32 do
					Copy32(Stream, To8 + Offset, From, From8 + Offset)
					Offset += 32
				end
				local End8 = RestBytes - 8
				while Offset <= End8 do
					buffer.writef64(Stream, To8 + Offset, buffer.readf64(From, From8 + Offset))
					Offset += 8
				end
				if Offset < RestBytes then
					buffer.writef64(Stream, To8 + RestBytes - 8, buffer.readf64(From, From8 + RestBytes - 8))
				end
			elseif RestBytes >= 4 then
				buffer.writeu32(Stream, To8, buffer.readu32(From, From8))
				buffer.writeu32(Stream, To8 + RestBytes - 4, buffer.readu32(From, From8 + RestBytes - 4))
			elseif RestBytes >= 2 then
				buffer.writeu16(Stream, To8, buffer.readu16(From, From8))
				buffer.writeu8(Stream, To8 + RestBytes - 1, buffer.readu8(From, From8 + RestBytes - 1))
			else
				buffer.writeu8(Stream, To8, buffer.readu8(From, From8))
			end
		end
	end
	buffer.writeu32(Stream, HEADER_CURSOR, Body + Rest)
	if Bytes > 0 then
		Top -= Bytes
		if Bytes > INLINE_COPY_MAX then
			buffer.copy(Stream, Top, From, FromTop, Bytes)
		elseif Bytes >= 8 then
			local Offset = 0
			local End32 = Bytes - 32
			while Offset <= End32 do
				Copy32(Stream, Top + Offset, From, FromTop + Offset)
				Offset += 32
			end
			local End8 = Bytes - 8
			while Offset <= End8 do
				buffer.writef64(Stream, Top + Offset, buffer.readf64(From, FromTop + Offset))
				Offset += 8
			end
			if Offset < Bytes then
				buffer.writef64(Stream, Top + Bytes - 8, buffer.readf64(From, FromTop + Bytes - 8))
			end
		elseif Bytes >= 4 then
			buffer.writeu32(Stream, Top, buffer.readu32(From, FromTop))
			buffer.writeu32(Stream, Top + Bytes - 4, buffer.readu32(From, FromTop + Bytes - 4))
		elseif Bytes >= 2 then
			buffer.writeu16(Stream, Top, buffer.readu16(From, FromTop))
			buffer.writeu8(Stream, Top + Bytes - 1, buffer.readu8(From, FromTop + Bytes - 1))
		else
			buffer.writeu8(Stream, Top, buffer.readu8(From, FromTop))
		end
		buffer.writeu32(Stream, HEADER_TOP, Top)
		buffer.writeu32(Stream, HEADER_LIMIT, Top * 8 - GAP)
	end
	local Count = buffer.readu32(From, HEADER_INSTANCES)
	if Count > 0 then
		local Base = buffer.readu32(Stream, HEADER_INSTANCES)
		table.move(STREAM_INSTANCES[From], 1, Count, Base + 1, StreamInstances(Stream))
		buffer.writeu32(Stream, HEADER_INSTANCES, Base + Count)
	end
	if Mark > 0 and buffer.readu32(Stream, HEADER_MARK) == 0 then
		buffer.writeu32(Stream, HEADER_MARK, Cursor - HEADER_BITS + Lead + 1)
	end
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
local function AppendBits(Stream: Stream, Cursor: number, Value: number, Bits: number): number
	local Byte = bit32.rshift(Cursor, 3)
	local Shift = bit32.band(Cursor, 7)
	local Kept = bit32.band(buffer.readu8(Stream, Byte), bit32.rshift(255, 8 - Shift))
	buffer.writeu32(Stream, Byte, bit32.bor(Kept, bit32.lshift(Value, Shift)))
	return Cursor + Bits
end

@native
local function WriteCodedSlow(Stream: Stream, Cursor: number, Low: number, Zeros: number, PayloadBits: number): number
	while Zeros > WINDOW_BITS - 1 do
		Cursor = AppendBits(Stream, Cursor, 0, WINDOW_BITS - 1)
		Zeros -= WINDOW_BITS - 1
	end
	Cursor = AppendBits(Stream, Cursor, bit32.lshift(1, Zeros), Zeros + 1)
	while PayloadBits > 0 do
		local Take = math.min(PayloadBits, 16)
		Cursor = AppendBits(Stream, Cursor, bit32.band(Low, bit32.lshift(1, Take) - 1), Take)
		Low = bit32.rshift(Low, Take)
		PayloadBits -= Take
	end
	return Cursor
end

@native
local function WriteCoded(Stream: Stream, Cursor: number, Value: number, Order: number): number
	local Shifted = Value + bit32.lshift(1, Order)
	local PayloadBits = 31 - bit32.countlz(Shifted)
	local Zeros = PayloadBits - Order
	local Low = Shifted - bit32.lshift(1, PayloadBits)
	local Length = Zeros + 1 + PayloadBits
	if Length <= WINDOW_BITS then
		return AppendBits(Stream, Cursor, bit32.bor(bit32.lshift(1, Zeros), bit32.lshift(Low, Zeros + 1)), Length)
	end
	return WriteCodedSlow(Stream, Cursor, Low, Zeros, PayloadBits)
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

local KEPT_STAGED_CALLS = 4096
local KEPT_STAGED_ARGS = 16384
local STAGED_FNS: { any } = {}
local STAGED_ARITIES: { number } = {}
local STAGED_ARGS: { any } = {}
local STAGED_COUNT = 0
local STAGED_ARG_COUNT = 0
local STAGED_BUSY = false

local function DropStaged(): ()
	if STAGED_COUNT == 0 then
		return
	end
	if STAGED_COUNT <= KEPT_STAGED_CALLS and STAGED_ARG_COUNT <= KEPT_STAGED_ARGS then
		-- STAGED_ARITIES holds only numbers (no GC references), so only Fns and Args need clearing.
		table.clear(STAGED_FNS)
		table.clear(STAGED_ARGS)
	else
		STAGED_FNS = {}
		STAGED_ARITIES = {}
		STAGED_ARGS = {}
	end
	STAGED_COUNT = 0
	STAGED_ARG_COUNT = 0
end

@native
local function ReplayApi(): ()
	local Fns = STAGED_FNS
	local Arities = STAGED_ARITIES
	local Args = STAGED_ARGS
	local Count = STAGED_COUNT
	local ArgCount = STAGED_ARG_COUNT
	STAGED_COUNT = 0
	STAGED_ARG_COUNT = 0
	STAGED_BUSY = true
	local At = 0
	for Index = 1, Count do
		local Arity = Arities[Index]
		local Fn = Fns[Index]
		if Arity == 4 then
			Fn(Args[At + 1], Args[At + 2], Args[At + 3], Args[At + 4])
			At += 4
		elseif Arity == 2 then
			Fn(Args[At + 1], Args[At + 2])
			At += 2
		elseif Arity == 3 then
			Fn(Args[At + 1], Args[At + 2], Args[At + 3])
			At += 3
		elseif Arity == 1 then
			At += 1
			Fn(Args[At])
		elseif Arity == 5 then
			Fn(Args[At + 1], Args[At + 2], Args[At + 3], Args[At + 4], Args[At + 5])
			At += 5
		elseif Arity == 0 then
			Fn()
		else
			Fn(table.unpack(Args, At + 1, At + Arity))
			At += Arity
		end
	end
	if Count <= KEPT_STAGED_CALLS and ArgCount <= KEPT_STAGED_ARGS then
		-- Arities holds only numbers (no GC references), so only Fns and Args need clearing.
		table.clear(Fns)
		table.clear(Args)
		STAGED_FNS = Fns
		STAGED_ARITIES = Arities
		STAGED_ARGS = Args
	else
		STAGED_FNS = {}
		STAGED_ARITIES = {}
		STAGED_ARGS = {}
	end
	STAGED_BUSY = false
end

local PLAYER_STREAMS = Courier.PlayerStreams
local PLAYER_LIST = Courier.PlayerList
local STREAM_LIST = Courier.StreamList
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
local EVENTS: { [string]: Courier.Event } = {
	Echo = MakeEvent("Echo", { "N" }),
}
local RECEIVED = {
	"MixedUp",
	"Small",
	"Event001Up",
	"Event002Up",
	"Event003Up",
	"Event004Up",
	"Event005Up",
	"Event006Up",
	"Event007Up",
	"Event008Up",
	"Event009Up",
	"Event010Up",
	"Event011Up",
	"Event012Up",
	"Event013Up",
	"Event014Up",
	"Event015Up",
	"Event016Up",
	"Event017Up",
	"Event018Up",
	"Event019Up",
	"Event020Up",
	"Event021Up",
	"Event022Up",
	"Event023Up",
	"Event024Up",
	"Event025Up",
	"Event026Up",
	"Event027Up",
	"Event028Up",
	"Event029Up",
	"Event030Up",
	"Event031Up",
	"Event032Up",
	"Event033Up",
	"Event034Up",
	"Event035Up",
	"Event036Up",
	"Event037Up",
	"Event038Up",
	"Event039Up",
	"Event040Up",
	"Event041Up",
	"Event042Up",
	"Event043Up",
	"Event044Up",
	"Event045Up",
	"Event046Up",
	"Event047Up",
	"Event048Up",
	"Event049Up",
	"Event050Up",
	"Event051Up",
	"Event052Up",
	"Event053Up",
	"Event054Up",
	"Event055Up",
	"Event056Up",
	"Event057Up",
	"Event058Up",
	"Event059Up",
	"Event060Up",
	"Event061Up",
	"Event062Up",
	"Event063Up",
	"Event064Up",
	"Event065Up",
	"Event066Up",
	"Event067Up",
	"Event068Up",
	"Event069Up",
	"Event070Up",
	"Event071Up",
	"Event072Up",
	"Event073Up",
	"Event074Up",
	"Event075Up",
	"Event076Up",
	"Event077Up",
	"Event078Up",
	"Event079Up",
	"Event080Up",
	"Event081Up",
	"Event082Up",
	"Event083Up",
	"Event084Up",
	"Event085Up",
	"Event086Up",
	"Event087Up",
	"Event088Up",
	"Event089Up",
	"Event090Up",
	"Event091Up",
	"Event092Up",
	"Event093Up",
	"Event094Up",
	"Event095Up",
	"Event096Up",
	"Event097Up",
	"Event098Up",
	"Event099Up",
	"Event100Up",
	"Upload",
	"Hit",
	"Echo",
}
local function Receiver(Name: string, Fields: { string }?): any
	local Handlers: any = SERVER_HANDLERS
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
local function ReadMixedUp(Source: buffer, Cursor: number, ByteCursor: number, Sender: Player): (number, number, number)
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
		if V1 > 32 then
			return -1, 0, 0
		end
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
			if V18 > 32 then
				return -1, 0, 0
			end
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
			if V22 > 32 then
				return -1, 0, 0
			end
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
				if V29 > 64 then
					return -1, 0, 0
				end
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
			if V32 > 16 then
				return -1, 0, 0
			end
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
			if V35 > 128 then
				return -1, 0, 0
			end
		end
		Cursor += 8
		if V35 > ByteCursor - (Cursor + 7) // 8 then
			return -1, 0, 0
		end
		ByteCursor -= V35
		local T36 = buffer.readstring(Source, ByteCursor, V35)
		T13 = T36
	end
	if T11 ~= nil then
		local F38 = T11.name
		if utf8.len(F38) == nil then
			return -1, 0, 0
		end
		local F39 = T11.motto
		if F39 ~= nil then
			if utf8.len(F39) == nil then
				return -1, 0, 0
			end
		end
	end
	if V6 * 0 ~= 0 then
		return -1, 0, 0
	end
	if T12 ~= nil then
		if utf8.len(T12) == nil then
			return -1, 0, 0
		end
	end
	if T13 ~= nil then
		if utf8.len(T13) == nil then
			return -1, 0, 0
		end
	end
	local Handler = SERVER_HANDLERS.MixedUp
	if Handler then
		local Record = EVENTS.MixedUp
		if Record then
			local N44 = STAGED_COUNT + 1
			STAGED_COUNT = N44
			STAGED_FNS[N44] = Record.HandleMessage
			STAGED_ARITIES[N44] = 4
			local K45 = STAGED_ARG_COUNT
			STAGED_ARGS[K45 + 1] = Record
			STAGED_ARGS[K45 + 2] = Handler
			STAGED_ARGS[K45 + 3] = Sender
			STAGED_ARGS[K45 + 4] = { name = T9, title = T10, level = V3, guild = T11, settings = { volume = V5, sensitivity = V6, language = T12 }, lastMessage = T13 }
			STAGED_ARG_COUNT = K45 + 4
		else
			local N42 = STAGED_COUNT + 1
			STAGED_COUNT = N42
			STAGED_FNS[N42] = Handler
			STAGED_ARITIES[N42] = 2
			local K43 = STAGED_ARG_COUNT
			STAGED_ARGS[K43 + 1] = Sender
			STAGED_ARGS[K43 + 2] = { name = T9, title = T10, level = V3, guild = T11, settings = { volume = V5, sensitivity = V6, language = T12 }, lastMessage = T13 }
			STAGED_ARG_COUNT = K43 + 2
		end
	else
		local N40 = STAGED_COUNT + 1
		STAGED_COUNT = N40
		STAGED_FNS[N40] = UNHANDLED
		STAGED_ARITIES[N40] = 1
		local K41 = STAGED_ARG_COUNT + 1
		STAGED_ARG_COUNT = K41
		STAGED_ARGS[K41] = "MixedUp"
	end
	return Cursor, ByteCursor, 0
end

@native
local function ReadUpload(Source: buffer, Cursor: number, ByteCursor: number, Sender: Player): (number, number, number)
	if Cursor + 65 > ByteCursor * 8 then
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
		local O1 = Shift + 1
		local O22 = Shift + 22
		V1 = bit32.extract(W0, 6, 16)
		V2 = bit32.bor(bit32.rshift(A1, O1), bit32.lshift(A2, 32 - O1))
		V3 = bit32.band(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)), 0x7FF)
		if V3 > 1024 then
			return -1, 0, 0
		end
	end
	Cursor += 65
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
			if V12 > 16 then
				return -1, 0, 0
			end
		end
		Cursor += 46
		if V12 > ByteCursor - H9 then
			return -1, 0, 0
		end
		ByteCursor -= V12
		local T15 = buffer.readstring(Source, ByteCursor, V12)
		T4[I8] = { id = V10, count = V11, name = T15, rarity = V13, equipped = V14 }
	end
	for I20 = 1, #T4 do
		local V21 = T4[I20]
		local F22 = V21.name
		if utf8.len(F22) == nil then
			return -1, 0, 0
		end
	end
	local Handler = SERVER_HANDLERS.Upload
	if Handler then
		local Record = EVENTS.Upload
		if Record then
			local N27 = STAGED_COUNT + 1
			STAGED_COUNT = N27
			STAGED_FNS[N27] = Record.HandleMessage
			STAGED_ARITIES[N27] = 4
			local K28 = STAGED_ARG_COUNT
			STAGED_ARGS[K28 + 1] = Record
			STAGED_ARGS[K28 + 2] = Handler
			STAGED_ARGS[K28 + 3] = Sender
			STAGED_ARGS[K28 + 4] = { rev = V1, gold = V2, items = T4 }
			STAGED_ARG_COUNT = K28 + 4
		else
			local N25 = STAGED_COUNT + 1
			STAGED_COUNT = N25
			STAGED_FNS[N25] = Handler
			STAGED_ARITIES[N25] = 2
			local K26 = STAGED_ARG_COUNT
			STAGED_ARGS[K26 + 1] = Sender
			STAGED_ARGS[K26 + 2] = { rev = V1, gold = V2, items = T4 }
			STAGED_ARG_COUNT = K26 + 2
		end
	else
		local N23 = STAGED_COUNT + 1
		STAGED_COUNT = N23
		STAGED_FNS[N23] = UNHANDLED
		STAGED_ARITIES[N23] = 1
		local K24 = STAGED_ARG_COUNT + 1
		STAGED_ARG_COUNT = K24
		STAGED_ARGS[K24] = "Upload"
	end
	return Cursor, ByteCursor, 0
end

@native
local function ReadHit(Source: buffer, Cursor: number, ByteCursor: number, Head: number, Instances: { any }, InstanceCursor: number, Sender: Player): (number, number, number)
	if Cursor + 14 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local V1: number
	do
		local W0 = Head
		V1 = bit32.extract(W0, 6, 8)
	end
	Cursor += 14
	InstanceCursor += 1
	local S6 = Instances[InstanceCursor]
	if typeof(S6) ~= "InstanceHandle" then
		return -1, 0, 0
	end
	local T2: Instance? = (S6 :: any):Get()
	local S7 = bit32.band(Cursor + 7, 0xFFFFFFF8)
	if S7 + 192 > ByteCursor * 8 then
		return -1, 0, 0
	end
	local B8 = S7 // 8
	local T3: Vector3 = buffer.readvectorf32x3(Source, B8)
	local T4: Vector3 = buffer.readvectorf32x3(Source, B8 + 12)
	Cursor = S7 + 192
	if (T3.X + T3.Y + T3.Z) * 0 ~= 0 then
		return -1, 0, 0
	end
	if (T4.X + T4.Y + T4.Z) * 0 ~= 0 then
		return -1, 0, 0
	end
	local Handler = SERVER_HANDLERS.Hit
	if Handler then
		local Record = EVENTS.Hit
		if Record then
			local N13 = STAGED_COUNT + 1
			STAGED_COUNT = N13
			STAGED_FNS[N13] = Record.HandleMessage
			STAGED_ARITIES[N13] = 7
			local K14 = STAGED_ARG_COUNT
			STAGED_ARGS[K14 + 1] = Record
			STAGED_ARGS[K14 + 2] = Handler
			STAGED_ARGS[K14 + 3] = Sender
			STAGED_ARGS[K14 + 4] = T2
			STAGED_ARGS[K14 + 5] = T3
			STAGED_ARGS[K14 + 6] = T4
			STAGED_ARGS[K14 + 7] = V1
			STAGED_ARG_COUNT = K14 + 7
		else
			local N11 = STAGED_COUNT + 1
			STAGED_COUNT = N11
			STAGED_FNS[N11] = Handler
			STAGED_ARITIES[N11] = 5
			local K12 = STAGED_ARG_COUNT
			STAGED_ARGS[K12 + 1] = Sender
			STAGED_ARGS[K12 + 2] = T2
			STAGED_ARGS[K12 + 3] = T3
			STAGED_ARGS[K12 + 4] = T4
			STAGED_ARGS[K12 + 5] = V1
			STAGED_ARG_COUNT = K12 + 5
		end
	else
		local N9 = STAGED_COUNT + 1
		STAGED_COUNT = N9
		STAGED_FNS[N9] = UNHANDLED
		STAGED_ARITIES[N9] = 1
		local K10 = STAGED_ARG_COUNT + 1
		STAGED_ARG_COUNT = K10
		STAGED_ARGS[K10] = "Hit"
	end
	return Cursor, ByteCursor, InstanceCursor
end

local RELIABLE_ON_SERVER_IDS: { number } = { 0, 21, 100, 53, 92, 37, 5, 69, 88, 29, 104, 61, 96, 45, 13, 77, 86, 25, 102, 57, 94, 41, 9, 73, 90, 33, 1, 65, 98, 49, 17, 81, 85, 23, 101, 55, 93, 39, 7, 71, 89, 31, 105, 63, 97, 47, 15, 79, 87, 27, 103, 59, 95, 43, 11, 75, 91, 35, 3, 67, 99, 51, 19, 83, 0, 22, 100, 54, 92, 38, 6, 70, 88, 30, 104, 62, 96, 46, 14, 78, 86, 26, 102, 58, 94, 42, 10, 74, 90, 34, 2, 66, 98, 50, 18, 82, 85, 24, 101, 56, 93, 40, 8, 72, 89, 32, 105, 64, 97, 48, 16, 80, 87, 28, 103, 60, 95, 44, 12, 76, 91, 36, 4, 68, 99, 52, 20, 84 }

@native
local function ReadReliableOnServer(Frame: buffer, Sender: Player, Received: { any }?): boolean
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
	local Ids = RELIABLE_ON_SERVER_IDS
	if STAGED_BUSY then
		STAGED_FNS = {}
		STAGED_ARITIES = {}
		STAGED_ARGS = {}
		STAGED_BUSY = false
	end
	STAGED_COUNT = 0
	STAGED_ARG_COUNT = 0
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
		if Tag <= 53 then
			if Tag <= 27 then
				if Tag <= 14 then
					if Tag <= 7 then
						if Tag <= 4 then
							if Tag == 1 then
								Cursor, ByteCursor = ReadMixedUp(Source, Cursor, ByteCursor, Sender)
								if Cursor < 0 then
									Valid = false
									break
								end
							elseif Tag == 2 then
								if Cursor + 47 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O15 = Shift + 15
								local C5: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O15), bit32.lshift(A1, 32 - O15)))
								if C5 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Small
								if Handler then
									local Record = EVENTS.Small
									if Record then
										local N10 = STAGED_COUNT + 1
										STAGED_COUNT = N10
										STAGED_FNS[N10] = Record.HandleMessage
										STAGED_ARITIES[N10] = 5
										local K11 = STAGED_ARG_COUNT
										STAGED_ARGS[K11 + 1] = Record
										STAGED_ARGS[K11 + 2] = Handler
										STAGED_ARGS[K11 + 3] = Sender
										STAGED_ARGS[K11 + 4] = bit32.extract(W0, 7, 8)
										STAGED_ARGS[K11 + 5] = C5
										STAGED_ARG_COUNT = K11 + 5
									else
										local N8 = STAGED_COUNT + 1
										STAGED_COUNT = N8
										STAGED_FNS[N8] = Handler
										STAGED_ARITIES[N8] = 3
										local K9 = STAGED_ARG_COUNT
										STAGED_ARGS[K9 + 1] = Sender
										STAGED_ARGS[K9 + 2] = bit32.extract(W0, 7, 8)
										STAGED_ARGS[K9 + 3] = C5
										STAGED_ARG_COUNT = K9 + 3
									end
								else
									local N6 = STAGED_COUNT + 1
									STAGED_COUNT = N6
									STAGED_FNS[N6] = UNHANDLED
									STAGED_ARITIES[N6] = 1
									local K7 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K7
									STAGED_ARGS[K7] = "Small"
								end
								Cursor += 47
							elseif Tag == 3 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C13: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C13 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event001Up
								if Handler then
									local Record = EVENTS.Event001Up
									if Record then
										local N18 = STAGED_COUNT + 1
										STAGED_COUNT = N18
										STAGED_FNS[N18] = Record.HandleMessage
										STAGED_ARITIES[N18] = 5
										local K19 = STAGED_ARG_COUNT
										STAGED_ARGS[K19 + 1] = Record
										STAGED_ARGS[K19 + 2] = Handler
										STAGED_ARGS[K19 + 3] = Sender
										STAGED_ARGS[K19 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K19 + 5] = C13
										STAGED_ARG_COUNT = K19 + 5
									else
										local N16 = STAGED_COUNT + 1
										STAGED_COUNT = N16
										STAGED_FNS[N16] = Handler
										STAGED_ARITIES[N16] = 3
										local K17 = STAGED_ARG_COUNT
										STAGED_ARGS[K17 + 1] = Sender
										STAGED_ARGS[K17 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K17 + 3] = C13
										STAGED_ARG_COUNT = K17 + 3
									end
								else
									local N14 = STAGED_COUNT + 1
									STAGED_COUNT = N14
									STAGED_FNS[N14] = UNHANDLED
									STAGED_ARITIES[N14] = 1
									local K15 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K15
									STAGED_ARGS[K15] = "Event001Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C21: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C21 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event002Up
								if Handler then
									local Record = EVENTS.Event002Up
									if Record then
										local N26 = STAGED_COUNT + 1
										STAGED_COUNT = N26
										STAGED_FNS[N26] = Record.HandleMessage
										STAGED_ARITIES[N26] = 5
										local K27 = STAGED_ARG_COUNT
										STAGED_ARGS[K27 + 1] = Record
										STAGED_ARGS[K27 + 2] = Handler
										STAGED_ARGS[K27 + 3] = Sender
										STAGED_ARGS[K27 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K27 + 5] = C21
										STAGED_ARG_COUNT = K27 + 5
									else
										local N24 = STAGED_COUNT + 1
										STAGED_COUNT = N24
										STAGED_FNS[N24] = Handler
										STAGED_ARITIES[N24] = 3
										local K25 = STAGED_ARG_COUNT
										STAGED_ARGS[K25 + 1] = Sender
										STAGED_ARGS[K25 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K25 + 3] = C21
										STAGED_ARG_COUNT = K25 + 3
									end
								else
									local N22 = STAGED_COUNT + 1
									STAGED_COUNT = N22
									STAGED_FNS[N22] = UNHANDLED
									STAGED_ARITIES[N22] = 1
									local K23 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K23
									STAGED_ARGS[K23] = "Event002Up"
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
								local C29: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C29 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event003Up
								if Handler then
									local Record = EVENTS.Event003Up
									if Record then
										local N34 = STAGED_COUNT + 1
										STAGED_COUNT = N34
										STAGED_FNS[N34] = Record.HandleMessage
										STAGED_ARITIES[N34] = 5
										local K35 = STAGED_ARG_COUNT
										STAGED_ARGS[K35 + 1] = Record
										STAGED_ARGS[K35 + 2] = Handler
										STAGED_ARGS[K35 + 3] = Sender
										STAGED_ARGS[K35 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K35 + 5] = C29
										STAGED_ARG_COUNT = K35 + 5
									else
										local N32 = STAGED_COUNT + 1
										STAGED_COUNT = N32
										STAGED_FNS[N32] = Handler
										STAGED_ARITIES[N32] = 3
										local K33 = STAGED_ARG_COUNT
										STAGED_ARGS[K33 + 1] = Sender
										STAGED_ARGS[K33 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K33 + 3] = C29
										STAGED_ARG_COUNT = K33 + 3
									end
								else
									local N30 = STAGED_COUNT + 1
									STAGED_COUNT = N30
									STAGED_FNS[N30] = UNHANDLED
									STAGED_ARITIES[N30] = 1
									local K31 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K31
									STAGED_ARGS[K31] = "Event003Up"
								end
								Cursor += 55
							elseif Tag == 6 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C37: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C37 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event004Up
								if Handler then
									local Record = EVENTS.Event004Up
									if Record then
										local N42 = STAGED_COUNT + 1
										STAGED_COUNT = N42
										STAGED_FNS[N42] = Record.HandleMessage
										STAGED_ARITIES[N42] = 5
										local K43 = STAGED_ARG_COUNT
										STAGED_ARGS[K43 + 1] = Record
										STAGED_ARGS[K43 + 2] = Handler
										STAGED_ARGS[K43 + 3] = Sender
										STAGED_ARGS[K43 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K43 + 5] = C37
										STAGED_ARG_COUNT = K43 + 5
									else
										local N40 = STAGED_COUNT + 1
										STAGED_COUNT = N40
										STAGED_FNS[N40] = Handler
										STAGED_ARITIES[N40] = 3
										local K41 = STAGED_ARG_COUNT
										STAGED_ARGS[K41 + 1] = Sender
										STAGED_ARGS[K41 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K41 + 3] = C37
										STAGED_ARG_COUNT = K41 + 3
									end
								else
									local N38 = STAGED_COUNT + 1
									STAGED_COUNT = N38
									STAGED_FNS[N38] = UNHANDLED
									STAGED_ARITIES[N38] = 1
									local K39 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K39
									STAGED_ARGS[K39] = "Event004Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C45: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C45 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event005Up
								if Handler then
									local Record = EVENTS.Event005Up
									if Record then
										local N50 = STAGED_COUNT + 1
										STAGED_COUNT = N50
										STAGED_FNS[N50] = Record.HandleMessage
										STAGED_ARITIES[N50] = 5
										local K51 = STAGED_ARG_COUNT
										STAGED_ARGS[K51 + 1] = Record
										STAGED_ARGS[K51 + 2] = Handler
										STAGED_ARGS[K51 + 3] = Sender
										STAGED_ARGS[K51 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K51 + 5] = C45
										STAGED_ARG_COUNT = K51 + 5
									else
										local N48 = STAGED_COUNT + 1
										STAGED_COUNT = N48
										STAGED_FNS[N48] = Handler
										STAGED_ARITIES[N48] = 3
										local K49 = STAGED_ARG_COUNT
										STAGED_ARGS[K49 + 1] = Sender
										STAGED_ARGS[K49 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K49 + 3] = C45
										STAGED_ARG_COUNT = K49 + 3
									end
								else
									local N46 = STAGED_COUNT + 1
									STAGED_COUNT = N46
									STAGED_FNS[N46] = UNHANDLED
									STAGED_ARITIES[N46] = 1
									local K47 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K47
									STAGED_ARGS[K47] = "Event005Up"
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
								local C53: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C53 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event006Up
								if Handler then
									local Record = EVENTS.Event006Up
									if Record then
										local N58 = STAGED_COUNT + 1
										STAGED_COUNT = N58
										STAGED_FNS[N58] = Record.HandleMessage
										STAGED_ARITIES[N58] = 5
										local K59 = STAGED_ARG_COUNT
										STAGED_ARGS[K59 + 1] = Record
										STAGED_ARGS[K59 + 2] = Handler
										STAGED_ARGS[K59 + 3] = Sender
										STAGED_ARGS[K59 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K59 + 5] = C53
										STAGED_ARG_COUNT = K59 + 5
									else
										local N56 = STAGED_COUNT + 1
										STAGED_COUNT = N56
										STAGED_FNS[N56] = Handler
										STAGED_ARITIES[N56] = 3
										local K57 = STAGED_ARG_COUNT
										STAGED_ARGS[K57 + 1] = Sender
										STAGED_ARGS[K57 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K57 + 3] = C53
										STAGED_ARG_COUNT = K57 + 3
									end
								else
									local N54 = STAGED_COUNT + 1
									STAGED_COUNT = N54
									STAGED_FNS[N54] = UNHANDLED
									STAGED_ARITIES[N54] = 1
									local K55 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K55
									STAGED_ARGS[K55] = "Event006Up"
								end
								Cursor += 55
							elseif Tag == 9 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C61: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C61 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event007Up
								if Handler then
									local Record = EVENTS.Event007Up
									if Record then
										local N66 = STAGED_COUNT + 1
										STAGED_COUNT = N66
										STAGED_FNS[N66] = Record.HandleMessage
										STAGED_ARITIES[N66] = 5
										local K67 = STAGED_ARG_COUNT
										STAGED_ARGS[K67 + 1] = Record
										STAGED_ARGS[K67 + 2] = Handler
										STAGED_ARGS[K67 + 3] = Sender
										STAGED_ARGS[K67 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K67 + 5] = C61
										STAGED_ARG_COUNT = K67 + 5
									else
										local N64 = STAGED_COUNT + 1
										STAGED_COUNT = N64
										STAGED_FNS[N64] = Handler
										STAGED_ARITIES[N64] = 3
										local K65 = STAGED_ARG_COUNT
										STAGED_ARGS[K65 + 1] = Sender
										STAGED_ARGS[K65 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K65 + 3] = C61
										STAGED_ARG_COUNT = K65 + 3
									end
								else
									local N62 = STAGED_COUNT + 1
									STAGED_COUNT = N62
									STAGED_FNS[N62] = UNHANDLED
									STAGED_ARITIES[N62] = 1
									local K63 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K63
									STAGED_ARGS[K63] = "Event007Up"
								end
								Cursor += 55
							elseif Tag == 10 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C69: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C69 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event008Up
								if Handler then
									local Record = EVENTS.Event008Up
									if Record then
										local N74 = STAGED_COUNT + 1
										STAGED_COUNT = N74
										STAGED_FNS[N74] = Record.HandleMessage
										STAGED_ARITIES[N74] = 5
										local K75 = STAGED_ARG_COUNT
										STAGED_ARGS[K75 + 1] = Record
										STAGED_ARGS[K75 + 2] = Handler
										STAGED_ARGS[K75 + 3] = Sender
										STAGED_ARGS[K75 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K75 + 5] = C69
										STAGED_ARG_COUNT = K75 + 5
									else
										local N72 = STAGED_COUNT + 1
										STAGED_COUNT = N72
										STAGED_FNS[N72] = Handler
										STAGED_ARITIES[N72] = 3
										local K73 = STAGED_ARG_COUNT
										STAGED_ARGS[K73 + 1] = Sender
										STAGED_ARGS[K73 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K73 + 3] = C69
										STAGED_ARG_COUNT = K73 + 3
									end
								else
									local N70 = STAGED_COUNT + 1
									STAGED_COUNT = N70
									STAGED_FNS[N70] = UNHANDLED
									STAGED_ARITIES[N70] = 1
									local K71 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K71
									STAGED_ARGS[K71] = "Event008Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C77: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C77 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event009Up
								if Handler then
									local Record = EVENTS.Event009Up
									if Record then
										local N82 = STAGED_COUNT + 1
										STAGED_COUNT = N82
										STAGED_FNS[N82] = Record.HandleMessage
										STAGED_ARITIES[N82] = 5
										local K83 = STAGED_ARG_COUNT
										STAGED_ARGS[K83 + 1] = Record
										STAGED_ARGS[K83 + 2] = Handler
										STAGED_ARGS[K83 + 3] = Sender
										STAGED_ARGS[K83 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K83 + 5] = C77
										STAGED_ARG_COUNT = K83 + 5
									else
										local N80 = STAGED_COUNT + 1
										STAGED_COUNT = N80
										STAGED_FNS[N80] = Handler
										STAGED_ARITIES[N80] = 3
										local K81 = STAGED_ARG_COUNT
										STAGED_ARGS[K81 + 1] = Sender
										STAGED_ARGS[K81 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K81 + 3] = C77
										STAGED_ARG_COUNT = K81 + 3
									end
								else
									local N78 = STAGED_COUNT + 1
									STAGED_COUNT = N78
									STAGED_FNS[N78] = UNHANDLED
									STAGED_ARITIES[N78] = 1
									local K79 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K79
									STAGED_ARGS[K79] = "Event009Up"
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
								local C85: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C85 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event010Up
								if Handler then
									local Record = EVENTS.Event010Up
									if Record then
										local N90 = STAGED_COUNT + 1
										STAGED_COUNT = N90
										STAGED_FNS[N90] = Record.HandleMessage
										STAGED_ARITIES[N90] = 5
										local K91 = STAGED_ARG_COUNT
										STAGED_ARGS[K91 + 1] = Record
										STAGED_ARGS[K91 + 2] = Handler
										STAGED_ARGS[K91 + 3] = Sender
										STAGED_ARGS[K91 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K91 + 5] = C85
										STAGED_ARG_COUNT = K91 + 5
									else
										local N88 = STAGED_COUNT + 1
										STAGED_COUNT = N88
										STAGED_FNS[N88] = Handler
										STAGED_ARITIES[N88] = 3
										local K89 = STAGED_ARG_COUNT
										STAGED_ARGS[K89 + 1] = Sender
										STAGED_ARGS[K89 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K89 + 3] = C85
										STAGED_ARG_COUNT = K89 + 3
									end
								else
									local N86 = STAGED_COUNT + 1
									STAGED_COUNT = N86
									STAGED_FNS[N86] = UNHANDLED
									STAGED_ARITIES[N86] = 1
									local K87 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K87
									STAGED_ARGS[K87] = "Event010Up"
								end
								Cursor += 55
							elseif Tag == 13 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C93: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C93 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event011Up
								if Handler then
									local Record = EVENTS.Event011Up
									if Record then
										local N98 = STAGED_COUNT + 1
										STAGED_COUNT = N98
										STAGED_FNS[N98] = Record.HandleMessage
										STAGED_ARITIES[N98] = 5
										local K99 = STAGED_ARG_COUNT
										STAGED_ARGS[K99 + 1] = Record
										STAGED_ARGS[K99 + 2] = Handler
										STAGED_ARGS[K99 + 3] = Sender
										STAGED_ARGS[K99 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K99 + 5] = C93
										STAGED_ARG_COUNT = K99 + 5
									else
										local N96 = STAGED_COUNT + 1
										STAGED_COUNT = N96
										STAGED_FNS[N96] = Handler
										STAGED_ARITIES[N96] = 3
										local K97 = STAGED_ARG_COUNT
										STAGED_ARGS[K97 + 1] = Sender
										STAGED_ARGS[K97 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K97 + 3] = C93
										STAGED_ARG_COUNT = K97 + 3
									end
								else
									local N94 = STAGED_COUNT + 1
									STAGED_COUNT = N94
									STAGED_FNS[N94] = UNHANDLED
									STAGED_ARITIES[N94] = 1
									local K95 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K95
									STAGED_ARGS[K95] = "Event011Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C101: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C101 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event012Up
								if Handler then
									local Record = EVENTS.Event012Up
									if Record then
										local N106 = STAGED_COUNT + 1
										STAGED_COUNT = N106
										STAGED_FNS[N106] = Record.HandleMessage
										STAGED_ARITIES[N106] = 5
										local K107 = STAGED_ARG_COUNT
										STAGED_ARGS[K107 + 1] = Record
										STAGED_ARGS[K107 + 2] = Handler
										STAGED_ARGS[K107 + 3] = Sender
										STAGED_ARGS[K107 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K107 + 5] = C101
										STAGED_ARG_COUNT = K107 + 5
									else
										local N104 = STAGED_COUNT + 1
										STAGED_COUNT = N104
										STAGED_FNS[N104] = Handler
										STAGED_ARITIES[N104] = 3
										local K105 = STAGED_ARG_COUNT
										STAGED_ARGS[K105 + 1] = Sender
										STAGED_ARGS[K105 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K105 + 3] = C101
										STAGED_ARG_COUNT = K105 + 3
									end
								else
									local N102 = STAGED_COUNT + 1
									STAGED_COUNT = N102
									STAGED_FNS[N102] = UNHANDLED
									STAGED_ARITIES[N102] = 1
									local K103 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K103
									STAGED_ARGS[K103] = "Event012Up"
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
								local C109: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C109 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event013Up
								if Handler then
									local Record = EVENTS.Event013Up
									if Record then
										local N114 = STAGED_COUNT + 1
										STAGED_COUNT = N114
										STAGED_FNS[N114] = Record.HandleMessage
										STAGED_ARITIES[N114] = 5
										local K115 = STAGED_ARG_COUNT
										STAGED_ARGS[K115 + 1] = Record
										STAGED_ARGS[K115 + 2] = Handler
										STAGED_ARGS[K115 + 3] = Sender
										STAGED_ARGS[K115 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K115 + 5] = C109
										STAGED_ARG_COUNT = K115 + 5
									else
										local N112 = STAGED_COUNT + 1
										STAGED_COUNT = N112
										STAGED_FNS[N112] = Handler
										STAGED_ARITIES[N112] = 3
										local K113 = STAGED_ARG_COUNT
										STAGED_ARGS[K113 + 1] = Sender
										STAGED_ARGS[K113 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K113 + 3] = C109
										STAGED_ARG_COUNT = K113 + 3
									end
								else
									local N110 = STAGED_COUNT + 1
									STAGED_COUNT = N110
									STAGED_FNS[N110] = UNHANDLED
									STAGED_ARITIES[N110] = 1
									local K111 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K111
									STAGED_ARGS[K111] = "Event013Up"
								end
								Cursor += 55
							elseif Tag == 16 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C117: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C117 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event014Up
								if Handler then
									local Record = EVENTS.Event014Up
									if Record then
										local N122 = STAGED_COUNT + 1
										STAGED_COUNT = N122
										STAGED_FNS[N122] = Record.HandleMessage
										STAGED_ARITIES[N122] = 5
										local K123 = STAGED_ARG_COUNT
										STAGED_ARGS[K123 + 1] = Record
										STAGED_ARGS[K123 + 2] = Handler
										STAGED_ARGS[K123 + 3] = Sender
										STAGED_ARGS[K123 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K123 + 5] = C117
										STAGED_ARG_COUNT = K123 + 5
									else
										local N120 = STAGED_COUNT + 1
										STAGED_COUNT = N120
										STAGED_FNS[N120] = Handler
										STAGED_ARITIES[N120] = 3
										local K121 = STAGED_ARG_COUNT
										STAGED_ARGS[K121 + 1] = Sender
										STAGED_ARGS[K121 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K121 + 3] = C117
										STAGED_ARG_COUNT = K121 + 3
									end
								else
									local N118 = STAGED_COUNT + 1
									STAGED_COUNT = N118
									STAGED_FNS[N118] = UNHANDLED
									STAGED_ARITIES[N118] = 1
									local K119 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K119
									STAGED_ARGS[K119] = "Event014Up"
								end
								Cursor += 55
							elseif Tag == 17 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C125: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C125 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event015Up
								if Handler then
									local Record = EVENTS.Event015Up
									if Record then
										local N130 = STAGED_COUNT + 1
										STAGED_COUNT = N130
										STAGED_FNS[N130] = Record.HandleMessage
										STAGED_ARITIES[N130] = 5
										local K131 = STAGED_ARG_COUNT
										STAGED_ARGS[K131 + 1] = Record
										STAGED_ARGS[K131 + 2] = Handler
										STAGED_ARGS[K131 + 3] = Sender
										STAGED_ARGS[K131 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K131 + 5] = C125
										STAGED_ARG_COUNT = K131 + 5
									else
										local N128 = STAGED_COUNT + 1
										STAGED_COUNT = N128
										STAGED_FNS[N128] = Handler
										STAGED_ARITIES[N128] = 3
										local K129 = STAGED_ARG_COUNT
										STAGED_ARGS[K129 + 1] = Sender
										STAGED_ARGS[K129 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K129 + 3] = C125
										STAGED_ARG_COUNT = K129 + 3
									end
								else
									local N126 = STAGED_COUNT + 1
									STAGED_COUNT = N126
									STAGED_FNS[N126] = UNHANDLED
									STAGED_ARITIES[N126] = 1
									local K127 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K127
									STAGED_ARGS[K127] = "Event015Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C133: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C133 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event016Up
								if Handler then
									local Record = EVENTS.Event016Up
									if Record then
										local N138 = STAGED_COUNT + 1
										STAGED_COUNT = N138
										STAGED_FNS[N138] = Record.HandleMessage
										STAGED_ARITIES[N138] = 5
										local K139 = STAGED_ARG_COUNT
										STAGED_ARGS[K139 + 1] = Record
										STAGED_ARGS[K139 + 2] = Handler
										STAGED_ARGS[K139 + 3] = Sender
										STAGED_ARGS[K139 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K139 + 5] = C133
										STAGED_ARG_COUNT = K139 + 5
									else
										local N136 = STAGED_COUNT + 1
										STAGED_COUNT = N136
										STAGED_FNS[N136] = Handler
										STAGED_ARITIES[N136] = 3
										local K137 = STAGED_ARG_COUNT
										STAGED_ARGS[K137 + 1] = Sender
										STAGED_ARGS[K137 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K137 + 3] = C133
										STAGED_ARG_COUNT = K137 + 3
									end
								else
									local N134 = STAGED_COUNT + 1
									STAGED_COUNT = N134
									STAGED_FNS[N134] = UNHANDLED
									STAGED_ARITIES[N134] = 1
									local K135 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K135
									STAGED_ARGS[K135] = "Event016Up"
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
								local C141: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C141 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event017Up
								if Handler then
									local Record = EVENTS.Event017Up
									if Record then
										local N146 = STAGED_COUNT + 1
										STAGED_COUNT = N146
										STAGED_FNS[N146] = Record.HandleMessage
										STAGED_ARITIES[N146] = 5
										local K147 = STAGED_ARG_COUNT
										STAGED_ARGS[K147 + 1] = Record
										STAGED_ARGS[K147 + 2] = Handler
										STAGED_ARGS[K147 + 3] = Sender
										STAGED_ARGS[K147 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K147 + 5] = C141
										STAGED_ARG_COUNT = K147 + 5
									else
										local N144 = STAGED_COUNT + 1
										STAGED_COUNT = N144
										STAGED_FNS[N144] = Handler
										STAGED_ARITIES[N144] = 3
										local K145 = STAGED_ARG_COUNT
										STAGED_ARGS[K145 + 1] = Sender
										STAGED_ARGS[K145 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K145 + 3] = C141
										STAGED_ARG_COUNT = K145 + 3
									end
								else
									local N142 = STAGED_COUNT + 1
									STAGED_COUNT = N142
									STAGED_FNS[N142] = UNHANDLED
									STAGED_ARITIES[N142] = 1
									local K143 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K143
									STAGED_ARGS[K143] = "Event017Up"
								end
								Cursor += 55
							elseif Tag == 20 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C149: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C149 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event018Up
								if Handler then
									local Record = EVENTS.Event018Up
									if Record then
										local N154 = STAGED_COUNT + 1
										STAGED_COUNT = N154
										STAGED_FNS[N154] = Record.HandleMessage
										STAGED_ARITIES[N154] = 5
										local K155 = STAGED_ARG_COUNT
										STAGED_ARGS[K155 + 1] = Record
										STAGED_ARGS[K155 + 2] = Handler
										STAGED_ARGS[K155 + 3] = Sender
										STAGED_ARGS[K155 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K155 + 5] = C149
										STAGED_ARG_COUNT = K155 + 5
									else
										local N152 = STAGED_COUNT + 1
										STAGED_COUNT = N152
										STAGED_FNS[N152] = Handler
										STAGED_ARITIES[N152] = 3
										local K153 = STAGED_ARG_COUNT
										STAGED_ARGS[K153 + 1] = Sender
										STAGED_ARGS[K153 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K153 + 3] = C149
										STAGED_ARG_COUNT = K153 + 3
									end
								else
									local N150 = STAGED_COUNT + 1
									STAGED_COUNT = N150
									STAGED_FNS[N150] = UNHANDLED
									STAGED_ARITIES[N150] = 1
									local K151 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K151
									STAGED_ARGS[K151] = "Event018Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C157: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C157 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event019Up
								if Handler then
									local Record = EVENTS.Event019Up
									if Record then
										local N162 = STAGED_COUNT + 1
										STAGED_COUNT = N162
										STAGED_FNS[N162] = Record.HandleMessage
										STAGED_ARITIES[N162] = 5
										local K163 = STAGED_ARG_COUNT
										STAGED_ARGS[K163 + 1] = Record
										STAGED_ARGS[K163 + 2] = Handler
										STAGED_ARGS[K163 + 3] = Sender
										STAGED_ARGS[K163 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K163 + 5] = C157
										STAGED_ARG_COUNT = K163 + 5
									else
										local N160 = STAGED_COUNT + 1
										STAGED_COUNT = N160
										STAGED_FNS[N160] = Handler
										STAGED_ARITIES[N160] = 3
										local K161 = STAGED_ARG_COUNT
										STAGED_ARGS[K161 + 1] = Sender
										STAGED_ARGS[K161 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K161 + 3] = C157
										STAGED_ARG_COUNT = K161 + 3
									end
								else
									local N158 = STAGED_COUNT + 1
									STAGED_COUNT = N158
									STAGED_FNS[N158] = UNHANDLED
									STAGED_ARITIES[N158] = 1
									local K159 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K159
									STAGED_ARGS[K159] = "Event019Up"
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
								local C165: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C165 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event020Up
								if Handler then
									local Record = EVENTS.Event020Up
									if Record then
										local N170 = STAGED_COUNT + 1
										STAGED_COUNT = N170
										STAGED_FNS[N170] = Record.HandleMessage
										STAGED_ARITIES[N170] = 5
										local K171 = STAGED_ARG_COUNT
										STAGED_ARGS[K171 + 1] = Record
										STAGED_ARGS[K171 + 2] = Handler
										STAGED_ARGS[K171 + 3] = Sender
										STAGED_ARGS[K171 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K171 + 5] = C165
										STAGED_ARG_COUNT = K171 + 5
									else
										local N168 = STAGED_COUNT + 1
										STAGED_COUNT = N168
										STAGED_FNS[N168] = Handler
										STAGED_ARITIES[N168] = 3
										local K169 = STAGED_ARG_COUNT
										STAGED_ARGS[K169 + 1] = Sender
										STAGED_ARGS[K169 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K169 + 3] = C165
										STAGED_ARG_COUNT = K169 + 3
									end
								else
									local N166 = STAGED_COUNT + 1
									STAGED_COUNT = N166
									STAGED_FNS[N166] = UNHANDLED
									STAGED_ARITIES[N166] = 1
									local K167 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K167
									STAGED_ARGS[K167] = "Event020Up"
								end
								Cursor += 55
							elseif Tag == 23 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C173: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C173 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event021Up
								if Handler then
									local Record = EVENTS.Event021Up
									if Record then
										local N178 = STAGED_COUNT + 1
										STAGED_COUNT = N178
										STAGED_FNS[N178] = Record.HandleMessage
										STAGED_ARITIES[N178] = 5
										local K179 = STAGED_ARG_COUNT
										STAGED_ARGS[K179 + 1] = Record
										STAGED_ARGS[K179 + 2] = Handler
										STAGED_ARGS[K179 + 3] = Sender
										STAGED_ARGS[K179 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K179 + 5] = C173
										STAGED_ARG_COUNT = K179 + 5
									else
										local N176 = STAGED_COUNT + 1
										STAGED_COUNT = N176
										STAGED_FNS[N176] = Handler
										STAGED_ARITIES[N176] = 3
										local K177 = STAGED_ARG_COUNT
										STAGED_ARGS[K177 + 1] = Sender
										STAGED_ARGS[K177 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K177 + 3] = C173
										STAGED_ARG_COUNT = K177 + 3
									end
								else
									local N174 = STAGED_COUNT + 1
									STAGED_COUNT = N174
									STAGED_FNS[N174] = UNHANDLED
									STAGED_ARITIES[N174] = 1
									local K175 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K175
									STAGED_ARGS[K175] = "Event021Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C181: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C181 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event022Up
								if Handler then
									local Record = EVENTS.Event022Up
									if Record then
										local N186 = STAGED_COUNT + 1
										STAGED_COUNT = N186
										STAGED_FNS[N186] = Record.HandleMessage
										STAGED_ARITIES[N186] = 5
										local K187 = STAGED_ARG_COUNT
										STAGED_ARGS[K187 + 1] = Record
										STAGED_ARGS[K187 + 2] = Handler
										STAGED_ARGS[K187 + 3] = Sender
										STAGED_ARGS[K187 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K187 + 5] = C181
										STAGED_ARG_COUNT = K187 + 5
									else
										local N184 = STAGED_COUNT + 1
										STAGED_COUNT = N184
										STAGED_FNS[N184] = Handler
										STAGED_ARITIES[N184] = 3
										local K185 = STAGED_ARG_COUNT
										STAGED_ARGS[K185 + 1] = Sender
										STAGED_ARGS[K185 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K185 + 3] = C181
										STAGED_ARG_COUNT = K185 + 3
									end
								else
									local N182 = STAGED_COUNT + 1
									STAGED_COUNT = N182
									STAGED_FNS[N182] = UNHANDLED
									STAGED_ARITIES[N182] = 1
									local K183 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K183
									STAGED_ARGS[K183] = "Event022Up"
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
								local C189: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C189 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event023Up
								if Handler then
									local Record = EVENTS.Event023Up
									if Record then
										local N194 = STAGED_COUNT + 1
										STAGED_COUNT = N194
										STAGED_FNS[N194] = Record.HandleMessage
										STAGED_ARITIES[N194] = 5
										local K195 = STAGED_ARG_COUNT
										STAGED_ARGS[K195 + 1] = Record
										STAGED_ARGS[K195 + 2] = Handler
										STAGED_ARGS[K195 + 3] = Sender
										STAGED_ARGS[K195 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K195 + 5] = C189
										STAGED_ARG_COUNT = K195 + 5
									else
										local N192 = STAGED_COUNT + 1
										STAGED_COUNT = N192
										STAGED_FNS[N192] = Handler
										STAGED_ARITIES[N192] = 3
										local K193 = STAGED_ARG_COUNT
										STAGED_ARGS[K193 + 1] = Sender
										STAGED_ARGS[K193 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K193 + 3] = C189
										STAGED_ARG_COUNT = K193 + 3
									end
								else
									local N190 = STAGED_COUNT + 1
									STAGED_COUNT = N190
									STAGED_FNS[N190] = UNHANDLED
									STAGED_ARITIES[N190] = 1
									local K191 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K191
									STAGED_ARGS[K191] = "Event023Up"
								end
								Cursor += 55
							elseif Tag == 26 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C197: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C197 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event024Up
								if Handler then
									local Record = EVENTS.Event024Up
									if Record then
										local N202 = STAGED_COUNT + 1
										STAGED_COUNT = N202
										STAGED_FNS[N202] = Record.HandleMessage
										STAGED_ARITIES[N202] = 5
										local K203 = STAGED_ARG_COUNT
										STAGED_ARGS[K203 + 1] = Record
										STAGED_ARGS[K203 + 2] = Handler
										STAGED_ARGS[K203 + 3] = Sender
										STAGED_ARGS[K203 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K203 + 5] = C197
										STAGED_ARG_COUNT = K203 + 5
									else
										local N200 = STAGED_COUNT + 1
										STAGED_COUNT = N200
										STAGED_FNS[N200] = Handler
										STAGED_ARITIES[N200] = 3
										local K201 = STAGED_ARG_COUNT
										STAGED_ARGS[K201 + 1] = Sender
										STAGED_ARGS[K201 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K201 + 3] = C197
										STAGED_ARG_COUNT = K201 + 3
									end
								else
									local N198 = STAGED_COUNT + 1
									STAGED_COUNT = N198
									STAGED_FNS[N198] = UNHANDLED
									STAGED_ARITIES[N198] = 1
									local K199 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K199
									STAGED_ARGS[K199] = "Event024Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C205: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C205 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event025Up
								if Handler then
									local Record = EVENTS.Event025Up
									if Record then
										local N210 = STAGED_COUNT + 1
										STAGED_COUNT = N210
										STAGED_FNS[N210] = Record.HandleMessage
										STAGED_ARITIES[N210] = 5
										local K211 = STAGED_ARG_COUNT
										STAGED_ARGS[K211 + 1] = Record
										STAGED_ARGS[K211 + 2] = Handler
										STAGED_ARGS[K211 + 3] = Sender
										STAGED_ARGS[K211 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K211 + 5] = C205
										STAGED_ARG_COUNT = K211 + 5
									else
										local N208 = STAGED_COUNT + 1
										STAGED_COUNT = N208
										STAGED_FNS[N208] = Handler
										STAGED_ARITIES[N208] = 3
										local K209 = STAGED_ARG_COUNT
										STAGED_ARGS[K209 + 1] = Sender
										STAGED_ARGS[K209 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K209 + 3] = C205
										STAGED_ARG_COUNT = K209 + 3
									end
								else
									local N206 = STAGED_COUNT + 1
									STAGED_COUNT = N206
									STAGED_FNS[N206] = UNHANDLED
									STAGED_ARITIES[N206] = 1
									local K207 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K207
									STAGED_ARGS[K207] = "Event025Up"
								end
								Cursor += 55
							end
						end
					end
				end
			else
				if Tag <= 40 then
					if Tag <= 34 then
						if Tag <= 31 then
							if Tag == 28 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C213: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C213 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event026Up
								if Handler then
									local Record = EVENTS.Event026Up
									if Record then
										local N218 = STAGED_COUNT + 1
										STAGED_COUNT = N218
										STAGED_FNS[N218] = Record.HandleMessage
										STAGED_ARITIES[N218] = 5
										local K219 = STAGED_ARG_COUNT
										STAGED_ARGS[K219 + 1] = Record
										STAGED_ARGS[K219 + 2] = Handler
										STAGED_ARGS[K219 + 3] = Sender
										STAGED_ARGS[K219 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K219 + 5] = C213
										STAGED_ARG_COUNT = K219 + 5
									else
										local N216 = STAGED_COUNT + 1
										STAGED_COUNT = N216
										STAGED_FNS[N216] = Handler
										STAGED_ARITIES[N216] = 3
										local K217 = STAGED_ARG_COUNT
										STAGED_ARGS[K217 + 1] = Sender
										STAGED_ARGS[K217 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K217 + 3] = C213
										STAGED_ARG_COUNT = K217 + 3
									end
								else
									local N214 = STAGED_COUNT + 1
									STAGED_COUNT = N214
									STAGED_FNS[N214] = UNHANDLED
									STAGED_ARITIES[N214] = 1
									local K215 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K215
									STAGED_ARGS[K215] = "Event026Up"
								end
								Cursor += 55
							elseif Tag == 29 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C221: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C221 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event027Up
								if Handler then
									local Record = EVENTS.Event027Up
									if Record then
										local N226 = STAGED_COUNT + 1
										STAGED_COUNT = N226
										STAGED_FNS[N226] = Record.HandleMessage
										STAGED_ARITIES[N226] = 5
										local K227 = STAGED_ARG_COUNT
										STAGED_ARGS[K227 + 1] = Record
										STAGED_ARGS[K227 + 2] = Handler
										STAGED_ARGS[K227 + 3] = Sender
										STAGED_ARGS[K227 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K227 + 5] = C221
										STAGED_ARG_COUNT = K227 + 5
									else
										local N224 = STAGED_COUNT + 1
										STAGED_COUNT = N224
										STAGED_FNS[N224] = Handler
										STAGED_ARITIES[N224] = 3
										local K225 = STAGED_ARG_COUNT
										STAGED_ARGS[K225 + 1] = Sender
										STAGED_ARGS[K225 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K225 + 3] = C221
										STAGED_ARG_COUNT = K225 + 3
									end
								else
									local N222 = STAGED_COUNT + 1
									STAGED_COUNT = N222
									STAGED_FNS[N222] = UNHANDLED
									STAGED_ARITIES[N222] = 1
									local K223 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K223
									STAGED_ARGS[K223] = "Event027Up"
								end
								Cursor += 55
							elseif Tag == 30 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C229: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C229 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event028Up
								if Handler then
									local Record = EVENTS.Event028Up
									if Record then
										local N234 = STAGED_COUNT + 1
										STAGED_COUNT = N234
										STAGED_FNS[N234] = Record.HandleMessage
										STAGED_ARITIES[N234] = 5
										local K235 = STAGED_ARG_COUNT
										STAGED_ARGS[K235 + 1] = Record
										STAGED_ARGS[K235 + 2] = Handler
										STAGED_ARGS[K235 + 3] = Sender
										STAGED_ARGS[K235 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K235 + 5] = C229
										STAGED_ARG_COUNT = K235 + 5
									else
										local N232 = STAGED_COUNT + 1
										STAGED_COUNT = N232
										STAGED_FNS[N232] = Handler
										STAGED_ARITIES[N232] = 3
										local K233 = STAGED_ARG_COUNT
										STAGED_ARGS[K233 + 1] = Sender
										STAGED_ARGS[K233 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K233 + 3] = C229
										STAGED_ARG_COUNT = K233 + 3
									end
								else
									local N230 = STAGED_COUNT + 1
									STAGED_COUNT = N230
									STAGED_FNS[N230] = UNHANDLED
									STAGED_ARITIES[N230] = 1
									local K231 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K231
									STAGED_ARGS[K231] = "Event028Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C237: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C237 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event029Up
								if Handler then
									local Record = EVENTS.Event029Up
									if Record then
										local N242 = STAGED_COUNT + 1
										STAGED_COUNT = N242
										STAGED_FNS[N242] = Record.HandleMessage
										STAGED_ARITIES[N242] = 5
										local K243 = STAGED_ARG_COUNT
										STAGED_ARGS[K243 + 1] = Record
										STAGED_ARGS[K243 + 2] = Handler
										STAGED_ARGS[K243 + 3] = Sender
										STAGED_ARGS[K243 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K243 + 5] = C237
										STAGED_ARG_COUNT = K243 + 5
									else
										local N240 = STAGED_COUNT + 1
										STAGED_COUNT = N240
										STAGED_FNS[N240] = Handler
										STAGED_ARITIES[N240] = 3
										local K241 = STAGED_ARG_COUNT
										STAGED_ARGS[K241 + 1] = Sender
										STAGED_ARGS[K241 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K241 + 3] = C237
										STAGED_ARG_COUNT = K241 + 3
									end
								else
									local N238 = STAGED_COUNT + 1
									STAGED_COUNT = N238
									STAGED_FNS[N238] = UNHANDLED
									STAGED_ARITIES[N238] = 1
									local K239 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K239
									STAGED_ARGS[K239] = "Event029Up"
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
								local C245: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C245 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event030Up
								if Handler then
									local Record = EVENTS.Event030Up
									if Record then
										local N250 = STAGED_COUNT + 1
										STAGED_COUNT = N250
										STAGED_FNS[N250] = Record.HandleMessage
										STAGED_ARITIES[N250] = 5
										local K251 = STAGED_ARG_COUNT
										STAGED_ARGS[K251 + 1] = Record
										STAGED_ARGS[K251 + 2] = Handler
										STAGED_ARGS[K251 + 3] = Sender
										STAGED_ARGS[K251 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K251 + 5] = C245
										STAGED_ARG_COUNT = K251 + 5
									else
										local N248 = STAGED_COUNT + 1
										STAGED_COUNT = N248
										STAGED_FNS[N248] = Handler
										STAGED_ARITIES[N248] = 3
										local K249 = STAGED_ARG_COUNT
										STAGED_ARGS[K249 + 1] = Sender
										STAGED_ARGS[K249 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K249 + 3] = C245
										STAGED_ARG_COUNT = K249 + 3
									end
								else
									local N246 = STAGED_COUNT + 1
									STAGED_COUNT = N246
									STAGED_FNS[N246] = UNHANDLED
									STAGED_ARITIES[N246] = 1
									local K247 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K247
									STAGED_ARGS[K247] = "Event030Up"
								end
								Cursor += 55
							elseif Tag == 33 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C253: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C253 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event031Up
								if Handler then
									local Record = EVENTS.Event031Up
									if Record then
										local N258 = STAGED_COUNT + 1
										STAGED_COUNT = N258
										STAGED_FNS[N258] = Record.HandleMessage
										STAGED_ARITIES[N258] = 5
										local K259 = STAGED_ARG_COUNT
										STAGED_ARGS[K259 + 1] = Record
										STAGED_ARGS[K259 + 2] = Handler
										STAGED_ARGS[K259 + 3] = Sender
										STAGED_ARGS[K259 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K259 + 5] = C253
										STAGED_ARG_COUNT = K259 + 5
									else
										local N256 = STAGED_COUNT + 1
										STAGED_COUNT = N256
										STAGED_FNS[N256] = Handler
										STAGED_ARITIES[N256] = 3
										local K257 = STAGED_ARG_COUNT
										STAGED_ARGS[K257 + 1] = Sender
										STAGED_ARGS[K257 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K257 + 3] = C253
										STAGED_ARG_COUNT = K257 + 3
									end
								else
									local N254 = STAGED_COUNT + 1
									STAGED_COUNT = N254
									STAGED_FNS[N254] = UNHANDLED
									STAGED_ARITIES[N254] = 1
									local K255 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K255
									STAGED_ARGS[K255] = "Event031Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C261: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C261 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event032Up
								if Handler then
									local Record = EVENTS.Event032Up
									if Record then
										local N266 = STAGED_COUNT + 1
										STAGED_COUNT = N266
										STAGED_FNS[N266] = Record.HandleMessage
										STAGED_ARITIES[N266] = 5
										local K267 = STAGED_ARG_COUNT
										STAGED_ARGS[K267 + 1] = Record
										STAGED_ARGS[K267 + 2] = Handler
										STAGED_ARGS[K267 + 3] = Sender
										STAGED_ARGS[K267 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K267 + 5] = C261
										STAGED_ARG_COUNT = K267 + 5
									else
										local N264 = STAGED_COUNT + 1
										STAGED_COUNT = N264
										STAGED_FNS[N264] = Handler
										STAGED_ARITIES[N264] = 3
										local K265 = STAGED_ARG_COUNT
										STAGED_ARGS[K265 + 1] = Sender
										STAGED_ARGS[K265 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K265 + 3] = C261
										STAGED_ARG_COUNT = K265 + 3
									end
								else
									local N262 = STAGED_COUNT + 1
									STAGED_COUNT = N262
									STAGED_FNS[N262] = UNHANDLED
									STAGED_ARITIES[N262] = 1
									local K263 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K263
									STAGED_ARGS[K263] = "Event032Up"
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 37 then
							if Tag == 35 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C269: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C269 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event033Up
								if Handler then
									local Record = EVENTS.Event033Up
									if Record then
										local N274 = STAGED_COUNT + 1
										STAGED_COUNT = N274
										STAGED_FNS[N274] = Record.HandleMessage
										STAGED_ARITIES[N274] = 5
										local K275 = STAGED_ARG_COUNT
										STAGED_ARGS[K275 + 1] = Record
										STAGED_ARGS[K275 + 2] = Handler
										STAGED_ARGS[K275 + 3] = Sender
										STAGED_ARGS[K275 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K275 + 5] = C269
										STAGED_ARG_COUNT = K275 + 5
									else
										local N272 = STAGED_COUNT + 1
										STAGED_COUNT = N272
										STAGED_FNS[N272] = Handler
										STAGED_ARITIES[N272] = 3
										local K273 = STAGED_ARG_COUNT
										STAGED_ARGS[K273 + 1] = Sender
										STAGED_ARGS[K273 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K273 + 3] = C269
										STAGED_ARG_COUNT = K273 + 3
									end
								else
									local N270 = STAGED_COUNT + 1
									STAGED_COUNT = N270
									STAGED_FNS[N270] = UNHANDLED
									STAGED_ARITIES[N270] = 1
									local K271 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K271
									STAGED_ARGS[K271] = "Event033Up"
								end
								Cursor += 55
							elseif Tag == 36 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C277: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C277 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event034Up
								if Handler then
									local Record = EVENTS.Event034Up
									if Record then
										local N282 = STAGED_COUNT + 1
										STAGED_COUNT = N282
										STAGED_FNS[N282] = Record.HandleMessage
										STAGED_ARITIES[N282] = 5
										local K283 = STAGED_ARG_COUNT
										STAGED_ARGS[K283 + 1] = Record
										STAGED_ARGS[K283 + 2] = Handler
										STAGED_ARGS[K283 + 3] = Sender
										STAGED_ARGS[K283 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K283 + 5] = C277
										STAGED_ARG_COUNT = K283 + 5
									else
										local N280 = STAGED_COUNT + 1
										STAGED_COUNT = N280
										STAGED_FNS[N280] = Handler
										STAGED_ARITIES[N280] = 3
										local K281 = STAGED_ARG_COUNT
										STAGED_ARGS[K281 + 1] = Sender
										STAGED_ARGS[K281 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K281 + 3] = C277
										STAGED_ARG_COUNT = K281 + 3
									end
								else
									local N278 = STAGED_COUNT + 1
									STAGED_COUNT = N278
									STAGED_FNS[N278] = UNHANDLED
									STAGED_ARITIES[N278] = 1
									local K279 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K279
									STAGED_ARGS[K279] = "Event034Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C285: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C285 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event035Up
								if Handler then
									local Record = EVENTS.Event035Up
									if Record then
										local N290 = STAGED_COUNT + 1
										STAGED_COUNT = N290
										STAGED_FNS[N290] = Record.HandleMessage
										STAGED_ARITIES[N290] = 5
										local K291 = STAGED_ARG_COUNT
										STAGED_ARGS[K291 + 1] = Record
										STAGED_ARGS[K291 + 2] = Handler
										STAGED_ARGS[K291 + 3] = Sender
										STAGED_ARGS[K291 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K291 + 5] = C285
										STAGED_ARG_COUNT = K291 + 5
									else
										local N288 = STAGED_COUNT + 1
										STAGED_COUNT = N288
										STAGED_FNS[N288] = Handler
										STAGED_ARITIES[N288] = 3
										local K289 = STAGED_ARG_COUNT
										STAGED_ARGS[K289 + 1] = Sender
										STAGED_ARGS[K289 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K289 + 3] = C285
										STAGED_ARG_COUNT = K289 + 3
									end
								else
									local N286 = STAGED_COUNT + 1
									STAGED_COUNT = N286
									STAGED_FNS[N286] = UNHANDLED
									STAGED_ARITIES[N286] = 1
									local K287 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K287
									STAGED_ARGS[K287] = "Event035Up"
								end
								Cursor += 55
							end
						else
							if Tag == 38 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C293: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C293 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event036Up
								if Handler then
									local Record = EVENTS.Event036Up
									if Record then
										local N298 = STAGED_COUNT + 1
										STAGED_COUNT = N298
										STAGED_FNS[N298] = Record.HandleMessage
										STAGED_ARITIES[N298] = 5
										local K299 = STAGED_ARG_COUNT
										STAGED_ARGS[K299 + 1] = Record
										STAGED_ARGS[K299 + 2] = Handler
										STAGED_ARGS[K299 + 3] = Sender
										STAGED_ARGS[K299 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K299 + 5] = C293
										STAGED_ARG_COUNT = K299 + 5
									else
										local N296 = STAGED_COUNT + 1
										STAGED_COUNT = N296
										STAGED_FNS[N296] = Handler
										STAGED_ARITIES[N296] = 3
										local K297 = STAGED_ARG_COUNT
										STAGED_ARGS[K297 + 1] = Sender
										STAGED_ARGS[K297 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K297 + 3] = C293
										STAGED_ARG_COUNT = K297 + 3
									end
								else
									local N294 = STAGED_COUNT + 1
									STAGED_COUNT = N294
									STAGED_FNS[N294] = UNHANDLED
									STAGED_ARITIES[N294] = 1
									local K295 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K295
									STAGED_ARGS[K295] = "Event036Up"
								end
								Cursor += 55
							elseif Tag == 39 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C301: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C301 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event037Up
								if Handler then
									local Record = EVENTS.Event037Up
									if Record then
										local N306 = STAGED_COUNT + 1
										STAGED_COUNT = N306
										STAGED_FNS[N306] = Record.HandleMessage
										STAGED_ARITIES[N306] = 5
										local K307 = STAGED_ARG_COUNT
										STAGED_ARGS[K307 + 1] = Record
										STAGED_ARGS[K307 + 2] = Handler
										STAGED_ARGS[K307 + 3] = Sender
										STAGED_ARGS[K307 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K307 + 5] = C301
										STAGED_ARG_COUNT = K307 + 5
									else
										local N304 = STAGED_COUNT + 1
										STAGED_COUNT = N304
										STAGED_FNS[N304] = Handler
										STAGED_ARITIES[N304] = 3
										local K305 = STAGED_ARG_COUNT
										STAGED_ARGS[K305 + 1] = Sender
										STAGED_ARGS[K305 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K305 + 3] = C301
										STAGED_ARG_COUNT = K305 + 3
									end
								else
									local N302 = STAGED_COUNT + 1
									STAGED_COUNT = N302
									STAGED_FNS[N302] = UNHANDLED
									STAGED_ARITIES[N302] = 1
									local K303 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K303
									STAGED_ARGS[K303] = "Event037Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C309: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C309 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event038Up
								if Handler then
									local Record = EVENTS.Event038Up
									if Record then
										local N314 = STAGED_COUNT + 1
										STAGED_COUNT = N314
										STAGED_FNS[N314] = Record.HandleMessage
										STAGED_ARITIES[N314] = 5
										local K315 = STAGED_ARG_COUNT
										STAGED_ARGS[K315 + 1] = Record
										STAGED_ARGS[K315 + 2] = Handler
										STAGED_ARGS[K315 + 3] = Sender
										STAGED_ARGS[K315 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K315 + 5] = C309
										STAGED_ARG_COUNT = K315 + 5
									else
										local N312 = STAGED_COUNT + 1
										STAGED_COUNT = N312
										STAGED_FNS[N312] = Handler
										STAGED_ARITIES[N312] = 3
										local K313 = STAGED_ARG_COUNT
										STAGED_ARGS[K313 + 1] = Sender
										STAGED_ARGS[K313 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K313 + 3] = C309
										STAGED_ARG_COUNT = K313 + 3
									end
								else
									local N310 = STAGED_COUNT + 1
									STAGED_COUNT = N310
									STAGED_FNS[N310] = UNHANDLED
									STAGED_ARITIES[N310] = 1
									local K311 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K311
									STAGED_ARGS[K311] = "Event038Up"
								end
								Cursor += 55
							end
						end
					end
				else
					if Tag <= 47 then
						if Tag <= 44 then
							if Tag == 41 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C317: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C317 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event039Up
								if Handler then
									local Record = EVENTS.Event039Up
									if Record then
										local N322 = STAGED_COUNT + 1
										STAGED_COUNT = N322
										STAGED_FNS[N322] = Record.HandleMessage
										STAGED_ARITIES[N322] = 5
										local K323 = STAGED_ARG_COUNT
										STAGED_ARGS[K323 + 1] = Record
										STAGED_ARGS[K323 + 2] = Handler
										STAGED_ARGS[K323 + 3] = Sender
										STAGED_ARGS[K323 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K323 + 5] = C317
										STAGED_ARG_COUNT = K323 + 5
									else
										local N320 = STAGED_COUNT + 1
										STAGED_COUNT = N320
										STAGED_FNS[N320] = Handler
										STAGED_ARITIES[N320] = 3
										local K321 = STAGED_ARG_COUNT
										STAGED_ARGS[K321 + 1] = Sender
										STAGED_ARGS[K321 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K321 + 3] = C317
										STAGED_ARG_COUNT = K321 + 3
									end
								else
									local N318 = STAGED_COUNT + 1
									STAGED_COUNT = N318
									STAGED_FNS[N318] = UNHANDLED
									STAGED_ARITIES[N318] = 1
									local K319 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K319
									STAGED_ARGS[K319] = "Event039Up"
								end
								Cursor += 55
							elseif Tag == 42 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C325: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C325 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event040Up
								if Handler then
									local Record = EVENTS.Event040Up
									if Record then
										local N330 = STAGED_COUNT + 1
										STAGED_COUNT = N330
										STAGED_FNS[N330] = Record.HandleMessage
										STAGED_ARITIES[N330] = 5
										local K331 = STAGED_ARG_COUNT
										STAGED_ARGS[K331 + 1] = Record
										STAGED_ARGS[K331 + 2] = Handler
										STAGED_ARGS[K331 + 3] = Sender
										STAGED_ARGS[K331 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K331 + 5] = C325
										STAGED_ARG_COUNT = K331 + 5
									else
										local N328 = STAGED_COUNT + 1
										STAGED_COUNT = N328
										STAGED_FNS[N328] = Handler
										STAGED_ARITIES[N328] = 3
										local K329 = STAGED_ARG_COUNT
										STAGED_ARGS[K329 + 1] = Sender
										STAGED_ARGS[K329 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K329 + 3] = C325
										STAGED_ARG_COUNT = K329 + 3
									end
								else
									local N326 = STAGED_COUNT + 1
									STAGED_COUNT = N326
									STAGED_FNS[N326] = UNHANDLED
									STAGED_ARITIES[N326] = 1
									local K327 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K327
									STAGED_ARGS[K327] = "Event040Up"
								end
								Cursor += 55
							elseif Tag == 43 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C333: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C333 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event041Up
								if Handler then
									local Record = EVENTS.Event041Up
									if Record then
										local N338 = STAGED_COUNT + 1
										STAGED_COUNT = N338
										STAGED_FNS[N338] = Record.HandleMessage
										STAGED_ARITIES[N338] = 5
										local K339 = STAGED_ARG_COUNT
										STAGED_ARGS[K339 + 1] = Record
										STAGED_ARGS[K339 + 2] = Handler
										STAGED_ARGS[K339 + 3] = Sender
										STAGED_ARGS[K339 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K339 + 5] = C333
										STAGED_ARG_COUNT = K339 + 5
									else
										local N336 = STAGED_COUNT + 1
										STAGED_COUNT = N336
										STAGED_FNS[N336] = Handler
										STAGED_ARITIES[N336] = 3
										local K337 = STAGED_ARG_COUNT
										STAGED_ARGS[K337 + 1] = Sender
										STAGED_ARGS[K337 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K337 + 3] = C333
										STAGED_ARG_COUNT = K337 + 3
									end
								else
									local N334 = STAGED_COUNT + 1
									STAGED_COUNT = N334
									STAGED_FNS[N334] = UNHANDLED
									STAGED_ARITIES[N334] = 1
									local K335 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K335
									STAGED_ARGS[K335] = "Event041Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C341: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C341 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event042Up
								if Handler then
									local Record = EVENTS.Event042Up
									if Record then
										local N346 = STAGED_COUNT + 1
										STAGED_COUNT = N346
										STAGED_FNS[N346] = Record.HandleMessage
										STAGED_ARITIES[N346] = 5
										local K347 = STAGED_ARG_COUNT
										STAGED_ARGS[K347 + 1] = Record
										STAGED_ARGS[K347 + 2] = Handler
										STAGED_ARGS[K347 + 3] = Sender
										STAGED_ARGS[K347 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K347 + 5] = C341
										STAGED_ARG_COUNT = K347 + 5
									else
										local N344 = STAGED_COUNT + 1
										STAGED_COUNT = N344
										STAGED_FNS[N344] = Handler
										STAGED_ARITIES[N344] = 3
										local K345 = STAGED_ARG_COUNT
										STAGED_ARGS[K345 + 1] = Sender
										STAGED_ARGS[K345 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K345 + 3] = C341
										STAGED_ARG_COUNT = K345 + 3
									end
								else
									local N342 = STAGED_COUNT + 1
									STAGED_COUNT = N342
									STAGED_FNS[N342] = UNHANDLED
									STAGED_ARITIES[N342] = 1
									local K343 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K343
									STAGED_ARGS[K343] = "Event042Up"
								end
								Cursor += 55
							end
						else
							if Tag == 45 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C349: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C349 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event043Up
								if Handler then
									local Record = EVENTS.Event043Up
									if Record then
										local N354 = STAGED_COUNT + 1
										STAGED_COUNT = N354
										STAGED_FNS[N354] = Record.HandleMessage
										STAGED_ARITIES[N354] = 5
										local K355 = STAGED_ARG_COUNT
										STAGED_ARGS[K355 + 1] = Record
										STAGED_ARGS[K355 + 2] = Handler
										STAGED_ARGS[K355 + 3] = Sender
										STAGED_ARGS[K355 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K355 + 5] = C349
										STAGED_ARG_COUNT = K355 + 5
									else
										local N352 = STAGED_COUNT + 1
										STAGED_COUNT = N352
										STAGED_FNS[N352] = Handler
										STAGED_ARITIES[N352] = 3
										local K353 = STAGED_ARG_COUNT
										STAGED_ARGS[K353 + 1] = Sender
										STAGED_ARGS[K353 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K353 + 3] = C349
										STAGED_ARG_COUNT = K353 + 3
									end
								else
									local N350 = STAGED_COUNT + 1
									STAGED_COUNT = N350
									STAGED_FNS[N350] = UNHANDLED
									STAGED_ARITIES[N350] = 1
									local K351 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K351
									STAGED_ARGS[K351] = "Event043Up"
								end
								Cursor += 55
							elseif Tag == 46 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C357: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C357 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event044Up
								if Handler then
									local Record = EVENTS.Event044Up
									if Record then
										local N362 = STAGED_COUNT + 1
										STAGED_COUNT = N362
										STAGED_FNS[N362] = Record.HandleMessage
										STAGED_ARITIES[N362] = 5
										local K363 = STAGED_ARG_COUNT
										STAGED_ARGS[K363 + 1] = Record
										STAGED_ARGS[K363 + 2] = Handler
										STAGED_ARGS[K363 + 3] = Sender
										STAGED_ARGS[K363 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K363 + 5] = C357
										STAGED_ARG_COUNT = K363 + 5
									else
										local N360 = STAGED_COUNT + 1
										STAGED_COUNT = N360
										STAGED_FNS[N360] = Handler
										STAGED_ARITIES[N360] = 3
										local K361 = STAGED_ARG_COUNT
										STAGED_ARGS[K361 + 1] = Sender
										STAGED_ARGS[K361 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K361 + 3] = C357
										STAGED_ARG_COUNT = K361 + 3
									end
								else
									local N358 = STAGED_COUNT + 1
									STAGED_COUNT = N358
									STAGED_FNS[N358] = UNHANDLED
									STAGED_ARITIES[N358] = 1
									local K359 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K359
									STAGED_ARGS[K359] = "Event044Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C365: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C365 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event045Up
								if Handler then
									local Record = EVENTS.Event045Up
									if Record then
										local N370 = STAGED_COUNT + 1
										STAGED_COUNT = N370
										STAGED_FNS[N370] = Record.HandleMessage
										STAGED_ARITIES[N370] = 5
										local K371 = STAGED_ARG_COUNT
										STAGED_ARGS[K371 + 1] = Record
										STAGED_ARGS[K371 + 2] = Handler
										STAGED_ARGS[K371 + 3] = Sender
										STAGED_ARGS[K371 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K371 + 5] = C365
										STAGED_ARG_COUNT = K371 + 5
									else
										local N368 = STAGED_COUNT + 1
										STAGED_COUNT = N368
										STAGED_FNS[N368] = Handler
										STAGED_ARITIES[N368] = 3
										local K369 = STAGED_ARG_COUNT
										STAGED_ARGS[K369 + 1] = Sender
										STAGED_ARGS[K369 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K369 + 3] = C365
										STAGED_ARG_COUNT = K369 + 3
									end
								else
									local N366 = STAGED_COUNT + 1
									STAGED_COUNT = N366
									STAGED_FNS[N366] = UNHANDLED
									STAGED_ARITIES[N366] = 1
									local K367 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K367
									STAGED_ARGS[K367] = "Event045Up"
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 50 then
							if Tag == 48 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C373: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C373 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event046Up
								if Handler then
									local Record = EVENTS.Event046Up
									if Record then
										local N378 = STAGED_COUNT + 1
										STAGED_COUNT = N378
										STAGED_FNS[N378] = Record.HandleMessage
										STAGED_ARITIES[N378] = 5
										local K379 = STAGED_ARG_COUNT
										STAGED_ARGS[K379 + 1] = Record
										STAGED_ARGS[K379 + 2] = Handler
										STAGED_ARGS[K379 + 3] = Sender
										STAGED_ARGS[K379 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K379 + 5] = C373
										STAGED_ARG_COUNT = K379 + 5
									else
										local N376 = STAGED_COUNT + 1
										STAGED_COUNT = N376
										STAGED_FNS[N376] = Handler
										STAGED_ARITIES[N376] = 3
										local K377 = STAGED_ARG_COUNT
										STAGED_ARGS[K377 + 1] = Sender
										STAGED_ARGS[K377 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K377 + 3] = C373
										STAGED_ARG_COUNT = K377 + 3
									end
								else
									local N374 = STAGED_COUNT + 1
									STAGED_COUNT = N374
									STAGED_FNS[N374] = UNHANDLED
									STAGED_ARITIES[N374] = 1
									local K375 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K375
									STAGED_ARGS[K375] = "Event046Up"
								end
								Cursor += 55
							elseif Tag == 49 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C381: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C381 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event047Up
								if Handler then
									local Record = EVENTS.Event047Up
									if Record then
										local N386 = STAGED_COUNT + 1
										STAGED_COUNT = N386
										STAGED_FNS[N386] = Record.HandleMessage
										STAGED_ARITIES[N386] = 5
										local K387 = STAGED_ARG_COUNT
										STAGED_ARGS[K387 + 1] = Record
										STAGED_ARGS[K387 + 2] = Handler
										STAGED_ARGS[K387 + 3] = Sender
										STAGED_ARGS[K387 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K387 + 5] = C381
										STAGED_ARG_COUNT = K387 + 5
									else
										local N384 = STAGED_COUNT + 1
										STAGED_COUNT = N384
										STAGED_FNS[N384] = Handler
										STAGED_ARITIES[N384] = 3
										local K385 = STAGED_ARG_COUNT
										STAGED_ARGS[K385 + 1] = Sender
										STAGED_ARGS[K385 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K385 + 3] = C381
										STAGED_ARG_COUNT = K385 + 3
									end
								else
									local N382 = STAGED_COUNT + 1
									STAGED_COUNT = N382
									STAGED_FNS[N382] = UNHANDLED
									STAGED_ARITIES[N382] = 1
									local K383 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K383
									STAGED_ARGS[K383] = "Event047Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C389: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C389 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event048Up
								if Handler then
									local Record = EVENTS.Event048Up
									if Record then
										local N394 = STAGED_COUNT + 1
										STAGED_COUNT = N394
										STAGED_FNS[N394] = Record.HandleMessage
										STAGED_ARITIES[N394] = 5
										local K395 = STAGED_ARG_COUNT
										STAGED_ARGS[K395 + 1] = Record
										STAGED_ARGS[K395 + 2] = Handler
										STAGED_ARGS[K395 + 3] = Sender
										STAGED_ARGS[K395 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K395 + 5] = C389
										STAGED_ARG_COUNT = K395 + 5
									else
										local N392 = STAGED_COUNT + 1
										STAGED_COUNT = N392
										STAGED_FNS[N392] = Handler
										STAGED_ARITIES[N392] = 3
										local K393 = STAGED_ARG_COUNT
										STAGED_ARGS[K393 + 1] = Sender
										STAGED_ARGS[K393 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K393 + 3] = C389
										STAGED_ARG_COUNT = K393 + 3
									end
								else
									local N390 = STAGED_COUNT + 1
									STAGED_COUNT = N390
									STAGED_FNS[N390] = UNHANDLED
									STAGED_ARITIES[N390] = 1
									local K391 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K391
									STAGED_ARGS[K391] = "Event048Up"
								end
								Cursor += 55
							end
						else
							if Tag == 51 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C397: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C397 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event049Up
								if Handler then
									local Record = EVENTS.Event049Up
									if Record then
										local N402 = STAGED_COUNT + 1
										STAGED_COUNT = N402
										STAGED_FNS[N402] = Record.HandleMessage
										STAGED_ARITIES[N402] = 5
										local K403 = STAGED_ARG_COUNT
										STAGED_ARGS[K403 + 1] = Record
										STAGED_ARGS[K403 + 2] = Handler
										STAGED_ARGS[K403 + 3] = Sender
										STAGED_ARGS[K403 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K403 + 5] = C397
										STAGED_ARG_COUNT = K403 + 5
									else
										local N400 = STAGED_COUNT + 1
										STAGED_COUNT = N400
										STAGED_FNS[N400] = Handler
										STAGED_ARITIES[N400] = 3
										local K401 = STAGED_ARG_COUNT
										STAGED_ARGS[K401 + 1] = Sender
										STAGED_ARGS[K401 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K401 + 3] = C397
										STAGED_ARG_COUNT = K401 + 3
									end
								else
									local N398 = STAGED_COUNT + 1
									STAGED_COUNT = N398
									STAGED_FNS[N398] = UNHANDLED
									STAGED_ARITIES[N398] = 1
									local K399 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K399
									STAGED_ARGS[K399] = "Event049Up"
								end
								Cursor += 55
							elseif Tag == 52 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C405: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C405 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event050Up
								if Handler then
									local Record = EVENTS.Event050Up
									if Record then
										local N410 = STAGED_COUNT + 1
										STAGED_COUNT = N410
										STAGED_FNS[N410] = Record.HandleMessage
										STAGED_ARITIES[N410] = 5
										local K411 = STAGED_ARG_COUNT
										STAGED_ARGS[K411 + 1] = Record
										STAGED_ARGS[K411 + 2] = Handler
										STAGED_ARGS[K411 + 3] = Sender
										STAGED_ARGS[K411 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K411 + 5] = C405
										STAGED_ARG_COUNT = K411 + 5
									else
										local N408 = STAGED_COUNT + 1
										STAGED_COUNT = N408
										STAGED_FNS[N408] = Handler
										STAGED_ARITIES[N408] = 3
										local K409 = STAGED_ARG_COUNT
										STAGED_ARGS[K409 + 1] = Sender
										STAGED_ARGS[K409 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K409 + 3] = C405
										STAGED_ARG_COUNT = K409 + 3
									end
								else
									local N406 = STAGED_COUNT + 1
									STAGED_COUNT = N406
									STAGED_FNS[N406] = UNHANDLED
									STAGED_ARITIES[N406] = 1
									local K407 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K407
									STAGED_ARGS[K407] = "Event050Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C413: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C413 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event051Up
								if Handler then
									local Record = EVENTS.Event051Up
									if Record then
										local N418 = STAGED_COUNT + 1
										STAGED_COUNT = N418
										STAGED_FNS[N418] = Record.HandleMessage
										STAGED_ARITIES[N418] = 5
										local K419 = STAGED_ARG_COUNT
										STAGED_ARGS[K419 + 1] = Record
										STAGED_ARGS[K419 + 2] = Handler
										STAGED_ARGS[K419 + 3] = Sender
										STAGED_ARGS[K419 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K419 + 5] = C413
										STAGED_ARG_COUNT = K419 + 5
									else
										local N416 = STAGED_COUNT + 1
										STAGED_COUNT = N416
										STAGED_FNS[N416] = Handler
										STAGED_ARITIES[N416] = 3
										local K417 = STAGED_ARG_COUNT
										STAGED_ARGS[K417 + 1] = Sender
										STAGED_ARGS[K417 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K417 + 3] = C413
										STAGED_ARG_COUNT = K417 + 3
									end
								else
									local N414 = STAGED_COUNT + 1
									STAGED_COUNT = N414
									STAGED_FNS[N414] = UNHANDLED
									STAGED_ARITIES[N414] = 1
									local K415 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K415
									STAGED_ARGS[K415] = "Event051Up"
								end
								Cursor += 55
							end
						end
					end
				end
			end
		else
			if Tag <= 79 then
				if Tag <= 66 then
					if Tag <= 60 then
						if Tag <= 57 then
							if Tag == 54 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C421: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C421 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event052Up
								if Handler then
									local Record = EVENTS.Event052Up
									if Record then
										local N426 = STAGED_COUNT + 1
										STAGED_COUNT = N426
										STAGED_FNS[N426] = Record.HandleMessage
										STAGED_ARITIES[N426] = 5
										local K427 = STAGED_ARG_COUNT
										STAGED_ARGS[K427 + 1] = Record
										STAGED_ARGS[K427 + 2] = Handler
										STAGED_ARGS[K427 + 3] = Sender
										STAGED_ARGS[K427 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K427 + 5] = C421
										STAGED_ARG_COUNT = K427 + 5
									else
										local N424 = STAGED_COUNT + 1
										STAGED_COUNT = N424
										STAGED_FNS[N424] = Handler
										STAGED_ARITIES[N424] = 3
										local K425 = STAGED_ARG_COUNT
										STAGED_ARGS[K425 + 1] = Sender
										STAGED_ARGS[K425 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K425 + 3] = C421
										STAGED_ARG_COUNT = K425 + 3
									end
								else
									local N422 = STAGED_COUNT + 1
									STAGED_COUNT = N422
									STAGED_FNS[N422] = UNHANDLED
									STAGED_ARITIES[N422] = 1
									local K423 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K423
									STAGED_ARGS[K423] = "Event052Up"
								end
								Cursor += 55
							elseif Tag == 55 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C429: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C429 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event053Up
								if Handler then
									local Record = EVENTS.Event053Up
									if Record then
										local N434 = STAGED_COUNT + 1
										STAGED_COUNT = N434
										STAGED_FNS[N434] = Record.HandleMessage
										STAGED_ARITIES[N434] = 5
										local K435 = STAGED_ARG_COUNT
										STAGED_ARGS[K435 + 1] = Record
										STAGED_ARGS[K435 + 2] = Handler
										STAGED_ARGS[K435 + 3] = Sender
										STAGED_ARGS[K435 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K435 + 5] = C429
										STAGED_ARG_COUNT = K435 + 5
									else
										local N432 = STAGED_COUNT + 1
										STAGED_COUNT = N432
										STAGED_FNS[N432] = Handler
										STAGED_ARITIES[N432] = 3
										local K433 = STAGED_ARG_COUNT
										STAGED_ARGS[K433 + 1] = Sender
										STAGED_ARGS[K433 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K433 + 3] = C429
										STAGED_ARG_COUNT = K433 + 3
									end
								else
									local N430 = STAGED_COUNT + 1
									STAGED_COUNT = N430
									STAGED_FNS[N430] = UNHANDLED
									STAGED_ARITIES[N430] = 1
									local K431 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K431
									STAGED_ARGS[K431] = "Event053Up"
								end
								Cursor += 55
							elseif Tag == 56 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C437: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C437 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event054Up
								if Handler then
									local Record = EVENTS.Event054Up
									if Record then
										local N442 = STAGED_COUNT + 1
										STAGED_COUNT = N442
										STAGED_FNS[N442] = Record.HandleMessage
										STAGED_ARITIES[N442] = 5
										local K443 = STAGED_ARG_COUNT
										STAGED_ARGS[K443 + 1] = Record
										STAGED_ARGS[K443 + 2] = Handler
										STAGED_ARGS[K443 + 3] = Sender
										STAGED_ARGS[K443 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K443 + 5] = C437
										STAGED_ARG_COUNT = K443 + 5
									else
										local N440 = STAGED_COUNT + 1
										STAGED_COUNT = N440
										STAGED_FNS[N440] = Handler
										STAGED_ARITIES[N440] = 3
										local K441 = STAGED_ARG_COUNT
										STAGED_ARGS[K441 + 1] = Sender
										STAGED_ARGS[K441 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K441 + 3] = C437
										STAGED_ARG_COUNT = K441 + 3
									end
								else
									local N438 = STAGED_COUNT + 1
									STAGED_COUNT = N438
									STAGED_FNS[N438] = UNHANDLED
									STAGED_ARITIES[N438] = 1
									local K439 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K439
									STAGED_ARGS[K439] = "Event054Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C445: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C445 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event055Up
								if Handler then
									local Record = EVENTS.Event055Up
									if Record then
										local N450 = STAGED_COUNT + 1
										STAGED_COUNT = N450
										STAGED_FNS[N450] = Record.HandleMessage
										STAGED_ARITIES[N450] = 5
										local K451 = STAGED_ARG_COUNT
										STAGED_ARGS[K451 + 1] = Record
										STAGED_ARGS[K451 + 2] = Handler
										STAGED_ARGS[K451 + 3] = Sender
										STAGED_ARGS[K451 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K451 + 5] = C445
										STAGED_ARG_COUNT = K451 + 5
									else
										local N448 = STAGED_COUNT + 1
										STAGED_COUNT = N448
										STAGED_FNS[N448] = Handler
										STAGED_ARITIES[N448] = 3
										local K449 = STAGED_ARG_COUNT
										STAGED_ARGS[K449 + 1] = Sender
										STAGED_ARGS[K449 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K449 + 3] = C445
										STAGED_ARG_COUNT = K449 + 3
									end
								else
									local N446 = STAGED_COUNT + 1
									STAGED_COUNT = N446
									STAGED_FNS[N446] = UNHANDLED
									STAGED_ARITIES[N446] = 1
									local K447 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K447
									STAGED_ARGS[K447] = "Event055Up"
								end
								Cursor += 55
							end
						else
							if Tag == 58 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C453: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C453 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event056Up
								if Handler then
									local Record = EVENTS.Event056Up
									if Record then
										local N458 = STAGED_COUNT + 1
										STAGED_COUNT = N458
										STAGED_FNS[N458] = Record.HandleMessage
										STAGED_ARITIES[N458] = 5
										local K459 = STAGED_ARG_COUNT
										STAGED_ARGS[K459 + 1] = Record
										STAGED_ARGS[K459 + 2] = Handler
										STAGED_ARGS[K459 + 3] = Sender
										STAGED_ARGS[K459 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K459 + 5] = C453
										STAGED_ARG_COUNT = K459 + 5
									else
										local N456 = STAGED_COUNT + 1
										STAGED_COUNT = N456
										STAGED_FNS[N456] = Handler
										STAGED_ARITIES[N456] = 3
										local K457 = STAGED_ARG_COUNT
										STAGED_ARGS[K457 + 1] = Sender
										STAGED_ARGS[K457 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K457 + 3] = C453
										STAGED_ARG_COUNT = K457 + 3
									end
								else
									local N454 = STAGED_COUNT + 1
									STAGED_COUNT = N454
									STAGED_FNS[N454] = UNHANDLED
									STAGED_ARITIES[N454] = 1
									local K455 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K455
									STAGED_ARGS[K455] = "Event056Up"
								end
								Cursor += 55
							elseif Tag == 59 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C461: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C461 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event057Up
								if Handler then
									local Record = EVENTS.Event057Up
									if Record then
										local N466 = STAGED_COUNT + 1
										STAGED_COUNT = N466
										STAGED_FNS[N466] = Record.HandleMessage
										STAGED_ARITIES[N466] = 5
										local K467 = STAGED_ARG_COUNT
										STAGED_ARGS[K467 + 1] = Record
										STAGED_ARGS[K467 + 2] = Handler
										STAGED_ARGS[K467 + 3] = Sender
										STAGED_ARGS[K467 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K467 + 5] = C461
										STAGED_ARG_COUNT = K467 + 5
									else
										local N464 = STAGED_COUNT + 1
										STAGED_COUNT = N464
										STAGED_FNS[N464] = Handler
										STAGED_ARITIES[N464] = 3
										local K465 = STAGED_ARG_COUNT
										STAGED_ARGS[K465 + 1] = Sender
										STAGED_ARGS[K465 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K465 + 3] = C461
										STAGED_ARG_COUNT = K465 + 3
									end
								else
									local N462 = STAGED_COUNT + 1
									STAGED_COUNT = N462
									STAGED_FNS[N462] = UNHANDLED
									STAGED_ARITIES[N462] = 1
									local K463 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K463
									STAGED_ARGS[K463] = "Event057Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C469: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C469 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event058Up
								if Handler then
									local Record = EVENTS.Event058Up
									if Record then
										local N474 = STAGED_COUNT + 1
										STAGED_COUNT = N474
										STAGED_FNS[N474] = Record.HandleMessage
										STAGED_ARITIES[N474] = 5
										local K475 = STAGED_ARG_COUNT
										STAGED_ARGS[K475 + 1] = Record
										STAGED_ARGS[K475 + 2] = Handler
										STAGED_ARGS[K475 + 3] = Sender
										STAGED_ARGS[K475 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K475 + 5] = C469
										STAGED_ARG_COUNT = K475 + 5
									else
										local N472 = STAGED_COUNT + 1
										STAGED_COUNT = N472
										STAGED_FNS[N472] = Handler
										STAGED_ARITIES[N472] = 3
										local K473 = STAGED_ARG_COUNT
										STAGED_ARGS[K473 + 1] = Sender
										STAGED_ARGS[K473 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K473 + 3] = C469
										STAGED_ARG_COUNT = K473 + 3
									end
								else
									local N470 = STAGED_COUNT + 1
									STAGED_COUNT = N470
									STAGED_FNS[N470] = UNHANDLED
									STAGED_ARITIES[N470] = 1
									local K471 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K471
									STAGED_ARGS[K471] = "Event058Up"
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 63 then
							if Tag == 61 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C477: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C477 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event059Up
								if Handler then
									local Record = EVENTS.Event059Up
									if Record then
										local N482 = STAGED_COUNT + 1
										STAGED_COUNT = N482
										STAGED_FNS[N482] = Record.HandleMessage
										STAGED_ARITIES[N482] = 5
										local K483 = STAGED_ARG_COUNT
										STAGED_ARGS[K483 + 1] = Record
										STAGED_ARGS[K483 + 2] = Handler
										STAGED_ARGS[K483 + 3] = Sender
										STAGED_ARGS[K483 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K483 + 5] = C477
										STAGED_ARG_COUNT = K483 + 5
									else
										local N480 = STAGED_COUNT + 1
										STAGED_COUNT = N480
										STAGED_FNS[N480] = Handler
										STAGED_ARITIES[N480] = 3
										local K481 = STAGED_ARG_COUNT
										STAGED_ARGS[K481 + 1] = Sender
										STAGED_ARGS[K481 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K481 + 3] = C477
										STAGED_ARG_COUNT = K481 + 3
									end
								else
									local N478 = STAGED_COUNT + 1
									STAGED_COUNT = N478
									STAGED_FNS[N478] = UNHANDLED
									STAGED_ARITIES[N478] = 1
									local K479 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K479
									STAGED_ARGS[K479] = "Event059Up"
								end
								Cursor += 55
							elseif Tag == 62 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C485: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C485 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event060Up
								if Handler then
									local Record = EVENTS.Event060Up
									if Record then
										local N490 = STAGED_COUNT + 1
										STAGED_COUNT = N490
										STAGED_FNS[N490] = Record.HandleMessage
										STAGED_ARITIES[N490] = 5
										local K491 = STAGED_ARG_COUNT
										STAGED_ARGS[K491 + 1] = Record
										STAGED_ARGS[K491 + 2] = Handler
										STAGED_ARGS[K491 + 3] = Sender
										STAGED_ARGS[K491 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K491 + 5] = C485
										STAGED_ARG_COUNT = K491 + 5
									else
										local N488 = STAGED_COUNT + 1
										STAGED_COUNT = N488
										STAGED_FNS[N488] = Handler
										STAGED_ARITIES[N488] = 3
										local K489 = STAGED_ARG_COUNT
										STAGED_ARGS[K489 + 1] = Sender
										STAGED_ARGS[K489 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K489 + 3] = C485
										STAGED_ARG_COUNT = K489 + 3
									end
								else
									local N486 = STAGED_COUNT + 1
									STAGED_COUNT = N486
									STAGED_FNS[N486] = UNHANDLED
									STAGED_ARITIES[N486] = 1
									local K487 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K487
									STAGED_ARGS[K487] = "Event060Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C493: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C493 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event061Up
								if Handler then
									local Record = EVENTS.Event061Up
									if Record then
										local N498 = STAGED_COUNT + 1
										STAGED_COUNT = N498
										STAGED_FNS[N498] = Record.HandleMessage
										STAGED_ARITIES[N498] = 5
										local K499 = STAGED_ARG_COUNT
										STAGED_ARGS[K499 + 1] = Record
										STAGED_ARGS[K499 + 2] = Handler
										STAGED_ARGS[K499 + 3] = Sender
										STAGED_ARGS[K499 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K499 + 5] = C493
										STAGED_ARG_COUNT = K499 + 5
									else
										local N496 = STAGED_COUNT + 1
										STAGED_COUNT = N496
										STAGED_FNS[N496] = Handler
										STAGED_ARITIES[N496] = 3
										local K497 = STAGED_ARG_COUNT
										STAGED_ARGS[K497 + 1] = Sender
										STAGED_ARGS[K497 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K497 + 3] = C493
										STAGED_ARG_COUNT = K497 + 3
									end
								else
									local N494 = STAGED_COUNT + 1
									STAGED_COUNT = N494
									STAGED_FNS[N494] = UNHANDLED
									STAGED_ARITIES[N494] = 1
									local K495 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K495
									STAGED_ARGS[K495] = "Event061Up"
								end
								Cursor += 55
							end
						else
							if Tag == 64 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C501: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C501 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event062Up
								if Handler then
									local Record = EVENTS.Event062Up
									if Record then
										local N506 = STAGED_COUNT + 1
										STAGED_COUNT = N506
										STAGED_FNS[N506] = Record.HandleMessage
										STAGED_ARITIES[N506] = 5
										local K507 = STAGED_ARG_COUNT
										STAGED_ARGS[K507 + 1] = Record
										STAGED_ARGS[K507 + 2] = Handler
										STAGED_ARGS[K507 + 3] = Sender
										STAGED_ARGS[K507 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K507 + 5] = C501
										STAGED_ARG_COUNT = K507 + 5
									else
										local N504 = STAGED_COUNT + 1
										STAGED_COUNT = N504
										STAGED_FNS[N504] = Handler
										STAGED_ARITIES[N504] = 3
										local K505 = STAGED_ARG_COUNT
										STAGED_ARGS[K505 + 1] = Sender
										STAGED_ARGS[K505 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K505 + 3] = C501
										STAGED_ARG_COUNT = K505 + 3
									end
								else
									local N502 = STAGED_COUNT + 1
									STAGED_COUNT = N502
									STAGED_FNS[N502] = UNHANDLED
									STAGED_ARITIES[N502] = 1
									local K503 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K503
									STAGED_ARGS[K503] = "Event062Up"
								end
								Cursor += 55
							elseif Tag == 65 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C509: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C509 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event063Up
								if Handler then
									local Record = EVENTS.Event063Up
									if Record then
										local N514 = STAGED_COUNT + 1
										STAGED_COUNT = N514
										STAGED_FNS[N514] = Record.HandleMessage
										STAGED_ARITIES[N514] = 5
										local K515 = STAGED_ARG_COUNT
										STAGED_ARGS[K515 + 1] = Record
										STAGED_ARGS[K515 + 2] = Handler
										STAGED_ARGS[K515 + 3] = Sender
										STAGED_ARGS[K515 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K515 + 5] = C509
										STAGED_ARG_COUNT = K515 + 5
									else
										local N512 = STAGED_COUNT + 1
										STAGED_COUNT = N512
										STAGED_FNS[N512] = Handler
										STAGED_ARITIES[N512] = 3
										local K513 = STAGED_ARG_COUNT
										STAGED_ARGS[K513 + 1] = Sender
										STAGED_ARGS[K513 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K513 + 3] = C509
										STAGED_ARG_COUNT = K513 + 3
									end
								else
									local N510 = STAGED_COUNT + 1
									STAGED_COUNT = N510
									STAGED_FNS[N510] = UNHANDLED
									STAGED_ARITIES[N510] = 1
									local K511 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K511
									STAGED_ARGS[K511] = "Event063Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C517: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C517 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event064Up
								if Handler then
									local Record = EVENTS.Event064Up
									if Record then
										local N522 = STAGED_COUNT + 1
										STAGED_COUNT = N522
										STAGED_FNS[N522] = Record.HandleMessage
										STAGED_ARITIES[N522] = 5
										local K523 = STAGED_ARG_COUNT
										STAGED_ARGS[K523 + 1] = Record
										STAGED_ARGS[K523 + 2] = Handler
										STAGED_ARGS[K523 + 3] = Sender
										STAGED_ARGS[K523 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K523 + 5] = C517
										STAGED_ARG_COUNT = K523 + 5
									else
										local N520 = STAGED_COUNT + 1
										STAGED_COUNT = N520
										STAGED_FNS[N520] = Handler
										STAGED_ARITIES[N520] = 3
										local K521 = STAGED_ARG_COUNT
										STAGED_ARGS[K521 + 1] = Sender
										STAGED_ARGS[K521 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K521 + 3] = C517
										STAGED_ARG_COUNT = K521 + 3
									end
								else
									local N518 = STAGED_COUNT + 1
									STAGED_COUNT = N518
									STAGED_FNS[N518] = UNHANDLED
									STAGED_ARITIES[N518] = 1
									local K519 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K519
									STAGED_ARGS[K519] = "Event064Up"
								end
								Cursor += 55
							end
						end
					end
				else
					if Tag <= 73 then
						if Tag <= 70 then
							if Tag == 67 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C525: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C525 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event065Up
								if Handler then
									local Record = EVENTS.Event065Up
									if Record then
										local N530 = STAGED_COUNT + 1
										STAGED_COUNT = N530
										STAGED_FNS[N530] = Record.HandleMessage
										STAGED_ARITIES[N530] = 5
										local K531 = STAGED_ARG_COUNT
										STAGED_ARGS[K531 + 1] = Record
										STAGED_ARGS[K531 + 2] = Handler
										STAGED_ARGS[K531 + 3] = Sender
										STAGED_ARGS[K531 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K531 + 5] = C525
										STAGED_ARG_COUNT = K531 + 5
									else
										local N528 = STAGED_COUNT + 1
										STAGED_COUNT = N528
										STAGED_FNS[N528] = Handler
										STAGED_ARITIES[N528] = 3
										local K529 = STAGED_ARG_COUNT
										STAGED_ARGS[K529 + 1] = Sender
										STAGED_ARGS[K529 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K529 + 3] = C525
										STAGED_ARG_COUNT = K529 + 3
									end
								else
									local N526 = STAGED_COUNT + 1
									STAGED_COUNT = N526
									STAGED_FNS[N526] = UNHANDLED
									STAGED_ARITIES[N526] = 1
									local K527 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K527
									STAGED_ARGS[K527] = "Event065Up"
								end
								Cursor += 55
							elseif Tag == 68 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C533: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C533 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event066Up
								if Handler then
									local Record = EVENTS.Event066Up
									if Record then
										local N538 = STAGED_COUNT + 1
										STAGED_COUNT = N538
										STAGED_FNS[N538] = Record.HandleMessage
										STAGED_ARITIES[N538] = 5
										local K539 = STAGED_ARG_COUNT
										STAGED_ARGS[K539 + 1] = Record
										STAGED_ARGS[K539 + 2] = Handler
										STAGED_ARGS[K539 + 3] = Sender
										STAGED_ARGS[K539 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K539 + 5] = C533
										STAGED_ARG_COUNT = K539 + 5
									else
										local N536 = STAGED_COUNT + 1
										STAGED_COUNT = N536
										STAGED_FNS[N536] = Handler
										STAGED_ARITIES[N536] = 3
										local K537 = STAGED_ARG_COUNT
										STAGED_ARGS[K537 + 1] = Sender
										STAGED_ARGS[K537 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K537 + 3] = C533
										STAGED_ARG_COUNT = K537 + 3
									end
								else
									local N534 = STAGED_COUNT + 1
									STAGED_COUNT = N534
									STAGED_FNS[N534] = UNHANDLED
									STAGED_ARITIES[N534] = 1
									local K535 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K535
									STAGED_ARGS[K535] = "Event066Up"
								end
								Cursor += 55
							elseif Tag == 69 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C541: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C541 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event067Up
								if Handler then
									local Record = EVENTS.Event067Up
									if Record then
										local N546 = STAGED_COUNT + 1
										STAGED_COUNT = N546
										STAGED_FNS[N546] = Record.HandleMessage
										STAGED_ARITIES[N546] = 5
										local K547 = STAGED_ARG_COUNT
										STAGED_ARGS[K547 + 1] = Record
										STAGED_ARGS[K547 + 2] = Handler
										STAGED_ARGS[K547 + 3] = Sender
										STAGED_ARGS[K547 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K547 + 5] = C541
										STAGED_ARG_COUNT = K547 + 5
									else
										local N544 = STAGED_COUNT + 1
										STAGED_COUNT = N544
										STAGED_FNS[N544] = Handler
										STAGED_ARITIES[N544] = 3
										local K545 = STAGED_ARG_COUNT
										STAGED_ARGS[K545 + 1] = Sender
										STAGED_ARGS[K545 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K545 + 3] = C541
										STAGED_ARG_COUNT = K545 + 3
									end
								else
									local N542 = STAGED_COUNT + 1
									STAGED_COUNT = N542
									STAGED_FNS[N542] = UNHANDLED
									STAGED_ARITIES[N542] = 1
									local K543 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K543
									STAGED_ARGS[K543] = "Event067Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C549: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C549 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event068Up
								if Handler then
									local Record = EVENTS.Event068Up
									if Record then
										local N554 = STAGED_COUNT + 1
										STAGED_COUNT = N554
										STAGED_FNS[N554] = Record.HandleMessage
										STAGED_ARITIES[N554] = 5
										local K555 = STAGED_ARG_COUNT
										STAGED_ARGS[K555 + 1] = Record
										STAGED_ARGS[K555 + 2] = Handler
										STAGED_ARGS[K555 + 3] = Sender
										STAGED_ARGS[K555 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K555 + 5] = C549
										STAGED_ARG_COUNT = K555 + 5
									else
										local N552 = STAGED_COUNT + 1
										STAGED_COUNT = N552
										STAGED_FNS[N552] = Handler
										STAGED_ARITIES[N552] = 3
										local K553 = STAGED_ARG_COUNT
										STAGED_ARGS[K553 + 1] = Sender
										STAGED_ARGS[K553 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K553 + 3] = C549
										STAGED_ARG_COUNT = K553 + 3
									end
								else
									local N550 = STAGED_COUNT + 1
									STAGED_COUNT = N550
									STAGED_FNS[N550] = UNHANDLED
									STAGED_ARITIES[N550] = 1
									local K551 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K551
									STAGED_ARGS[K551] = "Event068Up"
								end
								Cursor += 55
							end
						else
							if Tag == 71 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C557: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C557 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event069Up
								if Handler then
									local Record = EVENTS.Event069Up
									if Record then
										local N562 = STAGED_COUNT + 1
										STAGED_COUNT = N562
										STAGED_FNS[N562] = Record.HandleMessage
										STAGED_ARITIES[N562] = 5
										local K563 = STAGED_ARG_COUNT
										STAGED_ARGS[K563 + 1] = Record
										STAGED_ARGS[K563 + 2] = Handler
										STAGED_ARGS[K563 + 3] = Sender
										STAGED_ARGS[K563 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K563 + 5] = C557
										STAGED_ARG_COUNT = K563 + 5
									else
										local N560 = STAGED_COUNT + 1
										STAGED_COUNT = N560
										STAGED_FNS[N560] = Handler
										STAGED_ARITIES[N560] = 3
										local K561 = STAGED_ARG_COUNT
										STAGED_ARGS[K561 + 1] = Sender
										STAGED_ARGS[K561 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K561 + 3] = C557
										STAGED_ARG_COUNT = K561 + 3
									end
								else
									local N558 = STAGED_COUNT + 1
									STAGED_COUNT = N558
									STAGED_FNS[N558] = UNHANDLED
									STAGED_ARITIES[N558] = 1
									local K559 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K559
									STAGED_ARGS[K559] = "Event069Up"
								end
								Cursor += 55
							elseif Tag == 72 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C565: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C565 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event070Up
								if Handler then
									local Record = EVENTS.Event070Up
									if Record then
										local N570 = STAGED_COUNT + 1
										STAGED_COUNT = N570
										STAGED_FNS[N570] = Record.HandleMessage
										STAGED_ARITIES[N570] = 5
										local K571 = STAGED_ARG_COUNT
										STAGED_ARGS[K571 + 1] = Record
										STAGED_ARGS[K571 + 2] = Handler
										STAGED_ARGS[K571 + 3] = Sender
										STAGED_ARGS[K571 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K571 + 5] = C565
										STAGED_ARG_COUNT = K571 + 5
									else
										local N568 = STAGED_COUNT + 1
										STAGED_COUNT = N568
										STAGED_FNS[N568] = Handler
										STAGED_ARITIES[N568] = 3
										local K569 = STAGED_ARG_COUNT
										STAGED_ARGS[K569 + 1] = Sender
										STAGED_ARGS[K569 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K569 + 3] = C565
										STAGED_ARG_COUNT = K569 + 3
									end
								else
									local N566 = STAGED_COUNT + 1
									STAGED_COUNT = N566
									STAGED_FNS[N566] = UNHANDLED
									STAGED_ARITIES[N566] = 1
									local K567 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K567
									STAGED_ARGS[K567] = "Event070Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C573: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C573 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event071Up
								if Handler then
									local Record = EVENTS.Event071Up
									if Record then
										local N578 = STAGED_COUNT + 1
										STAGED_COUNT = N578
										STAGED_FNS[N578] = Record.HandleMessage
										STAGED_ARITIES[N578] = 5
										local K579 = STAGED_ARG_COUNT
										STAGED_ARGS[K579 + 1] = Record
										STAGED_ARGS[K579 + 2] = Handler
										STAGED_ARGS[K579 + 3] = Sender
										STAGED_ARGS[K579 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K579 + 5] = C573
										STAGED_ARG_COUNT = K579 + 5
									else
										local N576 = STAGED_COUNT + 1
										STAGED_COUNT = N576
										STAGED_FNS[N576] = Handler
										STAGED_ARITIES[N576] = 3
										local K577 = STAGED_ARG_COUNT
										STAGED_ARGS[K577 + 1] = Sender
										STAGED_ARGS[K577 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K577 + 3] = C573
										STAGED_ARG_COUNT = K577 + 3
									end
								else
									local N574 = STAGED_COUNT + 1
									STAGED_COUNT = N574
									STAGED_FNS[N574] = UNHANDLED
									STAGED_ARITIES[N574] = 1
									local K575 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K575
									STAGED_ARGS[K575] = "Event071Up"
								end
								Cursor += 55
							end
						end
					else
						if Tag <= 76 then
							if Tag == 74 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C581: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C581 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event072Up
								if Handler then
									local Record = EVENTS.Event072Up
									if Record then
										local N586 = STAGED_COUNT + 1
										STAGED_COUNT = N586
										STAGED_FNS[N586] = Record.HandleMessage
										STAGED_ARITIES[N586] = 5
										local K587 = STAGED_ARG_COUNT
										STAGED_ARGS[K587 + 1] = Record
										STAGED_ARGS[K587 + 2] = Handler
										STAGED_ARGS[K587 + 3] = Sender
										STAGED_ARGS[K587 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K587 + 5] = C581
										STAGED_ARG_COUNT = K587 + 5
									else
										local N584 = STAGED_COUNT + 1
										STAGED_COUNT = N584
										STAGED_FNS[N584] = Handler
										STAGED_ARITIES[N584] = 3
										local K585 = STAGED_ARG_COUNT
										STAGED_ARGS[K585 + 1] = Sender
										STAGED_ARGS[K585 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K585 + 3] = C581
										STAGED_ARG_COUNT = K585 + 3
									end
								else
									local N582 = STAGED_COUNT + 1
									STAGED_COUNT = N582
									STAGED_FNS[N582] = UNHANDLED
									STAGED_ARITIES[N582] = 1
									local K583 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K583
									STAGED_ARGS[K583] = "Event072Up"
								end
								Cursor += 55
							elseif Tag == 75 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C589: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C589 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event073Up
								if Handler then
									local Record = EVENTS.Event073Up
									if Record then
										local N594 = STAGED_COUNT + 1
										STAGED_COUNT = N594
										STAGED_FNS[N594] = Record.HandleMessage
										STAGED_ARITIES[N594] = 5
										local K595 = STAGED_ARG_COUNT
										STAGED_ARGS[K595 + 1] = Record
										STAGED_ARGS[K595 + 2] = Handler
										STAGED_ARGS[K595 + 3] = Sender
										STAGED_ARGS[K595 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K595 + 5] = C589
										STAGED_ARG_COUNT = K595 + 5
									else
										local N592 = STAGED_COUNT + 1
										STAGED_COUNT = N592
										STAGED_FNS[N592] = Handler
										STAGED_ARITIES[N592] = 3
										local K593 = STAGED_ARG_COUNT
										STAGED_ARGS[K593 + 1] = Sender
										STAGED_ARGS[K593 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K593 + 3] = C589
										STAGED_ARG_COUNT = K593 + 3
									end
								else
									local N590 = STAGED_COUNT + 1
									STAGED_COUNT = N590
									STAGED_FNS[N590] = UNHANDLED
									STAGED_ARITIES[N590] = 1
									local K591 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K591
									STAGED_ARGS[K591] = "Event073Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C597: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C597 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event074Up
								if Handler then
									local Record = EVENTS.Event074Up
									if Record then
										local N602 = STAGED_COUNT + 1
										STAGED_COUNT = N602
										STAGED_FNS[N602] = Record.HandleMessage
										STAGED_ARITIES[N602] = 5
										local K603 = STAGED_ARG_COUNT
										STAGED_ARGS[K603 + 1] = Record
										STAGED_ARGS[K603 + 2] = Handler
										STAGED_ARGS[K603 + 3] = Sender
										STAGED_ARGS[K603 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K603 + 5] = C597
										STAGED_ARG_COUNT = K603 + 5
									else
										local N600 = STAGED_COUNT + 1
										STAGED_COUNT = N600
										STAGED_FNS[N600] = Handler
										STAGED_ARITIES[N600] = 3
										local K601 = STAGED_ARG_COUNT
										STAGED_ARGS[K601 + 1] = Sender
										STAGED_ARGS[K601 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K601 + 3] = C597
										STAGED_ARG_COUNT = K601 + 3
									end
								else
									local N598 = STAGED_COUNT + 1
									STAGED_COUNT = N598
									STAGED_FNS[N598] = UNHANDLED
									STAGED_ARITIES[N598] = 1
									local K599 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K599
									STAGED_ARGS[K599] = "Event074Up"
								end
								Cursor += 55
							end
						else
							if Tag == 77 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C605: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C605 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event075Up
								if Handler then
									local Record = EVENTS.Event075Up
									if Record then
										local N610 = STAGED_COUNT + 1
										STAGED_COUNT = N610
										STAGED_FNS[N610] = Record.HandleMessage
										STAGED_ARITIES[N610] = 5
										local K611 = STAGED_ARG_COUNT
										STAGED_ARGS[K611 + 1] = Record
										STAGED_ARGS[K611 + 2] = Handler
										STAGED_ARGS[K611 + 3] = Sender
										STAGED_ARGS[K611 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K611 + 5] = C605
										STAGED_ARG_COUNT = K611 + 5
									else
										local N608 = STAGED_COUNT + 1
										STAGED_COUNT = N608
										STAGED_FNS[N608] = Handler
										STAGED_ARITIES[N608] = 3
										local K609 = STAGED_ARG_COUNT
										STAGED_ARGS[K609 + 1] = Sender
										STAGED_ARGS[K609 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K609 + 3] = C605
										STAGED_ARG_COUNT = K609 + 3
									end
								else
									local N606 = STAGED_COUNT + 1
									STAGED_COUNT = N606
									STAGED_FNS[N606] = UNHANDLED
									STAGED_ARITIES[N606] = 1
									local K607 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K607
									STAGED_ARGS[K607] = "Event075Up"
								end
								Cursor += 55
							elseif Tag == 78 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C613: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C613 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event076Up
								if Handler then
									local Record = EVENTS.Event076Up
									if Record then
										local N618 = STAGED_COUNT + 1
										STAGED_COUNT = N618
										STAGED_FNS[N618] = Record.HandleMessage
										STAGED_ARITIES[N618] = 5
										local K619 = STAGED_ARG_COUNT
										STAGED_ARGS[K619 + 1] = Record
										STAGED_ARGS[K619 + 2] = Handler
										STAGED_ARGS[K619 + 3] = Sender
										STAGED_ARGS[K619 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K619 + 5] = C613
										STAGED_ARG_COUNT = K619 + 5
									else
										local N616 = STAGED_COUNT + 1
										STAGED_COUNT = N616
										STAGED_FNS[N616] = Handler
										STAGED_ARITIES[N616] = 3
										local K617 = STAGED_ARG_COUNT
										STAGED_ARGS[K617 + 1] = Sender
										STAGED_ARGS[K617 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K617 + 3] = C613
										STAGED_ARG_COUNT = K617 + 3
									end
								else
									local N614 = STAGED_COUNT + 1
									STAGED_COUNT = N614
									STAGED_FNS[N614] = UNHANDLED
									STAGED_ARITIES[N614] = 1
									local K615 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K615
									STAGED_ARGS[K615] = "Event076Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C621: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C621 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event077Up
								if Handler then
									local Record = EVENTS.Event077Up
									if Record then
										local N626 = STAGED_COUNT + 1
										STAGED_COUNT = N626
										STAGED_FNS[N626] = Record.HandleMessage
										STAGED_ARITIES[N626] = 5
										local K627 = STAGED_ARG_COUNT
										STAGED_ARGS[K627 + 1] = Record
										STAGED_ARGS[K627 + 2] = Handler
										STAGED_ARGS[K627 + 3] = Sender
										STAGED_ARGS[K627 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K627 + 5] = C621
										STAGED_ARG_COUNT = K627 + 5
									else
										local N624 = STAGED_COUNT + 1
										STAGED_COUNT = N624
										STAGED_FNS[N624] = Handler
										STAGED_ARITIES[N624] = 3
										local K625 = STAGED_ARG_COUNT
										STAGED_ARGS[K625 + 1] = Sender
										STAGED_ARGS[K625 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K625 + 3] = C621
										STAGED_ARG_COUNT = K625 + 3
									end
								else
									local N622 = STAGED_COUNT + 1
									STAGED_COUNT = N622
									STAGED_FNS[N622] = UNHANDLED
									STAGED_ARITIES[N622] = 1
									local K623 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K623
									STAGED_ARGS[K623] = "Event077Up"
								end
								Cursor += 55
							end
						end
					end
				end
			else
				if Tag <= 92 then
					if Tag <= 86 then
						if Tag <= 83 then
							if Tag == 80 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C629: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C629 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event078Up
								if Handler then
									local Record = EVENTS.Event078Up
									if Record then
										local N634 = STAGED_COUNT + 1
										STAGED_COUNT = N634
										STAGED_FNS[N634] = Record.HandleMessage
										STAGED_ARITIES[N634] = 5
										local K635 = STAGED_ARG_COUNT
										STAGED_ARGS[K635 + 1] = Record
										STAGED_ARGS[K635 + 2] = Handler
										STAGED_ARGS[K635 + 3] = Sender
										STAGED_ARGS[K635 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K635 + 5] = C629
										STAGED_ARG_COUNT = K635 + 5
									else
										local N632 = STAGED_COUNT + 1
										STAGED_COUNT = N632
										STAGED_FNS[N632] = Handler
										STAGED_ARITIES[N632] = 3
										local K633 = STAGED_ARG_COUNT
										STAGED_ARGS[K633 + 1] = Sender
										STAGED_ARGS[K633 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K633 + 3] = C629
										STAGED_ARG_COUNT = K633 + 3
									end
								else
									local N630 = STAGED_COUNT + 1
									STAGED_COUNT = N630
									STAGED_FNS[N630] = UNHANDLED
									STAGED_ARITIES[N630] = 1
									local K631 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K631
									STAGED_ARGS[K631] = "Event078Up"
								end
								Cursor += 55
							elseif Tag == 81 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C637: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C637 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event079Up
								if Handler then
									local Record = EVENTS.Event079Up
									if Record then
										local N642 = STAGED_COUNT + 1
										STAGED_COUNT = N642
										STAGED_FNS[N642] = Record.HandleMessage
										STAGED_ARITIES[N642] = 5
										local K643 = STAGED_ARG_COUNT
										STAGED_ARGS[K643 + 1] = Record
										STAGED_ARGS[K643 + 2] = Handler
										STAGED_ARGS[K643 + 3] = Sender
										STAGED_ARGS[K643 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K643 + 5] = C637
										STAGED_ARG_COUNT = K643 + 5
									else
										local N640 = STAGED_COUNT + 1
										STAGED_COUNT = N640
										STAGED_FNS[N640] = Handler
										STAGED_ARITIES[N640] = 3
										local K641 = STAGED_ARG_COUNT
										STAGED_ARGS[K641 + 1] = Sender
										STAGED_ARGS[K641 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K641 + 3] = C637
										STAGED_ARG_COUNT = K641 + 3
									end
								else
									local N638 = STAGED_COUNT + 1
									STAGED_COUNT = N638
									STAGED_FNS[N638] = UNHANDLED
									STAGED_ARITIES[N638] = 1
									local K639 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K639
									STAGED_ARGS[K639] = "Event079Up"
								end
								Cursor += 55
							elseif Tag == 82 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C645: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C645 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event080Up
								if Handler then
									local Record = EVENTS.Event080Up
									if Record then
										local N650 = STAGED_COUNT + 1
										STAGED_COUNT = N650
										STAGED_FNS[N650] = Record.HandleMessage
										STAGED_ARITIES[N650] = 5
										local K651 = STAGED_ARG_COUNT
										STAGED_ARGS[K651 + 1] = Record
										STAGED_ARGS[K651 + 2] = Handler
										STAGED_ARGS[K651 + 3] = Sender
										STAGED_ARGS[K651 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K651 + 5] = C645
										STAGED_ARG_COUNT = K651 + 5
									else
										local N648 = STAGED_COUNT + 1
										STAGED_COUNT = N648
										STAGED_FNS[N648] = Handler
										STAGED_ARITIES[N648] = 3
										local K649 = STAGED_ARG_COUNT
										STAGED_ARGS[K649 + 1] = Sender
										STAGED_ARGS[K649 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K649 + 3] = C645
										STAGED_ARG_COUNT = K649 + 3
									end
								else
									local N646 = STAGED_COUNT + 1
									STAGED_COUNT = N646
									STAGED_FNS[N646] = UNHANDLED
									STAGED_ARITIES[N646] = 1
									local K647 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K647
									STAGED_ARGS[K647] = "Event080Up"
								end
								Cursor += 55
							else
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C653: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C653 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event081Up
								if Handler then
									local Record = EVENTS.Event081Up
									if Record then
										local N658 = STAGED_COUNT + 1
										STAGED_COUNT = N658
										STAGED_FNS[N658] = Record.HandleMessage
										STAGED_ARITIES[N658] = 5
										local K659 = STAGED_ARG_COUNT
										STAGED_ARGS[K659 + 1] = Record
										STAGED_ARGS[K659 + 2] = Handler
										STAGED_ARGS[K659 + 3] = Sender
										STAGED_ARGS[K659 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K659 + 5] = C653
										STAGED_ARG_COUNT = K659 + 5
									else
										local N656 = STAGED_COUNT + 1
										STAGED_COUNT = N656
										STAGED_FNS[N656] = Handler
										STAGED_ARITIES[N656] = 3
										local K657 = STAGED_ARG_COUNT
										STAGED_ARGS[K657 + 1] = Sender
										STAGED_ARGS[K657 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K657 + 3] = C653
										STAGED_ARG_COUNT = K657 + 3
									end
								else
									local N654 = STAGED_COUNT + 1
									STAGED_COUNT = N654
									STAGED_FNS[N654] = UNHANDLED
									STAGED_ARITIES[N654] = 1
									local K655 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K655
									STAGED_ARGS[K655] = "Event081Up"
								end
								Cursor += 55
							end
						else
							if Tag == 84 then
								if Cursor + 55 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O23 = Shift + 23
								local C661: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O23), bit32.lshift(A1, 32 - O23)))
								if C661 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event082Up
								if Handler then
									local Record = EVENTS.Event082Up
									if Record then
										local N666 = STAGED_COUNT + 1
										STAGED_COUNT = N666
										STAGED_FNS[N666] = Record.HandleMessage
										STAGED_ARITIES[N666] = 5
										local K667 = STAGED_ARG_COUNT
										STAGED_ARGS[K667 + 1] = Record
										STAGED_ARGS[K667 + 2] = Handler
										STAGED_ARGS[K667 + 3] = Sender
										STAGED_ARGS[K667 + 4] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K667 + 5] = C661
										STAGED_ARG_COUNT = K667 + 5
									else
										local N664 = STAGED_COUNT + 1
										STAGED_COUNT = N664
										STAGED_FNS[N664] = Handler
										STAGED_ARITIES[N664] = 3
										local K665 = STAGED_ARG_COUNT
										STAGED_ARGS[K665 + 1] = Sender
										STAGED_ARGS[K665 + 2] = bit32.extract(W0, 7, 16)
										STAGED_ARGS[K665 + 3] = C661
										STAGED_ARG_COUNT = K665 + 3
									end
								else
									local N662 = STAGED_COUNT + 1
									STAGED_COUNT = N662
									STAGED_FNS[N662] = UNHANDLED
									STAGED_ARITIES[N662] = 1
									local K663 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K663
									STAGED_ARGS[K663] = "Event082Up"
								end
								Cursor += 55
							elseif Tag == 85 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C669: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C669 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event083Up
								if Handler then
									local Record = EVENTS.Event083Up
									if Record then
										local N674 = STAGED_COUNT + 1
										STAGED_COUNT = N674
										STAGED_FNS[N674] = Record.HandleMessage
										STAGED_ARITIES[N674] = 5
										local K675 = STAGED_ARG_COUNT
										STAGED_ARGS[K675 + 1] = Record
										STAGED_ARGS[K675 + 2] = Handler
										STAGED_ARGS[K675 + 3] = Sender
										STAGED_ARGS[K675 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K675 + 5] = C669
										STAGED_ARG_COUNT = K675 + 5
									else
										local N672 = STAGED_COUNT + 1
										STAGED_COUNT = N672
										STAGED_FNS[N672] = Handler
										STAGED_ARITIES[N672] = 3
										local K673 = STAGED_ARG_COUNT
										STAGED_ARGS[K673 + 1] = Sender
										STAGED_ARGS[K673 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K673 + 3] = C669
										STAGED_ARG_COUNT = K673 + 3
									end
								else
									local N670 = STAGED_COUNT + 1
									STAGED_COUNT = N670
									STAGED_FNS[N670] = UNHANDLED
									STAGED_ARITIES[N670] = 1
									local K671 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K671
									STAGED_ARGS[K671] = "Event083Up"
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C677: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C677 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event084Up
								if Handler then
									local Record = EVENTS.Event084Up
									if Record then
										local N682 = STAGED_COUNT + 1
										STAGED_COUNT = N682
										STAGED_FNS[N682] = Record.HandleMessage
										STAGED_ARITIES[N682] = 5
										local K683 = STAGED_ARG_COUNT
										STAGED_ARGS[K683 + 1] = Record
										STAGED_ARGS[K683 + 2] = Handler
										STAGED_ARGS[K683 + 3] = Sender
										STAGED_ARGS[K683 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K683 + 5] = C677
										STAGED_ARG_COUNT = K683 + 5
									else
										local N680 = STAGED_COUNT + 1
										STAGED_COUNT = N680
										STAGED_FNS[N680] = Handler
										STAGED_ARITIES[N680] = 3
										local K681 = STAGED_ARG_COUNT
										STAGED_ARGS[K681 + 1] = Sender
										STAGED_ARGS[K681 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K681 + 3] = C677
										STAGED_ARG_COUNT = K681 + 3
									end
								else
									local N678 = STAGED_COUNT + 1
									STAGED_COUNT = N678
									STAGED_FNS[N678] = UNHANDLED
									STAGED_ARITIES[N678] = 1
									local K679 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K679
									STAGED_ARGS[K679] = "Event084Up"
								end
								Cursor += 54
							end
						end
					else
						if Tag <= 89 then
							if Tag == 87 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C685: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C685 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event085Up
								if Handler then
									local Record = EVENTS.Event085Up
									if Record then
										local N690 = STAGED_COUNT + 1
										STAGED_COUNT = N690
										STAGED_FNS[N690] = Record.HandleMessage
										STAGED_ARITIES[N690] = 5
										local K691 = STAGED_ARG_COUNT
										STAGED_ARGS[K691 + 1] = Record
										STAGED_ARGS[K691 + 2] = Handler
										STAGED_ARGS[K691 + 3] = Sender
										STAGED_ARGS[K691 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K691 + 5] = C685
										STAGED_ARG_COUNT = K691 + 5
									else
										local N688 = STAGED_COUNT + 1
										STAGED_COUNT = N688
										STAGED_FNS[N688] = Handler
										STAGED_ARITIES[N688] = 3
										local K689 = STAGED_ARG_COUNT
										STAGED_ARGS[K689 + 1] = Sender
										STAGED_ARGS[K689 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K689 + 3] = C685
										STAGED_ARG_COUNT = K689 + 3
									end
								else
									local N686 = STAGED_COUNT + 1
									STAGED_COUNT = N686
									STAGED_FNS[N686] = UNHANDLED
									STAGED_ARITIES[N686] = 1
									local K687 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K687
									STAGED_ARGS[K687] = "Event085Up"
								end
								Cursor += 54
							elseif Tag == 88 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C693: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C693 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event086Up
								if Handler then
									local Record = EVENTS.Event086Up
									if Record then
										local N698 = STAGED_COUNT + 1
										STAGED_COUNT = N698
										STAGED_FNS[N698] = Record.HandleMessage
										STAGED_ARITIES[N698] = 5
										local K699 = STAGED_ARG_COUNT
										STAGED_ARGS[K699 + 1] = Record
										STAGED_ARGS[K699 + 2] = Handler
										STAGED_ARGS[K699 + 3] = Sender
										STAGED_ARGS[K699 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K699 + 5] = C693
										STAGED_ARG_COUNT = K699 + 5
									else
										local N696 = STAGED_COUNT + 1
										STAGED_COUNT = N696
										STAGED_FNS[N696] = Handler
										STAGED_ARITIES[N696] = 3
										local K697 = STAGED_ARG_COUNT
										STAGED_ARGS[K697 + 1] = Sender
										STAGED_ARGS[K697 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K697 + 3] = C693
										STAGED_ARG_COUNT = K697 + 3
									end
								else
									local N694 = STAGED_COUNT + 1
									STAGED_COUNT = N694
									STAGED_FNS[N694] = UNHANDLED
									STAGED_ARITIES[N694] = 1
									local K695 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K695
									STAGED_ARGS[K695] = "Event086Up"
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C701: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C701 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event087Up
								if Handler then
									local Record = EVENTS.Event087Up
									if Record then
										local N706 = STAGED_COUNT + 1
										STAGED_COUNT = N706
										STAGED_FNS[N706] = Record.HandleMessage
										STAGED_ARITIES[N706] = 5
										local K707 = STAGED_ARG_COUNT
										STAGED_ARGS[K707 + 1] = Record
										STAGED_ARGS[K707 + 2] = Handler
										STAGED_ARGS[K707 + 3] = Sender
										STAGED_ARGS[K707 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K707 + 5] = C701
										STAGED_ARG_COUNT = K707 + 5
									else
										local N704 = STAGED_COUNT + 1
										STAGED_COUNT = N704
										STAGED_FNS[N704] = Handler
										STAGED_ARITIES[N704] = 3
										local K705 = STAGED_ARG_COUNT
										STAGED_ARGS[K705 + 1] = Sender
										STAGED_ARGS[K705 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K705 + 3] = C701
										STAGED_ARG_COUNT = K705 + 3
									end
								else
									local N702 = STAGED_COUNT + 1
									STAGED_COUNT = N702
									STAGED_FNS[N702] = UNHANDLED
									STAGED_ARITIES[N702] = 1
									local K703 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K703
									STAGED_ARGS[K703] = "Event087Up"
								end
								Cursor += 54
							end
						else
							if Tag == 90 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C709: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C709 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event088Up
								if Handler then
									local Record = EVENTS.Event088Up
									if Record then
										local N714 = STAGED_COUNT + 1
										STAGED_COUNT = N714
										STAGED_FNS[N714] = Record.HandleMessage
										STAGED_ARITIES[N714] = 5
										local K715 = STAGED_ARG_COUNT
										STAGED_ARGS[K715 + 1] = Record
										STAGED_ARGS[K715 + 2] = Handler
										STAGED_ARGS[K715 + 3] = Sender
										STAGED_ARGS[K715 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K715 + 5] = C709
										STAGED_ARG_COUNT = K715 + 5
									else
										local N712 = STAGED_COUNT + 1
										STAGED_COUNT = N712
										STAGED_FNS[N712] = Handler
										STAGED_ARITIES[N712] = 3
										local K713 = STAGED_ARG_COUNT
										STAGED_ARGS[K713 + 1] = Sender
										STAGED_ARGS[K713 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K713 + 3] = C709
										STAGED_ARG_COUNT = K713 + 3
									end
								else
									local N710 = STAGED_COUNT + 1
									STAGED_COUNT = N710
									STAGED_FNS[N710] = UNHANDLED
									STAGED_ARITIES[N710] = 1
									local K711 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K711
									STAGED_ARGS[K711] = "Event088Up"
								end
								Cursor += 54
							elseif Tag == 91 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C717: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C717 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event089Up
								if Handler then
									local Record = EVENTS.Event089Up
									if Record then
										local N722 = STAGED_COUNT + 1
										STAGED_COUNT = N722
										STAGED_FNS[N722] = Record.HandleMessage
										STAGED_ARITIES[N722] = 5
										local K723 = STAGED_ARG_COUNT
										STAGED_ARGS[K723 + 1] = Record
										STAGED_ARGS[K723 + 2] = Handler
										STAGED_ARGS[K723 + 3] = Sender
										STAGED_ARGS[K723 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K723 + 5] = C717
										STAGED_ARG_COUNT = K723 + 5
									else
										local N720 = STAGED_COUNT + 1
										STAGED_COUNT = N720
										STAGED_FNS[N720] = Handler
										STAGED_ARITIES[N720] = 3
										local K721 = STAGED_ARG_COUNT
										STAGED_ARGS[K721 + 1] = Sender
										STAGED_ARGS[K721 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K721 + 3] = C717
										STAGED_ARG_COUNT = K721 + 3
									end
								else
									local N718 = STAGED_COUNT + 1
									STAGED_COUNT = N718
									STAGED_FNS[N718] = UNHANDLED
									STAGED_ARITIES[N718] = 1
									local K719 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K719
									STAGED_ARGS[K719] = "Event089Up"
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C725: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C725 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event090Up
								if Handler then
									local Record = EVENTS.Event090Up
									if Record then
										local N730 = STAGED_COUNT + 1
										STAGED_COUNT = N730
										STAGED_FNS[N730] = Record.HandleMessage
										STAGED_ARITIES[N730] = 5
										local K731 = STAGED_ARG_COUNT
										STAGED_ARGS[K731 + 1] = Record
										STAGED_ARGS[K731 + 2] = Handler
										STAGED_ARGS[K731 + 3] = Sender
										STAGED_ARGS[K731 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K731 + 5] = C725
										STAGED_ARG_COUNT = K731 + 5
									else
										local N728 = STAGED_COUNT + 1
										STAGED_COUNT = N728
										STAGED_FNS[N728] = Handler
										STAGED_ARITIES[N728] = 3
										local K729 = STAGED_ARG_COUNT
										STAGED_ARGS[K729 + 1] = Sender
										STAGED_ARGS[K729 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K729 + 3] = C725
										STAGED_ARG_COUNT = K729 + 3
									end
								else
									local N726 = STAGED_COUNT + 1
									STAGED_COUNT = N726
									STAGED_FNS[N726] = UNHANDLED
									STAGED_ARITIES[N726] = 1
									local K727 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K727
									STAGED_ARGS[K727] = "Event090Up"
								end
								Cursor += 54
							end
						end
					end
				else
					if Tag <= 99 then
						if Tag <= 96 then
							if Tag == 93 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C733: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C733 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event091Up
								if Handler then
									local Record = EVENTS.Event091Up
									if Record then
										local N738 = STAGED_COUNT + 1
										STAGED_COUNT = N738
										STAGED_FNS[N738] = Record.HandleMessage
										STAGED_ARITIES[N738] = 5
										local K739 = STAGED_ARG_COUNT
										STAGED_ARGS[K739 + 1] = Record
										STAGED_ARGS[K739 + 2] = Handler
										STAGED_ARGS[K739 + 3] = Sender
										STAGED_ARGS[K739 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K739 + 5] = C733
										STAGED_ARG_COUNT = K739 + 5
									else
										local N736 = STAGED_COUNT + 1
										STAGED_COUNT = N736
										STAGED_FNS[N736] = Handler
										STAGED_ARITIES[N736] = 3
										local K737 = STAGED_ARG_COUNT
										STAGED_ARGS[K737 + 1] = Sender
										STAGED_ARGS[K737 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K737 + 3] = C733
										STAGED_ARG_COUNT = K737 + 3
									end
								else
									local N734 = STAGED_COUNT + 1
									STAGED_COUNT = N734
									STAGED_FNS[N734] = UNHANDLED
									STAGED_ARITIES[N734] = 1
									local K735 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K735
									STAGED_ARGS[K735] = "Event091Up"
								end
								Cursor += 54
							elseif Tag == 94 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C741: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C741 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event092Up
								if Handler then
									local Record = EVENTS.Event092Up
									if Record then
										local N746 = STAGED_COUNT + 1
										STAGED_COUNT = N746
										STAGED_FNS[N746] = Record.HandleMessage
										STAGED_ARITIES[N746] = 5
										local K747 = STAGED_ARG_COUNT
										STAGED_ARGS[K747 + 1] = Record
										STAGED_ARGS[K747 + 2] = Handler
										STAGED_ARGS[K747 + 3] = Sender
										STAGED_ARGS[K747 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K747 + 5] = C741
										STAGED_ARG_COUNT = K747 + 5
									else
										local N744 = STAGED_COUNT + 1
										STAGED_COUNT = N744
										STAGED_FNS[N744] = Handler
										STAGED_ARITIES[N744] = 3
										local K745 = STAGED_ARG_COUNT
										STAGED_ARGS[K745 + 1] = Sender
										STAGED_ARGS[K745 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K745 + 3] = C741
										STAGED_ARG_COUNT = K745 + 3
									end
								else
									local N742 = STAGED_COUNT + 1
									STAGED_COUNT = N742
									STAGED_FNS[N742] = UNHANDLED
									STAGED_ARITIES[N742] = 1
									local K743 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K743
									STAGED_ARGS[K743] = "Event092Up"
								end
								Cursor += 54
							elseif Tag == 95 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C749: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C749 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event093Up
								if Handler then
									local Record = EVENTS.Event093Up
									if Record then
										local N754 = STAGED_COUNT + 1
										STAGED_COUNT = N754
										STAGED_FNS[N754] = Record.HandleMessage
										STAGED_ARITIES[N754] = 5
										local K755 = STAGED_ARG_COUNT
										STAGED_ARGS[K755 + 1] = Record
										STAGED_ARGS[K755 + 2] = Handler
										STAGED_ARGS[K755 + 3] = Sender
										STAGED_ARGS[K755 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K755 + 5] = C749
										STAGED_ARG_COUNT = K755 + 5
									else
										local N752 = STAGED_COUNT + 1
										STAGED_COUNT = N752
										STAGED_FNS[N752] = Handler
										STAGED_ARITIES[N752] = 3
										local K753 = STAGED_ARG_COUNT
										STAGED_ARGS[K753 + 1] = Sender
										STAGED_ARGS[K753 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K753 + 3] = C749
										STAGED_ARG_COUNT = K753 + 3
									end
								else
									local N750 = STAGED_COUNT + 1
									STAGED_COUNT = N750
									STAGED_FNS[N750] = UNHANDLED
									STAGED_ARITIES[N750] = 1
									local K751 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K751
									STAGED_ARGS[K751] = "Event093Up"
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C757: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C757 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event094Up
								if Handler then
									local Record = EVENTS.Event094Up
									if Record then
										local N762 = STAGED_COUNT + 1
										STAGED_COUNT = N762
										STAGED_FNS[N762] = Record.HandleMessage
										STAGED_ARITIES[N762] = 5
										local K763 = STAGED_ARG_COUNT
										STAGED_ARGS[K763 + 1] = Record
										STAGED_ARGS[K763 + 2] = Handler
										STAGED_ARGS[K763 + 3] = Sender
										STAGED_ARGS[K763 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K763 + 5] = C757
										STAGED_ARG_COUNT = K763 + 5
									else
										local N760 = STAGED_COUNT + 1
										STAGED_COUNT = N760
										STAGED_FNS[N760] = Handler
										STAGED_ARITIES[N760] = 3
										local K761 = STAGED_ARG_COUNT
										STAGED_ARGS[K761 + 1] = Sender
										STAGED_ARGS[K761 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K761 + 3] = C757
										STAGED_ARG_COUNT = K761 + 3
									end
								else
									local N758 = STAGED_COUNT + 1
									STAGED_COUNT = N758
									STAGED_FNS[N758] = UNHANDLED
									STAGED_ARITIES[N758] = 1
									local K759 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K759
									STAGED_ARGS[K759] = "Event094Up"
								end
								Cursor += 54
							end
						else
							if Tag == 97 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C765: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C765 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event095Up
								if Handler then
									local Record = EVENTS.Event095Up
									if Record then
										local N770 = STAGED_COUNT + 1
										STAGED_COUNT = N770
										STAGED_FNS[N770] = Record.HandleMessage
										STAGED_ARITIES[N770] = 5
										local K771 = STAGED_ARG_COUNT
										STAGED_ARGS[K771 + 1] = Record
										STAGED_ARGS[K771 + 2] = Handler
										STAGED_ARGS[K771 + 3] = Sender
										STAGED_ARGS[K771 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K771 + 5] = C765
										STAGED_ARG_COUNT = K771 + 5
									else
										local N768 = STAGED_COUNT + 1
										STAGED_COUNT = N768
										STAGED_FNS[N768] = Handler
										STAGED_ARITIES[N768] = 3
										local K769 = STAGED_ARG_COUNT
										STAGED_ARGS[K769 + 1] = Sender
										STAGED_ARGS[K769 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K769 + 3] = C765
										STAGED_ARG_COUNT = K769 + 3
									end
								else
									local N766 = STAGED_COUNT + 1
									STAGED_COUNT = N766
									STAGED_FNS[N766] = UNHANDLED
									STAGED_ARITIES[N766] = 1
									local K767 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K767
									STAGED_ARGS[K767] = "Event095Up"
								end
								Cursor += 54
							elseif Tag == 98 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C773: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C773 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event096Up
								if Handler then
									local Record = EVENTS.Event096Up
									if Record then
										local N778 = STAGED_COUNT + 1
										STAGED_COUNT = N778
										STAGED_FNS[N778] = Record.HandleMessage
										STAGED_ARITIES[N778] = 5
										local K779 = STAGED_ARG_COUNT
										STAGED_ARGS[K779 + 1] = Record
										STAGED_ARGS[K779 + 2] = Handler
										STAGED_ARGS[K779 + 3] = Sender
										STAGED_ARGS[K779 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K779 + 5] = C773
										STAGED_ARG_COUNT = K779 + 5
									else
										local N776 = STAGED_COUNT + 1
										STAGED_COUNT = N776
										STAGED_FNS[N776] = Handler
										STAGED_ARITIES[N776] = 3
										local K777 = STAGED_ARG_COUNT
										STAGED_ARGS[K777 + 1] = Sender
										STAGED_ARGS[K777 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K777 + 3] = C773
										STAGED_ARG_COUNT = K777 + 3
									end
								else
									local N774 = STAGED_COUNT + 1
									STAGED_COUNT = N774
									STAGED_FNS[N774] = UNHANDLED
									STAGED_ARITIES[N774] = 1
									local K775 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K775
									STAGED_ARGS[K775] = "Event096Up"
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C781: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C781 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event097Up
								if Handler then
									local Record = EVENTS.Event097Up
									if Record then
										local N786 = STAGED_COUNT + 1
										STAGED_COUNT = N786
										STAGED_FNS[N786] = Record.HandleMessage
										STAGED_ARITIES[N786] = 5
										local K787 = STAGED_ARG_COUNT
										STAGED_ARGS[K787 + 1] = Record
										STAGED_ARGS[K787 + 2] = Handler
										STAGED_ARGS[K787 + 3] = Sender
										STAGED_ARGS[K787 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K787 + 5] = C781
										STAGED_ARG_COUNT = K787 + 5
									else
										local N784 = STAGED_COUNT + 1
										STAGED_COUNT = N784
										STAGED_FNS[N784] = Handler
										STAGED_ARITIES[N784] = 3
										local K785 = STAGED_ARG_COUNT
										STAGED_ARGS[K785 + 1] = Sender
										STAGED_ARGS[K785 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K785 + 3] = C781
										STAGED_ARG_COUNT = K785 + 3
									end
								else
									local N782 = STAGED_COUNT + 1
									STAGED_COUNT = N782
									STAGED_FNS[N782] = UNHANDLED
									STAGED_ARITIES[N782] = 1
									local K783 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K783
									STAGED_ARGS[K783] = "Event097Up"
								end
								Cursor += 54
							end
						end
					else
						if Tag <= 102 then
							if Tag == 100 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C789: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C789 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event098Up
								if Handler then
									local Record = EVENTS.Event098Up
									if Record then
										local N794 = STAGED_COUNT + 1
										STAGED_COUNT = N794
										STAGED_FNS[N794] = Record.HandleMessage
										STAGED_ARITIES[N794] = 5
										local K795 = STAGED_ARG_COUNT
										STAGED_ARGS[K795 + 1] = Record
										STAGED_ARGS[K795 + 2] = Handler
										STAGED_ARGS[K795 + 3] = Sender
										STAGED_ARGS[K795 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K795 + 5] = C789
										STAGED_ARG_COUNT = K795 + 5
									else
										local N792 = STAGED_COUNT + 1
										STAGED_COUNT = N792
										STAGED_FNS[N792] = Handler
										STAGED_ARITIES[N792] = 3
										local K793 = STAGED_ARG_COUNT
										STAGED_ARGS[K793 + 1] = Sender
										STAGED_ARGS[K793 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K793 + 3] = C789
										STAGED_ARG_COUNT = K793 + 3
									end
								else
									local N790 = STAGED_COUNT + 1
									STAGED_COUNT = N790
									STAGED_FNS[N790] = UNHANDLED
									STAGED_ARITIES[N790] = 1
									local K791 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K791
									STAGED_ARGS[K791] = "Event098Up"
								end
								Cursor += 54
							elseif Tag == 101 then
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C797: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C797 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event099Up
								if Handler then
									local Record = EVENTS.Event099Up
									if Record then
										local N802 = STAGED_COUNT + 1
										STAGED_COUNT = N802
										STAGED_FNS[N802] = Record.HandleMessage
										STAGED_ARITIES[N802] = 5
										local K803 = STAGED_ARG_COUNT
										STAGED_ARGS[K803 + 1] = Record
										STAGED_ARGS[K803 + 2] = Handler
										STAGED_ARGS[K803 + 3] = Sender
										STAGED_ARGS[K803 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K803 + 5] = C797
										STAGED_ARG_COUNT = K803 + 5
									else
										local N800 = STAGED_COUNT + 1
										STAGED_COUNT = N800
										STAGED_FNS[N800] = Handler
										STAGED_ARITIES[N800] = 3
										local K801 = STAGED_ARG_COUNT
										STAGED_ARGS[K801 + 1] = Sender
										STAGED_ARGS[K801 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K801 + 3] = C797
										STAGED_ARG_COUNT = K801 + 3
									end
								else
									local N798 = STAGED_COUNT + 1
									STAGED_COUNT = N798
									STAGED_FNS[N798] = UNHANDLED
									STAGED_ARITIES[N798] = 1
									local K799 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K799
									STAGED_ARGS[K799] = "Event099Up"
								end
								Cursor += 54
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local C805: number = BitsToFloat32(bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22)))
								if C805 * 0 ~= 0 then
									Valid = false
									break
								end
								local Handler = SERVER_HANDLERS.Event100Up
								if Handler then
									local Record = EVENTS.Event100Up
									if Record then
										local N810 = STAGED_COUNT + 1
										STAGED_COUNT = N810
										STAGED_FNS[N810] = Record.HandleMessage
										STAGED_ARITIES[N810] = 5
										local K811 = STAGED_ARG_COUNT
										STAGED_ARGS[K811 + 1] = Record
										STAGED_ARGS[K811 + 2] = Handler
										STAGED_ARGS[K811 + 3] = Sender
										STAGED_ARGS[K811 + 4] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K811 + 5] = C805
										STAGED_ARG_COUNT = K811 + 5
									else
										local N808 = STAGED_COUNT + 1
										STAGED_COUNT = N808
										STAGED_FNS[N808] = Handler
										STAGED_ARITIES[N808] = 3
										local K809 = STAGED_ARG_COUNT
										STAGED_ARGS[K809 + 1] = Sender
										STAGED_ARGS[K809 + 2] = bit32.extract(W0, 6, 16)
										STAGED_ARGS[K809 + 3] = C805
										STAGED_ARG_COUNT = K809 + 3
									end
								else
									local N806 = STAGED_COUNT + 1
									STAGED_COUNT = N806
									STAGED_FNS[N806] = UNHANDLED
									STAGED_ARITIES[N806] = 1
									local K807 = STAGED_ARG_COUNT + 1
									STAGED_ARG_COUNT = K807
									STAGED_ARGS[K807] = "Event100Up"
								end
								Cursor += 54
							end
						else
							if Tag == 103 then
								Cursor, ByteCursor = ReadUpload(Source, Cursor, ByteCursor, Sender)
								if Cursor < 0 then
									Valid = false
									break
								end
							elseif Tag == 104 then
								Cursor, ByteCursor, InstanceCursor = ReadHit(Source, Cursor, ByteCursor, W0, Instances, InstanceCursor, Sender)
								if Cursor < 0 then
									Valid = false
									break
								end
							else
								if Cursor + 54 > ByteCursor * 8 then
									Valid = false
									break
								end
								local A1 = buffer.readu32(Source, Byte + 4)
								local O22 = Shift + 22
								local Record = EVENTS.Echo
								local N813 = STAGED_COUNT + 1
								STAGED_COUNT = N813
								STAGED_FNS[N813] = Record.HandleInvoke
								STAGED_ARITIES[N813] = 5
								local K814 = STAGED_ARG_COUNT
								STAGED_ARGS[K814 + 1] = Record
								STAGED_ARGS[K814 + 2] = SERVER_HANDLERS.Echo
								STAGED_ARGS[K814 + 3] = Sender
								STAGED_ARGS[K814 + 4] = bit32.extract(W0, 6, 16)
								STAGED_ARGS[K814 + 5] = bit32.bor(bit32.rshift(A0, O22), bit32.lshift(A1, 32 - O22))
								STAGED_ARG_COUNT = K814 + 5
								Cursor += 54
							end
						end
					end
				end
			end
		end
	end
	if Valid then
		local E815 = (Cursor + 7) // 8
		if E815 ~= ByteCursor or Cursor < ByteCursor * 8 and bit32.rshift(buffer.readu8(Source, E815 - 1), bit32.band(Cursor, 7)) ~= 0 then
			Valid = false
		end
	end
	if Length <= KEPT_SCRATCH_FRAME then
		READ_SCRATCH = Source
		READ_SCRATCH_LEN = ScratchLen
	end
	if Valid then
		if STAGED_COUNT > 0 then
			ReplayApi()
		end
		return true
	else
		if STAGED_COUNT > 0 then
			DropStaged()
		end
		return false
	end
end

local function ReadUnreliableOnServer(Frame: buffer): boolean
	return buffer.len(Frame) == 0
end

export type Api = {
	Entities: { Fire: (Recipient: Player, List: { Entity }) -> (), FireAll: (List: { Entity }) -> (), FireExcept: (Except: Player, List: { Entity }) -> (), FireList: (Recipients: { Player }, List: { Entity }) -> () },
	Bools: { Fire: (Recipient: Player, List: { boolean }) -> (), FireAll: (List: { boolean }) -> (), FireExcept: (Except: Player, List: { boolean }) -> (), FireList: (Recipients: { Player }, List: { boolean }) -> () },
	MixedDown: { Fire: (Recipient: Player, Value: Mixed) -> (), FireAll: (Value: Mixed) -> (), FireExcept: (Except: Player, Value: Mixed) -> (), FireList: (Recipients: { Player }, Value: Mixed) -> () },
	Event001Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event002Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event003Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event004Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event005Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event006Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event007Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event008Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event009Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event010Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event011Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event012Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event013Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event014Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event015Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event016Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event017Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event018Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event019Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event020Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event021Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event022Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event023Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event024Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event025Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event026Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event027Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event028Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event029Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event030Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event031Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event032Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event033Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event034Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event035Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event036Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event037Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event038Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event039Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event040Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event041Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event042Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event043Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event044Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event045Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event046Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event047Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event048Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event049Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event050Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event051Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event052Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event053Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event054Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event055Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event056Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event057Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event058Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event059Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event060Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event061Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event062Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event063Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event064Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event065Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event066Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event067Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event068Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event069Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event070Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event071Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event072Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event073Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event074Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event075Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event076Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event077Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event078Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event079Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event080Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event081Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event082Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event083Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event084Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event085Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event086Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event087Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event088Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event089Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event090Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event091Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event092Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event093Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event094Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event095Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event096Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event097Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event098Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event099Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Event100Down: { Fire: (Recipient: Player, A: number, B: number) -> (), FireAll: (A: number, B: number) -> (), FireExcept: (Except: Player, A: number, B: number) -> (), FireList: (Recipients: { Player }, A: number, B: number) -> () },
	Inventory: { Fire: (Recipient: Player, Value: InventoryState) -> (), FireAll: (Value: InventoryState) -> (), FireExcept: (Except: Player, Value: InventoryState) -> (), FireList: (Recipients: { Player }, Value: InventoryState) -> () },
	Targets: { Fire: (Recipient: Player, List: { { target: Instance, hp: number, pos: Vector3 } }) -> (), FireAll: (List: { { target: Instance, hp: number, pos: Vector3 } }) -> (), FireExcept: (Except: Player, List: { { target: Instance, hp: number, pos: Vector3 } }) -> (), FireList: (Recipients: { Player }, List: { { target: Instance, hp: number, pos: Vector3 } }) -> () },
	Records: { Fire: (Recipient: Player, List: { KeyedRecord }) -> (), FireAll: (List: { KeyedRecord }) -> (), FireExcept: (Except: Player, List: { KeyedRecord }) -> (), FireList: (Recipients: { Player }, List: { KeyedRecord }) -> () },
	Snapshot: { Fire: (Recipient: Player, List: { KeyedRecord }) -> (), FireAll: (List: { KeyedRecord }) -> (), FireExcept: (Except: Player, List: { KeyedRecord }) -> (), FireList: (Recipients: { Player }, List: { KeyedRecord }) -> () },
	Crowd: { Fire: (Recipient: Player, Id: number, Seq: number, Pos: Vector3, Yaw: number) -> (), FireAll: (Id: number, Seq: number, Pos: Vector3, Yaw: number) -> (), FireExcept: (Except: Player, Id: number, Seq: number, Pos: Vector3, Yaw: number) -> (), FireList: (Recipients: { Player }, Id: number, Seq: number, Pos: Vector3, Yaw: number) -> (), FireBatch: (Recipient: Player, Count: number, Id: { number }, Seq: { number }, Pos: { Vector3 }, Yaw: { number }) -> (), FireAllBatch: (Count: number, Id: { number }, Seq: { number }, Pos: { Vector3 }, Yaw: { number }) -> (), FireExceptBatch: (Except: Player, Count: number, Id: { number }, Seq: { number }, Pos: { Vector3 }, Yaw: { number }) -> (), FireListBatch: (Recipients: { Player }, Count: number, Id: { number }, Seq: { number }, Pos: { Vector3 }, Yaw: { number }) -> () },
	MixedUp: { On: (Handler: (Sender: Player, Value: Mixed) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"MixedUp">) -> ()) -> () -> () },
	Small: { On: (Handler: (Sender: Player, Code: number, Value: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Small">) -> ()) -> () -> () },
	Event001Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event001Up">) -> ()) -> () -> () },
	Event002Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event002Up">) -> ()) -> () -> () },
	Event003Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event003Up">) -> ()) -> () -> () },
	Event004Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event004Up">) -> ()) -> () -> () },
	Event005Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event005Up">) -> ()) -> () -> () },
	Event006Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event006Up">) -> ()) -> () -> () },
	Event007Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event007Up">) -> ()) -> () -> () },
	Event008Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event008Up">) -> ()) -> () -> () },
	Event009Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event009Up">) -> ()) -> () -> () },
	Event010Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event010Up">) -> ()) -> () -> () },
	Event011Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event011Up">) -> ()) -> () -> () },
	Event012Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event012Up">) -> ()) -> () -> () },
	Event013Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event013Up">) -> ()) -> () -> () },
	Event014Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event014Up">) -> ()) -> () -> () },
	Event015Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event015Up">) -> ()) -> () -> () },
	Event016Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event016Up">) -> ()) -> () -> () },
	Event017Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event017Up">) -> ()) -> () -> () },
	Event018Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event018Up">) -> ()) -> () -> () },
	Event019Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event019Up">) -> ()) -> () -> () },
	Event020Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event020Up">) -> ()) -> () -> () },
	Event021Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event021Up">) -> ()) -> () -> () },
	Event022Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event022Up">) -> ()) -> () -> () },
	Event023Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event023Up">) -> ()) -> () -> () },
	Event024Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event024Up">) -> ()) -> () -> () },
	Event025Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event025Up">) -> ()) -> () -> () },
	Event026Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event026Up">) -> ()) -> () -> () },
	Event027Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event027Up">) -> ()) -> () -> () },
	Event028Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event028Up">) -> ()) -> () -> () },
	Event029Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event029Up">) -> ()) -> () -> () },
	Event030Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event030Up">) -> ()) -> () -> () },
	Event031Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event031Up">) -> ()) -> () -> () },
	Event032Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event032Up">) -> ()) -> () -> () },
	Event033Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event033Up">) -> ()) -> () -> () },
	Event034Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event034Up">) -> ()) -> () -> () },
	Event035Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event035Up">) -> ()) -> () -> () },
	Event036Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event036Up">) -> ()) -> () -> () },
	Event037Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event037Up">) -> ()) -> () -> () },
	Event038Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event038Up">) -> ()) -> () -> () },
	Event039Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event039Up">) -> ()) -> () -> () },
	Event040Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event040Up">) -> ()) -> () -> () },
	Event041Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event041Up">) -> ()) -> () -> () },
	Event042Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event042Up">) -> ()) -> () -> () },
	Event043Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event043Up">) -> ()) -> () -> () },
	Event044Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event044Up">) -> ()) -> () -> () },
	Event045Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event045Up">) -> ()) -> () -> () },
	Event046Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event046Up">) -> ()) -> () -> () },
	Event047Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event047Up">) -> ()) -> () -> () },
	Event048Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event048Up">) -> ()) -> () -> () },
	Event049Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event049Up">) -> ()) -> () -> () },
	Event050Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event050Up">) -> ()) -> () -> () },
	Event051Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event051Up">) -> ()) -> () -> () },
	Event052Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event052Up">) -> ()) -> () -> () },
	Event053Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event053Up">) -> ()) -> () -> () },
	Event054Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event054Up">) -> ()) -> () -> () },
	Event055Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event055Up">) -> ()) -> () -> () },
	Event056Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event056Up">) -> ()) -> () -> () },
	Event057Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event057Up">) -> ()) -> () -> () },
	Event058Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event058Up">) -> ()) -> () -> () },
	Event059Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event059Up">) -> ()) -> () -> () },
	Event060Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event060Up">) -> ()) -> () -> () },
	Event061Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event061Up">) -> ()) -> () -> () },
	Event062Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event062Up">) -> ()) -> () -> () },
	Event063Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event063Up">) -> ()) -> () -> () },
	Event064Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event064Up">) -> ()) -> () -> () },
	Event065Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event065Up">) -> ()) -> () -> () },
	Event066Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event066Up">) -> ()) -> () -> () },
	Event067Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event067Up">) -> ()) -> () -> () },
	Event068Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event068Up">) -> ()) -> () -> () },
	Event069Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event069Up">) -> ()) -> () -> () },
	Event070Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event070Up">) -> ()) -> () -> () },
	Event071Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event071Up">) -> ()) -> () -> () },
	Event072Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event072Up">) -> ()) -> () -> () },
	Event073Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event073Up">) -> ()) -> () -> () },
	Event074Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event074Up">) -> ()) -> () -> () },
	Event075Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event075Up">) -> ()) -> () -> () },
	Event076Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event076Up">) -> ()) -> () -> () },
	Event077Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event077Up">) -> ()) -> () -> () },
	Event078Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event078Up">) -> ()) -> () -> () },
	Event079Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event079Up">) -> ()) -> () -> () },
	Event080Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event080Up">) -> ()) -> () -> () },
	Event081Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event081Up">) -> ()) -> () -> () },
	Event082Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event082Up">) -> ()) -> () -> () },
	Event083Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event083Up">) -> ()) -> () -> () },
	Event084Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event084Up">) -> ()) -> () -> () },
	Event085Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event085Up">) -> ()) -> () -> () },
	Event086Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event086Up">) -> ()) -> () -> () },
	Event087Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event087Up">) -> ()) -> () -> () },
	Event088Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event088Up">) -> ()) -> () -> () },
	Event089Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event089Up">) -> ()) -> () -> () },
	Event090Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event090Up">) -> ()) -> () -> () },
	Event091Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event091Up">) -> ()) -> () -> () },
	Event092Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event092Up">) -> ()) -> () -> () },
	Event093Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event093Up">) -> ()) -> () -> () },
	Event094Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event094Up">) -> ()) -> () -> () },
	Event095Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event095Up">) -> ()) -> () -> () },
	Event096Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event096Up">) -> ()) -> () -> () },
	Event097Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event097Up">) -> ()) -> () -> () },
	Event098Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event098Up">) -> ()) -> () -> () },
	Event099Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event099Up">) -> ()) -> () -> () },
	Event100Up: { On: (Handler: (Sender: Player, A: number, B: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Event100Up">) -> ()) -> () -> () },
	Upload: { On: (Handler: (Sender: Player, Value: UploadState) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Upload">) -> ()) -> () -> () },
	Hit: { On: (Handler: (Sender: Player, Target: Instance?, Position: Vector3, Normal: Vector3, Weapon: number) -> ()) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Hit">) -> ()) -> () -> () },
	Echo: { On: (Handler: (Sender: Player, N: number) -> (number)) -> () -> (), AddMiddleware: (Middleware: (Call: Call<"Echo">) -> ()) -> () -> () },
	AddMiddleware: (Middleware: (Call: Calls) -> ()) -> () -> (),
}

local API: Api = {} :: any
API.Entities = (function()
	@native
	local function WriteEntities(Stream: Stream, List: { Entity }): ()
		local C2 = #List
		if C2 > 128 then
			error("Courier: Entities.List has more items than its schema maximum of 128", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 15 > Limit then
			return Overflow(Stream, WriteEntities, List)
		end
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (50 + C2 * 128) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
		end
		Cursor += 15
		if Cursor + C2 * 172 > Limit then
			return Overflow(Stream, WriteEntities, List)
		end
		for I3 = 1, C2 do
			local X4 = List[I3]
			local R17 = X4.alive
			local R18 = X4.crouching
			local R19 = X4.sprinting
			local R20 = X4.grounded
			local R21 = X4.rot
			local V13: number = if R17 then 0x100 else 0
			local V14: number = if R18 then 0x200 else 0
			local V15: number = if R19 then 0x400 else 0
			local V16: number = if R20 then 0x800 else 0
			local V5: number = bit32.band(X4.id, 0xFFFF)
			buffer.writevectorf32x3(FLOAT_BITS, 0, X4.pos)
			local V6: number = buffer.readu32(FLOAT_BITS, 0)
			local V7: number = buffer.readu32(FLOAT_BITS, 4)
			local V8: number = buffer.readu32(FLOAT_BITS, 8)
			local V9: number = math.floor(math.min(math.max(0, R21.X * 10000 + 31416.5), 62832))
			local V10: number = math.floor(math.min(math.max(0, R21.Y * 10000 + 31416.5), 62832))
			local V11: number = math.floor(math.min(math.max(0, R21.Z * 10000 + 31416.5), 62832))
			local V12: number = bit32.band(X4.hp, 0xFF)
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = V6 * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
				local M1 = V7 * P
				buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
				M0 = V8 * P
				buffer.writeu32(Stream, Byte + 8, M0 + math.floor(M1 * 2.3283064365386963e-10))
				M1 = (V9 + V10 * 65536) * P
				buffer.writeu32(Stream, Byte + 12, M1 + math.floor(M0 * 2.3283064365386963e-10))
				M0 = (V5 * 65536 + V11) * P
				buffer.writeu32(Stream, Byte + 16, M0 + math.floor(M1 * 2.3283064365386963e-10))
				M1 = (V12 + V13 + V14 + V15 + V16) * P
				buffer.writeu32(Stream, Byte + 20, M1 + math.floor(M0 * 2.3283064365386963e-10))
			end
			Cursor += 172
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(Recipient: Player, List: { Entity })
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEntities(Streams[1], List)
		end,
		FireAll = @native function(List: { Entity })
			if #STREAM_LIST < 2 then
				for Index = 1, #STREAM_LIST do
					local Streams = STREAM_LIST[Index]
					WriteEntities(Streams[1], List)
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteEntities(Scratch, List)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				AppendTo(Streams[1], Scratch)
			end
		end,
		FireExcept = @native function(Except: Player, List: { Entity })
			if #PLAYER_LIST < 3 then
				for Index = 1, #PLAYER_LIST do
					if PLAYER_LIST[Index] ~= Except then
						local Streams = STREAM_LIST[Index]
						WriteEntities(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteEntities(Scratch, List)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, List: { Entity })
			if #Recipients < 2 or #STREAM_LIST < 1 then
				for Index = 1, #Recipients do
					local Streams = PLAYER_STREAMS[Recipients[Index]]
					if Streams then
						WriteEntities(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteEntities(Scratch, List)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
	}
end)()
API.Bools = (function()
	@native
	local function WriteBools(Stream: Stream, List: { boolean }): ()
		local C2 = #List
		if C2 > 1024 then
			error("Courier: Bools.List has more items than its schema maximum of 1024", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 18 > Limit then
			return Overflow(Stream, WriteBools, List)
		end
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (114 + C2 * 128) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
		end
		Cursor += 18
		local Mark = Cursor - (HEADER_BITS - 1)
		Cursor = bit32.band(Cursor + 7, 0xFFFFFFF8)
		if Cursor + C2 > Limit then
			return Overflow(Stream, WriteBools, List)
		end
		do
			local B5 = Cursor // 8 - 1
			for P6 = 1, C2 // 8 do
				local E11 = P6 * 8
				local F12 = List[E11 - 7]
				local F13 = List[E11 - 6]
				local F14 = List[E11 - 5]
				local F15 = List[E11 - 4]
				local F16 = List[E11 - 3]
				local F17 = List[E11 - 2]
				local F18 = List[E11 - 1]
				local F19 = List[E11]
				local V7: number = 0
				if F12 then
					V7 += 0x1
				end
				if F13 then
					V7 += 0x2
				end
				if F14 then
					V7 += 0x4
				end
				if F15 then
					V7 += 0x8
				end
				if F16 then
					V7 += 0x10
				end
				if F17 then
					V7 += 0x20
				end
				if F18 then
					V7 += 0x40
				end
				if F19 then
					V7 += 0x80
				end
				buffer.writeu8(Stream, B5 + P6, V7)
			end
			local Q9 = 0
			local G10 = 1
			for I8 = C2 // 8 * 8 + 1, C2 do
				Q9 += if List[I8] then G10 else 0
				G10 += G10
			end
			buffer.writeu8(Stream, B5 + C2 // 8 + 1, Q9)
		end
		Cursor += C2
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		if buffer.readu32(Stream, HEADER_MARK) == 0 then
			buffer.writeu32(Stream, HEADER_MARK, Mark)
		end
	end
	return {
		Fire = function(Recipient: Player, List: { boolean })
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteBools(Streams[1], List)
		end,
		FireAll = @native function(List: { boolean })
			if #STREAM_LIST < 2 then
				for Index = 1, #STREAM_LIST do
					local Streams = STREAM_LIST[Index]
					WriteBools(Streams[1], List)
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteBools(Scratch, List)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				AppendTo(Streams[1], Scratch)
			end
		end,
		FireExcept = @native function(Except: Player, List: { boolean })
			if #PLAYER_LIST < 3 then
				for Index = 1, #PLAYER_LIST do
					if PLAYER_LIST[Index] ~= Except then
						local Streams = STREAM_LIST[Index]
						WriteBools(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteBools(Scratch, List)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, List: { boolean })
			if #Recipients < 2 or #STREAM_LIST < 1 then
				for Index = 1, #Recipients do
					local Streams = PLAYER_STREAMS[Recipients[Index]]
					if Streams then
						WriteBools(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteBools(Scratch, List)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
	}
end)()
API.MixedDown = (function()
	@native
	local function WriteMixedDown(Stream: Stream, Value_1: Mixed): ()
		local F1 = Value_1.guild
		if F1 ~= nil then
			local F2 = F1.name
			if utf8.len(F2) == nil then
				error("Courier: MixedDown.Value.guild.name must be UTF-8", 3)
			end
			local F3 = F1.motto
			if F3 ~= nil then
				if utf8.len(F3) == nil then
					error("Courier: MixedDown.Value.guild.motto must be UTF-8", 3)
				end
			end
		end
		local F4 = Value_1.settings
		local F5: number = F4.sensitivity
		if not (math.abs(F5) < 3.4028235677973366e38) then
			error("Courier: MixedDown.Value.settings.sensitivity must be a finite number, not NaN or infinity", 3)
		end
		local F6 = F4.language
		if F6 ~= nil then
			if utf8.len(F6) == nil then
				error("Courier: MixedDown.Value.settings.language must be UTF-8", 3)
			end
		end
		local F7 = Value_1.lastMessage
		if F7 ~= nil then
			if utf8.len(F7) == nil then
				error("Courier: MixedDown.Value.lastMessage must be UTF-8", 3)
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
			error("Courier: MixedDown.Value.name has more bytes than its schema maximum of 32", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Top = buffer.readu32(Stream, HEADER_TOP)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 73 > Limit then
			return Overflow(Stream, WriteMixedDown, Value_1)
		end
		local V10: number = bit32.band(Value_1.level, 0xFFFF)
		local V12: number = bit32.band(F4.volume, 0xFF)
		local V13: number = FloatToBits32(F5)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (10 + V9 + V10 * 65536 + V12 * 256) * P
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
			return Overflow(Stream, WriteMixedDown, Value_1)
		end
		if not PackAscii(Stream, Top, R30, C16) then
			error("Courier: MixedDown.Value.name must be ASCII, every byte below 128", 3)
		end
		if R29 ~= nil then
			local C18 = string.len(R29)
			if C18 > 32 then
				error("Courier: MixedDown.Value.title has more bytes than its schema maximum of 32", 3)
			end
			if Cursor + 6 > Limit then
				return Overflow(Stream, WriteMixedDown, Value_1)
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
				return Overflow(Stream, WriteMixedDown, Value_1)
			end
			if not PackAscii(Stream, Top, R29, C18) then
				error("Courier: MixedDown.Value.title must be ASCII, every byte below 128", 3)
			end
		end
		if F1 ~= nil then
			local R31 = F1.motto
			local R32 = F1.name
			local V21: number = if R31 ~= nil then 0x4000 else 0
			local C22 = string.len(R32)
			if C22 > 32 then
				error("Courier: MixedDown.Value.guild.name has more bytes than its schema maximum of 32", 3)
			end
			if Cursor + 15 > Limit then
				return Overflow(Stream, WriteMixedDown, Value_1)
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
				return Overflow(Stream, WriteMixedDown, Value_1)
			end
			buffer.writestring(Stream, Top, R32, C22)
			if R31 ~= nil then
				local C24 = string.len(R31)
				if C24 > 64 then
					error("Courier: MixedDown.Value.guild.motto has more bytes than its schema maximum of 64", 3)
				end
				if Cursor + 7 > Limit then
					return Overflow(Stream, WriteMixedDown, Value_1)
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
					return Overflow(Stream, WriteMixedDown, Value_1)
				end
				buffer.writestring(Stream, Top, R31, C24)
			end
		end
		if F6 ~= nil then
			local C26 = string.len(F6)
			if C26 > 16 then
				error("Courier: MixedDown.Value.settings.language has more bytes than its schema maximum of 16", 3)
			end
			if Cursor + 5 > Limit then
				return Overflow(Stream, WriteMixedDown, Value_1)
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
				return Overflow(Stream, WriteMixedDown, Value_1)
			end
			buffer.writestring(Stream, Top, F6, C26)
		end
		if F7 ~= nil then
			local C28 = string.len(F7)
			if C28 > 128 then
				error("Courier: MixedDown.Value.lastMessage has more bytes than its schema maximum of 128", 3)
			end
			if Cursor + 8 > Limit then
				return Overflow(Stream, WriteMixedDown, Value_1)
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
				return Overflow(Stream, WriteMixedDown, Value_1)
			end
			buffer.writestring(Stream, Top, F7, C28)
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		buffer.writeu32(Stream, HEADER_TOP, Top)
		buffer.writeu32(Stream, HEADER_LIMIT, Limit)
	end
	return {
		Fire = function(Recipient: Player, Value_1: Mixed)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteMixedDown(Streams[1], Value_1)
		end,
		FireAll = @native function(Value_1: Mixed)
			if #STREAM_LIST < 2 then
				for Index = 1, #STREAM_LIST do
					local Streams = STREAM_LIST[Index]
					WriteMixedDown(Streams[1], Value_1)
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteMixedDown(Scratch, Value_1)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				AppendTo(Streams[1], Scratch)
			end
		end,
		FireExcept = @native function(Except: Player, Value_1: Mixed)
			if #PLAYER_LIST < 3 then
				for Index = 1, #PLAYER_LIST do
					if PLAYER_LIST[Index] ~= Except then
						local Streams = STREAM_LIST[Index]
						WriteMixedDown(Streams[1], Value_1)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteMixedDown(Scratch, Value_1)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, Value_1: Mixed)
			if #Recipients < 2 or #STREAM_LIST < 1 then
				for Index = 1, #Recipients do
					local Streams = PLAYER_STREAMS[Recipients[Index]]
					if Streams then
						WriteMixedDown(Streams[1], Value_1)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteMixedDown(Scratch, Value_1)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
	}
end)()
API.Event001Down = (function()
	@native
	local function WriteEvent001Down(Stream: Stream, A_1: number, B: number): ()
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
			local M0 = (74 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent001Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent001Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent001Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent001Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event002Down = (function()
	@native
	local function WriteEvent002Down(Stream: Stream, A_1: number, B: number): ()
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
			local M0 = (42 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent002Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent002Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent002Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent002Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event003Down = (function()
	@native
	local function WriteEvent003Down(Stream: Stream, A_1: number, B: number): ()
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
			local M0 = (106 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent003Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent003Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent003Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent003Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event004Down = (function()
	@native
	local function WriteEvent004Down(Stream: Stream, A_1: number, B: number): ()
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
			local M0 = (26 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent004Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent004Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent004Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent004Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event005Down = (function()
	@native
	local function WriteEvent005Down(Stream: Stream, A_1: number, B: number): ()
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
			local M0 = (90 + V1 * 128 + bit32.lshift(V2, 23)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = bit32.rshift(V2, 9) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		Cursor += 55
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent005Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent005Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent005Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent005Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event006Down = (function()
	@native
	local function WriteEvent006Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent006Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent006Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent006Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent006Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event007Down = (function()
	@native
	local function WriteEvent007Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent007Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent007Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent007Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent007Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event008Down = (function()
	@native
	local function WriteEvent008Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent008Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent008Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent008Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent008Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event009Down = (function()
	@native
	local function WriteEvent009Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent009Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent009Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent009Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent009Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event010Down = (function()
	@native
	local function WriteEvent010Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent010Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent010Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent010Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent010Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event011Down = (function()
	@native
	local function WriteEvent011Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent011Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent011Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent011Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent011Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event012Down = (function()
	@native
	local function WriteEvent012Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent012Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent012Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent012Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent012Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event013Down = (function()
	@native
	local function WriteEvent013Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent013Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent013Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent013Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent013Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event014Down = (function()
	@native
	local function WriteEvent014Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent014Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent014Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent014Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent014Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event015Down = (function()
	@native
	local function WriteEvent015Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent015Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent015Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent015Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent015Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event016Down = (function()
	@native
	local function WriteEvent016Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent016Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent016Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent016Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent016Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event017Down = (function()
	@native
	local function WriteEvent017Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent017Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent017Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent017Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent017Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event018Down = (function()
	@native
	local function WriteEvent018Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent018Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent018Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent018Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent018Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event019Down = (function()
	@native
	local function WriteEvent019Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent019Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent019Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent019Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent019Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event020Down = (function()
	@native
	local function WriteEvent020Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent020Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent020Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent020Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent020Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event021Down = (function()
	@native
	local function WriteEvent021Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent021Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent021Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent021Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent021Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event022Down = (function()
	@native
	local function WriteEvent022Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent022Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent022Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent022Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent022Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event023Down = (function()
	@native
	local function WriteEvent023Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent023Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent023Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent023Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent023Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event024Down = (function()
	@native
	local function WriteEvent024Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent024Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent024Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent024Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent024Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event025Down = (function()
	@native
	local function WriteEvent025Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent025Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent025Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent025Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent025Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event026Down = (function()
	@native
	local function WriteEvent026Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent026Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent026Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent026Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent026Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event027Down = (function()
	@native
	local function WriteEvent027Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent027Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent027Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent027Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent027Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event028Down = (function()
	@native
	local function WriteEvent028Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent028Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent028Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent028Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent028Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event029Down = (function()
	@native
	local function WriteEvent029Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent029Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent029Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent029Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent029Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event030Down = (function()
	@native
	local function WriteEvent030Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent030Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent030Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent030Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent030Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event031Down = (function()
	@native
	local function WriteEvent031Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent031Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent031Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent031Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent031Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event032Down = (function()
	@native
	local function WriteEvent032Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent032Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent032Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent032Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent032Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event033Down = (function()
	@native
	local function WriteEvent033Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent033Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent033Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent033Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent033Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event034Down = (function()
	@native
	local function WriteEvent034Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent034Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent034Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent034Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent034Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event035Down = (function()
	@native
	local function WriteEvent035Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent035Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent035Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent035Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent035Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event036Down = (function()
	@native
	local function WriteEvent036Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent036Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent036Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent036Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent036Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event037Down = (function()
	@native
	local function WriteEvent037Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent037Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent037Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent037Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent037Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event038Down = (function()
	@native
	local function WriteEvent038Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent038Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent038Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent038Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent038Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event039Down = (function()
	@native
	local function WriteEvent039Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent039Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent039Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent039Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent039Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event040Down = (function()
	@native
	local function WriteEvent040Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent040Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent040Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent040Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent040Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event041Down = (function()
	@native
	local function WriteEvent041Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent041Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent041Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent041Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent041Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event042Down = (function()
	@native
	local function WriteEvent042Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent042Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent042Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent042Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent042Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event043Down = (function()
	@native
	local function WriteEvent043Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent043Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent043Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent043Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent043Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event044Down = (function()
	@native
	local function WriteEvent044Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent044Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent044Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent044Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent044Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event045Down = (function()
	@native
	local function WriteEvent045Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent045Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent045Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent045Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent045Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event046Down = (function()
	@native
	local function WriteEvent046Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent046Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent046Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent046Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent046Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event047Down = (function()
	@native
	local function WriteEvent047Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent047Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent047Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent047Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent047Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event048Down = (function()
	@native
	local function WriteEvent048Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent048Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent048Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent048Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent048Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event049Down = (function()
	@native
	local function WriteEvent049Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent049Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent049Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent049Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent049Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event050Down = (function()
	@native
	local function WriteEvent050Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent050Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent050Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent050Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent050Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event051Down = (function()
	@native
	local function WriteEvent051Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent051Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent051Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent051Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent051Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event052Down = (function()
	@native
	local function WriteEvent052Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent052Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent052Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent052Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent052Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event053Down = (function()
	@native
	local function WriteEvent053Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent053Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent053Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent053Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent053Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event054Down = (function()
	@native
	local function WriteEvent054Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent054Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent054Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent054Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent054Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event055Down = (function()
	@native
	local function WriteEvent055Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent055Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent055Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent055Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent055Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event056Down = (function()
	@native
	local function WriteEvent056Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent056Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent056Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent056Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent056Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event057Down = (function()
	@native
	local function WriteEvent057Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent057Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent057Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent057Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent057Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event058Down = (function()
	@native
	local function WriteEvent058Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent058Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent058Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent058Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent058Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event059Down = (function()
	@native
	local function WriteEvent059Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent059Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent059Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent059Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent059Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event060Down = (function()
	@native
	local function WriteEvent060Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent060Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent060Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent060Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent060Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event061Down = (function()
	@native
	local function WriteEvent061Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent061Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent061Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent061Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent061Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event062Down = (function()
	@native
	local function WriteEvent062Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent062Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent062Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent062Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent062Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event063Down = (function()
	@native
	local function WriteEvent063Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent063Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent063Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent063Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent063Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event064Down = (function()
	@native
	local function WriteEvent064Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent064Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent064Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent064Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent064Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event065Down = (function()
	@native
	local function WriteEvent065Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent065Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent065Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent065Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent065Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event066Down = (function()
	@native
	local function WriteEvent066Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent066Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent066Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent066Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent066Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event067Down = (function()
	@native
	local function WriteEvent067Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent067Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent067Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent067Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent067Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event068Down = (function()
	@native
	local function WriteEvent068Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent068Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent068Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent068Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent068Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event069Down = (function()
	@native
	local function WriteEvent069Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent069Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent069Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent069Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent069Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event070Down = (function()
	@native
	local function WriteEvent070Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent070Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent070Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent070Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent070Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event071Down = (function()
	@native
	local function WriteEvent071Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent071Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent071Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent071Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent071Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event072Down = (function()
	@native
	local function WriteEvent072Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent072Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent072Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent072Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent072Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event073Down = (function()
	@native
	local function WriteEvent073Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent073Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent073Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent073Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent073Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event074Down = (function()
	@native
	local function WriteEvent074Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent074Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent074Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent074Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent074Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event075Down = (function()
	@native
	local function WriteEvent075Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent075Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent075Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent075Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent075Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event076Down = (function()
	@native
	local function WriteEvent076Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent076Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent076Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent076Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent076Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event077Down = (function()
	@native
	local function WriteEvent077Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent077Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent077Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent077Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent077Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event078Down = (function()
	@native
	local function WriteEvent078Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent078Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent078Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent078Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent078Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event079Down = (function()
	@native
	local function WriteEvent079Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent079Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent079Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent079Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent079Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event080Down = (function()
	@native
	local function WriteEvent080Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent080Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent080Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent080Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent080Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event081Down = (function()
	@native
	local function WriteEvent081Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent081Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent081Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent081Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent081Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event082Down = (function()
	@native
	local function WriteEvent082Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent082Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent082Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent082Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent082Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event083Down = (function()
	@native
	local function WriteEvent083Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent083Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent083Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent083Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent083Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event084Down = (function()
	@native
	local function WriteEvent084Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent084Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent084Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent084Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent084Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event085Down = (function()
	@native
	local function WriteEvent085Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent085Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent085Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent085Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent085Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event086Down = (function()
	@native
	local function WriteEvent086Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent086Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent086Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent086Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent086Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event087Down = (function()
	@native
	local function WriteEvent087Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent087Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent087Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent087Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent087Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event088Down = (function()
	@native
	local function WriteEvent088Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent088Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent088Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent088Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent088Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event089Down = (function()
	@native
	local function WriteEvent089Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent089Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent089Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent089Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent089Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event090Down = (function()
	@native
	local function WriteEvent090Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent090Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent090Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent090Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent090Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event091Down = (function()
	@native
	local function WriteEvent091Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent091Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent091Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent091Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent091Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event092Down = (function()
	@native
	local function WriteEvent092Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent092Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent092Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent092Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent092Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event093Down = (function()
	@native
	local function WriteEvent093Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent093Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent093Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent093Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent093Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event094Down = (function()
	@native
	local function WriteEvent094Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent094Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent094Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent094Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent094Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event095Down = (function()
	@native
	local function WriteEvent095Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent095Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent095Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent095Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent095Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event096Down = (function()
	@native
	local function WriteEvent096Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent096Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent096Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent096Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent096Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event097Down = (function()
	@native
	local function WriteEvent097Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent097Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent097Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent097Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent097Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event098Down = (function()
	@native
	local function WriteEvent098Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent098Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent098Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent098Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent098Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event099Down = (function()
	@native
	local function WriteEvent099Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent099Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent099Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent099Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent099Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Event100Down = (function()
	@native
	local function WriteEvent100Down(Stream: Stream, A_1: number, B: number): ()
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
		Fire = function(Recipient: Player, A_1: number, B: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteEvent100Down(Streams[1], A_1, B)
		end,
		FireAll = @native function(A_1: number, B: number)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteEvent100Down(Streams[1], A_1, B)
			end
		end,
		FireExcept = @native function(Except: Player, A_1: number, B: number)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteEvent100Down(Streams[1], A_1, B)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, A_1: number, B: number)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteEvent100Down(Streams[1], A_1, B)
				end
			end
		end,
	}
end)()
API.Inventory = (function()
	@native
	local function WriteInventory(Stream: Stream, Value_1: InventoryState): ()
		local F1 = Value_1.items
		for I2 = 1, #F1 do
			local V3 = F1[I2]
			local F4 = V3.name
			if utf8.len(F4) == nil then
				error("Courier: Inventory.Value.items[].name must be UTF-8", 3)
			end
		end
		local C8 = #F1
		if C8 > 4096 then
			error("Courier: Inventory.Value.items has more items than its schema maximum of 4096", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Top = buffer.readu32(Stream, HEADER_TOP)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 67 > Limit then
			return Overflow(Stream, WriteInventory, Value_1)
		end
		local V5: number = bit32.band(Value_1.rev, 0xFFFF)
		local V6: number = bit32.band(Value_1.gold, 0xFFFFFFFF)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (28 + V5 * 64 + bit32.lshift(C8, 22)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = (bit32.lshift(V6, 3) + bit32.rshift(C8, 10)) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
			M0 = bit32.rshift(V6, 29) * P
			buffer.writeu32(Stream, Byte + 8, M0 + math.floor(M1 * 2.3283064365386963e-10))
		end
		Cursor += 67
		for I9 = 1, C8 do
			local X10 = F1[I9]
			local R17 = X10.equipped
			local R18 = X10.name
			local V15: number = if R17 then 0x2000 else 0
			local C16 = string.len(R18)
			if C16 > 16 then
				error("Courier: Inventory.Value.items[].name has more bytes than its schema maximum of 16", 3)
			end
			if Cursor + 46 > Limit then
				return Overflow(Stream, WriteInventory, Value_1)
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
				return Overflow(Stream, WriteInventory, Value_1)
			end
			buffer.writestring(Stream, Top, R18, C16)
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		buffer.writeu32(Stream, HEADER_TOP, Top)
		buffer.writeu32(Stream, HEADER_LIMIT, Limit)
	end
	return {
		Fire = function(Recipient: Player, Value_1: InventoryState)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteInventory(Streams[1], Value_1)
		end,
		FireAll = @native function(Value_1: InventoryState)
			if #STREAM_LIST < 2 then
				for Index = 1, #STREAM_LIST do
					local Streams = STREAM_LIST[Index]
					WriteInventory(Streams[1], Value_1)
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteInventory(Scratch, Value_1)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				AppendTo(Streams[1], Scratch)
			end
		end,
		FireExcept = @native function(Except: Player, Value_1: InventoryState)
			if #PLAYER_LIST < 3 then
				for Index = 1, #PLAYER_LIST do
					if PLAYER_LIST[Index] ~= Except then
						local Streams = STREAM_LIST[Index]
						WriteInventory(Streams[1], Value_1)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteInventory(Scratch, Value_1)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, Value_1: InventoryState)
			if #Recipients < 2 or #STREAM_LIST < 1 then
				for Index = 1, #Recipients do
					local Streams = PLAYER_STREAMS[Recipients[Index]]
					if Streams then
						WriteInventory(Streams[1], Value_1)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteInventory(Scratch, Value_1)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
	}
end)()
API.Targets = (function()
	@native
	local function WriteTargets(Stream: Stream, List: { { target: Instance, hp: number, pos: Vector3 } }): ()
		local C2 = #List
		if C2 > 32 then
			error("Courier: Targets.List has more items than its schema maximum of 32", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 12 > Limit then
			return Overflow(Stream, WriteTargets, List)
		end
		local Instances = STREAM_INSTANCES[Stream] or StreamInstances(Stream)
		local InstanceCount = buffer.readu32(Stream, HEADER_INSTANCES)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (60 + C2 * 64) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
		end
		Cursor += 12
		for I3 = 1, C2 do
			local X4 = List[I3]
			local R9 = X4.target
			if Cursor + 104 > Limit then
				return Overflow(Stream, WriteTargets, List)
			end
			local V5: number = bit32.band(X4.hp, 0xFF)
			buffer.writevectorf32x3(FLOAT_BITS, 0, X4.pos)
			local V6: number = buffer.readu32(FLOAT_BITS, 0)
			local V7: number = buffer.readu32(FLOAT_BITS, 4)
			local V8: number = buffer.readu32(FLOAT_BITS, 8)
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = V6 * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
				local M1 = V7 * P
				buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
				M0 = V8 * P
				buffer.writeu32(Stream, Byte + 8, M0 + math.floor(M1 * 2.3283064365386963e-10))
				M1 = V5 * P
				buffer.writeu32(Stream, Byte + 12, M1 + math.floor(M0 * 2.3283064365386963e-10))
			end
			Cursor += 104
			InstanceCount += 1
			Instances[InstanceCount] = HANDLES[R9] or HandleFor(R9)
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		buffer.writeu32(Stream, HEADER_INSTANCES, InstanceCount)
	end
	return {
		Fire = function(Recipient: Player, List: { { target: Instance, hp: number, pos: Vector3 } })
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteTargets(Streams[1], List)
		end,
		FireAll = @native function(List: { { target: Instance, hp: number, pos: Vector3 } })
			if #STREAM_LIST < 2 then
				for Index = 1, #STREAM_LIST do
					local Streams = STREAM_LIST[Index]
					WriteTargets(Streams[1], List)
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteTargets(Scratch, List)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				AppendTo(Streams[1], Scratch)
			end
		end,
		FireExcept = @native function(Except: Player, List: { { target: Instance, hp: number, pos: Vector3 } })
			if #PLAYER_LIST < 3 then
				for Index = 1, #PLAYER_LIST do
					if PLAYER_LIST[Index] ~= Except then
						local Streams = STREAM_LIST[Index]
						WriteTargets(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteTargets(Scratch, List)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, List: { { target: Instance, hp: number, pos: Vector3 } })
			if #Recipients < 2 or #STREAM_LIST < 1 then
				for Index = 1, #Recipients do
					local Streams = PLAYER_STREAMS[Recipients[Index]]
					if Streams then
						WriteTargets(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteTargets(Scratch, List)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
	}
end)()
API.Records = (function()
	@native
	local function WriteRecords(Stream: Stream, List: { KeyedRecord }): ()
		local C2 = #List
		if C2 > 256 then
			error("Courier: Records.List has more items than its schema maximum of 256", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 15 > Limit then
			return Overflow(Stream, WriteRecords, List)
		end
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (2 + C2 * 64) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
		end
		Cursor += 15
		if Cursor + C2 * 41 > Limit then
			return Overflow(Stream, WriteRecords, List)
		end
		for I3 = 1, C2 do
			local X4 = List[I3]
			local R9 = X4.equipped
			local V8: number = if R9 then 0x100 else 0
			local V5: number = bit32.band(X4.id, 0xFFFF)
			local V6: number = bit32.band(X4.count, 0xFFFF)
			local V7: number = bit32.band(X4.level, 0xFF)
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = (V5 * 65536 + V6) * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
				local M1 = (V7 + V8) * P
				buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
			end
			Cursor += 41
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(Recipient: Player, List: { KeyedRecord })
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteRecords(Streams[1], List)
		end,
		FireAll = @native function(List: { KeyedRecord })
			if #STREAM_LIST < 2 then
				for Index = 1, #STREAM_LIST do
					local Streams = STREAM_LIST[Index]
					WriteRecords(Streams[1], List)
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteRecords(Scratch, List)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				AppendTo(Streams[1], Scratch)
			end
		end,
		FireExcept = @native function(Except: Player, List: { KeyedRecord })
			if #PLAYER_LIST < 3 then
				for Index = 1, #PLAYER_LIST do
					if PLAYER_LIST[Index] ~= Except then
						local Streams = STREAM_LIST[Index]
						WriteRecords(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteRecords(Scratch, List)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, List: { KeyedRecord })
			if #Recipients < 2 or #STREAM_LIST < 1 then
				for Index = 1, #Recipients do
					local Streams = PLAYER_STREAMS[Recipients[Index]]
					if Streams then
						WriteRecords(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteRecords(Scratch, List)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
	}
end)()
API.Snapshot = (function()
	@native
	local function WriteSnapshot(Stream: Stream, List: { KeyedRecord }): ()
		local C2 = #List
		if C2 > 4096 then
			error("Courier: Snapshot.List has more items than its schema maximum of 4096", 3)
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 19 > Limit then
			return Overflow(Stream, WriteSnapshot, List)
		end
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (34 + C2 * 64) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
		end
		Cursor += 19
		if Cursor + C2 * 41 > Limit then
			return Overflow(Stream, WriteSnapshot, List)
		end
		for I3 = 1, C2 do
			local X4 = List[I3]
			local R9 = X4.equipped
			local V8: number = if R9 then 0x100 else 0
			local V5: number = bit32.band(X4.id, 0xFFFF)
			local V6: number = bit32.band(X4.count, 0xFFFF)
			local V7: number = bit32.band(X4.level, 0xFF)
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = (V5 * 65536 + V6) * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
				local M1 = (V7 + V8) * P
				buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
			end
			Cursor += 41
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
	end
	return {
		Fire = function(Recipient: Player, List: { KeyedRecord })
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteSnapshot(Streams[1], List)
		end,
		FireAll = @native function(List: { KeyedRecord })
			if #STREAM_LIST < 2 then
				for Index = 1, #STREAM_LIST do
					local Streams = STREAM_LIST[Index]
					WriteSnapshot(Streams[1], List)
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteSnapshot(Scratch, List)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				AppendTo(Streams[1], Scratch)
			end
		end,
		FireExcept = @native function(Except: Player, List: { KeyedRecord })
			if #PLAYER_LIST < 3 then
				for Index = 1, #PLAYER_LIST do
					if PLAYER_LIST[Index] ~= Except then
						local Streams = STREAM_LIST[Index]
						WriteSnapshot(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteSnapshot(Scratch, List)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, List: { KeyedRecord })
			if #Recipients < 2 or #STREAM_LIST < 1 then
				for Index = 1, #Recipients do
					local Streams = PLAYER_STREAMS[Recipients[Index]]
					if Streams then
						WriteSnapshot(Streams[1], List)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][1])
			WriteSnapshot(Scratch, List)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					AppendTo(Streams[1], Scratch)
				end
			end
		end,
	}
end)()
API.Crowd = (function()
	@native
	local function WriteCrowd(Stream: Stream, Id: number, Seq: number, Pos: Vector3, Yaw: number): ()
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		if Cursor + 153 > buffer.readu32(Stream, HEADER_LIMIT) then
			Full(Stream, 153, 0, false, 0)
			Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		end
		local V1: number = bit32.band(Id, 0xFFFF)
		local V2: number = bit32.band(Seq, 0xFFFF)
		local V3: number = math.floor(math.min(math.max(0, Yaw * 10000 + 31416.5), 62832))
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (1 + V1 * 4 + bit32.lshift(V2, 18)) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			local M1 = (bit32.rshift(V2, 14) + V3 * 4) * P
			buffer.writeu32(Stream, Byte + 4, M1 + math.floor(M0 * 2.3283064365386963e-10))
		end
		local Mark = Cursor + 50 - (HEADER_BITS - 1)
		Cursor = bit32.band(Cursor + 57, 0xFFFFFFF8)
		do
			local B4 = Cursor // 8
			buffer.writevectorf32x3(Stream, B4, Pos)
		end
		Cursor += 96
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		if buffer.readu32(Stream, HEADER_MARK) == 0 then
			buffer.writeu32(Stream, HEADER_MARK, Mark)
		end
	end
	@native
	local function WriteBatchCrowd(Stream: Stream, Count: number, Id: { number }, Seq: { number }, Pos: { Vector3 }, Yaw: { number }): ()
		if not (Count > 0) then
			return
		end
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		local Mark = 0
		local D3 = 0
		while D3 < Count do
			local R4 = (Limit - Cursor - 57) // 144
			if R4 <= 0 then
				buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
				if Mark > 0 and buffer.readu32(Stream, HEADER_MARK) == 0 then
					buffer.writeu32(Stream, HEADER_MARK, Mark)
				end
				Mark = 0
				Full(Stream, 201, 0, false, 0)
				Cursor = buffer.readu32(Stream, HEADER_CURSOR)
				Limit = buffer.readu32(Stream, HEADER_LIMIT)
				R4 = (Limit - Cursor - 57) // 144
			end
			local K5 = math.min(Count - D3, R4)
			if K5 > 1048576 then
				K5 = 1048576
			end
			Cursor = AppendBits(Stream, Cursor, 3, 2)
			Cursor = WriteCoded(Stream, Cursor, K5 - 1, 2)
			if Mark == 0 then
				Mark = Cursor - HEADER_BITS + 1
			end
			Cursor = bit32.band(Cursor + 7, 0xFFFFFFF8)
			local B2 = Cursor // 8
			for I1 = D3 + 1, D3 + K5 do
				local V11: number = math.floor(math.min(math.max(0, Yaw[I1] * 10000 + 31416.5), 62832))
				local V8: Vector3 = Pos[I1]
				buffer.writeu16(Stream, B2 + 16, V11)
				buffer.writeu16(Stream, B2 + 14, Id[I1])
				buffer.writeu16(Stream, B2 + 12, Seq[I1])
				buffer.writevectorf32x3(Stream, B2, V8)
				B2 += 18
			end
			Cursor += K5 * 144
			D3 += K5
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		if Mark > 0 and buffer.readu32(Stream, HEADER_MARK) == 0 then
			buffer.writeu32(Stream, HEADER_MARK, Mark)
		end
	end
	return {
		Fire = function(Recipient: Player, Id: number, Seq: number, Pos: Vector3, Yaw: number)
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteCrowd(Streams[2], Id, Seq, Pos, Yaw)
		end,
		FireAll = @native function(Id: number, Seq: number, Pos: Vector3, Yaw: number)
			if #STREAM_LIST < 2 then
				for Index = 1, #STREAM_LIST do
					local Streams = STREAM_LIST[Index]
					WriteCrowd(Streams[2], Id, Seq, Pos, Yaw)
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][2])
			WriteCrowd(Scratch, Id, Seq, Pos, Yaw)
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				AppendTo(Streams[2], Scratch)
			end
		end,
		FireExcept = @native function(Except: Player, Id: number, Seq: number, Pos: Vector3, Yaw: number)
			if #PLAYER_LIST < 3 then
				for Index = 1, #PLAYER_LIST do
					if PLAYER_LIST[Index] ~= Except then
						local Streams = STREAM_LIST[Index]
						WriteCrowd(Streams[2], Id, Seq, Pos, Yaw)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][2])
			WriteCrowd(Scratch, Id, Seq, Pos, Yaw)
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					AppendTo(Streams[2], Scratch)
				end
			end
		end,
		FireList = @native function(Recipients: { Player }, Id: number, Seq: number, Pos: Vector3, Yaw: number)
			if #Recipients < 2 or #STREAM_LIST < 1 then
				for Index = 1, #Recipients do
					local Streams = PLAYER_STREAMS[Recipients[Index]]
					if Streams then
						WriteCrowd(Streams[2], Id, Seq, Pos, Yaw)
					end
				end
				return
			end
			local Scratch = Broadcast(STREAM_LIST[1][2])
			WriteCrowd(Scratch, Id, Seq, Pos, Yaw)
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					AppendTo(Streams[2], Scratch)
				end
			end
		end,
		FireBatch = function(Recipient: Player, Count: number, Id: { number }, Seq: { number }, Pos: { Vector3 }, Yaw: { number })
			local Streams = PLAYER_STREAMS[Recipient]
			if Streams == nil then
				return
			end
			WriteBatchCrowd(Streams[2], Count, Id, Seq, Pos, Yaw)
		end,
		FireAllBatch = @native function(Count: number, Id: { number }, Seq: { number }, Pos: { Vector3 }, Yaw: { number })
			for Index = 1, #STREAM_LIST do
				local Streams = STREAM_LIST[Index]
				WriteBatchCrowd(Streams[2], Count, Id, Seq, Pos, Yaw)
			end
		end,
		FireExceptBatch = @native function(Except: Player, Count: number, Id: { number }, Seq: { number }, Pos: { Vector3 }, Yaw: { number })
			for Index = 1, #PLAYER_LIST do
				if PLAYER_LIST[Index] ~= Except then
					local Streams = STREAM_LIST[Index]
					WriteBatchCrowd(Streams[2], Count, Id, Seq, Pos, Yaw)
				end
			end
		end,
		FireListBatch = @native function(Recipients: { Player }, Count: number, Id: { number }, Seq: { number }, Pos: { Vector3 }, Yaw: { number })
			for Index = 1, #Recipients do
				local Streams = PLAYER_STREAMS[Recipients[Index]]
				if Streams then
					WriteBatchCrowd(Streams[2], Count, Id, Seq, Pos, Yaw)
				end
			end
		end,
	}
end)()
API.MixedUp = Receiver("MixedUp", { "Value" })
API.Small = Receiver("Small", { "Code", "Value" })
API.Event001Up = Receiver("Event001Up", { "A", "B" })
API.Event002Up = Receiver("Event002Up", { "A", "B" })
API.Event003Up = Receiver("Event003Up", { "A", "B" })
API.Event004Up = Receiver("Event004Up", { "A", "B" })
API.Event005Up = Receiver("Event005Up", { "A", "B" })
API.Event006Up = Receiver("Event006Up", { "A", "B" })
API.Event007Up = Receiver("Event007Up", { "A", "B" })
API.Event008Up = Receiver("Event008Up", { "A", "B" })
API.Event009Up = Receiver("Event009Up", { "A", "B" })
API.Event010Up = Receiver("Event010Up", { "A", "B" })
API.Event011Up = Receiver("Event011Up", { "A", "B" })
API.Event012Up = Receiver("Event012Up", { "A", "B" })
API.Event013Up = Receiver("Event013Up", { "A", "B" })
API.Event014Up = Receiver("Event014Up", { "A", "B" })
API.Event015Up = Receiver("Event015Up", { "A", "B" })
API.Event016Up = Receiver("Event016Up", { "A", "B" })
API.Event017Up = Receiver("Event017Up", { "A", "B" })
API.Event018Up = Receiver("Event018Up", { "A", "B" })
API.Event019Up = Receiver("Event019Up", { "A", "B" })
API.Event020Up = Receiver("Event020Up", { "A", "B" })
API.Event021Up = Receiver("Event021Up", { "A", "B" })
API.Event022Up = Receiver("Event022Up", { "A", "B" })
API.Event023Up = Receiver("Event023Up", { "A", "B" })
API.Event024Up = Receiver("Event024Up", { "A", "B" })
API.Event025Up = Receiver("Event025Up", { "A", "B" })
API.Event026Up = Receiver("Event026Up", { "A", "B" })
API.Event027Up = Receiver("Event027Up", { "A", "B" })
API.Event028Up = Receiver("Event028Up", { "A", "B" })
API.Event029Up = Receiver("Event029Up", { "A", "B" })
API.Event030Up = Receiver("Event030Up", { "A", "B" })
API.Event031Up = Receiver("Event031Up", { "A", "B" })
API.Event032Up = Receiver("Event032Up", { "A", "B" })
API.Event033Up = Receiver("Event033Up", { "A", "B" })
API.Event034Up = Receiver("Event034Up", { "A", "B" })
API.Event035Up = Receiver("Event035Up", { "A", "B" })
API.Event036Up = Receiver("Event036Up", { "A", "B" })
API.Event037Up = Receiver("Event037Up", { "A", "B" })
API.Event038Up = Receiver("Event038Up", { "A", "B" })
API.Event039Up = Receiver("Event039Up", { "A", "B" })
API.Event040Up = Receiver("Event040Up", { "A", "B" })
API.Event041Up = Receiver("Event041Up", { "A", "B" })
API.Event042Up = Receiver("Event042Up", { "A", "B" })
API.Event043Up = Receiver("Event043Up", { "A", "B" })
API.Event044Up = Receiver("Event044Up", { "A", "B" })
API.Event045Up = Receiver("Event045Up", { "A", "B" })
API.Event046Up = Receiver("Event046Up", { "A", "B" })
API.Event047Up = Receiver("Event047Up", { "A", "B" })
API.Event048Up = Receiver("Event048Up", { "A", "B" })
API.Event049Up = Receiver("Event049Up", { "A", "B" })
API.Event050Up = Receiver("Event050Up", { "A", "B" })
API.Event051Up = Receiver("Event051Up", { "A", "B" })
API.Event052Up = Receiver("Event052Up", { "A", "B" })
API.Event053Up = Receiver("Event053Up", { "A", "B" })
API.Event054Up = Receiver("Event054Up", { "A", "B" })
API.Event055Up = Receiver("Event055Up", { "A", "B" })
API.Event056Up = Receiver("Event056Up", { "A", "B" })
API.Event057Up = Receiver("Event057Up", { "A", "B" })
API.Event058Up = Receiver("Event058Up", { "A", "B" })
API.Event059Up = Receiver("Event059Up", { "A", "B" })
API.Event060Up = Receiver("Event060Up", { "A", "B" })
API.Event061Up = Receiver("Event061Up", { "A", "B" })
API.Event062Up = Receiver("Event062Up", { "A", "B" })
API.Event063Up = Receiver("Event063Up", { "A", "B" })
API.Event064Up = Receiver("Event064Up", { "A", "B" })
API.Event065Up = Receiver("Event065Up", { "A", "B" })
API.Event066Up = Receiver("Event066Up", { "A", "B" })
API.Event067Up = Receiver("Event067Up", { "A", "B" })
API.Event068Up = Receiver("Event068Up", { "A", "B" })
API.Event069Up = Receiver("Event069Up", { "A", "B" })
API.Event070Up = Receiver("Event070Up", { "A", "B" })
API.Event071Up = Receiver("Event071Up", { "A", "B" })
API.Event072Up = Receiver("Event072Up", { "A", "B" })
API.Event073Up = Receiver("Event073Up", { "A", "B" })
API.Event074Up = Receiver("Event074Up", { "A", "B" })
API.Event075Up = Receiver("Event075Up", { "A", "B" })
API.Event076Up = Receiver("Event076Up", { "A", "B" })
API.Event077Up = Receiver("Event077Up", { "A", "B" })
API.Event078Up = Receiver("Event078Up", { "A", "B" })
API.Event079Up = Receiver("Event079Up", { "A", "B" })
API.Event080Up = Receiver("Event080Up", { "A", "B" })
API.Event081Up = Receiver("Event081Up", { "A", "B" })
API.Event082Up = Receiver("Event082Up", { "A", "B" })
API.Event083Up = Receiver("Event083Up", { "A", "B" })
API.Event084Up = Receiver("Event084Up", { "A", "B" })
API.Event085Up = Receiver("Event085Up", { "A", "B" })
API.Event086Up = Receiver("Event086Up", { "A", "B" })
API.Event087Up = Receiver("Event087Up", { "A", "B" })
API.Event088Up = Receiver("Event088Up", { "A", "B" })
API.Event089Up = Receiver("Event089Up", { "A", "B" })
API.Event090Up = Receiver("Event090Up", { "A", "B" })
API.Event091Up = Receiver("Event091Up", { "A", "B" })
API.Event092Up = Receiver("Event092Up", { "A", "B" })
API.Event093Up = Receiver("Event093Up", { "A", "B" })
API.Event094Up = Receiver("Event094Up", { "A", "B" })
API.Event095Up = Receiver("Event095Up", { "A", "B" })
API.Event096Up = Receiver("Event096Up", { "A", "B" })
API.Event097Up = Receiver("Event097Up", { "A", "B" })
API.Event098Up = Receiver("Event098Up", { "A", "B" })
API.Event099Up = Receiver("Event099Up", { "A", "B" })
API.Event100Up = Receiver("Event100Up", { "A", "B" })
API.Upload = Receiver("Upload", { "Value" })
API.Hit = Receiver("Hit", { "Target", "Position", "Normal", "Weapon" })
API.Echo = (function()
	@native
	local function WriteEchoReply(Stream: Stream, CallId_1: number, Success: boolean, Reason: string?, N: number): ()
		local V2: number = if Success then 0 else 1
		local Cursor = buffer.readu32(Stream, HEADER_CURSOR)
		local Top = buffer.readu32(Stream, HEADER_TOP)
		local Limit = buffer.readu32(Stream, HEADER_LIMIT)
		if Cursor + 23 > Limit then
			return Overflow(Stream, WriteEchoReply, CallId_1, Success, Reason, N)
		end
		local V1: number = bit32.band(CallId_1, 0xFFFF)
		do
			local P = bit32.lshift(1, bit32.band(Cursor, 7))
			local Byte = Cursor // 8
			local M0 = (18 + V1 * 128 + V2 * 64) * P
			buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
		end
		Cursor += 23
		if V2 == 0 then
			if Cursor + 32 > Limit then
				return Overflow(Stream, WriteEchoReply, CallId_1, Success, Reason, N)
			end
			local V4: number = bit32.band(N, 0xFFFFFFFF)
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = V4 * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
				buffer.writeu8(Stream, Byte + 4, math.floor(M0 * 2.3283064365386963e-10))
			end
			Cursor += 32
		elseif V2 == 1 then
			local C6 = string.len(Reason :: string)
			if C6 > 200 then
				error("Courier: EchoReply.Result.Reason has more bytes than its schema maximum of 200", 3)
			end
			if Cursor + 8 > Limit then
				return Overflow(Stream, WriteEchoReply, CallId_1, Success, Reason, N)
			end
			do
				local P = bit32.lshift(1, bit32.band(Cursor, 7))
				local Byte = Cursor // 8
				local M0 = C6 * P
				buffer.writeu32(Stream, Byte, M0 + bit32.band(buffer.readu8(Stream, Byte), P - 1))
			end
			Cursor += 8
			if C6 > 0 then
				Top -= C6
				Limit = Top * 8 - GAP
			end
			if Cursor > Limit then
				return Overflow(Stream, WriteEchoReply, CallId_1, Success, Reason, N)
			end
			buffer.writestring(Stream, Top, Reason :: string, C6)
		end
		buffer.writeu32(Stream, HEADER_CURSOR, Cursor)
		buffer.writeu32(Stream, HEADER_TOP, Top)
		buffer.writeu32(Stream, HEADER_LIMIT, Limit)
	end
	EVENTS.Echo.Reply = function(Peer: Player?, CallId: number, Success: boolean, ...: any)
		local Streams = PLAYER_STREAMS[Peer :: Player]
		if Streams == nil then
			return
		end
		local Stream = Streams[1]
		if Success then
			WriteEchoReply(Stream, CallId, true, nil, ...)
		else
			WriteEchoReply(Stream, CallId, false, ...)
		end
	end
	return Receiver("Echo")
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

Courier.BindServer({
	NewStream = NewStream,
	IsEmpty = IsEmpty,
	Finish = Finish,
	SetOnFull = SetOnFull,
	ReadReliableOnServer = ReadReliableOnServer,
	ReadUnreliableOnServer = ReadUnreliableOnServer,
	SchemaHash = 0x64E067DB,
})

return API
