-- The pinned luau-lsp definitions lack the whole-vector buffer functions used by
-- Codec/Ops.VectorIO.
declare buffer: typeof(buffer) & {
	readvectorf32x3: (b: buffer, offset: number) -> Vector3,
	writevectorf32x3: (b: buffer, offset: number, value: Vector3) -> (),
}
