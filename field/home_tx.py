#!/usr/bin/env python3
"""Home transmitter for the portable receiver.  Polls the Pi and transmits only while told to.
It stops when told to, after --minutes, or when the Pi has been out of reach for --lost seconds.
You are the control operator: you must be able to press Stop, and must follow your licence."""
import argparse, contextlib, io, json, os, re, signal, socket, subprocess, sys, threading, time, urllib.request
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, H + "/../build/interlocutor")
ap = argparse.ArgumentParser()
ap.add_argument("--call", required=True); ap.add_argument("--pi", action="append", required=True, help="address of the Pi; repeat for several")
ap.add_argument("--freq", default="925.5e6"); ap.add_argument("--max-gain", type=int, default=40)
ap.add_argument("--minutes", type=float, default=10); ap.add_argument("--lost", type=float, default=30)
ap.add_argument("--burst", type=float, default=20); ap.add_argument("--pause", type=float, default=4)
ap.add_argument("--dry-run", action="store_true", help="software channel, no radio")
a = ap.parse_args()
if not re.fullmatch(r"[A-Z0-9]{1,3}[0-9][A-Z0-9]{0,3}[A-Z]", a.call): sys.exit("bad callsign")
TOKEN = open(os.path.expanduser("~/.config/opv-field-token")).read().strip()
with contextlib.redirect_stdout(io.StringIO()):
    from radio_protocol import OpulentVoiceProtocolWithIP, StationIdentifier
    proto = OpulentVoiceProtocolWithIP(StationIdentifier(a.call))
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); PORT = 47372
seq = int(time.time()) & 0xffffff; state = "idle"; left = 0; gain = None; halt = threading.Event(); worker = None; quit_ = False; halt_why = "stopped"

def say(s): print(time.strftime("%H:%M:%S"), s, flush=True)

def transmit(g):
    """One session.  opv-soapy also has its own time limit, in case this program hangs."""
    global seq, state, left, gain
    end = time.monotonic() + a.minutes * 60; gain = g; state = "starting"; why = "time limit reached"
    cmd = [H + "/../opv-soapy/opv-soapy", "--tx-port", str(PORT), "--modem", H + "/../build/opv-cxx-demod/bin", "--seconds", str(int(a.minutes * 60 + 20))]
    cmd += ["--rx", "sim", "--rx-port", "47373"] if a.dry_run else ["--tx", "driver=uhd,type=b200", "--tx-ant", "TX/RX", "--allow-tx", "-f", a.freq, "--tx-gain", str(g)]
    lines = []; ready = threading.Event()
    p = subprocess.Popen(cmd, stderr=subprocess.PIPE)
    def read():
        for l in p.stderr:
            l = l.decode(errors="replace").strip(); lines.append(l); del lines[:-20]
            if l.startswith("running"): ready.set()
    threading.Thread(target=read, daemon=True).start()
    try:
        while not ready.wait(.2):
            if halt.is_set() or p.poll() is not None or time.monotonic() > end: break
        time.sleep(.5)
        while not halt.is_set() and p.poll() is None and time.monotonic() < end:
            state = "transmitting"; t = time.monotonic(); first = True; stop = min(end, t + a.burst)
            while time.monotonic() < stop and not halt.is_set() and p.poll() is None:
                left = end - time.monotonic(); seq += 1
                with contextlib.redirect_stdout(io.StringIO()):
                    f = proto.create_audio_frames(seq.to_bytes(4, "big") + bytes((seq * k * 7 + k) % 256 for k in range(76)), is_start_of_transmission=first)[0]
                sock.sendto(f, ("127.0.0.1", PORT)); first = False
                t += .04; time.sleep(max(0, t - time.monotonic()))
            if halt.wait(a.pause if time.monotonic() < end else 1): break
        if halt.is_set(): why = halt_why; time.sleep(1)     # lets the modem send its sign-off
        elif p.poll() is not None: why = "radio error: " + (next((l for l in reversed(lines) if "rror" in l), "transmitter program ended"))
    finally:
        if p.poll() is None:
            p.send_signal(signal.SIGINT)
            try: p.wait(8)
            except subprocess.TimeoutExpired: p.kill(); p.wait()
        left = 0; state = why; say("transmitter off: " + why)

def poll(url):
    body = json.dumps({"state": state, "seq": seq, "gain": gain, "left": round(left), "dry": a.dry_run}).encode()
    r = urllib.request.Request(f"http://{url}:8080/agent", body, {"X-Token": TOKEN, "Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(r, timeout=4))

def bye(*_):
    global quit_
    quit_ = True; halt.set()
for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP): signal.signal(s, bye)
last_ok = 0; done = None; here = 0; up = False
say("ready" + (" (dry run, no radio)" if a.dry_run else "") + f", power limit {a.max_gain}, {a.minutes:g} minutes per start")
while not quit_:
    try:
        w = poll(a.pi[here]); last_ok = time.monotonic()
        if not up: up = True; say("connected to " + a.pi[here]); done = w["id"]   # never act on a start pressed while out of contact
        busy = worker is not None and worker.is_alive()
        if busy and (not w["run"] or w["id"] != done): halt_why = "stopped"; halt.set()
        elif w["run"] and w["id"] != done and not busy:
            done = w["id"]; g = int(w["gain"])
            if 0 <= g <= a.max_gain:
                halt.clear(); say(f"start, power {g}"); worker = threading.Thread(target=transmit, args=(g,)); worker.start()
            else: state = f"refused: power {g} is above the limit {a.max_gain}"; say(state)
    except Exception as e:
        here = (here + 1) % len(a.pi)
        if time.monotonic() - last_ok > a.lost:
            if up: say(f"Pi not reachable for {a.lost:g} s")
            up = False
            if worker is not None and worker.is_alive() and not halt.is_set(): halt_why = "stopped, link was lost"; halt.set()
    time.sleep(.5)
if worker: worker.join(15)
say("ended")
