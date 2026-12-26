# Opulent Voice in an FPGA

Two separate pieces, both tested on a USRP B210:

1. **A compact receiver** (`rx/`): radio samples in, decoded 134-byte frames out. Our own VHDL.
2. **A fix for ORI's frame codec** (`opv-hdl-171-133-tailbiting.patch`): makes the VHDL encoder and decoder in `pluto_msk` work with the C++ modem.

## 1. Compact receiver

| | |
|---|---|
| Input | 16-bit I/Q, 8 samples per symbol (433.6 kS/s) |
| Clock | 128 clocks per sample (55.5 MHz) |
| Size on a Spartan-6 | 6,507 LUTs, 3,364 registers, 23 block RAMs, 10 DSP48 (synthesis estimate) |
| Finds by itself | carrier offset up to about ±5 kHz, symbol timing, signal level |

Received over the air: bladeRF x40 to B210, 3 m apart indoors, 925.5 MHz, bladeRF at its minimum transmit gain except where noted.

| B210 receive gain | Voice frames received exactly | Patched C++ receiver on the same samples |
|---|---|---|
| 50 (some bursts at transmit gain 24 and 30) | 300 of 300 | 300 |
| 40 | 100 of 100 | 100 |
| 34 | 96 of 100 | 96 |
| 28 | 0 of 100 | 0 |

In simulation it matches the patched C++ receiver down to 3 dB Es/N0 and stays close below that. How it works, how it was checked and what it cannot do: [rx/DESIGN.md](rx/DESIGN.md).

### Try it without a radio

Needs GHDL, a C++17 compiler, Python 3, numpy and scipy. From the top of the repository:

    ./get-modem.sh
    cd fpga && mkdir -p build
    g++ -std=c++17 -O2 rx/fix.cpp -o build/rx_fix
    python3 rx/gen.py 4 5 -3000 10 1 build/t1        # 4 frames, Es/N0 5 dB, -3000 Hz, 10 ppm, seed 1
    build/rx_fix < build/t1.iq                       # the whole-number model; compare with build/t1.ref
    rx/hdl/run.sh build/t1.i16                       # the VHDL against the model; takes several minutes

### On a B210

The image is the stock UHD 4.9.0.1 image plus the receiver, so the radio keeps working as usual. Building needs Xilinx ISE 14.7 with a licence for the XC6SLX150, and takes about half an hour.

    git clone --branch v4.9.0.1 https://github.com/EttusResearch/uhd.git ~/uhd_b210_opv
    b210/build_rx.sh ~/uhd_b210_opv                  # gives build/usrp_b210_opvrx.bin
    g++ -O2 -std=c++17 host/opv_b210_rx.cpp -o build/opv_b210_rx -luhd
    build/opv_b210_rx build/usrp_b210_opvrx.bin test < build/t1.i16
    build/opv_b210_rx build/usrp_b210_opvrx.bin live 925.5e6 50 30 TX/RX

- **Use a UHD clone made only for this.** The build script discards any changes under its `fpga/` folder.
- `test` sends the samples through UHD's user registers. No radio signal is involved.
- `live` only receives. This program never transmits.
- Nothing is flashed. UHD loads the image over USB, and unplugging the radio clears it.
- ISE settings of your own (licence file and so on) can go in `b210/local.sh`.

## 2. Codec fix

`conv_encoder_k7.vhd` and `viterbi_decoder_k7_soft.vhd` in ORI's `pluto_msk` use other generators than ORI's C++ modem (174/155 instead of 171/133) and start from zero instead of tail-biting. The VHDL decodes its own frames, so its own tests pass, but the two do not understand each other. Reported as [pluto_msk issue 41](https://github.com/OpenResearchInstitute/pluto_msk/issues/41).

Frames decoded correctly, simulated:

| Test | ORI's VHDL | generators fixed | full fix |
|---|---|---|---|
| no noise, C++ to VHDL, 96 frames | 0 | 35 | 96 |
| no noise, VHDL to C++, 96 frames | 0 | 27 | 96 |
| Es/N0 2 dB, C++ to VHDL, 200 frames | 0 | 87 | 200 |
| Es/N0 1 dB | 0 | 84 | 200 |
| Es/N0 0 dB | 0 | 68 | 175 (the C++ decoder: 175) |

The fix costs 6,336 more clocks per frame and 6,144 more bits of memory. On a B210 the fixed decoder gave the same result as the C++ decoder on 1,468 of 1,475 frames recorded off the air. The other 7 were damaged frames, on which the two decoders differ by a few bits.

Not covered: ORI's VHDL demodulator, timing and sync, Vivado, and Pluto hardware.

To repeat the simulation, after `get-modem.sh`:

    git clone https://github.com/OpenResearchInstitute/pluto_msk.git ../ref/pluto_msk && git -C ../ref/pluto_msk checkout 5774691
    python3 mkfix.py                                 # writes the changed files to build/
    g++ -std=c++17 -O2 -DWITH_DEC -I../build/opv-cxx-demod/src vec.cpp -o build/vec
    ./run.sh $PWD/build/vec 96 100                   # 96 frames, no noise

`b210/build.sh` builds a B210 image with only this decoder, and `host/opv_b210_dec.cpp` feeds it.

## Licences

Our own files are GPL-3.0 like the rest of this repository. Changes to other projects keep those projects' licences:

- `opv-hdl-171-133-tailbiting.patch`, `mkfix.py` and the files they produce: ORI `pluto_msk`, CERN-OHL-W-2.0.
- `b210/*.patch`: Ettus Research UHD, LGPL-3.0-or-later.
