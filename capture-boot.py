#!/usr/bin/env python3
"""Reset the board and capture its serial log for a fixed duration.

Why this exists:
  `idf.py monitor` is interactive and does not exit reliably inside the VS Code
  integrated terminal (Ctrl+] is swallowed by the editor). It also holds the
  serial port, which blocks flashing. This script resets the board, captures for
  N seconds, writes a log file and exits on its own.

Usage:
    python capture-boot.py -p COM5 -s 30 -o logs/boot.log
    python capture-boot.py -p COM5 -s 30 --no-reset
    python capture-boot.py -p COM5 -s 30 --stats
"""
import argparse
import os
import re
import sys
import time

try:
    import serial
except ImportError:
    sys.exit("pyserial is required: run the ESP-IDF activate script first, "
             "or 'pip install pyserial'")


def reset_board(ser):
    """ESP auto-reset circuit: RTS -> EN, DTR -> GPIO0. Keep GPIO0 high."""
    ser.dtr = False
    ser.rts = True
    time.sleep(0.15)
    ser.rts = False
    time.sleep(0.05)


PATTERNS = {
    "resets": re.compile(r"rst:0x([0-9a-fA-F])"),
    "brownout": re.compile(r"[Bb]rownout"),
    "wake_hits": re.compile(r"Wake word detected"),
    "states": re.compile(r"State: (\w+) -> (\w+)"),
    "errors": re.compile(r"^(E|W) \(\d+\)"),
}


def summarize(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        text = f.read()
    counts = {k: len(p.findall(text)) if k != "states" else None
              for k, p in PATTERNS.items()}
    states = PATTERNS["states"].findall(text)
    counts["states"] = len(states)
    print("\n--- capture summary ---")
    print(f"bytes        : {len(text)}")
    print(f"boot banners : {counts['resets']}")
    print(f"brownout     : {counts['brownout']}")
    print(f"wake hits    : {counts['wake_hits']}")
    print(f"state changes: {counts['states']}")
    print(f"warn/error   : {counts['errors']}")
    if states:
        print("state path   : " + " | ".join(f"{a}->{b}" for a, b in states[:12]))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-p", "--port", default="COM5")
    ap.add_argument("-s", "--seconds", type=float, default=30.0)
    ap.add_argument("-o", "--out", default=None)
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--no-reset", action="store_true")
    ap.add_argument("--stats", action="store_true")
    args = ap.parse_args()

    out = args.out or os.path.join("logs", time.strftime("boot-%Y%m%d_%H%M%S.log"))
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)

    ser = serial.Serial(args.port, args.baud, timeout=0.2)
    try:
        if not args.no_reset:
            reset_board(ser)
        total = 0
        started = time.time()
        with open(out, "wb") as f:
            while time.time() - started < args.seconds:
                data = ser.read(4096)
                if data:
                    f.write(data)
                    f.flush()
                    total += len(data)
    finally:
        ser.close()

    print(f"captured {total} bytes -> {out}")
    if args.stats:
        summarize(out)


if __name__ == "__main__":
    main()
