--!strict
-- Defines the record, lockfile and diagnostic types shared by the CLI tools.

export type NodeKind = string

-- Each frozen t.* value sets only the fields for its Kind in Shapes.SchemaNode.
export type Node = {
	Kind: NodeKind,
	Min: number?,
	Max: number?,
	Step: number?,
	Clamp: boolean?,
	MaxLength: number?,
	-- The Min option of t.String, t.Buffer, t.Array, t.Map and t.Set defaults to zero.
	MinLength: number?,
	Compact: boolean?, -- t.String option
	Values: { any }?,
	EnumName: string?,
	ClassName: string?,
	Component: Node?,
	Rotation: string?,
	Bits: number?,
	Position: Node?,
	Inner: Node?,
	Item: Node?,
	Key: Node?,
	Value: Node?,
	Fields: { [string]: Node }?,
	FieldOrder: { string }?,
	Cases: { [string]: Node }?,
	CaseOrder: { string }?,
	A: Node?,
	B: Node?,
	Ok: Node?,
	Err: Node?,
	Custom: { Id: string, MinSize: number, MaxSize: number }?,
	-- Fit can lower MaxLength when the converter chose it for an unbounded source type.
	Chosen: boolean?,
	-- The converter uses t.Unknown as a placeholder when it cannot read a type.
	Unresolved: boolean?,
	Scope: string?, -- t.Ticket
	LengthDefaulted: boolean?, -- triggers SECURITY_DEFAULT_MAX
	Policy: { Within: any?, Owner: string? }?, -- t.Ref
	-- A t.Refine wrapper keeps its inner schema's value type.
	Refine: string?,
	-- A Wrap of Signet's own, such as t.Uuid, and the Luau type of its values.
	Name: string?,
	Class: string?,
}

export type SizeInfo = {
	MinSize: number,
	MaxSize: number?,
	Refs: number,
	MaxRetained: number,
}

-- Of Shapes.CompiledCodec the CLI reads only Size.
export type Codec = { Size: SizeInfo }

export type Codecs = { C2S: Codec?, S2C: Codec? }

export type Options = {
	Delivery: string,
	Priority: string?,
	RateLimit: { PerSecond: number, Burst: number }?,
	RatePreset: string?,
	Hot: boolean?,
	Chunk: boolean?,
	Idempotent: boolean?,
	Delta: boolean?,
	AllowUnknown: boolean?,
	AllowCustom: boolean?,
}

export type MemberKind = "ToServer" | "ToClient" | "Duplex" | "Call" | "CallClient" | "Value"

export type Member = {
	Name: string,
	Path: string,
	FullName: string,
	Kind: MemberKind,
	Tuple: boolean,
	Arity: number,
	C2S: boolean,
	S2C: boolean,
	C2SIndex: number?,
	S2CIndex: number?,
	Options: Options,
	Schema: Node?,
	Args: { Node }?,
	RequestSchema: Node?,
	ResponseSchema: Node?,
	Payload: Codecs,
	Request: Codecs,
	Response: Codecs,
}

export type Define = {
	Name: string,
	Members: { Member },
	HashHex: string,
	Audience: string,
	ModuleName: string?,
	Units: number,
}

-- The CLI calls these modules through Net._Internal.
export type Internals = {
	Canon: { Text: (node: Node) -> string },
	-- Where Schema/Compile.DatagramCost is absent, Lock.DatagramCost uses the same
	-- formula.
	DatagramCost: ((codec: Codec, idBytes: number, lane: "U" | "V") -> number)?,
	Wire: { DatagramCheckU: number, DatagramCheckV: number, RefReserve: number, BudgetUnits: number },
	Version: { Package: string, Protocol: number, Lock: number },
}

export type LockEntry = {
	Path: string,
	Kind: string,
	C2S: number?,
	S2C: number?,
	Delivery: string,
	Schema: string,
	MinBytes: number,
	-- A payload containing t.Unknown uses that codec's own maximum instead.
	MaxBytes: number?,
	Refs: number,
	MaxRetained: number,
	DatagramFit: boolean?,
	RateLimit: string?,
	Audience: string,
}

export type LockDefine = { Hash: string, Entries: { LockEntry } }

export type LockFile = {
	LockVersion: number,
	Signet: string,
	Protocol: number,
	Defines: { [string]: LockDefine },
}

export type Severity = "Fail" | "Warn" | "Info"

export type Finding = {
	Severity: Severity,
	Code: string,
	Define: string?,
	Path: string?,
	Field: string?, -- payload field for a SECURITY_ finding
	Message: string,
}

return nil
