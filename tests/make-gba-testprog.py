#!/usr/bin/env python3
"""Builds the core's Game Boy Advance test program (tests/gba-testprog.s), a
cartridge of this repository's own, with GNU as and ld for ARM
(binutils-arm-none-eabi).

usage: make-gba-testprog.py OUT.gba [nopad] [tilt] [rumble] [logo=GAME.gba]

The header's checksum (byte 0xBD) is written as the console's BIOS checks
it. The BIOS also checks the logo at 0x04 to 0x9F, which this repository does
not carry: with logo=GAME.gba it is copied from a game of yours, so the
program also starts on the console's own BIOS (the tests with the BIOS do
this). mGBA's own BIOS checks neither."""
import os
import subprocess
import sys
import tempfile

here = os.path.dirname(os.path.abspath(__file__))


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    out = sys.argv[1]
    syms = []
    logo = None
    for arg in sys.argv[2:]:
        if arg == "nopad":
            syms += ["--defsym", "NOPAD=1"]
        elif arg == "tilt":
            syms += ["--defsym", "TILT=1"]
        elif arg == "rumble":
            syms += ["--defsym", "RUMBLE=1"]
        elif arg.startswith("logo="):
            logo = open(arg[5:], "rb").read()[4:0xA0]
        else:
            sys.exit("unknown option " + arg)
    with tempfile.TemporaryDirectory() as tmp:
        obj, elf, raw = (os.path.join(tmp, n) for n in ("p.o", "p.elf", "p.bin"))
        subprocess.run(["arm-none-eabi-as", "-mcpu=arm7tdmi", *syms, "-o", obj,
                        os.path.join(here, "gba-testprog.s")], check=True)
        subprocess.run(["arm-none-eabi-ld", "-Ttext=0x08000000", "-e", "_start", "-o", elf, obj], check=True)
        subprocess.run(["arm-none-eabi-objcopy", "-O", "binary", elf, raw], check=True)
        rom = bytearray(open(raw, "rb").read())
    if logo is not None:
        rom[4:0xA0] = logo
    # a whole number of kilobytes, at least 4
    rom += b"\0" * (max(4096, (len(rom) + 1023) // 1024 * 1024) - len(rom))
    rom[0xBD] = (-(sum(rom[0xA0:0xBD]) + 0x19)) & 0xFF
    open(out, "wb").write(rom)


main()
