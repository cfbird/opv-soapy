#!/usr/bin/env python3
"""Frame counts for ORI's receivers against noise and carrier offset.  Software only.
usage: rx_sweep.py [BIN_DIR] [FRAMES]     BIN_DIR holds opv-mod and opv-demod (default build/opv-cxx-demod/bin)
Es/N0 is per channel symbol; noise per I or Q component = amplitude * sqrt(20 / (Es/N0)) at 40 samples/symbol."""
import os, subprocess, sys
import numpy as np
B = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "../build/opv-cxx-demod/bin")
N = int(sys.argv[2]) if len(sys.argv) > 2 else 200
rng = np.random.default_rng(1)
F = [bytes.fromhex("00004b13d106bbaadd000000") + rng.integers(0, 256, 122, dtype=np.uint8).tobytes() for _ in range(N)]
x = np.frombuffer(subprocess.run([B + "/opv-mod", "-R"], input=b"".join(F), capture_output=True).stdout, np.int16).reshape(-1, 2) / 32760
x = x[:, 0] + 1j * x[:, 1]; good = set(F)
def run(es, hz, *opt):
    r = np.random.default_rng(int(es * 10) + abs(hz)); s = 10 ** (-es / 20) * 20 ** .5
    t = np.arange(len(x) - 41) + r.uniform(0, 40); i = t.astype(int)
    y = (x[i] * (1 - t + i) + x[i + 1] * (t - i)) * np.exp(2j * np.pi * hz / 2.168e6 * t)
    y = np.concatenate([np.zeros(r.integers(0, 90000)), y, np.zeros(5000)])
    o = np.stack([y.real, y.imag], 1) + s * r.standard_normal((len(y), 2))
    raw = np.clip(o * 2000, -32767, 32767).astype(np.int16).tobytes()
    q = subprocess.run([B + "/opv-demod", "-s", "-r", "-q", *opt], input=raw, capture_output=True).stdout
    g = [q[k:k + 134] for k in range(0, len(q), 134)]
    return f"{len(set(g) & good):4d} good {sum(z not in good for z in g):3d} bad"
print(f"{N} frames sent\nEs/N0 dB  offset Hz   non-coherent (-s)    coherent (-s -c)")
for es, hz in [(10, 0), (8, 0), (7, 0), (6, 0), (5, 0), (4, 0), (3, 0), (2, 0), (5, 300), (5, 1500), (5, -3000), (5, 4800)]:
    print(f"{es:8g} {hz:10d}   {run(es, hz)}   {run(es, hz, '-c')}", flush=True)
