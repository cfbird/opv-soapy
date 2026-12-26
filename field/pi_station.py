#!/usr/bin/env python3
"""Portable receiver: runs the radio, logs everything, and serves a phone page on port 8080.
The transmitter at home is run by home_tx.py, which polls this program for instructions."""
import argparse, collections, hmac, json, os, re, signal, socket, subprocess, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

H = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument("--freq", default="925.5e6"); ap.add_argument("--gain", default="40")
ap.add_argument("--rx", default="driver=bladerf"); ap.add_argument("--port", type=int, default=8080)
ap.add_argument("--logs", default=os.path.expanduser("~/field-logs")); ap.add_argument("--max-gain", type=int, default=40)
ap.add_argument("--frames-port", type=int, default=57373); ap.add_argument("--no-radio", action="store_true")
a = ap.parse_args()
TOKEN = open(os.path.expanduser("~/.config/opv-field-token")).read().strip()
os.makedirs(a.logs, exist_ok=True)
LOG = os.path.join(a.logs, time.strftime("%Y%m%d-%H%M%S.log")); log = open(LOG, "w", buffering=1)
lock = threading.RLock(); run = True
rx = collections.deque(maxlen=5000)                 # (time, sequence number or None if damaged)
tx = collections.deque(maxlen=600)                  # (time, last sequence number sent)
st = {"level": None, "overruns": 0, "temp": None, "volts": None, "throttled": None, "radio": "starting", "good": 0, "other": 0, "last": None}
want = {"id": 0, "run": False, "gain": 30}; home = {"time": 0, "state": "not connected"}; marks = 0

def note(kind, text):
    with lock: log.write("%s %.3f %s\n" % (kind, time.time(), text))

def sequence(f):
    """The test frame's sequence number, or None if any payload bit is wrong."""
    b, out, i = f[12:], bytearray(), 0
    while i < len(b) and b[i]:                       # COBS
        c = b[i]; out += b[i + 1:i + c]; i += c
        if c < 255 and i < len(b) and b[i]: out.append(0)
    p = bytes(out[40:120])
    if len(p) != 80: return None
    s = int.from_bytes(p[:4], "big")
    return s if p[4:] == bytes((s * k * 7 + k) % 256 for k in range(76)) else None

def frames():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", a.frames_port)); s.settimeout(.5)
    while run:
        try: d = s.recv(4096)
        except TimeoutError: continue
        if len(d) != 134: continue
        q = sequence(d); note("F", d.hex())
        with lock:
            rx.append((time.time(), q)); st["last"] = time.time()
            st["good" if q is not None else "other"] += 1

child = None
def radio():
    global child
    while run:
        child = subprocess.Popen([H + "/../opv-soapy/opv-soapy", "--rx", a.rx, "-f", a.freq, "--rx-gain", a.gain,
                                  "--modem", H + "/../build/opv-cxx-demod/bin"], stderr=subprocess.PIPE)
        for l in child.stderr:
            l = l.decode(errors="replace").strip()
            m = re.search(r"level (-?[\d.]+) dBFS peak ([\d.]+) \| overruns (\d+) dropped (\d+)", l)
            if m:
                st.update(level=float(m[1]), overruns=int(m[3]) + int(m[4]), radio="running"); note("L", " ".join(m.groups()))
            elif "rror" in l: note("E", l)
        child.wait()
        if run: st["radio"] = "restarting"; note("E", "receiver stopped, restarting"); time.sleep(5)

def health():
    sh = lambda c: subprocess.run(c, shell=True, capture_output=True, text=True).stdout.strip()
    while run:
        try: st["temp"] = int(open("/sys/class/thermal/thermal_zone0/temp").read()) / 1000
        except OSError: pass
        t = sh("vcgencmd get_throttled 2>/dev/null").split("=")[-1]; v = re.search(r"=([\d.]+)V", sh("vcgencmd pmic_read_adc EXT5V_V 2>/dev/null"))
        st.update(throttled=t or None, volts=float(v[1]) if v else None)
        note("T", "%s %s %s" % (st["temp"], t, st["volts"])); time.sleep(5)

def window(sec):
    """(received exactly, sent) over the last `sec` seconds, by sequence number."""
    now = time.time(); h = [x for x in tx if x[0] >= now - sec - 2]
    if len(h) < 2: return None
    lo, hi = h[0][1], h[-1][1] - 12                  # the newest half second may still be on its way
    if hi <= lo: return None
    return len({q for _, q in rx if q is not None and lo < q <= hi}), hi - lo

def status():
    with lock:
        now = time.time(); w = window(30)
        return dict(st, now=now, heard=now - st["last"] if st["last"] else None, window=w, want=want, marks=marks, max_gain=a.max_gain,
                    home=dict(home, age=now - home["time"] if home["time"] else None), log=os.path.basename(LOG), freq=float(a.freq) / 1e6)

class Web(BaseHTTPRequestHandler):
    def log_message(self, *x): pass
    def out(self, body, kind="application/json", code=200):
        b = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(b)))
        self.send_header("Cache-Control", "no-store"); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        if self.path == "/": self.out(open(H + "/page.html", "rb").read(), "text/html; charset=utf-8")
        elif self.path == "/status": self.out(status())
        else: self.out({"error": "not found"}, code=404)
    def do_POST(self):
        global marks
        try:
            n = int(self.headers.get("Content-Length", 0)); d = json.loads(self.rfile.read(n)) if 0 < n < 5000 else {}
            if self.path == "/agent":
                if not hmac.compare_digest(self.headers.get("X-Token", ""), TOKEN): return self.out({"error": "bad token"}, code=403)
                with lock:
                    if d.get("state") != home.get("state"): note("H", json.dumps(d))
                    home.clear(); home.update(d, time=time.time())
                    if d.get("seq") is not None: tx.append((time.time(), int(d["seq"])))
                    return self.out(want)
            if self.headers.get("X-Field") != "1": return self.out({"error": "refused"}, code=403)   # not from our page
            if self.path == "/cmd":
                with lock:
                    if d.get("run"):
                        g = int(d["gain"])
                        if not 0 <= g <= a.max_gain: return self.out({"error": "power out of range"}, code=400)
                        want.update(id=int(time.time() * 1000), run=True, gain=g)
                    else: want.update(run=False)
                    note("C", json.dumps(want)); return self.out(want)
            if self.path == "/mark":
                with lock: marks += 1; note("M", json.dumps({"n": marks, "note": str(d.get("note", ""))[:200], "status": status()}))
                return self.out({"n": marks})
            self.out({"error": "not found"}, code=404)
        except (ValueError, KeyError, TypeError) as e: self.out({"error": str(e)}, code=400)

def stop(*_):
    global run
    run = False; want.update(run=False)
    if child: child.send_signal(signal.SIGINT)
    threading.Thread(target=srv.shutdown).start()

srv = ThreadingHTTPServer(("", a.port), Web); srv.daemon_threads = True; srv.handle_error = lambda *_: None
for s in (signal.SIGINT, signal.SIGTERM): signal.signal(s, stop)
for f in (frames, health) + (() if a.no_radio else (radio,)): threading.Thread(target=f, daemon=True).start()
srv.serve_forever()
if child:
    try: child.wait(10)
    except subprocess.TimeoutExpired: child.kill()
