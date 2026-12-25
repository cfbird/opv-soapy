#!/usr/bin/env python3
"""Bursts that stop without a sign-off, each at a new carrier offset, with noise between.  Software only.
usage: rx_bursts.py [BIN_DIR]"""
import os, subprocess, sys
import numpy as np
B = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "../build/opv-cxx-demod/bin")
r = np.random.default_rng(5); N, NB = 10, 30
F = [bytes.fromhex("00004b13d106bbaadd000000") + r.integers(0, 256, 122, dtype=np.uint8).tobytes() for _ in range(N * NB)]
def mod(f):
    x = np.frombuffer(subprocess.run([B + "/opv-mod", "-R"], input=b"".join(f), capture_output=True).stdout, np.int16).reshape(-1, 2) / 32760
    return x[:, 0] + 1j * x[:, 1]
parts = []
for b in range(NB):
    x = mod(F[b * N:b * N + N]); hz = r.uniform(-4500, 4500)
    parts += [np.zeros(int(2.168e6 * r.uniform(.05, 1))), x * np.exp(1j * (2 * np.pi * hz / 2.168e6 * np.arange(len(x)) + r.uniform(0, 6.28)))]
y = np.concatenate(parts + [np.zeros(300000)])
for es in (10, 6, 4, 3):
    s = 10 ** (-es / 20) * 20 ** .5
    raw = np.clip(2000 * (np.stack([y.real, y.imag], 1) + s * r.standard_normal((len(y), 2))), -32767, 32767).astype(np.int16).tobytes()
    for name, opt in (("non-coherent", []), ("coherent", ["-c"])):
        q = subprocess.run([B + "/opv-demod", "-s", "-r", "-q", *opt], input=raw, capture_output=True).stdout
        g = [q[k:k + 134] for k in range(0, len(q), 134)]; ok = set(g)
        first = [f in ok for f in F[::N]]
        print(f"Es/N0 {es:2d} dB {name:13s} {len(ok & set(F)):3d}/{N*NB} good, {sum(z not in F for z in g):3d} bad, first frame of burst {sum(first)}/{NB}", flush=True)
