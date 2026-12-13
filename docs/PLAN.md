# Design log

Dated entries: what was decided, why, and what was measured.

## 2026-11-29: mGBA as a core of its own (asked for by the owner)

The owner asked on 2026-11-29 for a core built on mGBA, the Game Boy Advance
emulator by Vicki Pfau (endrift) and its authors, which also emulates the
Game Boy, the Game Boy Color and the Super Game Boy. This entry answers the
questions Chimera's `docs/new-core.md` asks before any code, says how the core
is built, and what was measured. The choices marked "proposed" are open for
the owner (the end of this entry lists them).

### The questions before any code

- **A new core?** Yes. No core here runs mGBA. ares runs a Game Boy Advance,
  and Gambatte and Gearboy run the Game Boy; mGBA is the Game Boy Advance
  emulator TASVideos and BizHawk use, so movies made with it elsewhere can be
  compared.
- **Licence**: the Mozilla Public License 2.0 at the commit pinned (0.10.5,
  `LICENSE`), which allows modified and binary distribution with the source
  of the MPL files available. Compiled in with it: Blargg's blip_buf (the
  sound's resampler), under the GNU LGPL 2.1 or later, and Ben Hoyt's inih,
  under the BSD 3-clause licence. Both are in mGBA's repository, and the
  package's `licenses.json` names the commit. mGBA's replacement BIOS
  (`src/gba/hle-bios.c`, assembled from `hle-bios.s`) is mGBA's own work, so
  the core needs no firmware of Nintendo's with BIOS off. No file of mGBA's
  looks like a ROM of anyone else's: the only binary tables are that BIOS,
  mGBA's font for its on-screen messages (not compiled here) and its
  cartridge database (game codes and save types).
- **One thread, one clock?** Yes. mGBA's core runs on the caller's thread;
  its threads (`mCoreThread`) belong to its programs, which are not built
  (`DISABLE_THREADING`). Its clock reads: a cartridge's real-time clock asks
  an `mRTCSource`, which the core gives (below); `time()` is asked where no
  source is set and for the date mGBA stamps into its own savestates, which
  Chimera does not use. mGBA supports rewind and movies of its own, which is
  the sign that its machine is all in its own memory.
- **The picture**: mGBA's software renderers draw into a buffer the core
  gives, 32-bit colour. No GPU.
- **Recompiler**: none. mGBA interprets the ARM7TDMI and the SM83.
- **What the user brings**: the game; the BIOS or boot ROM only with BIOS on.
- **What CI can run**: test programs of this repository's own (below). mGBA's
  own test suite (`mgba-emu/suite`) is a Game Boy Advance program built with
  devkitARM, which is not a package on the runners, and its `cinema` tests
  need commercial games; neither runs here.
- **Size**: a Game Boy Advance game is at most 32 MB. The layout is 64 MB of
  heap, 4 sealed, 16 invisible, 32 plain and 256 MB for mmap: mGBA maps the
  game, and may map a second 32 MB copy when a game writes its cartridge's
  registers.

### Which mGBA

The 0.10.5 release tag (`26b7884b`, 2025), its latest release. Its master
branch has moved on (a new audio path, scripting) but is not a release;
moving to it is the owner's call.

### The build

`meson.build` lists mGBA's sources as its `CMakeLists.txt` puts them in its
libretro core (`CORE_SRC`), with that core's defines: `DISABLE_THREADING`,
`MGBA_STANDALONE`, `MINIMAL_CORE=2` (no debugger, no video log, no
scripting), `M_CORE_GBA` and `M_CORE_GB`, and the picture in 32-bit colour
(the libretro core uses 16-bit). Two more say what the C library has
(`HAVE_LOCALE`, `HAVE_LOCALTIME_R`). The same sources build the native
reference and the guest; there are no patches. `check-wbx.sh` passes on the
guest: no thread-local variables, no `%fs`, nothing below the stack pointer.

### The program around it (`waterbox/mgba-core.c`)

