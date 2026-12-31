--!strict
-- Converted by `signet convert --from zap` from bench/idl/BenchMany2.zap.
-- Review ZapBenchMany2.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("ZapBenchMany2", {
	Event051Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event051Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event052Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event052Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event053Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event053Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event054Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event054Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event055Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event055Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event056Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event056Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event057Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event057Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event058Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event058Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event059Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event059Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event060Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event060Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event061Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event061Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event062Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event062Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event063Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event063Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event064Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event064Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event065Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event065Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event066Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event066Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event067Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event067Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event068Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event068Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event069Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event069Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event070Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event070Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event071Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event071Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event072Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event072Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event073Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event073Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event074Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event074Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event075Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event075Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event076Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event076Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event077Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event077Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event078Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event078Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event079Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event079Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event080Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event080Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event081Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event081Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event082Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event082Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event083Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event083Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event084Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event084Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event085Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event085Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event086Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event086Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event087Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event087Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event088Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event088Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event089Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event089Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event090Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event090Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event091Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event091Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event092Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event092Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event093Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event093Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event094Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event094Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event095Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event095Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event096Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event096Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event097Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event097Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event098Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event098Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event099Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event099Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event100Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event100Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
})
