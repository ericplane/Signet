--!strict
-- Links the test package to the runtime in ReplicatedStorage.Packages.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

return require(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("Signet")) :: any
