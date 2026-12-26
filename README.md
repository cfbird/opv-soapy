# opv-soapy

Runs ORI's [Opulent Voice](https://github.com/OpenResearchInstitute) modem on any SoapySDR radio (B210, bladeRF, LimeSDR and others), and carries a patch that lets the modem's live receiver work at much weaker signals. It also has a complete Opulent Voice receiver in VHDL that runs inside a USRP B210.

**Status:** tested in simulation and over one 3 m indoor radio path at 925.5 MHz, including a headless Raspberry Pi 5 as the receiver and the B210's FPGA as the receiver. Longer distances and live voice on the air have not been tried. This is an independent hobby project, not an ORI release.

## Contents

| Path | What it is |
|---|---|
| `opv-soapy/` | bridge between `opv-modem` and a radio, with a software channel for testing |
| `patches/` | changes to ORI's `opv-cxx-demod` (commit f12fddf) |
| `field/` | portable receiver for a Raspberry Pi with a phone page, and remote start/stop of the transmitter ([how to use it](field/README.md)) |
| `fpga/` | receiver in VHDL for the B210, and a fix for ORI's VHDL codec ([overview and how to build](fpga/README.md)) |
| `tests/` | `rx_sweep.py`: noise and carrier offset; `rx_bursts.py`: transmissions that stop abruptly |
| `notes/receiver.md` | what was wrong in the receiver, what changed, what is still open |
| `get-modem.sh` | fetches ORI's modem and Interlocutor, patches and builds the modem in `build/` |

## Build and test

Needs a C++17 compiler, `libsoapysdr-dev`, Python 3 and numpy.

    ./get-modem.sh
    make -C opv-soapy
    python3 tests/rx_sweep.py
    python3 opv-soapy/test_sim.py       # needs Interlocutor's Python packages

## Receiver results (simulation, 200 frames sent)

| Es/N0 | ORI default receiver | ORI live coherent | patched coherent |
|---|---|---|---|
| 8 dB | 151 | 51 | 200 |
| 6 dB | 0 | 0 | 199 |
| 4 dB | 0 | 0 | 200 |
| 3 dB | 0 | 0 | 199 |
| 2 dB | 0 | 0 | 144 |

## On the air

B210 to bladeRF x40, 3 m apart indoors, with a Raspberry Pi 5 decoding live. Frames received exactly:

| B210 gain setting | no filter (of 200) | 915 MHz band filter on the receiver (of 500) |
|---|---|---|
| 24 dB | 83 (42%) | 476 (95%) |
| 27 dB | 101 (51%) | 500 (100%) |
| 30 dB | 188 (94%) | 499 (99.8%) |
| 33 dB | 196 (98%) | 500 (100%) |

Strong cell and TV signals were most likely overloading the bladeRF, so a filter is well worth having. Details, and a comparison with ORI's receivers on the same recordings, are in [notes/receiver.md](notes/receiver.md).

## Receiver in the FPGA

The B210's FPGA can decode Opulent Voice by itself: samples go in, finished frames come out, and the computer only reads the result. It uses about 7% of the B210's logic and leaves the normal radio functions in place.

bladeRF x40 to B210, 3 m apart indoors, decoded in the FPGA:

| B210 receive gain | Voice frames received exactly |
|---|---|
| 50 | 300 of 300 |
| 40 | 100 of 100 |
| 34 | 96 of 100 |
| 28 | 0 of 100 |

The patched C++ receiver got the same counts from the same samples. The start of a transmission (up to about 45 ms) is lost, so send a preamble frame first. More in [fpga/README.md](fpga/README.md).

## Transmitting

Nothing is transmitted without `--allow-tx`. On the air this needs a licensed operator. Over a cable, use at least 40 dB of attenuation.

## Licence

GPL-3.0, the same as `opv-cxx-demod`. Patches to other projects in `fpga/` keep those projects' licences, listed in [fpga/README.md](fpga/README.md).
