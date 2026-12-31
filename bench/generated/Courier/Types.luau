--!strict

--[=[
	Types: the schema's types, for code that runs on both sides

	Made by the Courier compiler from a schema: change the schema and compile again rather than
	editing this file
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
	| { read Name: "MixedUp", read Player: Player, Args: { Value: Mixed }, read Shared: { [unknown]: unknown }, read Reject: (self: unknown, Reason: string) -> () }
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

return {}
