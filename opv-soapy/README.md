# opv-soapy
Runs ORI's Opulent Voice modem (opv-cxx-demod with the patch in ../patches) on any SoapySDR radio: B210, bladeRF, LimeSDR and others.

    make                                             # needs libsoapysdr-dev; run ../get-modem.sh first
    python3 test_sim.py                              # software test, no radio (needs Interlocutor's Python packages)
    ./opv-soapy --rx driver=bladerf -f 915e6         # receive only
    ./opv-soapy --rx driver=bladerf --tx driver=uhd,type=b200 --tx-ant TX/RX --allow-tx -f 915e6     # TRANSMITS
    ./opv-soapy --rx sim                             # software channel: hear yourself in Interlocutor

Interlocutor side: `--target-type modem -i 127.0.0.1 -p 57372 --listen-port 57373` (not while the simulator session is using 57372).
Without --allow-tx nothing is transmitted. The transmitter stream is closed between transmissions; tx-gain defaults to the radio's minimum.
Voice needs a licensed operator on the air; over a cable use at least 40 dB of attenuation.

The receiver finds carrier offsets up to about +-5 kHz by itself. Set OPV_NONCOHERENT=1 to use ORI's original receiver.
