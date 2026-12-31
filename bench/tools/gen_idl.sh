#!/usr/bin/env bash
# Regenerates bench/generated/{Blink,Zap,BlinkBlox,NetRayCompile,Courier} from bench/idl/*.
#
# Compilers (Windows paths shown; any OS build of the same version works):
#   BLINK      Blink 0.18.9        rokit add 1Axen/blink@0.18.9   (or github.com/1Axen/blink/releases/tag/v0.18.9)
#   ZAP        Zap 0.6.29          github.com/red-blox/zap/releases/tag/v0.6.29 (zap.exe)
#   BLINKBLOX  BlinkBlox 1.9.2     github.com/XopoIII/BlinkBlox/releases/tag/v1.9.2 (blinkblox-windows-x86_64.tar.gz,
#                                  SHA-256 92fc82a32a33d10e9986d4cd9be60e11dbad9eb35d0398782c71064f02772cd1; its
#                                  blinkblox.exe SHA-256
#                                  92d9abae9ff0fd38cab796e2ff713d1b4de0d445ec93faabe897c2438aa8dc82)
#   NETRAY     NetRay Compile 0.2.1  github.com/AstaWasTaken/NetRay-Compile/releases/tag/v0.2.1
#                                  (NetRay-Compile-windows-x86_64.zip, SHA-256
#                                  241005189e3b6f2ba5d098d7ddafa9e8e11f8eeeaa68272445ccffa2c233f297; its
#                                  NetRay-Compile.exe SHA-256
#                                  05ce12866327c6e7d564ee2fdfe50741b063cbe5a49daed6c845fb83b580547b)
#   COURIER    Courier 0.3.2       github.com/XoifaiI/Courier/releases/tag/v0.3.2 (courier-v0.3.2-windows-x86_64.zip,
#                                  SHA-256 1fb1da6296f5d32a33d408e1727addbec7f4db7fe6b088f26858dd61223e2b56; its
#                                  courier.exe SHA-256 380ff9507d97c3b19fbdb7e11d5ae0e955ce2cd13c1e0c5f3556d697de62dd3a)
# BlinkBlox, NetRay Compile and Courier default to .cache/tools/blinkblox.exe, .cache/tools/NetRay-Compile.exe and
# .cache/tools/courier.exe when those exist. Zap writes its declarations in hash order, so a regeneration may reorder
# Zap's output without changing it.
#
# Every generated module must fit the native code ceiling of one module with room to
# spare: Roblox compiles a module's whole native code into one block, and a module over
# it runs interpreted whatever else is loaded. The bench allows 85 % of Studio's ceiling
# (bench/tests/test_native_size.luau), so S11's 200 events are split where one schema
# would be over it.
#
# Blink: S11 is BenchMany1.blink and BenchMany2.blink (Event001-050, Event051-100 ->
# generated/Blink/Many1, Many2). S1-S10 and S12 are in Bench.blink.
#
# Zap: S9-S10 are in BenchWork.zap (-> generated/Zap/Work) and S12 in BenchState.zap (->
# generated/Zap/State), so that they add no branches to the decode of S1-S8 in Bench.zap
# (see BenchWork.zap). S11 is BenchMany1.zap and BenchMany2.zap (-> generated/Zap/Many1,
# Many2).
#
# NetRay Compile: S10 (Instance passthrough) is BenchRefs.netray.idl (->
# generated/NetRayCompile/Refs), so the passthrough tables stay out of S1-S8's channel.
# S11's 200 directional events are BenchMany1.netray.idl and BenchMany2.netray.idl
# (Event001-050, Event051-100 -> generated/NetRayCompile/Many1, Many2), and S12 is
# BenchState.netray.idl (-> generated/NetRayCompile/State). The compiler also writes
# Schema.idl (a copy of the schema) and CompileInfo.txt (its version and options) beside
# the modules. The bench keeps neither: Rojo would put the .txt into the place as a
# StringValue.
#
# BlinkBlox: S11 is BenchBloxMany.blink (-> generated/BlinkBlox/Many) and S12
# BenchBloxState.blink (-> generated/BlinkBlox/State), schemas of their own as those
# files explain.
#
# Courier: the folder bench/idl/Courier is one schema (its .courier files compile as one unit) -> generated/Courier
# (Server.luau, Client.luau and Types.luau). `--runtime` makes the generated modules require the runtime vendored in
# bench/vendor/Courier (ReplicatedStorage.Bench.Vendor.Courier.Courier) instead of bundling a copy; the copy the
# compiler would bundle is byte-identical to it (compiled from the same tag). Always pass the input and output: a
# bare `courier` compiles every schema folder under the working directory into itself.
#
# Usage: BLINK=... ZAP=... BLINKBLOX=... NETRAY=... COURIER=... bash bench/tools/gen_idl.sh
#        bash bench/tools/gen_idl.sh --check courier    regenerate Courier's code into a temporary folder and fail
#                                                        unless it is byte-identical to bench/generated/Courier
#                                                        (and the vendored runtime to the compiler's bundled copy)
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tools="$here/../.cache/tools"
BLINK="${BLINK:-$HOME/.rokit/tool-storage/1axen/blink/0.18.9/blink.exe}"
ZAP="${ZAP:-zap}"
if [ -z "${BLINKBLOX:-}" ]; then
	if [ -x "$tools/blinkblox.exe" ]; then BLINKBLOX="$tools/blinkblox.exe"; else BLINKBLOX=blinkblox; fi
