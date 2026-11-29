# Building

This core is built on Linux. The result, `core.wbx`, is one file that runs in
Chimera on Linux, Windows and macOS for its CPU (x86_64 or aarch64).

## What is needed

- GCC 13 or newer, meson, ninja, git, python3.
- GNU as and ld for ARM (`binutils-arm-none-eabi` on Ubuntu), for the Game
  Boy Advance test program only.
- A checkout of Chimera with miniBox built, with its C++ guest toolchain
  (Chimera's `AGENTS.md`, "Build"). Below, `<miniBox>` is its
  `extern/chimera-common-minibox` folder.

## mGBA's source

mGBA is a submodule, `extern/mgba`, at a commit of its master branch
(docs/PLAN.md names it):

```sh
git submodule update --init
```

The core compiles the files mGBA's `CMakeLists.txt` puts in its libretro
core: the ARM7TDMI and SM83 processors, the Game Boy Advance and Game Boy
machines, mGBA's core and utility code, its file layer over memory and file
descriptors, and inih, with that core's defines (`DISABLE_THREADING`,
`MGBA_STANDALONE`, `MINIMAL_CORE=2`, `ENABLE_VFS`) and the picture in 32-bit colour.
`waterbox/version.c` stands in for the file mGBA's CMake writes. There are no
patches to mGBA. If one is ever needed, it goes in `patches/` as a numbered
file: edit the files in `extern/mgba`, build and test, add the file to the
list in `waterbox/make-patches.sh`, and run that script.
`waterbox/apply-patches.sh` lays the patches over the submodule (the build
runs it).

## The two flavors

- `native`: for the host. `run-native` is the reference the tests compare
  the sandbox with.
- `guest`: for miniBox's sandbox. This is `core.wbx`, and `run-wbx` runs it.

```sh
meson setup build/meson-native -Dminibox_dir=<miniBox> && ninja -C build/meson-native
waterbox/setup-guest.sh -m <miniBox> && ninja -C build/meson-guest core.wbx
```

Both runners take a work folder that holds what the sandbox would see: the
game under its name, a BIOS or boot ROM under its id (`gba_bios.bin`,
`gb_bios.bin`, `mgb_bios.bin`, `gbc_bios.bin`, `agb_bios.bin`, `sgb_bios.bin`,
`sgb2_bios.bin`), a file `slots`
(`{"game":["game.gba"]}`, with `"savedata":["game.sav"]` for saved data) and
a file `settings` (`{"model":"GBA","bios":"off"}`). With no `model` the
file's extension chooses: `.gba` the Game Boy Advance, `.gbc` the Game Boy
Color, anything else the Game Boy. `waterbox/gate-harness.h` lists the
options they share (`--frames`, `--report`, `--press`, `--axis`, `--inputs`,
`--watch`, `--vid-out`, `--av-stream`, `--dump-domain` (up to 8),
`--savedata-out`, `--list-panel`); `run-wbx` adds `--rerecord`, `--session`
and `--rewind`. `tests/bgra-to-png.py` turns a `--vid-out` picture into a PNG.
With `MGBA_SHOW_IDLE=1`, `run-native` also prints what mGBA made of the
Idle-loop skipping setting and the idle loop it found (for the tests).

## The package

```sh
waterbox/build-package.sh -r <chimera checkout>
```

builds the sandbox core and writes `build/Cores/mgba.chimeraCore` in that
checkout. `tests/make-project.py` writes a project for a game, which
Chimera's `chimera-run --project` then plays.

## The tests

```sh
CHIMERA_ROOT=<chimera checkout> bash waterbox/run-gate.sh
TMPDIR=$PWD/build/t bash tests/run-frontend.sh --chimera-root <chimera checkout>
CHIMERA_CORES_DIR=<chimera checkout>/build/Cores <chimera checkout>/build/meson-linux/source/ui/test-packages
```

The first runs every test and says, for each, what was compared. Most need
no file of anyone's:

- `tests/gba-testprog.s` is a Game Boy Advance program of this repository's
  own (`tests/make-gba-testprog.py` assembles it). It reads the buttons,
  counts frames, keeps a battery-backed SRAM, makes a tone, turns the
  picture off while Select is held; built with the game code of a
  cartridge with a tilt sensor, it reads the sensor, and with that of one
  with a rumble motor, it runs the motor while A is held. `tests/gba-results.py`
  reads what it left in IWRAM.
- `tests/make-testprog.py` writes a Game Boy cartridge of this repository's
  own (taken from the Gambatte core, with additions), which does the same
  on the Game Boy, reads the cartridge's clock and keeps the registers the
  console started with; with `rumble`, it is an MBC5 cartridge whose motor
  runs while A is held. `tests/results.py` reads what it left.

The BIOS tests need the files in `tests/roms-local/` (`gba_bios.bin`,
`gb_bios.bin`, `mgb_bios.bin`, `gbc_bios.bin`, `agb_bios.bin`, `sgb_bios.bin`,
`sgb2_bios.bin`), and the game tests any
`.gba`, `.gb` or `.gbc` files in `tests/games-local/`. The Game Boy Advance
BIOS test also needs a `.gba` game there: the BIOS checks the logo in a
cartridge's header, which this repository does not carry, so it is copied
from that game into the test program. Both folders are ignored by git; the
tests say SKIP without them.

The second script runs the package in Chimera's window, run headless (no
display is needed); it needs Chimera built with its window
(`tools/ci-chimera.sh`). Its game test needs a `.gba` game in
`tests/games-local/` and `gba_bios.bin` in `tests/roms-local/`.

The third is Chimera's own checks of a package, run in the Chimera checkout.

## What CI does

`.github/workflows/chimera.yml` builds Chimera and miniBox, the two flavors
and the package, runs both test scripts and Chimera's checks, and publishes
the package as this repository's release. It does all of that twice, once
for each CPU, on a runner of that CPU (x86_64 on ubuntu-24.04, aarch64 on
ubuntu-24.04-arm): a package is machine code for one CPU, and the guest is
built for the CPU it is built on. A runner has no BIOS and no game: those
tests are skipped there, and the workflow asks for the others by name.
