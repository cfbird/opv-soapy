# Compact Opulent Voice receiver

I/Q in at 8 samples per symbol (433.6 kS/s), 134-byte frames out, all in the FPGA. The VHDL is our own and contains no ORI code. How to run it: [../README.md](../README.md).

## Files

- `fix.cpp`: whole-number model, the reference. `hdl/rx_*.vhd` gives the same numbers, bit for bit.
- `hdl/`: `rx_demod` (gain, carrier, interpolation, correlators, loops), `rx_acq` (squaring, two FFTs, offset and timing), `rx_frame` (sync, ring memory, Viterbi, output), `rx_core` (top), `run.sh FILE.i16 [clocks per sample]` (GHDL against the model).
- `model.cpp`: first floating-point study. `rx_rate.cpp`: the patched C++ receiver at any sample rate. `gen.py`, `sweep.py`, `first.py`, `rate_test.py`: test signals and comparisons with the patched C++ receiver.
- `../b210/opv_rx_b210.vhd`, `build_rx.sh`, `uhd-v4.9.0.1-opvrx.patch`: B210 image. `../host/opv_b210_rx.cpp`: host program (receive only).

## How it works

1. Every 20 ms: add sample pairs, square, shift each tone's line to 0 Hz, sum by 4, 2048-point FFT, strongest pair within +-5 kHz. Gives offset (13.2 Hz steps) and symbol timing. Used 128 symbols later.
2. Remove the offset, interpolate on a straight line to 8 points per symbol, correlate with both tones in half-symbol sums. Early, on-time and late windows share those sums.
3. Timing loop, two carrier loops, both bit-parity streams into a 4096-symbol ring.
4. Sync search on both streams, measured against the stronger one. Up to 16 candidates. A frame starts a lock only if it decodes with agreement >= 0.871.
5. Serial tail-biting Viterbi, about 84,000 clocks per frame.

Needs about 128 clocks per sample: 55.5008 MHz. One multiplier in the demodulator, five in the acquisition.

## Size (XST estimate, Spartan-6)

6,507 LUTs, 3,364 registers, 23 block RAMs, 10 DSP48, 89 MHz.

Whole B210 image with the stock radio (two channels): 44,149 LUTs (47%), 162 of 180 DSP48, timing met at 61.44 MHz constraints.

## Proof

- Simulation: 8 cases (clean, 3 dB, 2 dB, near-silent, clipped, two off-air, one with a dropout; one at real speed, 128 clocks per sample): every soft value, estimate, decode and frame equals `fix.cpp`.
- B210 hardware, same 8 cases sent through user registers: frames and both checksums equal the model.
- B210 hardware, 29 off-air recordings (1,483 frames): every frame equal. One checksum differed at first: an estimate fell between the end of a frame and the end of its decoding, when the chip does not know yet that it is locked. `fix.cpp late=47` imitates the delay of the test mode and gives the chip's checksums for all 29. At real speed it is about 656 samples; the number of clean frames stays the same (1395).
- B210 live, receive only, 925.5 MHz, 30 s without a transmitter: no samples lost, no false signal.
- Over the air, 2026-12-25: 18 short bursts from a bladeRF x40, 3 m away. The results are in [../README.md](../README.md). In every run the chip and `fix.cpp` gave the same frames, and no samples were lost.
- At receive gain 28 and below the signal was under the noise. The B210's own noise doubles between gain 34 and 28, with the stock image too.
- A 915 MHz band filter on the B210 did not help here: phone and TV signals fell by 24 to 34 dB, but they had not been overloading the radio, and the wanted signal fell by 3.7 dB (part of that may be the antenna having moved).
- Input level: no loss down to a signal of about 2 steps; noise at receive gain 40 is 4.2 steps rms. Use gain 50 to 60.

## Against the patched C++ receiver

29 off-air recordings, clean frames: C++ at 40 samples/symbol 1394, C++ at 8 1414, this 1395 (1393 to 1408 for different start delays, no trend).
Simulated, 200 frames: equal down to 3 dB Es/N0; at 2.5 dB 192 against 195, at 2 dB 161 against 156, at 1.5 dB 69 against 76.
First frame after a preamble, 24 bursts each: equal within 1.

## Mistakes found on the way

- Summing by 8 before the FFT aliases the preamble's other lines: wrong offset, first frame lost. Sum by 4.
- Agreement must count the 96 extra Viterbi steps in the metric but not in the weight, else a lock one symbol off can pass.
- Sync matches must be measured against the stronger stream, else the weak one floods the candidate list.
- With almost no input, rounding looked like a signal: a minimum energy is now required.
- A frame shifted by 8, 16, 24, 128, 136 or 144 symbols nearly is a codeword and passes: three frames without a sync word now end the lock.

## Limits

- No sample buffer: the first 25 to 45 ms of a transmission are lost. Send a preamble frame first.
- False signal on noise about once in two hours (calculated); harmless, since a frame must still decode.
- No postamble handling yet.
