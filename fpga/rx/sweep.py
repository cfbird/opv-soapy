#!/usr/bin/env python3
"""sweep.py DIR FRAMES 'cmd1' 'cmd2' ...   good/wrong frames for each receiver command over noise, offset and clock error"""
import hashlib, os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor as T
D, N, cmds = sys.argv[1], int(sys.argv[2]), sys.argv[3:]; H = os.path.dirname(os.path.abspath(__file__))
C = [(10,0,0),(5,-3000,10),(4,4800,-20),(3,300,5),(3,-4500,40),(2.5,1500,-5),(2,700,5),(1.5,-700,5)]
def gen(c):
    o = f"{D}/s_{N}_" + "_".join(map(str, c))
    if os.path.exists(o + ".ref"): return o
    seen = []                                   # accept a file only when two runs agree: catches faulty memory
    for k in range(6):
        subprocess.run([sys.executable, H + "/gen.py", str(N), *map(str, c), "7", o + "_t"], stderr=subprocess.DEVNULL)
        try: h = hashlib.sha256(open(o + "_t.iq", "rb").read()).digest()
        except OSError: continue
        if h in seen: os.rename(o + "_t.iq", o + ".iq"); os.rename(o + "_t.ref", o + ".ref"); return o
        if seen: print("RAM FAULT: two runs of the generator differ", c, flush=True)
        seen.append(h)
    sys.exit("no two runs agree")
with T(4) as p: S = list(p.map(gen, C))
def run(a):
    two = [subprocess.run(a[0], shell=True, stdin=open(a[1] + ".iq", "rb"), capture_output=True).stdout for _ in (0, 1)]
    if two[0] != two[1]: return "RAM FAULT"
    g = two[0].decode().split()
    r = open(a[1] + ".ref").read().split(); s = set(r); return f"{len(set(g) & s)}/{sum(x not in s for x in g)}" + ("" if r[0] in g else "*")
print(f"{N} frames after one preamble frame; good/wrong, * = first frame missed\n{'Es/N0, Hz, ppm':>18}" + "".join(f"{'['+str(i)+']':>10}" for i in range(len(cmds))))
with T(8) as p: R = list(p.map(run, [(c, s) for s in S for c in cmds]))
for i, c in enumerate(C): print(f"{str(c):>18}" + "".join(f"{x:>10}" for x in R[i * len(cmds):(i + 1) * len(cmds)]), flush=True)
for i, c in enumerate(cmds): print(f"[{i}] {c}")
