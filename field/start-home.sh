#!/bin/sh
# Run at home before leaving.  Keeps the laptop awake; Ctrl-C ends it and stops transmitting.
# usage: start-home.sh CALLSIGN PI_ADDRESS [more home_tx.py options]
cd "$(dirname "$0")" || exit 1
C=$1; A=$2; shift 2 || { echo "usage: $0 CALLSIGN PI_ADDRESS"; exit 2; }
# Interlocutor's Python packages, if they are in a virtual environment
V=$(ls -d ../build/interlocutor/.venv/lib/python3*/site-packages ../run/interlocutor/.venv/lib/python3*/site-packages 2>/dev/null | head -1)
PYTHONPATH=$V${PYTHONPATH:+:$PYTHONPATH} exec systemd-inhibit --what=sleep:idle:handle-lid-switch --why="field radio test" /usr/bin/python3 home_tx.py --call "$C" --pi "$A" "$@"
