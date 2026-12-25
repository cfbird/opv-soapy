# opv-soapy

Runs ORI's [Opulent Voice](https://github.com/OpenResearchInstitute) modem on any SoapySDR radio (B210, bladeRF, LimeSDR and others), and carries a patch that lets the modem's live receiver work at much weaker signals.

**Status:** tested in simulation and over one 3 m indoor radio path at 925.5 MHz (see `notes/receiver.md`). Voice has not been tried on the air. This is an independent hobby project, not an ORI release.

## Contents

| Path | What it is |
|---|---|
| `opv-soapy/` | bridge between `opv-modem` and a radio, with a software channel for testing |
| `patches/` | changes to ORI's `opv-cxx-demod` (commit f12fddf) |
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

## Transmitting

Nothing is transmitted without `--allow-tx`. On the air this needs a licensed operator. Over a cable, use at least 40 dB of attenuation.

## Licence

GPL-3.0, the same as `opv-cxx-demod`.