- **The machine**: the Model setting (GBA, GB, GBC, SGB) makes a Game Boy
  Advance core (`GBACoreCreate`) or a Game Boy one (`GBCoreCreate`); a game
  of the other kind is refused and the error says which machine to choose.
  For the Game Boy models every one of mGBA's model settings is set to the
  model chosen, so a Game Boy game runs on the Game Boy Color when GBC is
  chosen, whatever its header says.
- **mGBA's options, pinned**: idle-loop skipping off (`idleOptimization`
  ignore: the processor runs every cycle of a game's waiting loops, as the
  console does; mGBA's default skips loops it detects); both of a pair of
  opposite directions pass, as they are held; the sound at full volume
  (with nothing set, mGBA's core is silent); the Super Game Boy's border on.
- **A frame** is one `runFrame`: to the start of the next vertical blank.
- **The picture**: copied out with red and blue swapped (mGBA's is red in
  the low byte; Chimera reads BGRA), at the size mGBA says (240x160,
  160x144, 256x224 with the Super Game Boy's border).
- **The sound**: blip_buf's two buffers are set to 32,768 samples a second
  from the console's clock, which both clocks divide exactly (16,777,216 /
  512, 4,194,304 / 128): 548.625 samples a frame. Each frame takes all
  there are. mGBA drops samples once a buffer holds its size (0x2000 here),
  which a frame never reaches.
- **The buttons**: mGBA's key bits. A frame is a lag frame when the program
  did not read the keypad register (mGBA's `keysRead` callback); the same
  callback calls Chimera's input-poll function.
- **The sensors**, as axes of P1, live only when the cartridge has the
  device: Tilt X and Y (mGBA's tilt sensor, and a Game Boy MBC7's), Gyro Z,
  Light Level (a solar sensor: 0 dark to 255 bright). The tilt and gyro
  values are -32768 to 32767, given to mGBA shifted to its 32-bit range. The
  rumble motor does nothing.
- **The cartridge's clock**: mGBA's `RTC_FAKE_EPOCH`: the Clock start
  setting (default 2000-01-01 00:00:00 UTC), then the machine's frames. The
  core's `time()` answers Clock start too.
- **Power** is `reset`.
- **Saved data**: the project's file is copied into a memory file
  (`VFileMemChunk`), so what the game writes is in the machine's memory and
  in every savestate. Export Save Data copies the saved data out directly,
  without mGBA's `savedataClone` (it allocates, and moves the memory file's
  position: a look would change the machine's memory).
- **Memory**: the domains are mGBA's memory blocks under mGBA's names
  (BIOS, EWRAM, IWRAM, MMIO, Palette, VRAM, OAM, ROM on the Game Boy
  Advance; ROM Bank, VRAM, WRAM, SRAM, OAM, MMIO, HRAM on the Game Boy). The
  system bus reads through mGBA's debugger read (`rawRead8`), except two
  places where that read would change the machine: the I/O registers (on the
  Game Boy a read of the keypad register is the game's read, and counted)
  and a Game Boy Advance cartridge's saved data (a read lets mGBA decide its
  kind). Those are read from mGBA's own copies.
- **Registers**: r0 to r15, CPSR and SPSR (the program counter two
  instructions ahead, as on the console), or the SM83's A, F, B, C, D, E, H,
  L, SP, PC, read from the processor as it holds them (mGBA's own
  `readRegister` for CPSR changes the processor's state, so it is not used).
  miniBox's kit adds the CPU Registers and Export Save Data windows.
- **The New Project window's suggestion**: the model the game's file asks
  for (`.gba`; a Game Boy header that says Game Boy Color; else Game Boy).

### The test programs

- `tests/gba-testprog.s`, a Game Boy Advance program of this repository's
  own, assembled in the test script with GNU as and ld for ARM
  (`binutils-arm-none-eabi`, a package on the runners). ARM code, no
  interrupts, no BIOS call: it runs the same on mGBA's BIOS and Nintendo's.
  The console's BIOS checks the logo in a cartridge's header, which this
  repository does not carry; the BIOS test copies it from a game of yours.
  Built with the game code KYGE, mGBA's cartridge table gives it a tilt
  sensor, which it then reads.
- `tests/make-testprog.py`, the Game Boy cartridge of the Gambatte core
  (MBC3 with a clock and battery memory), unchanged.

### What the tests compare, and what they measured (2026-11-29)

Run on a Linux machine (Ubuntu 24.04 container, GCC 13.3, x86_64), against
Chimera's main of 2026-11-27 and its miniBox.

`waterbox/run-gate.sh`: 52 passed, 0 failed, 0 skipped, with the BIOS files
and four games in `tests/roms-local` and `tests/games-local`. Without them
(as on CI) the BIOS and game tests say SKIP and the other 44 run.

- The source is the 0.10.5 tag; the package is not older than its sources;
  each machine declares the core's controls (11 buttons and 4 axes on the
  Game Boy Advance, 9 and 2 on the others); the default bindings name keys
  Chimera knows (155 names); the New Project window's suggestion is GBA,
  GB and GBC for a .gba game, a .gb game and a game whose header says Game
  Boy Color.
- The Game Boy Advance program, on mGBA's BIOS: 299 frames counted in 300;
  each of the 10 buttons is its own bit; lag frames 1 in 300 when it reads
  the buttons (the first frame ends before the program starts), 300 when it
  never does; forced blank shows a white picture; the colours arrive in
  Chimera's order (a pixel the program wrote as 15-bit 0507); 328,708
  samples in 600 frames (600 x 548.625 = 329,175; the first frame is short),
  the pitch following the buttons; Power; Export Save Data (32,768 bytes of
  SRAM) and a project starting from it; the bus at 03000000 equal to IWRAM
  and KEYINPUT read through it, reading it changing nothing; the tilt
  sensor of a cartridge with game code KYGE: level 928 (0x3A0), fully
  tilted 417 and 1440, the axes live only on that cartridge.
- The Game Boy program (MBC3, clock, battery memory): the same checks, and
  the clock: 10 seconds after 600 frames, 20 after 1,200. Export Save Data
  writes 8,240 bytes (8 KB and the clock's 48), and a project from it goes
  on with the clock where it was (10 after 300 frames more, from 5). With
  the screen off LY stays at 0 and mGBA fills the picture with colour 0 of
  the palette in use (not always white: the program changes the palette;
  that is upstream's picture). GBC, SGB (256x224) and a Game Boy game on the
  GBC run; a Game Boy game on the GBC is another machine (its memory
  differs) but draws the same greys, with no boot ROM to colour it.
- Native against sandbox: the same 60 digests of memory, picture and sound
  on the Game Boy Advance with presses and Power, the same 30 with the tilt
  sensor moved; a state saved and loaded every frame (1,061,974 bytes a
  state on the Game Boy Advance, 521,302 on the Game Boy); the machine moved
  to a new sandbox half way; a state kept at 800 and loaded at 1200. The
  same on the Game Boy, the Game Boy Color and the Super Game Boy.
- Refused, each with its reason: a game of the other kind for the model, no
  game, a file that is no game, BIOS on with no BIOS or boot ROM.
- With the BIOS files: the program starts at frame 271 after the Game Boy
  Advance's BIOS (its logo copied from a game), 331 after the Game Boy's
  boot ROM, 177 after the Game Boy Color's, 25 after the Super Game Boy's
  (1 with none); native and sandbox the same.
- Games, 2,000 frames each from the BIOS with Start and A pressed, native
  and sandbox the same: Mega Man Battle Network (USA) and WarioWare, Inc.
  (USA) on the Game Boy Advance, Bugs Bunny Crazy Castle II (USA) on the
  Game Boy, Pokemon Gold (USA, Europe) on the Game Boy Color (sha1
  d8b8a360). None was played through.
- Chimera's headless runner (`chimera-run`) plays projects of both programs
  to the sandbox runner's memory, and reports 299 reads of the buttons in
  300 frames as they happen.

`tests/run-frontend.sh`, in Chimera's window run headless (Qt's offscreen
platform, software drawing): 6 passed. Both programs to the headless
runner's memory at 240x160 and 160x144; the package's keys; the suggestion;
a project with no BIOS refused with the file named; Mega Man Battle Network
with the BIOS from Chimera's firmware, 1,500 frames, to the headless
runner's memory.

Chimera's checks of the package (`test-packages`): all 26 passed.

### Found while testing

- With nothing set, mGBA's core is silent (its volume option is 0): the core
  sets full volume.
- A Game Boy cartridge's memory has no one place: mGBA maps it anew when it
  writes the clock's registers after it (this crashed the native runner,
  which kept the old pointer, on Pokemon Gold with the boot ROM). It is not
  a memory domain; the bus and Export Save Data show it.
- mGBA writes the clock's registers into the save file only once the game
  has stopped writing its memory for a while, so Export Save Data works them
  out itself, as mGBA's latch does.

### Broken on purpose

Each change below was made to a copy of the core, both builds rebuilt, and
the test script run (with the BIOS files and games, without Chimera):

- A and B swapped: `gba:buttons`, `gb:buttons` and `gba:save-data` failed.
- Every frame said to read the buttons: `gba:lag` and `gb:lag` failed.
- The clock not moving: `gb:clock` and `gb:save-data` failed.
- The volume left at mGBA's 0: `gba:sound` and `gb:sound` failed.
- Power doing nothing: `gba:power` and `gb:power` failed.
- Saved data not loaded: `gba:save-data` and `gb:save-data` failed.
- The bus reading zeros: `gba:bus` and `gb:bus` failed.
- The tilt sensor's X always level: `gba:tilt` failed.
- The Game Boy model not applied (always DMG): `consoles:models` failed.
- 32,000 samples a second instead of 32,768: `gba:sound` and `gb:sound`
  failed.
- A saved clock's time not made Clock start: `gb:save-data` failed.
- The suggestion always GB: `package:suggest` failed.
- Red and blue not swapped: `gba:colours` failed.

Not caught, and why:

- The Game Boy's keypad register read through mGBA's own I/O read when a
  tool reads the bus. Between frames that read reaches only Chimera's
  input-poll call (the count of reads starts again with the next frame), and
  no test here watches that call; the machine is the same. The core reads
  the register's copy all the same.
- Idle-loop skipping on (mGBA's "detect"): the test programs wait in loops
  mGBA either does not take for idle or skips to the same cycle; nothing
  here tells the two apart. The option is pinned in the code.

### Where it was run, and what was not

- Linux x86_64 only. Not run: Windows, macOS, and any
  aarch64 build (the scripts follow the Gambatte core's, which builds both
  CPUs in CI; aarch64 is untested here).
- The window test ran headless with Qt's offscreen platform and software
  drawing; no real card was involved (the core draws in software anyway).
- No movie was recorded in the frontend and replayed in a new process; the
  test runners' `--session` (a state moved into a new sandbox) is the
  nearest that was done.
- Not tried: a game with a real-time clock on the Game Boy Advance
  (Pokemon Ruby, Sapphire, Emerald), a solar sensor (Boktai), a gyro sensor
  (WarioWare: Twisted!), a Game Boy MBC7 tilt game, the Game Boy Camera, the
  link cable. The Game Boy Advance clock follows Clock start by mGBA's code;
  no test reads it.
- No game was played through; the four games ran 2,000 frames each.
- No speed was measured.

### Proposed, for the owner (decided: see the next entry)

1. **The systems**: GBA, GB, GBC and SGB as the package's machines. Not
   declared: mGBA's Game Boy Advance running Game Boy games (its AGB model),
   the Game Boy Pocket and the Super Game Boy 2.
2. **BIOS on by default**, as the owner chose for the Gambatte core's Boot
   ROM (2026-10-15): timings as on a console. Off would make the core work
   with nothing but the game.
3. **Idle-loop skipping off.** mGBA's default skips loops it detects, which
   makes a run faster and is usually the same machine, but not always.
4. **Opposite directions both pass** (mGBA's default for the Game Boy
   Advance; its Game Boy default is to cancel them).
5. **The sensors as axes** (tilt, gyro, light level) on P1; the rumble motor
   not shown; the Game Boy Camera's picture, the e-Reader, the Game Boy
   Player and the link cable not offered.
6. **Clock start** at 2000-01-01, the machine's time after it.
7. **Firmware names**: `gba_bios.bin`, `gb_bios.bin`, `gbc_bios.bin`,
   `sgb_bios.bin` (mGBA's and libretro's names), each pinned to the one known
   dump.
8. **mGBA 0.10.5** and not master.

## 2026-11-29: the owner's decisions, and mGBA's master branch

The owner decided the questions of the entry above on 2026-11-29. Each is
marked (user-decided, 2026-11-29), with what was built for it and what
proves it. Measured on the same Linux machine and Chimera as above; the
numbers of the entry above are 0.10.5's and are kept as they were.

### mGBA's master branch (user-decided, 2026-11-29)

`extern/mgba` is mGBA's master branch at **c4fe856f2b33d116b8f54267359d4c81653759f6**
(2026-11-25 01:55:19 -0800, "SDL: Disable Windows message loop when pumping
events"), not the 0.10.5 release. It is not a release; `waterbox/version.c`
says so (0.11-c4fe856f). What changed for the core:

- **Sound**: mGBA's master hands the sound over at the console's own rate
  (`getAudioBuffer`, `audioSampleRate`) where 0.10.5 resampled it with
  blip_buf, which master no longer carries. The core now brings it to
  32,768 samples a second itself, averaging each run of 1, 2, 4 or 8 samples
  (the Game Boy gives 131,072 a second; the Game Boy Advance 32,768, or up
  to 262,144 when a game sets a finer SOUNDBIAS). Whole numbers only. The
  count is the same as on 0.10.5 (328,708 samples in 600 frames on the Game
  Boy Advance program; 329,144 on the Game Boy one, 329,120 before), and the
  samples are not: every report's sound digest differs from 0.10.5's.
- **blip_buf is gone** from the package, and with it the LGPL from its
  licences: mGBA (MPL 2.0) and inih (BSD) remain.
- **mCoreLoadConfig now reads mGBA's own settings file on the computer** (with
  `ENABLE_VFS`, which master's libretro core sets too). In the sandbox that
  asked for `getcwd` (system call 79), which miniBox refuses, so Chimera's
  window could not open a project; natively it would have read
  `~/.config/mgba`. The core now applies its options with
  `mCoreLoadForeignConfig`, which reads no file, and sets `useBios` off so
  mGBA never looks for a BIOS in its own folder.
- **Names**: the Game Boy Advance's memory constants have a `GBA_` prefix;
  `desiredVideoDimensions` is `currentVideoSize`; the rumble interface is
  `reset`/`setRumble(on, since)`/`integrate`. Source files moved
  (`src/gb/mbc/`, `src/util/image/`, new `vector.c`, `sha1.c`, `md5.c`).
- **The machine against 0.10.5**, the same inputs to both builds:
  - the pictures are the same at every report (60 of 60) of the Game Boy
    Advance program, the Game Boy program, Mega Man Battle Network from the
    BIOS and Pokemon Gold with no boot ROM; lag frames the same;
  - mGBA's own BIOS (with BIOS off) changed: 224 of its 16,384 bytes differ
    (master fixed SoftReset, CpuSet and a locked BIOS read);
  - Pokemon Gold on the Game Boy Color: 6,144 bytes of work memory differ
    after 600 frames, in banks 2, 4 and 5: master starts them at 00 where
    0.10.5 started them at FF;
  - savestates are a little larger (1,090,688 bytes on the Game Boy Advance
    program, 1,061,974 before; 586,880 on the Game Boy one, 521,302 before).

### The systems and the hardware models (user-decided, 2026-11-29)

GBA, GB, GBC and SGB as before, and three more of mGBA's Game Boy models as
choices of Model, each a machine of the package: MGB (Game Boy Pocket,
system GB), AGB (a Game Boy Advance running a Game Boy game, system GBC)
and SGB2 (Super Game Boy 2, system SGB), with boot ROMs `mgb_bios.bin`
(4E68F9DA), `agb_bios.bin` (FA5287E2) and `sgb2_bios.bin` (93407EA1).

Proof that each is its own machine, `consoles:registers`: the program keeps
the registers it started with, which a game reads to know where it runs.
With no boot ROM: GB A=01 B=00 C=13, MGB A=FF C=13, SGB A=01 C=14, SGB2 A=FF
C=14, GBC A=11 B=00, AGB A=11 B=01 (the last two with a Game Boy Color
game). With the boot ROMs the program starts at frame 334 (GB and MGB), 186
(GBC and AGB), 28 (SGB and SGB2), 271 (GBA). Native, sandbox and a state
saved and loaded every frame give the same 60 digests on MGB, AGB and SGB2
(`consoles:models-sandbox`), and the boot tests compare native with sandbox
for all seven.

### BIOS on by default (user-decided, 2026-11-29)

Unchanged.

### Idle-loop skipping, a setting, off (user-decided, 2026-11-29)

`idleLoops`: off (mGBA's `ignore`, the default) or on (mGBA's `detect`).

- Off is the run of before: `settings:idle-loops-off`, the setting given as
  off and left out give the same 60 digests.
- It reaches mGBA: `settings:idle-loops-on` reads mGBA's own state through
  the native runner (`MGBA_SHOW_IDLE`): off, optimization -1 (ignore); on,
  1 (detect). The test program's wait (an ARM loop reading VCOUNT) is not a
  loop mGBA skips, and its machine is the same either way.
- On games it matters: with it on, mGBA found and skipped a loop in Mega Man
  Battle Network (at 0800032E) and WarioWare, Inc. (08000F62). Native and
  sandbox still agree, but the machine is not the one with it off: Mega Man
  Battle Network's memory differs at 18 of 20 reports, WarioWare's sound at
  16 (its memory, picture and lag are the same). This is why off is the
  default.

### Opposite directions, a setting, allowed (user-decided, 2026-11-29)

`opposingDirections`: allowed (default) or blocked (mGBA's
`allowOpposingDirections`). `settings:opposing`: Left with Right and Up with
Down held together reach the program as all four (240) when allowed, and as
neither of a pair when blocked, while A after them still reaches it (1), on
the Game Boy and the Game Boy Advance; native and sandbox the same.

### Sensors on P1, and a rumble sign (user-decided, 2026-11-29)

The sensors stay P1's axes. `rumble`: off (default) or on. On, a frame in
which the cartridge's motor ran shows a 16 by 10 sign in the picture's top
right corner, drawn into the picture Chimera reads and never into mGBA's.
The motor's state is noted by the core's own `mRumble` and read back by
nothing of the machine.

- `settings:rumble`: a Game Boy MBC5 rumble cartridge of this repository's
  (`tests/make-testprog.py rumble`) runs the motor while A is held (frames
  50 to 69, and frame 70, where the program sees A let go). With Rumble on,
  only the reports of frames 50, 60 and 70 differ from Rumble off, at frame
  60 in 72 pixels at x 143-158, y 2-9 of 160x144; the memory and sound are
  the same; a cartridge with no motor gives the same pictures with Rumble
  on; native, sandbox and a state every frame agree with it on.
- `settings:rumble-gba`: the same on the Game Boy Advance, a program with
  the game code RZWE (mGBA's table gives it a rumble motor, as WarioWare:
  Twisted! has) driving the motor through the cartridge's I/O port: frames
  50, 60, 70, at x 223-238, y 2-9 of 240x160.
- No game with a rumble motor was at hand (none in the owner's ROM
  folders): `game:rumble` says SKIP. The test programs stand in for one.

### The clock's start, a setting (user-decided, 2026-11-29)

`clockStart`, a date and time (Chimera's `datetime`), default 2000-01-01
00:00:00 UTC, part of the project's settings and so of the machine. It is
the core's own setting and not Chimera's project clock start (the
sandbox's, default 2017-05-27 12:44:28): Chimera's design log says a core
whose clock is its own does not follow that one, and the Cemu and 86Box
cores take their emulated clocks' start the same way. `settings:clock-start`:
with 1000000000 the cartridge's clock reads 1000000010 after 600 frames, and
946684810 with the default.

### Firmware names and hashes (user-decided, 2026-11-29)

Unchanged, and the three new boot ROMs above named the same way.

### Publishing (user-decided, 2026-11-29)

The owner publishes: the repository, the roster row and the README row.

### Measured (2026-11-29, on c4fe856f)

- `waterbox/run-gate.sh`: 65 passed, 0 failed, 1 skipped (`game:rumble`, no
  rumble game), with the seven BIOS files and four games of tests/roms-local
  and tests/games-local. On CI the BIOS and game tests say SKIP.
- `tests/run-frontend.sh`: 6 passed (Chimera's window, headless, Qt's
  software drawing).
- Chimera's `test-packages`: 26 passed.
- Broken on purpose, each change in a copy of the core, both builds
  rebuilt, the test script run: every change listed in the entry above was
  caught again on master by the same tests, and these new ones were caught:
  opposite directions not passed to mGBA (`settings:opposing`); the idle
  setting not passed (`settings:idle-loops-on`); the rumble sign drawn with
  Rumble off, and never drawn (`settings:rumble`, `settings:rumble-gba`);
  MGB set up as a DMG (`consoles:registers`); Clock start not read
  (`settings:clock-start`). Not caught: the sound's first sample of each run
  taken instead of the run's average (the tests count samples and check that
  the sound follows the buttons, not its shape); the GB keypad read through
  mGBA's own I/O read (as before); and 32,000 for the core's rate, which on
  master changes nothing (the rate is now only the divisor of the console's,
  and both round to the same).

### Not proved

The same as above: no Windows, macOS or aarch64 run, no movie replayed in a
new process, no game played through, no rumble, solar, gyro or real-time
clock game, no Game Boy Camera or link cable.

## 2026-12-11: the picture and the drawing switch are in no state

Chimera's Turbo seek runs frames without drawing them
(`SetRenderingEnabled(0)`) and stores states on the way. The picture the core
hands to Chimera (`g_picture`) and the drawing switch (`g_render`) were in
ordinary memory, so a state stored after a frame run without drawing held the
last picture drawn before the seek and the switch off, and a state stored
after the same frame drawn held that frame's picture and the switch on. The
machine was the same, but the two states were not the same bytes, and
TAStudio's state history check reported them as bad. Each core fixes this in
its own repository, and every core's test script runs Chimera's check for it
(user-decided, 2026-12-10).

- **The fix**: `g_picture` and `g_render` are `ECL_INVISIBLE`, so no state
  holds them. Both are output only: every frame drawn copies the whole
  picture from mGBA's own buffer (`g_draw`), which mGBA draws into on every
  frame whether the core draws or not, and which stays in the state, as do
  the picture's size and the rumble sign's flags.
- **The test**: `engine:turbo-states` runs `chimera-run --check-turbo-states
  100,200,300` on the Game Boy Advance test program's project, and CI asks
  for it by name.
- **Measured** (jaffanator01, Chimera 009340d4): before, frames 100, 200 and
  300 differed in `g_render` (1 byte) and `g_picture` (156,736 bytes on the
  Game Boy Advance, 95,296 on the Game Boy); after, all three are the same,
  in 1.2 s for 4 runs of 300 frames. A state at frame 300 went from 554,118
  to 550,022 bytes (Game Boy Advance) and from 472,198 to 468,102 (Game Boy).
  Broken on purpose (`g_picture` back in the state), the test fails naming
  `g_picture`.
- **Games**: Another World (Game Boy Advance) and Prince of Persia (Game Boy
  Color), 600 frames with nothing pressed, from a local folder: the same at
  frames 200, 400 and 600.
- **A Super Game Boy game** (2026-12-13): Pokemon Gold on the SGB machine,
  with its boot ROM, the game's border and colours drawn, from a local
  folder. 2,400 frames, with A, Start and A pressed at frames 1,800, 2,000
  and 2,200 (the intro skipped, the title's menu, a new game begun): the
  same at frames 600, 1,200, 1,800 and 2,400, in 4.0 s for 4 runs; a state
  is 648,326 bytes. Run on the published package of d3fd148
  (nightly-2026-12-11) with Chimera 414da0c9.
- **Not proved**: a game played further than its first menus.
