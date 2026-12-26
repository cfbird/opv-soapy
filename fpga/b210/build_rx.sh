#!/bin/bash
# Build the stock B210 image plus the compact Opulent Voice receiver.  Result: ../build/usrp_b210_opvrx.bin
# Nothing is flashed: UHD loads it over USB when given fpga=<file>; unplugging the radio clears it.
set -e; P=$(realpath "$(dirname "$0")/.."); T=$(realpath "${1:-$HOME/uhd_b210_opv}"); D=$T/fpga/usrp3/top/b200; set --
git -C "$T" checkout -q -- fpga; git -C "$T" apply "$P/b210/uhd-v4.9.0.1-opvrx.patch"
rm -rf "$D/opv" "$D/build" "$D/build-B210";   # never reuse an earlier result
mkdir -p "$D/opv"
for f in "$P"/rx/hdl/rx_*.vhd "$P/b210/opv_rx_b210.vhd"; do cp "$f" "$D/opv/"; done
sed -i 's|^\$(COREGEN_DSP_SRCS)$|$(COREGEN_DSP_SRCS) \\\n$(abspath $(wildcard opv/*.vhd))|' "$D/Makefile.b200.inc"
source "${XILINX_SETTINGS:-$HOME/Xilinx/14.7/ISE_DS/settings64.sh}" >/dev/null
[ -f "$P/b210/local.sh" ] && source "$P/b210/local.sh"     # your own ISE settings, if any
make -C "$D" B210; rm -f "$P"/build/usrp_b210_opvrx.*
for x in bin rpt twr syr; do cp "$D/build/usrp_b210_fpga.$x" "$P/build/usrp_b210_opvrx.$x"; done
grep -q "opv_rx_b210" "$P/build/usrp_b210_opvrx.syr" || { mv "$P/build/usrp_b210_opvrx.bin" "$P/build/usrp_b210_opvrx.NO_DECODER.bin"; echo "the decoder is not in this image"; exit 1; }
if ! grep -q "All constraints were met" "$P/build/usrp_b210_opvrx.twr"; then mv "$P/build/usrp_b210_opvrx.bin" "$P/build/usrp_b210_opvrx.TIMING_FAILED.bin"; grep -E "Timing errors:|constraints? not met" "$P/build/usrp_b210_opvrx.twr" | tail -3; exit 1; fi
echo "timing met"; grep -E 'Slice LUTs|occupied Slices|RAMB16|DSP48' "$P/build/usrp_b210_opvrx.rpt" | head
