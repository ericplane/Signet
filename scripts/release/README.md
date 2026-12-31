# Release scripts

Staging and checks for every Signet release channel. Nothing here publishes: the scripts build the
exact files each registry receives into a scratch folder and validate them, so a release workflow only has to
upload what passed.
Wally and npm staging strips API documentation blocks from the packaged Luau files and preserves Studio tooltip summaries.

Wally and npm carry Signet and SignetGuards. The GitHub release carries the models of both, the CLI and
`SignetTest.rbxm`, the kit for tests, which is on no registry. pesde needs nothing of its own: it installs Wally's
packages (`pesde add wally#ericplane/signet`).

| Script | Does |
|---|---|
| `versions.py` | Version sync: `src/Version.luau`, `testkit/init.luau`, `wally.toml`, `guards/wally.toml`, `types/package.json`, `types/guards/package.json` and the install snippets in `README.md`, `docs/guide/getting-started.md`, `docs/guide/guards.md` and `docs/guide/cli.md` (its rokit pin) must agree. `--tag vX.Y.Z` also checks a release tag; `--set X.Y.Z` bumps them all. |
| `stage.py` | Stages and validates the Wally and npm packages, the GitHub release models and the CLI binaries, and writes the text of the GitHub release (below). `--smoke-cli dist --target <platform>` runs one staged binary on its own platform. |
| `test_release.py` | Unit tests for both (`python -m unittest discover -s scripts/release -p "test_*.py"`). |
| `templates/` | The README of the SignetGuards packages (`@VERSION` is filled in) and the NOTICE of the CLI binaries (`@LUNE`, the pinned Lune). |

