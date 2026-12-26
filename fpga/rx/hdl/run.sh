#!/bin/bash
# run.sh FILE.i16 [PACE]: simulate the receiver in GHDL and compare every soft value, estimate, decode and frame with the whole-number model
set -e; F=$(realpath "$1"); cd "$(dirname "$0")"; P=${2:-0}; W=../../build/ghdl; mkdir -p $W; N=$(basename "$F" .i16)_$P
[ -n "$NOCOMP" ] || for f in rx_rom rx_demod rx_acq rx_frame rx_core tb_core; do ghdl -a --std=93 --workdir=$W $f.vhd; done
../../build/rx_fix raw=1 dump=8 < "$F" > $W/$N.mhex 2> $W/$N.mlog
ghdl -r --std=93 --workdir=$W tb_core -gFIN="$F" -gFOUT=$W/$N.log -gPACE=$P --ieee-asserts=disable 2>&1 | grep -v '^$' | sed 's/.*note): //'
for k in S E F; do grep "^$k" $W/$N.log > $W/$N.a || true; grep "^$k" $W/$N.mlog > $W/$N.b || true; cmp -s $W/$N.a $W/$N.b && echo "$k: $(wc -l < $W/$N.a) lines identical" || { echo "$k: DIFFERENT ($(wc -l < $W/$N.a) / $(wc -l < $W/$N.b) lines), first:"; diff $W/$N.a $W/$N.b | head -4; }; done
cmp -s $W/$N.log.hex $W/$N.mhex && echo "frames: $(wc -l < $W/$N.mhex) identical" || echo "frames: DIFFERENT $(wc -l < $W/$N.log.hex) / $(wc -l < $W/$N.mhex)"
