-- Gloss uses this prelude for names the guides assume. Each example
-- gets only the declarations it needs and their dependencies.
-- Keeping the original types lets Gloss check callbacks too.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T
local Guards = require(ReplicatedStorage.Packages.SignetGuards)
local SignetTest = require(ReplicatedStorage.Packages.SignetTest)
-- Guide examples declare these defines under a `-- ReplicatedStorage/Shared/Net/X.luau`
-- header.
local Shop = require(ReplicatedStorage.Shared.Net.Shop)
local combat = require(ReplicatedStorage.Shared.Net.Combat).Server
local arena = require(ReplicatedStorage.Shared.Net.Arena).Server
local realm = require(ReplicatedStorage.Shared.Net.Realm).Server
-- The game supplies these players in the guide examples.
local player: Player = nil :: any
local somePlayer: Player = nil :: any
-- Match the Jest globals in test/TypeFixtures/stubs.d.luau.
local function it(name: string, fn: () -> ()) end
local function expect(value: any): any
	return value
end
