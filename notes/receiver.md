# The live receiver in opv-cxx-demod: what was wrong and what changed

Baseline: `opv-cxx-demod` commit f12fddf. Results are from simulation unless marked as over the air.
Es/N0 is per channel symbol (Eb/N0 is 3 dB higher). Noise per I or Q component is A*sqrt(20/(Es/N0)) at 40 samples per symbol, where A is the signal amplitude.

## What was wrong

1. **The default receiver (`-s`) is limited by its detector.** It measures the energy of each tone and ignores phase. Theory puts 10% frame loss at 8.2 dB, and the program matches that. Perfect sync barely helps.
2. **The live coherent receiver (`-s -c`) slips symbols.** Its early and late timing gates are half a sample apart, where the timing signal is almost zero. With timing held fixed, the same code decodes 300 of 300 frames at 4 dB.
3. **Good frames were refused.** The score limit for accepting a frame (1072) is lower than what correct frames score below about 6 dB.
4. **No frequency estimate.** With a 1500 Hz offset, about 30 to 60 frames passed before the first good one.
5. **False sync hides the real one.** A chance match in noise or data held the search for several frames.

## What the patch does

- Timing: gates half a symbol out, energy-difference detector, new loop gains, clock error limited to 100 ppm.
- Burst acquisition: squaring the signal leaves one line per tone. These give carrier offset (within 5 kHz), symbol timing and carrier phase before the first symbol is demodulated. `-A` turns it off.
- Framing: every possible sync is followed, and a frame is accepted only if its decoded form matches the received signal (score 0.87 or more). Correct frames score at least 0.92 at 3 dB. Wrong ones average 0.76 and rarely pass 0.85.
- A lock is dropped when the signal disappears.
- `opv-modem -R` now uses the coherent receiver. `OPV_NONCOHERENT=1` selects the original.

## Results

`tests/rx_sweep.py`, 200 frames sent, frames received exactly:

| Es/N0 | default | coherent, original | coherent, patched |
|---|---|---|---|
| 8 dB | 151 | 51 | 200 |
| 6 dB | 0 | 0 | 199 |
| 4 dB | 0 | 0 | 200 |
| 3 dB | 0 | 0 | 199 |
| 2 dB | 0 | 0 | 144 |

At 5 dB, offsets of 300, 1500, -3000 and 4800 Hz give 199 to 200 of 200.
The remaining bad frames at 2 and 3 dB are real frames with a few wrong bits (median 11 to 13 of 1072).

## Over the air, 2026-12-25

B210 to bladeRF x40 at 925.5 MHz, 3 m apart indoors, small 915 MHz antennas, a 3 dB pad at each radio. Four runs of 50 frames at each power.
All three receivers decoded the same recordings. The radios were 968 Hz apart in frequency.

| B210 gain setting | default | coherent, original | coherent, patched |
|---|---|---|---|
| 24 dB | 0 | 0 | 55 |
| 27 dB | 2 | 0 | 133 |
| 30 dB | 51 | 0 | 180 |
| 33 dB | 138 | 13 | 200 |
| 36 dB | 181 | 45 | 199 |

Frames received exactly, out of 200. The patched receiver needs about 6 dB less power for half the frames, close to the simulation.
Other signals share this band and come and go, so single runs vary a lot. Es/N0 was not measured.

## Headless receiver on a Raspberry Pi 5, 2026-12-25

Same radios, places and frequency, with the bladeRF on a Raspberry Pi 5 (4 GB, 64-bit Raspberry Pi OS Lite) decoding live at receive gain 40. Bursts of 100 frames.

| B210 gain setting | no filter | with filter |
|---|---|---|
| 21 dB | 5 of 200 | not run |
| 24 dB | 83 of 200 | 476 of 500 |
| 27 dB | 101 of 200 | 500 of 500 |
| 30 dB | 188 of 200 | 499 of 500 |
| 33 dB | 196 of 200 | 500 of 500 |

- **The filter** is a small passive 915 MHz band filter at the bladeRF input. Without it, the bladeRF clipped at 32 of 933 tunings between 300 MHz and 3.8 GHz at gain 40, mostly on cell and TV signals. With it, none clipped. The gain was about 6 dB, from few runs without the filter, which varied a lot (79 and 22 of 100 at the same setting).
- **Ten minutes** at 36 dB without the filter: 12,228 of 12,500 frames (97.8%), no lost samples.
- **Load:** `opv-demod` about 27% and `opv-soapy` about 8% of one core. The Pi peaked at 51 C indoors without throttling.
- **bladeRF library:** Debian's libbladeRF 2.5.0 lost about 1% of the samples with firmware 2.6.0 and FPGA 0.16.0. Building libbladeRF 2.6.0 and SoapyBladeRF 0.4.4 from source fixed it.
- **USB 2:** the bladeRF ran on a USB 2 link. The modem's 2.168 MS/s is fine there; a separate scan at 12 MS/s hung.

## Known limits

- Tested over one short indoor path only. ORI's own off-air recording, which live coherent could not decode, has not been tried.
- A burst sent without a preamble can lose its first frame (11 to 24 of 30 first frames received, depending on noise). ORI's modem sends a preamble, and no frames were lost with it in the end-to-end tests.
- Output is delayed by up to 20 ms, or 40 ms at the start of a transmission.
- CPU use of the coherent receiver rises by about 40%, to about a tenth of one desktop core. On a Raspberry Pi 5 it takes about a quarter of one core. Not measured on the smaller ARM processors ORI targets.
- Frames with uncorrected bit errors are still delivered, as in the original.