Python 3.11+ (standard library only). `stage.py` runs `rojo` and `wally` (pinned in `rokit.toml`; found in rokit's
tool storage, on PATH, or through `ROJO` / `WALLY`), `lune` for the scratch game and the CLI binaries (`lune build`
downloads the pinned Lune's executable for each other platform), and `npm` / `node`.

## Cutting a release

Give the version a section in `CHANGELOG.md` (rename `## Unreleased` to `## 1.1.0`) and write there what a user should
know: that section becomes the text of the GitHub release. Then:

```sh
python scripts/release/versions.py --set 1.1.0       # bump every source, then review the diff
lune run lune/test-all                               # the full gate
python scripts/release/stage.py --tag v1.1.0         # stage + validate into .cache/release
```

`.cache/release/release-notes.md` then shows the release's text as GitHub will get it.

## What `stage.py` produces

The runtime package of every registry carries `NOTICE`: `src/Security` adapts MIT code, and that licence asks
that its text travels with every copy. SignetGuards holds none of it and carries `LICENSE` alone; staging fails when
either is otherwise.

| Folder / file | Registry | Contents and checks |
|---|---|---|
| `wally/signet/`, `wally/signet-<v>.zip` | Wally `ericplane/signet` | `src/`, `default.project.json`, `wally.toml`, `LICENSE`, `NOTICE`, `README.md`. `wally package --list` must list exactly the staged files; the archive must hold them byte for byte. |
| `wally/signet-guards/`, `wally/signet-guards-<v>.zip` | Wally `ericplane/signet-guards` | `guards/*.luau` under `src/`, a staged `default.project.json` and `wally.toml` (same metadata, `include` rewritten), `LICENSE`, README. Same checks, plus: the manifest declares **no dependencies** (SignetGuards never requires Signet). `guards/` may hold only `*.luau` modules (with an `init.luau`) and its `wally.toml`. |
| `npm/signet/`, `npm/rbxts-signet-<v>.tgz` | npm `@rbxts/signet` | `types/package.json`, `types/index.d.ts`, `src/`, `default.project.json`, `LICENSE`, `NOTICE`, `README.md`. `npm pack --dry-run` must list exactly the staged files; then the roblox-ts check (`types/test/check.mjs --package`) compiles against the staged package and checks that roblox-ts and Rojo agree on its instance (needs `npm install` in `types/test`). |
| `npm/signet-guards/`, `npm/rbxts-signet-guards-<v>.tgz` | npm `@rbxts/signet-guards` | `types/guards/package.json`, `types/guards/index.d.ts`, `guards/*.luau` under `src/`, a `default.project.json` named `SignetGuards`, `LICENSE`, README. `npm pack --dry-run` must list exactly the staged files; the manifest declares no dependencies. Its d.ts is type-checked with the main package by the roblox-ts check (`types/test/src/guards.ts`). |
| `github/Signet.rbxm`, `Signet.rbxmx`, `SignetGuards.rbxm`, `SignetTest.rbxm` | GitHub release | Built with Rojo from `default.project.json`, `guards.project.json` and `testkit.project.json`. Every script source is a repository file byte for byte, the two Boot scripts are RunContext Server / Client, and each `.rbxm` holds as many instances as its `.rbxmx` twin. |
| (scratch) | | **A game**: the two Wally archives are unpacked the way `wally install` lays them out (an `_Index` folder per package, link modules) and `SignetTest.rbxm` is mounted next to the `Signet` link, as the testing guide says. In the Lune host's Roblox world `signet lock` loads a define module through the links (SignetGuards on the Server realm only), and `signet fuzz` runs one of its members with that SignetTest. |
| `github/signet-<v>-<platform>.zip` (`linux-x86_64`, `linux-aarch64`, `macos-x86_64`, `macos-aarch64`, `windows-x86_64`, `windows-aarch64`) | GitHub release, installed by rokit as `ericplane/signet` | The `signet` binary (`signet.exe` on Windows, mode 0755), `LICENSE` and a `NOTICE` naming Lune (MPL-2.0) and its source. `lune/pack-cli.luau` packs `cli/signet.luau` and every file it requires into one Luau file, and `lune build --target` appends its bytecode to the pinned Lune's release executable for each platform; rokit picks the archive by the OS and architecture in its name and the binary by the repository's name. Lune caches other platforms' executables under no version (`~/.lune/target/<platform>`), so staging deletes those files first, and it builds only with the pinned Lune. Checks: each binary's format and machine (ELF, Mach-O or PE; x86_64 or aarch64) are its platform's, the six carry the same bytecode, and the one for this machine prints `signet <v> (Lune <pinned>+...)` and writes `cli/smoke.lock.json` byte for byte. |
| `cli/smoke.lock.json` | | The source CLI's lock of a scratch game on the repository's package: what every binary must write (the release workflow's `cli-smoke` job runs each on its own platform). |
| `release-notes.md` | the text of the GitHub release | The version's section of `CHANGELOG.md`, with every paragraph on one line and the links pointing at the files under the tag. Without `--tag`, a version that has no section yet gets no file. |
| `SHA256SUMS`, `manifest.json` | | Size and SHA-256 of every artifact. |
| `github/SHA256SUMS` | GitHub release | The SHA-256 of each GitHub asset by its own name, for `sha256sum --check` beside the downloads. |

Every Wally package's `default.project.json` is named after the package (`"signet"`): Rojo names a folder
that holds a `default.project.json` after the project, and Wally's link modules index `_Index[...]["signet"]`
(`wally package` renames it too; staging does it up front so the staged folder is what ships). The project keeps
`"emitLegacyScripts": false`, which is what gives the Boot scripts their run context.

## Publishing (for the workflows)

| Channel | Command, from the staged folder |
|---|---|
| Wally | `wally publish --project-path .cache/release/wally/signet` (then `.../signet-guards`) |
| npm | `npm publish ./.cache/release/npm/rbxts-signet-<v>.tgz` (then `rbxts-signet-guards-<v>.tgz`) |
| GitHub | `gh release create v<v> --notes-file .cache/release/release-notes.md` with `github/*` (models, CLI archives and their `SHA256SUMS`) |

`.github/workflows/release.yml` runs this on a `vX.Y.Z` tag: the full CI, `stage.py --tag` into `dist/`, each CLI
binary on its own platform (`stage.py --smoke-cli`, one runner per platform), then the GitHub release (models, CLI
archives, `github/SHA256SUMS`) and the Wally and npm publishes from the staged folders. Started by hand (Run
workflow), from a branch or a tag, it is a dry run that stops before the release; its artifact `release-staging` holds
everything a release would publish, the text of the GitHub release included. Each package has a publish job of its own,
so "Re-run failed jobs" finishes a release that stopped half way.

## Setting up the workflow, once

**GitHub.** Create an environment named `release` in the repository's settings. The publish jobs run in it: limit it to
tags named `v*`, and add required reviewers to approve each release by hand. On GitHub's free plan only a public
repository can have environments.

**Wally.** Run `wally login` and sign in with the GitHub account whose name is the scope (`ericplane`). It saves a token
in `~/.wally/auth.toml`, under `"https://api.wally.run/"`. Add this token to the environment as the secret
`WALLY_TOKEN`. A personal access token does not do: the registry asks GitHub whether its own login issued the token.

**npm.** There is no secret. Each package names the workflow as its trusted publisher, and npm accepts that only for a
package that exists. So publish an empty version `0.0.0` by hand first, from a folder with only a `package.json` and a
README, and then connect the package. This needs an account with two-factor authentication that is a member of the
[`@rbxts` organization](https://roblox-ts.com/join-org), and npm 11.15 or newer:

```sh
npm login
npm publish ./<folder> --access public
npm trust github @rbxts/signet --repo ericplane/Signet --file release.yml --env release --allow-publish
```

Do this for `@rbxts/signet-guards` too, and on the day of the release: npm drops a new connection that has not published
within 48 hours. After its first release the connection stays.
