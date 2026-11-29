# chimera-core-mgba

A core for [Chimera](https://github.com/ToolAssisted-run/chimera), the
frontend for tool-assisted speedruns, for the **Game Boy Advance**, the
**Game Boy**, the **Game Boy Color** and the **Super Game Boy**. It is built
on [mGBA](https://github.com/mgba-emu/mgba) 0.10.5 and produces one file,
`mgba.chimeraCore`, that goes in Chimera's `cores` folder.

## Status

New, and not published yet. [docs/PLAN.md](docs/PLAN.md) says what was
tested and what was not.

## What you bring

- A game: a `.gba` file, or a `.gb` or `.gbc` file.
- With the BIOS setting on (the default), the console's own start-up
  program, which is Nintendo's: `gba_bios.bin` (Game Boy Advance),
  `gb_bios.bin` (Game Boy), `gbc_bios.bin` (Game Boy Color) or
  `sgb_bios.bin` (Super Game Boy). With BIOS off none is needed: the Game
  Boy Advance runs on mGBA's own replacement BIOS.

## Buttons, sensors and settings

- **Buttons**: Up, Down, Left, Right, Start, Select, B, A, and L and R on the
  Game Boy Advance. **Power** turns the console off and on again.
- **Sensors**, as axes, live only when the cartridge has one: Tilt X and
  Tilt Y (a tilt sensor, also a Game Boy MBC7 cartridge's), Gyro Z (a gyro
  sensor) and Light Level (a solar sensor).
- **Model**: GBA, GB, GBC or SGB, chosen with the machine in the New
  Project window.
- **BIOS**: on (the console's own start-up) or off.
- **Clock start**: the date a cartridge's clock starts at. It then counts
  the console's own time, so a movie replays the same.

Emulator > Export Save Data writes the cartridge's battery memory as mGBA
writes it; a project can start from one. RAM Watch and RAM Search read
mGBA's memory areas and the system bus.

## Building and testing

[docs/BUILDING.md](docs/BUILDING.md) has every step.

## Licence

This repository's own code is MIT. mGBA is under the Mozilla Public License
2.0; the package holds it, blip_buf (LGPL 2.1) and inih (BSD). See
[LICENSE](LICENSE).
