--!strict
-- Links the second test package to the stripped runtime.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- The type check reads these files once through Packages.Signet and omits this mount
-- from its map. Keep this link untyped.
return (require :: any)(ReplicatedStorage:WaitForChild("Packages"):WaitForChild("SignetStripped"))
