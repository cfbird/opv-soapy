# Portable receiver with a phone page

A Raspberry Pi with a SoapySDR radio decodes and logs everything it hears. A page on your phone shows how well it is doing and starts or stops a B210 transmitter at home.

**Status:** the receiver, page and logging have run on a Raspberry Pi 5 with a bladeRF x40. Remote start and stop, the time limit and the lost-link stop have been tested with the software channel only, not yet with a real transmitter.

## Set up

1. On both computers, run `./get-modem.sh` and `make -C opv-soapy` in the top folder. The home computer also needs Interlocutor's Python packages.
2. Make a shared secret and put the same file on both computers:

       umask 077; mkdir -p ~/.config
       python3 -c "import secrets; print(secrets.token_hex(24))" > ~/.config/opv-field-token

3. On the Pi, run `python3 field/pi_station.py`, or install `opv-station.service` so it starts at power-up. `--rx`, `--freq` and `--gain` choose the radio and settings.
4. At home, run `field/start-home.sh CALLSIGN PI_ADDRESS`. Add `--dry-run` to try it without a radio.
5. Open `http://PI_ADDRESS:8080` on the phone.

The home computer connects to the Pi, never the other way round, so nothing at home is opened to the internet. Away from home the two need a private network such as a VPN.

## When the transmitter stops

- **Stop** is pressed.
- 10 minutes have passed since Start (`--minutes`).
- The home computer has not reached the Pi for 30 seconds (`--lost`). It does not restart by itself when the link returns.

The gain setting is limited to 40 on both sides unless you raise it (`--max-gain`).

## Before you use it

- **The page has no password.** Anyone on the same network can press Start. Use it only on a network you control.
- You are the control operator. Transmitting needs a licence, your own callsign and a way to stop the transmitter if the link fails.

## Logs

One text file per run in `~/field-logs`: `F` frames, `L` signal level, `T` temperature and supply, `C` start and stop, `H` transmitter state, `M` marked spots, `E` errors. Marks can hold your notes about where you were.
