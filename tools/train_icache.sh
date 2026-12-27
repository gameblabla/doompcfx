#!/usr/bin/env bash
# Regenerate platform/icache.ld: trace instruction fetches of the scripted
# automove+fire route on several maps, then solve one function placement for the
# V810's 1 KiB direct-mapped icache that suits all of them.
#   tools/train_icache.sh ["6 1 3 5"] [solver seconds=30]
# Works in private copies under $TMPDIR (~700 MB); only platform/icache.ld is
# written.  Re-measure afterwards: a new layout is not always a faster one.
set -euo pipefail
MAPS=${1:-6 1 3 5} SECS=${2:-30}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
KIT=$(realpath "${PCFX_TOOLKIT_ROOT:-$ROOT/../pcfx_toolchain}")
LLVM=$(realpath "${V810_LLVM:-$KIT/toolchain/v810-llvm}")
SYSROOT=$(realpath "${V810_SYSROOT:-$KIT/toolchain/v810-sysroot}")
GFX=$(realpath "${LIBGAMEFX:-$KIT/vendor/libgamefx}")
WAD=$(realpath "${DOOM1WAD:-$ROOT/../doom1.wad}")
export PCFX_BIOS_DIR=${PCFX_BIOS_DIR:-$(realpath "$ROOT/..")}
W=$(mktemp -d "${TMPDIR:-/tmp}/doom_icache.XXXXXX"); trap 'rm -rf "$W"' EXIT
export PCFX_BUILD_DIR=$W/emu; mkdir -p "$W/emu"
one() {
    local d=$W/m$1
    mkdir -p "$d/src"
    (cd "$ROOT" && tar cf - --exclude=./build --exclude='./src/generated/lbas.h' Makefile cdlink.txt include platform src tools assets generated) | tar xf - -C "$d"
    ln -s "$ROOT/3DOMusic" "$d/3DOMusic"
    for f in "$ROOT"/jaguartc.wad "$ROOT"/TRACK1.wav; do [ ! -e "$f" ] || ln -s "$f" "$d/"; done
    make -C "$d" -j4 cd DOOM1WAD="$WAD" LIBGAMEFX="$GFX" V810_LLVM="$LLVM" V810_SYSROOT="$SYSROOT" \
        EXTRA="-DDEV_WARP -DDEV_WARP_MAP=$1 -DDEV_BENCH_AUTOMOVE -DDEV_BENCH_FIRE" >"$W/m$1.log" 2>&1 ||
        { tail -5 "$W/m$1.log" >&2; return 1; }
    local at p=()
    for at in 3000 4000 5000; do
        "$KIT/tools/icache/mktrace.sh" "$d/doom_pcfx.cue" "$W/t$1.$at" $at 24 4000000 & p+=($!)
    done
    for at in "${p[@]}"; do wait "$at"; done
}
pids=(); for m in $MAPS; do one "$m" & pids+=($!); done
for p in "${pids[@]}"; do wait "$p"; done
IN=(); for m in $MAPS; do for at in 3000 4000 5000; do IN+=(--in "$W/m$m/build/doom_pcfx.map:$W/t$m.$at"); done; done
V810_READELF=$LLVM/bin/llvm-readelf V810_OBJDUMP=$LLVM/bin/llvm-objdump \
    python3 -I "$KIT/tools/icache/layout.py" "${IN[@]}" -o "$W/icache.ld" --seconds "$SECS" | grep -E 'RESULT|trace [0-9]|wrote'
cp "$W/icache.ld" "$ROOT/platform/icache.ld"
