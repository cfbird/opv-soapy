#!/usr/bin/env python3
"""How low can the sample rate go?  Frames decoded by the patched C++ receiver (float) against samples per symbol.
Same noise density at every rate; carrier offset 700 Hz, clock error 5 ppm, random start.  Software only."""
import os, subprocess, sys
import numpy as np
from scipy.signal import firwin, fftconvolve
D = os.path.dirname(os.path.abspath(__file__)); B = D + "/../../build/opv-cxx-demod/bin"; R = D + "/../build/rx_rate"
N = int(sys.argv[1]) if len(sys.argv) > 1 else 200
rng = np.random.default_rng(1)
F = [bytes.fromhex("00004b13d106bbaadd000000") + rng.integers(0, 256, 122, dtype=np.uint8).tobytes() for _ in range(N)]
x = np.frombuffer(subprocess.run([B + "/opv-mod", "-R"], input=b"".join(F), capture_output=True, check=True).stdout, np.int16).reshape(-1, 2) / 32760
x = x[:, 0] + 1j * x[:, 1]; good = {f.hex().upper() for f in F}
print(f"{N} frames sent; good/bad frames\nEs/N0 dB " + "".join(f"{'sps '+str(s):>12}" for s in (40, 20, 10, 8, 5)), flush=True)
for es in (10, 5, 4, 3, 2):
    r = np.random.default_rng(es); t = np.arange(int((len(x) - 41) / (1 + 5e-6))) * (1 + 5e-6) + r.uniform(0, 40)
    t = t[t < len(x) - 2]; i = t.astype(int)
    y = (x[i] * (1 - t + i) + x[i + 1] * (t - i)) * np.exp(2j * np.pi * 700 / 2.168e6 * t)
    y = np.concatenate([np.zeros(r.integers(20000, 90000)), y, np.zeros(9000)])
    y = y + 10 ** (-es / 20) * 20 ** .5 * (r.standard_normal(len(y)) + 1j * r.standard_normal(len(y)))
    row = f"{es:8g} "
    for sps in (40, 20, 10, 8, 5):
        d = 40 // sps
        z = y if d == 1 else fftconvolve(y, firwin(16 * d + 1, 0.8 / d), "same")[::d]
        o = np.stack([z.real, z.imag], 1).astype(np.float32).tobytes()
        g = subprocess.run([R, str(sps)], input=o, capture_output=True, check=True).stdout.decode().split()
        row += f"{len(set(g) & good):7d}/{sum(q not in good for q in g):<4d}"
    print(row, flush=True)
