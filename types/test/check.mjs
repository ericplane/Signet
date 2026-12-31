// Checks the typings of @rbxts/signet and @rbxts/signet-guards.
//
//     cd types/test && npm install && npm run check
//     node check.mjs --package <dir>     a staged npm package (scripts/release/stage.py)
//
// 1. tsc: src/valid.ts has no diagnostics, and every `@ts-expect-error` in
//    src/invalid.ts is used. An unused one is an error, so each marked line must really
//    fail. Diagnostics inside node_modules do not count: @rbxts/types has some of its own.
// 2. roblox-ts: valid.ts compiles against an installed copy of the package that is laid
//    out like the published one. The output uses dot calls for faces and constructors, and
//    colon calls for objects.
// 3. The import: the package ships its own default.project.json, so Rojo names its
//    instance after that project, and roblox-ts must import it by the same name. When Rojo
//    is installed, its tree of rbxts.project.json must hold a ModuleScript exactly there.
// 4. The surface: the values that index.d.ts declares on Signet, Signet.T and the Server,
//    Client and Debug tables are exactly the public names at runtime. surface.luau loads
//    Signet under Lune. Without Lune the step is skipped with a note.
//
// SignetGuards takes part in each step: src/guards*.ts in step 1, src/guards.ts against a
// stub of its package in step 2, its instance in step 3. In step 4 the functions it
// declares must be the `function Guards.X` of guards/init.luau.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(here, "../..");
const node = process.execPath;
const failures = [];
const notes = [];

const packageFlag = process.argv.indexOf("--package");
const packageDir = packageFlag >= 0 ? path.resolve(process.argv[packageFlag + 1] ?? "") : null;
if (packageDir && !fs.existsSync(path.join(packageDir, "package.json"))) {
	console.error(`--package ${packageDir}: no package.json there`);
	process.exit(2);
}

function run(program, args, options = {}) {
	try {
		return {
			ok: true,
			out: execFileSync(program, args, { cwd: here, encoding: "utf8", stdio: "pipe", ...options }),
		};
	} catch (error) {
		return { ok: false, out: `${error.stdout ?? ""}${error.stderr ?? ""}${error.code === "ENOENT" ? "ENOENT" : ""}` };
	}
}

// 1. tsc
const tsc = run(node, [path.join(here, "node_modules/typescript/bin/tsc"), "-p", "tsconfig.json"]);
const ours = tsc.out
	.split(/\r?\n/)
	.filter((line) => /error TS\d+/.test(line) && !line.includes("node_modules"));
if (ours.length > 0) {
	failures.push(`tsc reported ${ours.length} diagnostic(s):\n${ours.join("\n")}`);
}

// 2. roblox-ts against an installed copy of the package
const installed = path.join(here, "node_modules/@rbxts/signet");
fs.rmSync(installed, { recursive: true, force: true });
if (packageDir) {
	fs.cpSync(packageDir, installed, { recursive: true });
	notes.push(`package: ${packageDir}`);
} else {
	// A stub with the published layout: the real manifest, declarations and project file,
	// and an empty module.
	fs.mkdirSync(path.join(installed, "src"), { recursive: true });
	fs.copyFileSync(path.join(here, "../index.d.ts"), path.join(installed, "index.d.ts"));
	fs.copyFileSync(path.join(here, "../package.json"), path.join(installed, "package.json"));
	fs.copyFileSync(path.join(repo, "default.project.json"), path.join(installed, "default.project.json"));
	fs.writeFileSync(path.join(installed, "src/init.luau"), "return {}\n");
}
const projectFile = path.join(installed, "default.project.json");
const instanceName = fs.existsSync(projectFile) ? JSON.parse(fs.readFileSync(projectFile, "utf8")).name : null;

// The package of SignetGuards as it would be published: its manifest and declarations, a
// project that names it, and an empty module.
const GUARDS = "SignetGuards";
const installedGuards = path.join(here, "node_modules/@rbxts/signet-guards");
fs.rmSync(installedGuards, { recursive: true, force: true });
fs.mkdirSync(path.join(installedGuards, "src"), { recursive: true });
for (const file of ["index.d.ts", "package.json"]) {
	fs.copyFileSync(path.join(here, "../guards", file), path.join(installedGuards, file));
}
fs.writeFileSync(
	path.join(installedGuards, "default.project.json"),
	JSON.stringify({ name: GUARDS, tree: { $path: "src" } }),
);
fs.writeFileSync(path.join(installedGuards, "src/init.luau"), "return {}\n");

