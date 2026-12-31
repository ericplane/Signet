--!strict
-- Net.Server and Net.Client are declared functions so Studio shows their docs; they must still satisfy the
-- exported API types.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)

local _server: Net.ServerApi = Net.Server
local _client: Net.ClientApi = Net.Client
