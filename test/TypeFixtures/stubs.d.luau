-- Supplies the game globals referenced by the type fixtures.
declare DamageNumbers: { Show: (at: Vector3, amount: number) -> () }
declare Effects: { Play: (name: string, at: Vector3) -> () }
declare EnemyModels: { [number]: Model }
declare CoinsLabel: TextLabel
declare Hud: { SetPhase: (phase: string, endsAt: number) -> () }
declare AntiCheat: { Report: (player: Player, kind: string) -> () }
declare function buildSnapshot(): { { id: number, cframe: CFrame, health: number } }
declare Catalog: { [number]: { id: number, name: string, rarity: "common" | "rare" | "epic", price: number } }
declare Wallet: {
	TryCharge: (player: Player, amount: number) -> boolean,
	Get: (player: Player) -> number,
	Refund: (player: Player, amount: number) -> (),
}
declare PlayerData: {
	Get: (player: Player) -> { Coins: number, Items: { [string]: number }, Bought: { string } },
}
declare ConfirmDialog: { Ask: (question: string) -> boolean }
declare ShopUI: { Render: (items: { any }) -> () }
declare Analytics: { Count: (event: string, bytes: number) -> () }
declare function resetHouse(player: Player): ()
declare somePlayer: Player
declare entityOf: { [Player]: number }
declare PendingHit: number
declare function it(name: string, fn: () -> ()): ()
declare function expect(value: any): any
declare Store: {
	TryPurchase: (player: Player, itemId: number, qty: number) -> boolean,
	Describe: (itemId: number) -> { id: number, name: string, rarity: "common" | "rare" | "epic" },
}
declare Inventory: { Sell: (player: Player, item: string, qty: number) -> boolean }
