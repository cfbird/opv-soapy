#!/bin/bash
# usage: run.sh VEC N ESN0_DB   (100 = no noise).  Compares ORI's VHDL as is, with the generators fixed, and fully fixed.
V=$1; N=$2; ES=$3; cd "$(dirname "$0")"; R=$PWD/../ref/pluto_msk/src; W=build/run-$ES; mkdir -p $W
$V gen $N 7 > $W/p; $V enc < $W/p > $W/c.bits; $V soft $ES 9 < $W/c.bits > $W/c.soft; $V dec < $W/c.soft > $W/cc.out
for d in ori taps fix; do ( S=$R; [ $d = ori ] || S=$PWD/build/$d; mkdir -p $W/$d; cd $W/$d
  ghdl -a --std=08 $S/conv_encoder_k7.vhd $R/ov_frame_encoder.vhd $S/viterbi_decoder_k7_soft.vhd $R/ov_frame_decoder_soft.vhd ../../../tb/tb_enc.vhd ../../../tb/tb_dec.vhd || exit
  q="--ieee-asserts=disable-at-0"
  ghdl -r --std=08 tb_enc -gfin=../p -gfout=h.bits $q; $V soft $ES 11 < h.bits > h.soft; $V dec < h.soft > hc.out
  split -n l/8 --additional-suffix=.in ../c.soft cs.; split -n l/8 --additional-suffix=.in h.soft hs.
  for i in cs.*.in hs.*.in; do echo $i; done | xargs -P 6 -I{} ghdl -r --std=08 tb_dec -gfin={} -gfout={}.out $q
  cat cs.*.out > ch.txt; cat hs.*.out > hh.txt; cut -d' ' -f1 ch.txt > ch.out; cut -d' ' -f1 hh.txt > hh.out ) & done; wait
echo "Es/N0 $ES dB, $N frames (sender -> receiver)"; printf '  %-22s ' "C++ -> C++"; $V cmp $W/p $W/cc.out
for d in ori taps fix; do case $d in ori) t="ORI VHDL as is";; taps) t="generators fixed";; fix) t="generators+tail-biting";; esac; echo "  $t:"
  printf '    %-20s ' "same bits as C++:"; cmp -s $W/c.bits $W/$d/h.bits && echo yes || echo no
  for x in "ch:C++ -> VHDL" "hc:VHDL -> C++" "hh:VHDL -> VHDL"; do printf '    %-20s ' "${x#*:}"; $V cmp $W/p $W/$d/${x%%:*}.out; done
  echo "    clocks per frame $(awk '{print $3}' $W/$d/ch.txt | sort -un | tail -1), largest path metric $(awk '{print $2}' $W/$d/ch.txt | sort -n | tail -1)"; done