fs.rmSync(path.join(here, "out"), { recursive: true, force: true });
const rbxtsc = run(node, [
	path.join(here, "node_modules/roblox-ts/out/CLI/cli.js"),
	"-p",
	"tsconfig.rbxts.json",
	"--type",
	"game",
	"--rojo",
	"rbxts.project.json",
	"--includePath",
	"include",
	"--luau",
]);
if (!rbxtsc.ok) {
	failures.push(`roblox-ts failed:\n${rbxtsc.out}`);
} else {
	const importPath = instanceName
		? `"node_modules", "@rbxts", "${instanceName}")`
		: `"node_modules", "@rbxts", "signet", "src")`;
	const expected = {
		"valid.luau": [
			[importPath, "the import names the package's Rojo instance"],
			["combat.Hit.Fire({", "faces compile as dot calls"],
			["combat.Move.Fire(Vector3.zero, 16, true)", "tuple faces keep positional arguments"],
			["combat.Ready.Fire()", "a t.None payload may be omitted"],
			["Signet.ToServerArgs(function(position, speed, sprinting) end", "constructors are dot calls"],
			["t.Rotation(7)", "codec constructors are dot calls"],
			["connection:Disconnect()", "Connection methods are colon calls"],
			["token:Cancel()", "CancelToken methods are colon calls"],
			["lobby:Add(player)", "Group methods are colon calls"],
			["Signet.Client.WaitReady(5)", "lifecycle API is a dot call"],
		],
		"guards.luau": [
			[`"node_modules", "@rbxts", "${GUARDS}")`, "the import names the package's Rojo instance"],
			["SignetGuards.Cooldown(0.5)", "guard constructors are dot calls"],
			["SignetGuards.For(arena.Cast)", "For is a dot call"],
			["cast.Unique(function(_, c)", "kit members are dot calls"],
			['return false, "stunned"', "a reason is a second return value"],
			["return speed(p, to, sprinting)", "a wrapper returns all that a guard answers"],
		],
	};
	for (const [file, expectations] of Object.entries(expected)) {
		const emitted = fs.readFileSync(path.join(here, "out", file), "utf8");
		for (const [needle, why] of expectations) {
			if (!emitted.includes(needle)) {
				failures.push(`roblox-ts output (${file}) is missing \`${needle}\` (${why})`);
			}
		}
	}
}

// A tool from the environment variable, from rokit's storage at the version that
// rokit.toml pins, or by its bare name on PATH.
function findTool(name, envName) {
	if (process.env[envName]) return process.env[envName];
	try {
		const pattern = new RegExp(`^${name}\\s*=\\s*"([^/]+)/[^@]+@([^"]+)"`, "m");
		const pin = fs.readFileSync(path.join(repo, "rokit.toml"), "utf8").match(pattern);
		if (pin) {
			const exe = process.platform === "win32" ? `${name}.exe` : name;
			const candidate = path.join(os.homedir(), ".rokit/tool-storage", pin[1].toLowerCase(), name, pin[2], exe);
			if (fs.existsSync(candidate)) return candidate;
		}
	} catch {
		// Without a rokit.toml the tool comes from PATH.
	}
	return name;
}

// 3. Rojo's view of the same tree
if (instanceName) {
	const sourcemap = path.join(here, "sourcemap.json");
	const rojo = run(findTool("rojo", "ROJO"), ["sourcemap", "rbxts.project.json", "--output", sourcemap]);
	if (!rojo.ok && rojo.out.includes("ENOENT")) {
		notes.push("Rojo not found: the tree resolution check was skipped");
	} else if (!rojo.ok) {
		failures.push(`rojo sourcemap rbxts.project.json failed:\n${rojo.out}`);
	} else {
		const tree = JSON.parse(fs.readFileSync(sourcemap, "utf8"));
		for (const instance of [instanceName, GUARDS]) {
			let cursor = tree;
			for (const name of ["ReplicatedStorage", "rbxts_include", "node_modules", "@rbxts", instance]) {
				cursor = cursor?.children?.find((child) => child.name === name);
			}
			if (cursor?.className !== "ModuleScript") {
				failures.push(`Rojo has no ModuleScript at rbxts_include.node_modules["@rbxts"].${instance}`);
			} else {
				notes.push(`Rojo syncs the package as ModuleScript @rbxts.${instance}`);
			}
		}
	}
}

