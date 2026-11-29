#!/usr/bin/env python3
"""Prints what the Game Boy Advance test program (tests/gba-testprog.s) left
in its memory, from a dump of the IWRAM domain: one name=value a line.

usage: gba-results.py IWRAM.bin [NAME]   (with a NAME, its value alone)"""
import struct
import sys

w = open(sys.argv[1], "rb").read()
if len(w) < 16:
    sys.exit("too short to be the IWRAM")
pad, seen, frames, starts, _, tx, ty = struct.unpack_from("<HHIBBHH", w, 0)
v = {
    "pad": pad,          # the buttons on the last frame
    "padSeen": seen,     # every button pressed so far
    "frames": frames,
    "starts": starts,    # how many times the cartridge was started
    "tiltX": tx,         # the tilt sensor's last reading (tilt variant)
    "tiltY": ty,
}
if len(sys.argv) > 2:
    print(v[sys.argv[2]])
else:
    for k, x in v.items():
        print(f"{k}={x}")
