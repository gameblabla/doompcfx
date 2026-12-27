#!/usr/bin/env bash
# bench.sh NAME "MAPS" [EXTRA] : snapshot the tree, build one disc per map in parallel, run each, summarise.
#   Lockstep: 2 tics a frame whatever a frame costs, so two builds draw the SAME 700
#   frames and the pixels are compared (BASE=NAME of an earlier run).  Env: BENCH_DIR
#   (results and work), SRC (other source tree), KEEP=1, EMU, EMUDIR.
#   Needs pcfxemu with pcfxemu-bench.patch, `make -f Makefile.headless PROFILE=1
#   PRGNAME=pcfx-prof-fast`, in $EMUDIR.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); S=${BENCH_DIR:-/tmp/doom-bench}; ROOT=${SRC:-$(cd "$HERE/../.." && pwd)}
LLVM=${V810_LLVM:-$ROOT/../pcfx_toolchain/toolchain/v810-llvm}; EMUDIR=${EMUDIR:-$S/emu}
NAME=$1; MAPS=$2; EXTRA=${3:-}
GFX=$(realpath "${LIBGAMEFX:-$ROOT/../pcfx_toolchain/vendor/libgamefx}"); WAD=$(realpath "${DOOM1WAD:-$ROOT/../doom1.wad}"); BIOS=${PCFX_BIOS_DIR:-$(dirname "$WAD")}
mkdir -p $S/r/$NAME
[ -e $S/tiny.wav ] || python3 -c "import wave,sys; w=wave.open(sys.argv[1],'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(44100); w.writeframes(bytes(4*44100*5)); w.close()" $S/tiny.wav
one() { m=$1; d=$S/w/$NAME.$m; rm -rf "$d"; mkdir -p $d/3DOMusic $d/sv
 (cd $ROOT && tar cf - --exclude=./build --exclude=src/generated/lbas.h --exclude=src/generated/cdda_tracks.h Makefile cdlink.txt include platform src tools assets generated) | tar xf - -C $d
 cp $S/tiny.wav $d/3DOMusic/Song1.wav; cp $S/tiny.wav $d/TRACK1.wav
 t0=$(date +%s.%N); mk() { make -C $d -j6 cd V810_LLVM=$LLVM DOOM1WAD=$WAD LIBGAMEFX=$GFX EXTRA="-DDEV_WARP -DDEV_WARP_MAP=$m -DDEV_BENCH_AUTOMOVE -DDEV_BENCH_FIRE -DDEV_BENCH_LOCKSTEP=2 $EXTRA" >>$S/r/$NAME/build.$m.log 2>&1; }; : >$S/r/$NAME/build.$m.log; mk || { grep -q "run make again" $S/r/$NAME/build.$m.log && mk; } || { grep -m5 -E "error|Error|overflow" $S/r/$NAME/build.$m.log; return 1; }
 t1=$(date +%s.%N); a=$($LLVM/bin/llvm-nm $d/build/doom_pcfx.elf | awk '$3=="_g_bench_mark"{print $1}')
 V810_PROF_PEN_OUT=$S/r/$NAME/$m.pen V810_PROF_OUT=$S/r/$NAME/$m.csv BENCH_MARK=$a BENCH_OUT=$S/r/$NAME/$m.fr $EMUDIR/${EMU:-pcfx-prof-fast} --bios-dir $BIOS --pcfx --auto-run --save-dir $d/sv --frames ${MAXF:-9000} $d/doom_pcfx.cue >/dev/null 2>$S/r/$NAME/$m.prof || true
 echo "E1M$m build $(echo "$t1-$t0"|bc) run $(echo "$(date +%s.%N)-$t1"|bc)"
 cp $d/build/doom_pcfx.elf $S/r/$NAME/$m.elf; cp $d/build/doom_pcfx.map $S/r/$NAME/$m.map; [ -n "${KEEP:-}" ] || rm -rf $d; }
p=(); for m in $MAPS; do one $m & p+=($!); done; rc=0; for x in "${p[@]}"; do wait $x || rc=1; done
python3 $HERE/bench_sum.py $NAME ${BASE:-}; exit $rc