// 4. Every value that index.d.ts declares exists at runtime, and every public name at
// runtime is declared. Names that start with "_" are internal.
function declaredValues(file) {
	const config = ts.readConfigFile(path.join(here, "tsconfig.json"), ts.sys.readFile);
	const parsed = ts.parseJsonConfigFileContent(config.config, ts.sys, here);
	const indexFile = path.resolve(here, file);
	const program = ts.createProgram([indexFile], parsed.options);
	const checker = program.getTypeChecker();
	const source = program.getSourceFile(indexFile);
	const members = checker.getExportsOfModule(checker.getSymbolAtLocation(source));
	const valueFlags = ts.SymbolFlags.Variable | ts.SymbolFlags.Function;
	return { checker, source, values: members.filter((symbol) => symbol.flags & valueFlags) };
}
function declaredSurface() {
	const { checker, source, values } = declaredValues("../index.d.ts");
	const surface = { Signet: values.map((symbol) => symbol.name).sort() };
	for (const name of ["T", "Server", "Client", "Debug"]) {
		const symbol = values.find((candidate) => candidate.name === name);
		if (!symbol) {
			failures.push(`index.d.ts declares no Signet.${name}`);
			continue;
		}
		const type = checker.getTypeOfSymbolAtLocation(symbol, source);
		surface[name] = checker
			.getPropertiesOfType(type)
			.map((property) => property.name)
			.sort();
	}
	return surface;
}
const declared = declaredSurface();
const declaredFile = path.join(here, "out", "declared-surface.json");
fs.mkdirSync(path.dirname(declaredFile), { recursive: true });
fs.writeFileSync(declaredFile, JSON.stringify(declared));
const surface = run(findTool("lune", "LUNE"), ["run", "types/test/surface", declaredFile], { cwd: repo });
if (!surface.ok && surface.out.includes("ENOENT")) {
	notes.push("Lune not found: the declared-vs-runtime surface check was skipped");
} else if (!surface.ok) {
	failures.push(`lune run types/test/surface failed:\n${surface.out}`);
} else {
	const runtime = JSON.parse(surface.out.trim().split(/\r?\n/).pop());
	let count = 0;
	for (const [object, names] of Object.entries(declared)) {
		const actual = runtime[object];
		if (!actual || actual.Missing) {
			failures.push(`runtime Signet has no ${object} table`);
			continue;
		}
		const missing = names.filter((name) => !actual.Has[name]);
		// An empty Luau table is encoded as {}.
		const keys = Array.isArray(actual.Keys) ? actual.Keys : [];
		const undeclared = keys.filter((name) => !names.includes(name));
		count += names.length;
		const label = object === "Signet" ? "Signet" : `Signet.${object}`;
		if (missing.length > 0) failures.push(`index.d.ts declares ${label}.{${missing.join(", ")}}, missing at runtime`);
		if (undeclared.length > 0) failures.push(`runtime ${label}.{${undeclared.join(", ")}} is not declared in index.d.ts`);
	}
	notes.push(`surface: ${count} declared names match the runtime (Signet, T, Server, Client, Debug)`);
}

// The same for SignetGuards: the functions that its index.d.ts declares against those that
// guards/init.luau defines.
const guards = declaredValues("../guards/index.d.ts").values.map((symbol) => symbol.name);
const guardsSource = fs.readFileSync(path.join(repo, "guards/init.luau"), "utf8");
const defined = [...guardsSource.matchAll(/^function Guards\.(\w+)/gm)].map((match) => match[1]);
const missingGuards = guards.filter((name) => !defined.includes(name));
const undeclaredGuards = defined.filter((name) => !guards.includes(name));
if (missingGuards.length > 0) {
	failures.push(`guards/index.d.ts declares ${GUARDS}.{${missingGuards.join(", ")}}, missing in guards/init.luau`);
}
if (undeclaredGuards.length > 0) {
	failures.push(`guards/init.luau defines ${GUARDS}.{${undeclaredGuards.join(", ")}}, not declared in guards/index.d.ts`);
}
notes.push(`surface: ${guards.length} declared ${GUARDS} functions match guards/init.luau`);

if (failures.length > 0) {
	console.error(failures.join("\n\n"));
	process.exit(1);
}
for (const note of notes) console.log(note);
console.log(
	"typings: PASS (tsc: valid.ts is clean and every marked line of invalid.ts fails; roblox-ts: calls and import; surface)",
);
