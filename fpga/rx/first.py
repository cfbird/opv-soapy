#!/usr/bin/env python3
"""first.py DIR 'cmd' ...: how often is the first frame after a preamble decoded?  24 short bursts (4 frames) per condition, random start time."""
import os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor as T
D, cmds = sys.argv[1], sys.argv[2:]; H = os.path.dirname(os.path.abspath(__file__)); C = [(8, 0, 0), (5, -3000, 10), (4, 4500, -10), (3, -4500, 20), (3, 500, 0)]
def one(a):
    c, k = a; o = f"{D}/b_{k}_" + "_".join(map(str, c))
    if not os.path.exists(o + ".ref"): subprocess.run([sys.executable, H + "/gen.py", "4", *map(str, c), str(100 + k), o], check=True)
    r = open(o + ".ref").read().split(); R = []
    for m in cmds:
        g = subprocess.run(m, shell=True, stdin=open(o + ".iq", "rb"), capture_output=True).stdout.decode().split(); R.append((r[0] in g, sum(x in g for x in r[1:])))
    return R
print("first frame decoded of 24 / later frames of 72\n" + " " * 18 + "".join(f"{'['+str(i)+']':>10}" for i in range(len(cmds))))
for c in C:
    with T(8) as p: R = list(p.map(one, [(c, k) for k in range(24)]))
    print(f"{str(c):>18}" + "".join(f"{str(sum(r[i][0] for r in R))+'/'+str(sum(r[i][1] for r in R)):>10}" for i in range(len(cmds))), flush=True)
for i, c in enumerate(cmds): print(f"[{i}] {c}")
