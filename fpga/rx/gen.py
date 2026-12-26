#!/usr/bin/env python3
"""Test signal: gen.py FRAMES ESN0_DB OFFSET_HZ PPM SEED OUT  -> OUT.iq (complex64, 8 samples/symbol), OUT.i16 (the same as 16-bit I/Q) and OUT.ref (hex frames).  One preamble frame first."""
import os, subprocess, sys
import numpy as np
from scipy.signal import firwin, fftconvolve
N, es, hz, ppm, seed, out = int(sys.argv[1]), float(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4]), int(sys.argv[5]), sys.argv[6]
B = os.path.dirname(os.path.abspath(__file__)) + "/../../build/opv-cxx-demod/bin"; r = np.random.default_rng(seed)
F = [bytes.fromhex("00004b13d106bbaadd000000") + r.integers(0, 256, 122, dtype=np.uint8).tobytes() for _ in range(N)]
x = np.frombuffer(subprocess.run([B + "/opv-mod", "-R", "-P"], input=b"".join(F), capture_output=True, check=True).stdout, np.int16).reshape(-1, 2) / 32760
x = x[:, 0] + 1j * x[:, 1]
t = np.arange(int((len(x) - 41) / (1 + ppm * 1e-6))) * (1 + ppm * 1e-6) + r.uniform(0, 40); t = t[t < len(x) - 2]; i = t.astype(int)
y = (x[i] * (1 - t + i) + x[i + 1] * (t - i)) * np.exp(2j * np.pi * (hz / 2.168e6 * t + r.uniform()))
y = np.concatenate([np.zeros(r.integers(20000, 110000)), y, np.zeros(9000)])
y = y + 10 ** (-es / 20) * 20 ** .5 * (r.standard_normal(len(y)) + 1j * r.standard_normal(len(y)))
z = fftconvolve(y, firwin(81, 0.8 / 5), "same")[::5]
o = np.stack([z.real, z.imag], 1).astype(np.float32); o.tofile(out + ".iq"); np.clip(np.rint(o * 2000), -32767, 32767).astype(np.int16).tofile(out + ".i16"); open(out + ".ref", "w").write("".join(f.hex().upper() + "\n" for f in F))
