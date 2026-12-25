#!/usr/bin/env python3
"""Tests opv-soapy with ORI's modem and Interlocutor's own frame builder through the software channel.  No radio."""
import os, signal, socket, subprocess, sys, time
H=os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0,H+"/../build/interlocutor")
from radio_protocol import OpulentVoiceProtocolWithIP as P, StationIdentifier as S
LOG="/tmp/opv-soapy-test.%d.log"%os.getpid(); TX,RX=47372,47373; bad=0
def run(name, minimum, *args, bursts=2, count=50):
    global bad
    r=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); r.bind(("127.0.0.1",RX)); r.settimeout(.2)
    p=subprocess.Popen([H+"/opv-soapy","--rx","sim","--tx-port",str(TX),"--rx-port",str(RX),"--modem",H+"/../build/opv-cxx-demod/bin",*args],stderr=open(LOG,"wb"))
    time.sleep(1.5); s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); pr=P(S("N0CALL")); sent=[]; got=[]
    def drain(t):
        end=time.time()+t
        while time.time()<end:
            try: got.append(r.recv(4096))
            except TimeoutError: pass
    for b in range(bursts):
        t=time.time()
        for i in range(count):
            f=pr.create_audio_frames(bytes([(b*count+i)%251]*80),is_start_of_transmission=(i==0))[0]
            sent.append(f); s.sendto(f,("127.0.0.1",TX)); t+=.04; time.sleep(max(0,t-time.time()))
        drain(2.5)
    p.send_signal(signal.SIGINT); p.wait(10); err=open(LOG,errors="replace").read(); r.close()
    ok=sum(f in got for f in sent); wrong=sum(1 for f in got if f not in sent and any(f[12:]) and f[:6]!=sent[0][:6]); last=[l for l in err.splitlines() if l.startswith("level")][-1]
    good=ok>=minimum*len(sent) and p.returncode==0 and f"bursts {bursts} starved 0" in last
    bad+=not good; print("PASS" if good else "FAIL",name,f": {ok}/{len(sent)} frames exact, {wrong} with wrong call | {last}",flush=True)
run("clean",1.0)
run("Es/N0 6 dB",.98,"--sim-esn0","6")
run("Es/N0 4 dB",.96,"--sim-esn0","4")
run("Es/N0 3 dB (information only)",0,"--sim-esn0","3")
for hz in ("300","1500","-3000","4800"): run(f"{hz} Hz off, 5 dB",.96,"--sim-esn0","5","--sim-offset",hz)
run("8 short transmissions, 2000 Hz off, 5 dB",.95,"--sim-esn0","5","--sim-offset","2000",bursts=8,count=12)
os.environ["OPV_NONCOHERENT"]="1"; run("original receiver, 10 dB",.9,"--sim-esn0","10"); run("original receiver, 5 dB (information only)",0,"--sim-esn0","5"); del os.environ["OPV_NONCOHERENT"]
r=subprocess.run([H+"/opv-soapy","--tx","driver=none"],capture_output=True,text=True); ok=r.returncode==1 and "--allow-tx" in r.stderr
bad+=not ok; print("PASS" if ok else "FAIL","transmit refused without --allow-tx"); os.path.exists(LOG) and not bad and os.remove(LOG); sys.exit(bool(bad))