fi
if [ -z "${NETRAY:-}" ]; then
	if [ -x "$tools/NetRay-Compile.exe" ]; then NETRAY="$tools/NetRay-Compile.exe"; else NETRAY=NetRay-Compile; fi
fi
if [ -z "${COURIER:-}" ]; then
	if [ -x "$tools/courier.exe" ]; then COURIER="$tools/courier.exe"; else COURIER=courier; fi
fi
COURIER_RUNTIME="ReplicatedStorage.Bench.Vendor.Courier.Courier"

netray() {
	mkdir -p "$2"
	"$NETRAY" compile "$1" --out-dir "$2"
	rm -f "$2/Schema.idl" "$2/CompileInfo.txt"
}

# --check courier: regenerate into a temporary folder and compare (nothing in bench/ is written)
if [ "${1:-}" = "--check" ]; then
	[ "${2:-}" = "courier" ] || { echo "usage: gen_idl.sh --check courier" >&2; exit 2; }
	scratch="$(mktemp -d)"
	trap 'rm -rf "$scratch"' EXIT
	"$COURIER" --runtime "$COURIER_RUNTIME" "$here/idl/Courier" "$scratch/Courier" > /dev/null
	"$COURIER" "$here/idl/Courier" "$scratch/Bundled" > /dev/null
	status=0
	for file in Server.luau Client.luau Types.luau; do
		if ! cmp -s "$scratch/Courier/$file" "$here/generated/Courier/$file"; then
			echo "generated/Courier/$file differs from a fresh compile of idl/Courier" >&2
			status=1
		fi
	done
	for file in init.luau Event.luau Future.luau Runner.luau Timeouts.luau; do
		if ! cmp -s "$scratch/Bundled/Courier/$file" "$here/vendor/Courier/Courier/$file"; then
			echo "vendor/Courier/Courier/$file differs from the runtime the compiler bundles" >&2
			status=1
		fi
	done
	if [ "$status" = 0 ]; then echo "Courier: generated code and vendored runtime match the compiler"; fi
	exit "$status"
fi

cd "$here/idl"
mkdir -p ../generated/Blink ../generated/Zap ../generated/BlinkBlox ../generated/NetRayCompile ../generated/Courier
"$BLINK" Bench.blink -y
for part in 1 2; do
	mkdir -p "../generated/Blink/Many$part"
	"$BLINK" "BenchMany$part.blink" -y
done
"$ZAP" Bench.zap
mkdir -p ../generated/Zap/Work
"$ZAP" BenchWork.zap
for part in 1 2; do
	mkdir -p "../generated/Zap/Many$part"
	"$ZAP" "BenchMany$part.zap"
done
mkdir -p ../generated/Zap/State
"$ZAP" BenchState.zap
"$BLINKBLOX" BenchBlox.blink -y
mkdir -p ../generated/BlinkBlox/Many
"$BLINKBLOX" BenchBloxMany.blink -y
mkdir -p ../generated/BlinkBlox/State
"$BLINKBLOX" BenchBloxState.blink -y
netray Bench.netray.idl ../generated/NetRayCompile
netray BenchRefs.netray.idl ../generated/NetRayCompile/Refs
for part in 1 2; do
	netray "BenchMany$part.netray.idl" "../generated/NetRayCompile/Many$part"
done
netray BenchState.netray.idl ../generated/NetRayCompile/State
"$COURIER" --runtime "$COURIER_RUNTIME" Courier ../generated/Courier
echo "generated:"
ls -la ../generated/*
