--!strict
-- Converted by `signet convert --from zap` from bench/idl/BenchMany1.zap.
-- Review ZapBenchMany1.migration.md before shipping: every client-reachable definition needs a
-- confirmed RateLimit and a Guard or server authority.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Net = require(ReplicatedStorage.Packages.Signet)
local t = Net.T

return Net.Define("ZapBenchMany1", {
	Event001Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event001Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event002Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event002Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event003Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event003Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event004Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event004Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event005Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event005Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event006Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event006Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event007Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event007Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event008Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event008Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event009Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event009Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event010Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event010Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event011Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event011Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event012Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event012Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event013Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event013Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event014Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event014Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event015Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event015Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event016Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event016Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event017Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event017Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event018Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event018Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event019Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event019Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event020Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event020Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event021Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event021Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event022Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event022Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event023Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event023Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event024Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event024Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event025Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event025Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event026Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event026Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event027Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event027Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event028Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event028Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event029Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event029Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event030Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event030Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event031Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event031Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event032Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event032Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event033Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event033Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event034Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event034Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event035Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event035Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event036Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event036Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event037Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event037Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event038Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event038Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event039Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event039Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event040Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event040Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event041Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event041Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event042Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event042Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event043Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event043Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event044Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event044Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event045Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event045Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event046Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event046Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event047Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event047Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event048Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event048Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event049Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event049Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
	Event050Down = Net.ToClient({
		a = t.U16,
		b = t.F32,
	}),
	Event050Up = Net.ToServer({
		a = t.U16,
		b = t.F32,
	}, { RateLimit = "Default" }),
})
