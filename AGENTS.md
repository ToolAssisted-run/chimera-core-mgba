# AGENTS.md - mGBA core for Chimera

This repository builds mGBA (https://github.com/mgba-emu/mgba), at a commit
of its master branch, as a Game Boy Advance, Game Boy, Game Boy Pocket, Game
Boy Color and Super Game Boy core for Chimera (https://github.com/ToolAssisted-run/chimera), a frontend
for tool-assisted speedruns. It produces one file, `mgba.chimeraCore`: mGBA
compiled to run inside Chimera's sandbox (miniBox), a small program around
it, and the declarations Chimera reads (buttons, sensors, settings,
machines, file types, firmware).

Read [docs/BUILDING.md](docs/BUILDING.md) before building and
[docs/PLAN.md](docs/PLAN.md) before changing how the core works: it is the
design log, with what was decided, why, and what was measured.

## Layout

- `extern/mgba` - mGBA at a commit of its master branch (docs/PLAN.md
  names it), a submodule. Only its core is compiled (the processors, the two
  machines, its utility code and inih); its programs (Qt, SDL, libretro) are not. Never edited in
  place: a change would be a numbered patch in `patches/` (there are none).
- `meson.build` - the build of both flavors, with mGBA's source list.
- `waterbox/mgba-core.c` - the program around mGBA: it loads the game, the
  BIOS or boot ROM and the saved data, sets the controls and the
  cartridge's sensors, runs the machine to the end of a picture, takes the
  sound, and is what Chimera's engine calls. It also defines `time()`.
  `waterbox/version.c` is what mGBA's own build would generate.
- `waterbox/waterbox.config`, `file_slots.json`, `default_keybinds.json`,
  `package-licenses.json`, `languages/` - what the package declares.
  `licenses/` holds the licence texts.
- `waterbox/run-native.c`, `waterbox/run-wbx.c` - the native runner and the
  sandbox runner. They take the same options and print the same lines
  (`waterbox/gate-harness.h` is the part they share).
- `waterbox/*.sh` - `apply-patches.sh`, `make-patches.sh`, `setup-guest.sh`
  (configures the sandbox build), `build-package.sh`, `run-gate.sh` (the
  test script).
- `tests/` - `gba-testprog.s` and `make-gba-testprog.py` (the Game Boy
  Advance test program) and `gba-results.py` (reads what it left);
  `make-testprog.py` and `results.py` (the Game Boy test cartridge, from
  the Gambatte core); `run-frontend.sh` (the window test, with its helpers),
  `make-project.py`, `check-key-names.py`, `bgra-to-png.py`.
  `roms-local/` and `games-local/` hold BIOS files and games of yours and
  are ignored by git.
- `build/` - every build output, ignored by git.

## Build and test

```sh
git submodule update --init
meson setup build/meson-native -Dminibox_dir=<miniBox> && ninja -C build/meson-native
waterbox/setup-guest.sh -m <miniBox> && ninja -C build/meson-guest core.wbx
waterbox/build-package.sh -r <chimera checkout>
CHIMERA_ROOT=<chimera checkout> bash waterbox/run-gate.sh
TMPDIR=$PWD/build/t bash tests/run-frontend.sh --chimera-root <chimera checkout>
CHIMERA_CORES_DIR=<chimera checkout>/build/Cores <chimera checkout>/build/meson-linux/source/ui/test-packages
```

Run the test scripts before every commit that touches what they cover, and
say in the commit what ran, with the numbers. A new test is broken on
purpose once and seen to fail.

## Rules of the repository

- **mGBA's machine, as upstream has it.** The core changes nothing in the
  emulation. mGBA's options come from the package's settings (Model,
  Idle-loop skipping, Opposite directions) or are pinned in `mgba-core.c`
  (full volume, the model chosen whatever the header says); changing a pinned
  one changes every movie.
- **Rumble is the picture only.** The motor's state is noted and, with the
  Rumble setting on, a sign is drawn into the picture Chimera reads; nothing
  of the machine reads it, and with the setting off the picture is mGBA's
  byte for byte.
- **The machine's own time.** A cartridge's clock starts at the project's
  Clock start and counts the machine's frames (`RTC_FAKE_EPOCH`), and
  `time()` is defined in the core: never the computer's clock.
- **Looking changes nothing.** The system bus reads the I/O registers and a
  Game Boy Advance cartridge's saved data from the machine's own copies,
  and Export Save Data copies without asking mGBA to allocate: a read
  through mGBA's own paths there would change the machine.
- **The controls are in two places that must agree**: the tables in
  `mgba-core.c` and the `input` of each machine in `waterbox.config`. The
  test `package:controls` compares them; `package:key-names` checks the
  default bindings name keys Chimera knows.
- **No BIOS, boot ROM or game is committed**, uploaded to CI or attached to
  an issue. The Game Boy Advance logo the BIOS checks is copied from a game
  of yours at test time, never kept here.
- **Nothing from BizHawk**: no movie, save or other file of BizHawk's, not
  even for a test.
- **Say what was not tried.** A game that was not run has not been shown to
  work.
- **Write in plain language**: commit messages, documents, comments and
  setting descriptions are read by people who have never seen this
  repository. `.md` files are ASCII. Every text a person reads is a key of
  `waterbox/languages/`, in all 26 languages.
- **Commits**: `type(scope): what changed`; a short body with what changed,
  why, and how it was tested, with the numbers. Stage explicit paths. No
  amending, no force push.

## What is the owner's to decide

Publishing, the roster row in Chimera, moving to another mGBA commit, the
defaults of the settings, and anything a licence does not plainly allow.
