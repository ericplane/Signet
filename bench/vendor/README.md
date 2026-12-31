# Vendored libraries

This folder holds the source of every library that the benchmark compares ([bench/README.md](../README.md)). They are
copies, so that a run can be repeated later with exactly the same code. None of them is part of the Signet package.

Each library has its own folder. In the benchmark place that folder is `ReplicatedStorage.Bench.Vendor.<Folder>`.
`manifest.json` records version, commit and, for release files, the SHA-256. `bench/tools/vendor.py` writes both.

## Libraries

Every licence is in the library's folder. For packages from Wally it lies inside `_Index`, one for each package.

| Folder | Library and version | Taken from | Licence |
|---|---|---|---|
| `BitNet` | BitNet 3.3.0, commit `f16394b` | https://github.com/minecoiii2/bitnet | MIT |
| `BridgeNet2` | BridgeNet2 1.0.0 | Wally `ffrostflame/bridgenet2`, https://github.com/ffrostfall/BridgeNet2 | MIT |
| `ByteNet` | ByteNet 0.4.6, commit `92addc1` | https://github.com/ffrostfall/ByteNet | MIT |
| `ByteNetMax` | ByteNet Max 0.2.7, commit `8a4eb6b` | https://github.com/Elitriare/ByteNet-Max | MIT |
| `Comm` | Comm 1.0.1 | Wally `sleitnick/comm`, https://github.com/Sleitnick/RbxUtil | MIT |
| `Courier` | Courier 0.3.2, tag `v0.3.2` (the runtime) | https://github.com/XoifaiI/Courier | MIT |
| `Jolt` | Jolt 4.4.1, commit `7b0b46f` | https://github.com/ToriumSlurs/Jolt | MIT |
| `Lync` | Lync 4.0.3, commit `3dbcbd3` | https://github.com/Axp3cter/Lync | MIT |
| `NetRay` | NetRay 1.1.6, commit `a5e35f6` | https://github.com/AstaWasTaken/NetRay | MIT |
| `Packet` | Packet 1.7, commit `ec86397` of a mirror | https://github.com/mrchigurh/Suphi-Packet | the author's own grant |
| `QuickNet` | QuickNet 0.4.0-beta, tag `v0.4.0-beta` | https://github.com/breadboardengineer1234/QuickNet | MIT |
| `RbxNet` | rbx-net 3.0.10 | npm `@rbxts/net`, https://github.com/roblox-aurora/rbx-net | MIT |
| `Red` | Red 2.3.2 | Wally `red-blox/red`, https://github.com/red-blox/Red | MIT |
| `Remo` | Remo 1.5.3 | Wally `littensy/remo`, https://github.com/littensy/remo | MIT |
| `Satset` | Satset 0.6.0, tag `v0.6.0` | https://github.com/bookek/satset | MIT |
| `Warp10` | Warp 1.0.14 | Wally `imezx/warp`, https://github.com/imezx/Warp | MIT |

Some of them need a word more:

- **Packet** is published on the Roblox Creator Store and has no licence file. Its author allows use, copying,
  changing and distribution for any purpose in the store's description. `Packet/LICENSE-NOTICE.md` quotes it.
- **RbxNet** exists for Luau only up to 3.0.7. This copy is the npm package of 3.0.10, put together with the runtime
  and the entry point of the Wally package, as the library's own build script does. `RbxNet/NOTICE.md` describes it.
- **Lync** and **Jolt** are the named release and later commits that changed only documentation.
- **NetRay** still calls itself 1.1.2 and 1.1.5 in its code. The commit is the one of the 1.1.6 release.
- **ByteNet Max** has an older upload on Wally with the higher number 1.0.0. The newest version is 0.2.7.
- **Satset** and **QuickNet** come from the model files of their GitHub releases, written out as source by
  `bench/tools/rbxm_extract.luau`. Such a file holds no licence, so the one from the repository lies beside it.

## Generated code

These libraries are compilers. Their schemas are in `bench/idl`, and the code they generated is in `bench/generated`,
each folder with its compiler's licence.

| Folder | Compiler | Source | Licence |
|---|---|---|---|
| `bench/generated/Blink` | Blink 0.18.9 | https://github.com/1Axen/blink | MIT |
| `bench/generated/BlinkBlox` | BlinkBlox 1.9.2 | https://github.com/XopoIII/BlinkBlox | MIT |
| `bench/generated/Courier` | Courier 0.3.2 | https://github.com/XoifaiI/Courier | MIT |
| `bench/generated/NetRayCompile` | NetRay Compile 0.2.1 | https://github.com/AstaWasTaken/NetRay-Compile | MIT |
| `bench/generated/Zap` | Zap 0.6.29 | https://github.com/red-blox/zap | MIT |

## Changes to the copies

Two, and neither changes how a library behaves or what it sends:

1. **ByteNet Max** names its folder in ReplicatedStorage `BytenetMaxStorage` instead of `BytenetStorage`. ByteNet uses
   the same name, and in one place a client could read the other library's table.
2. **BridgeNet2** depends on `ffrostflame/wally-instance-manager`, which has no licence. A module written for this
   benchmark, `bench/tools/shims/wally-instance-manager.luau`, takes its place and has the same three functions.

Packages from Wally are also cut down to what they put into a game, without their tests and documentation. When a
library needs a workaround, it is in its adapter in `bench/src/Adapters`, never here.

## Update a library

Use the latest stable release. A pre-release is acceptable only for a library below 1.0 that has never had a stable
one.

1. Change the version, commit or file name in `bench/tools/vendor.py`, and its entry in `NOTES` if it has one.
2. Fetch what the script reads. Its header and tables name the folders it expects:
   - `--libs`: a folder of git clones, named `<Owner>_<Repository>`
   - `--wally`: a folder with one small Wally project per package, after `wally install`
   - `--releases`: a folder with the release files
3. Rebuild that library only. The script deletes its folder, writes it again and updates `manifest.json`:

   ```sh
   python bench/tools/vendor.py --only Satset --releases path/to/releases
   ```

   Without `--only` it rebuilds everything and needs all three folders.
4. For a compiler, change the version in `bench/tools/gen_idl.sh` and the comments in `bench/idl`, then generate the
   code again. The script's header says where each compiler comes from:

   ```sh
   BLINK=... ZAP=... BLINKBLOX=... NETRAY=... COURIER=... bash bench/tools/gen_idl.sh
   lune run bench/tests/test_native_size.luau
   ```

5. Check that the licence file is there and still says the same.
6. Change the version in the library's adapter, in the tables of this file and in [bench/README.md](../README.md).
   Read the release notes for new limits, defaults and types, because the fairness rules apply to them too.
7. Build the place and run the library in the simulator, then in Studio.
