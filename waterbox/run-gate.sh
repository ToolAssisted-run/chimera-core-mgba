#!/bin/bash
# The core's tests. Each line says what was compared. The script ends with a
# count of tests that passed, failed and were skipped, and with an error if
# any failed. A skipped test is not a pass.
#
#   waterbox/run-gate.sh
#
# CHIMERA_ROOT=<a Chimera checkout> adds the tests that run the package in
# Chimera's own headless runner (waterbox/build-package.sh -r <it> first),
# and the check of the default key bindings' names.
#
# Needs the native build (meson setup build/meson-native ... && ninja) and
# the sandboxed core (waterbox/setup-guest.sh && ninja -C build/meson-guest):
# docs/BUILDING.md. And Python 3, and GNU as and ld for ARM
# (binutils-arm-none-eabi), which build the Game Boy Advance test program.
#
# WHAT RUNS WITH NO FILES OF YOURS: everything but the BIOS and game tests.
# tests/gba-testprog.s is a Game Boy Advance program of this repository's own
# that reads the buttons, keeps a battery-backed memory, makes a tone and
# reads a tilt sensor; tests/make-testprog.py writes a Game Boy cartridge of
# this repository's own that does the same on the Game Boy and reads the
# cartridge's clock.
#
# WHAT NEEDS YOUR FILES (skipped without them):
#   tests/roms-local/  the BIOS and boot ROMs, under the names the core mounts
#                      them by: gba_bios.bin, gb_bios.bin, gbc_bios.bin,
#                      sgb_bios.bin
#   tests/games-local/ any .gba, .gb and .gbc games; each runs 2,000 frames.
#                      The Game Boy Advance BIOS test also takes the logo of
#                      the first .gba game there (the console's BIOS checks
#                      it; this repository does not carry it)
#
# The ways a test passes on a broken thing (Chimera's docs/gates.md) that
# these are written against: a machine that did nothing agrees with itself,
# so a run is first checked to have got somewhere; the end of a run hides a
# run that went another way and came back, so runs are compared as a stream
# of digests; and a comparison that cannot fail proves nothing, so each
# "the same" has a run beside it that must come out different.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
native="$root/build/meson-native/run-native"
runwbx="$root/build/meson-native/run-wbx"
core="$root/build/meson-guest/core.wbx"
chimera_root="${CHIMERA_ROOT:-}"
roms="$root/tests/roms-local"
games="$root/tests/games-local"

work="$(mktemp -d)"
# GATE_KEEP=1 keeps the work folder (the runs' output and dumps) and says where
if [ -n "${GATE_KEEP:-}" ]; then trap 'echo "work folder kept: $work"' EXIT; else trap 'rm -rf "$work"' EXIT; fi
ok=0; failed=0; skipped=0
report() { # <test> <PASS|FAIL|SKIP> <what>
	printf '%-24s %-6s %s\n' "$1" "$2" "$3"
	case "$2" in PASS) ok=$((ok + 1)) ;; FAIL) failed=$((failed + 1)) ;; *) skipped=$((skipped + 1)) ;; esac
}
# check <test> <what> <condition...>
check() {
	ck_test="$1"; ck_what="$2"; shift 2
	if "$@"; then report "$ck_test" PASS "$ck_what"; else report "$ck_test" FAIL "$ck_what"; fi
}
stream() { grep '^frame' "$1"; }
same() { [ -s "$1" ] && [ -s "$2" ] && cmp -s "$1" "$2"; }
differ() { [ -s "$1" ] && [ -s "$2" ] && ! cmp -s "$1" "$2"; }
# field <file> <name>: the value after a name in the file's last report line
field() { stream "$1" | tail -1 | awk -v f="$2" '{for (i = 1; i <= NF; i++) if ($i == f) { print $(i + 1); exit }}'; }
pictures() { stream "$1" | awk '{print $7}' | sort -u | wc -l; }
sounds() { stream "$1" | awk '{print $10}' | sort -u | wc -l; }
size() { stream "$1" | tail -1 | awk '{print $6}'; }
# r <WRAM dump> <name>: what the Game Boy test program left in its memory;
# a <IWRAM dump> <name>: what the Game Boy Advance one left
r() { python3 "$root/tests/results.py" "$1" "$2" 2> /dev/null; }
a() { python3 "$root/tests/gba-results.py" "$1" "$2" 2> /dev/null; }
# folder <name> <settings json> <game> [<save data>] [<firmware>...]: a work
# folder as the sandbox mounts a project - every file under its name
folder() {
	fd_name="$1"; fd_settings="$2"; fd_game="$3"; fd_save="${4:-}"
	shift 3; [ $# -gt 0 ] && shift
	rm -rf "${work:?}/$fd_name"; mkdir -p "$work/$fd_name"
	cp "$fd_game" "$work/$fd_name/$(basename "$fd_game")"
	if [ -n "$fd_save" ]; then
		cp "$fd_save" "$work/$fd_name/$(basename "$fd_save")"
		printf '{"game":["%s"],"savedata":["%s"]}' "$(basename "$fd_game")" "$(basename "$fd_save")" > "$work/$fd_name/slots"
	else
		printf '{"game":["%s"]}' "$(basename "$fd_game")" > "$work/$fd_name/slots"
	fi
	for fw in "$@"; do cp "$fw" "$work/$fd_name/"; done
	printf '%s' "$fd_settings" > "$work/$fd_name/settings"
}
nat() { nt_out="$1"; nt_dir="$2"; shift 2; "$native" "$work/$nt_dir" "$@" > "$work/$nt_out.out" 2> "$work/$nt_out.err"; }
box() { bx_out="$1"; bx_dir="$2"; shift 2; "$runwbx" "$core" "$work/$bx_dir" "$@" > "$work/$bx_out.out" 2> "$work/$bx_out.err"; }
# index <folder> <control>: the control's place in the panel
index() { "$native" "$work/$1" --frames 1 --list-panel 2> /dev/null | grep "'$2'" | head -1 | awk '{print $2}'; }
# repeats <file> <first> <second> <count> <step>: do the report lines from
# frame <second> on repeat those from frame <first> on (run-wbx --rewind)
repeats() {
	awk -v a="$2" -v b="$3" -v n="$4" -v step="$5" '
		/^frame/ { f = $2; $1 = ""; $2 = ""; sub(/ lag [0-9]+$/, ""); line[f] = $0 }
		END {
			for (i = step; i < n; i += step) {
				if (!((a + i) in line) || !((b + i) in line) || line[a + i] != line[b + i]) exit 1
				seen++
			}
			exit seen > 0 ? 0 : 1
		}' "$1"
}
# white <picture>: is a --vid-out picture all white
# flat <picture>: is a --vid-out picture one colour
flat() { python3 -c "import sys; d = open(sys.argv[1], 'rb').read().split(b'\n', 1)[1]; print(int(len(d) > 0 and len(set(d[i:i + 4] for i in range(0, len(d), 4))) == 1))" "$1" 2> /dev/null; }
white() { python3 -c "import sys; d = open(sys.argv[1], 'rb').read().split(b'\n', 1)[1]; print(int(len(d) > 0 and set(d) == {255}))" "$1" 2> /dev/null; }

if [ ! -x "$native" ] || [ ! -x "$runwbx" ] || [ ! -f "$core" ]; then
	echo "not built: this needs build/meson-native/run-native and run-wbx, and build/meson-guest/core.wbx (docs/BUILDING.md)" >&2
	exit 1
fi

# ------------------------------------------------- the source and the package
patches="$(ls "$root"/patches/*.patch 2> /dev/null | wc -l)"
check "source:pinned" "extern/mgba is the pinned commit ($(git -C "$root/extern/mgba" describe --tags 2> /dev/null)), with the $patches patches of patches/" \
	sh -c "sh '$here/apply-patches.sh' > '$work/patches.log' 2>&1 && [ \"\$(git -C '$root' ls-files -s extern/mgba | awk '{print \$2}')\" = \"\$(git -C '$root/extern/mgba' rev-parse HEAD)\" ]"

stale=""
for src in "$here"/mgba-core.c "$here"/version.c "$root"/meson.build "$root"/patches/*.patch; do
	[ -e "$src" ] || continue
	[ "$core" -nt "$src" ] || stale="$stale $(basename "$src")"
	[ "$native" -nt "$src" ] || stale="$stale $(basename "$src")(native)"
done
check "package:fresh" "core.wbx and run-native are not older than their sources${stale:+ (older than:$stale)}" [ -z "$stale" ]

# ------------------------------------------------- the test programs
progs="$work/progs"
mkdir -p "$progs"
have_as=1
command -v arm-none-eabi-as > /dev/null && command -v arm-none-eabi-ld > /dev/null || have_as=0
if [ "$have_as" = 1 ]; then
	python3 "$root/tests/make-gba-testprog.py" "$progs/testprog.gba"
	python3 "$root/tests/make-gba-testprog.py" "$progs/nopad.gba" nopad
	python3 "$root/tests/make-gba-testprog.py" "$progs/tilt.gba" tilt
fi
python3 "$root/tests/make-testprog.py" "$progs/testprog.gb"
python3 "$root/tests/make-testprog.py" "$progs/testprog.gbc"
python3 "$root/tests/make-testprog.py" "$progs/nopad.gb" nopad
off='{"bios":"off"}'
folder t "{\"model\":\"GB\",\"bios\":\"off\"}" "$progs/testprog.gb"
folder q "{\"model\":\"GB\",\"bios\":\"off\"}" "$progs/nopad.gb"
"$native" "$work/t" --frames 1 --list-panel > "$work/panel-gb.out" 2> /dev/null

# ------------------------------------------------- the Game Boy Advance
if [ "$have_as" = 1 ]; then
	folder v "{\"model\":\"GBA\",\"bios\":\"off\"}" "$progs/testprog.gba"
	folder vq "{\"model\":\"GBA\",\"bios\":\"off\"}" "$progs/nopad.gba"
	folder vt "{\"model\":\"GBA\",\"bios\":\"off\"}" "$progs/tilt.gba"
	"$native" "$work/v" --frames 1 --list-panel > "$work/panel-gba.out" 2> /dev/null
	check "package:controls" "each of the package's machines declares the core's own controls, in the core's order: $(grep -c '^panel' "$work/panel-gba.out") buttons and $(grep -c '^axis' "$work/panel-gba.out") axes on the Game Boy Advance, $(grep -c '^panel' "$work/panel-gb.out") and $(grep -c '^axis' "$work/panel-gb.out") on the Game Boy, Game Boy Color and Super Game Boy" \
		python3 - "$here/waterbox.config" "$work/panel-gba.out" "$work/panel-gb.out" "$here/mgba-core.c" <<'PY'
import json, re, sys
cfg = json.load(open(sys.argv[1]))
def panel(path):
    lines = open(path).read().splitlines()
    return [l[l.index("'") + 1:l.rindex("'")] for l in lines if l.startswith("panel ")], len([l for l in lines if l.startswith("axis ")])
gba, gba_axes = panel(sys.argv[2])
gb, gb_axes = panel(sys.argv[3])
names = re.search(r'kAxisNames\[kGbaAxes\] = \{([^}]*)\}', open(sys.argv[4]).read()).group(1)
axes = re.findall(r'"([^"]*)"', names)
ok = len(gba) == 11 and len(gb) == 9 and gba_axes == 4 and gb_axes == 2
for m in cfg["machines"]:
    want, want_axes = (gba, axes) if m["id"] == "GBA" else (gb, axes[:2])
    ok = ok and m["input"]["buttons"] == want and [x["name"] for x in m["input"]["axes"]] == want_axes
sys.exit(0 if ok else 1)
PY

	nat gidle v --frames 300 --report 25 --dump-domain IWRAM "$work/gidle.iwram"
	check "gba:runs" "the Game Boy Advance test program runs on mGBA's own BIOS: it counted $(a "$work/gidle.iwram" frames) frames in 300, with $(pictures "$work/gidle.out") different pictures in 12 reports, at $(size "$work/gidle.out")" \
		sh -c "[ '$(a "$work/gidle.iwram" frames)' -ge 295 ] && [ $(pictures "$work/gidle.out") -ge 12 ] && [ '$(size "$work/gidle.out")' = 240x160 ]"

	: > "$work/gbuttons.txt"
	for ((b = 0; b < 10; b++)); do
		"$native" "$work/v" --frames 100 --press "$b":60:60 --dump-domain IWRAM "$work/gb1.iwram" > /dev/null 2>&1
		echo "$b $(a "$work/gb1.iwram" padSeen)" >> "$work/gbuttons.txt"
	done
	# KEYINPUT's bits: A 0, B 1, Select 2, Start 3, Right 4, Left 5, Up 6, Down 7, R 8, L 9
	check "gba:buttons" "each of the 10 buttons, held alone, is the console's own bit for it and no other (Up Down Left Right Start Select B A L R: $(awk '{printf "%s ", $2}' "$work/gbuttons.txt"))" \
		[ "$(awk '{printf "%s ", $2}' "$work/gbuttons.txt")" = "64 128 32 16 8 4 2 1 512 256 " ]

	nat glag vq --frames 300 --report 100
	check "gba:lag" "a frame is a lag frame when the program did not read the buttons: the program that reads them every frame has $(field "$work/gidle.out" lag) in 300 (the first frame ends before it starts reading), its twin that never does $(field "$work/glag.out" lag)" \
		[ "$(field "$work/gidle.out" lag) $(field "$work/glag.out" lag)" = "1 300" ]

	nat gdark v --frames 200 --report 10 --press 5:50:60 --dump-domain IWRAM "$work/gdark.iwram"
	nat gdark80 v --frames 80 --report 80 --press 5:50:60 --vid-out "$work/gdark80.vid"
	nat gdark40 v --frames 40 --report 40 --vid-out "$work/gdark40.vid"
	gdark_pics="$(stream "$work/gdark.out" | awk '$2 >= 60 && $2 <= 105 {print $7}' | sort -u | wc -l)"
	check "gba:screen-off" "with the picture off (Select held from frame 50 to 109: forced blank) the console shows a white screen, every frame the same ($gdark_pics picture in the 5 reports from 60 to 100; white: $(white "$work/gdark80.vid"), and not white with it on: $(white "$work/gdark40.vid")), and the program goes on counting ($(a "$work/gdark.iwram" frames) frames in 200)" \
		sh -c "[ $gdark_pics = 1 ] && [ '$(white "$work/gdark80.vid")' = 1 ] && [ '$(white "$work/gdark40.vid")' = 0 ] && [ '$(a "$work/gdark.iwram" frames)' -ge 195 ]"

	# the colours: the program fills the top of the screen with colour
	# (frame count x 0x21) in the console's 15 bits (red low, blue high); the
	# picture Chimera gets is BGRA, so blue is its first byte and red its third
	colour="$(python3 - "$work/gdark40.vid" <<'PY'
import sys
d = open(sys.argv[1], "rb").read().split(b"\n", 1)[1]
b, g, r = d[0] >> 3, d[1] >> 3, d[2] >> 3
c = r | g << 5 | b << 10
print("%04x %s" % (c, "match" if any(((k * 0x21) & 0x7FFF) == c for k in range(30, 41)) else "no"))
PY
)"
	check "gba:colours" "the top-left pixel at frame 40 is the colour the program wrote, with red, green and blue in Chimera's order (as 15 bits: $colour; the program writes frame x 0x21)" \
		sh -c "[ '${colour#* }' = match ]"

	mkdir -p "$work/gsnd-av" "$work/gidle-av"
	nat gsnd v --frames 600 --report 5 --press 7:100:200 --av-stream "$work/gsnd-av"
	nat gidleav v --frames 600 --report 5 --av-stream "$work/gidle-av"
	gtotal="$(( $(wc -c < "$work/gsnd-av/audio.raw") / 4 ))"
	gwant="$(( 600 * 280896 / 512 ))"
	check "gba:sound" "$gtotal sound samples in 600 frames, 32,768 a second (600 frames of 280,896 cycles at 16,777,216 a second would be $gwant); the pitch follows the buttons: with A held the sound differs from the run without, and the sound is not silence" \
		sh -c "[ $((gwant - gtotal)) -ge -2 ] && [ $((gwant - gtotal)) -le 549 ] && ! cmp -s '$work/gsnd-av/audio.raw' '$work/gidle-av/audio.raw' && [ $(sounds "$work/gsnd.out") -ge 3 ] && python3 -c \"import sys; d = open(sys.argv[1], 'rb').read(); sys.exit(0 if d.strip(b'\\\\0') else 1)\" '$work/gsnd-av/audio.raw'"

	gpw="$(index v Power)"
	nat gpower v --frames 300 --press "$gpw":100:1 --dump-domain IWRAM "$work/gpower.iwram"
	check "gba:power" "Power starts the console again: the program counted $(a "$work/gpower.iwram" frames) frames after it (of 200), and its count of starts in the cartridge's memory is $(a "$work/gpower.iwram" starts) (1 after one start more: the memory starts at FF)" \
		sh -c "[ '$(a "$work/gpower.iwram" frames)' -ge 195 ] && [ '$(a "$work/gpower.iwram" frames)' -le 200 ] && [ '$(a "$work/gpower.iwram" starts)' = 1 ]"

	mkdir -p "$work/gsv"
	nat gsv v --frames 300 --press 7:100:5 --savedata-out "$work/gsv"
	gsav="$work/gsv/testprog.sav"
	folder gsv2 "{\"model\":\"GBA\",\"bios\":\"off\"}" "$progs/testprog.gba" "$gsav"
	nat gsv2 gsv2 --frames 300 --dump-domain IWRAM "$work/gsv2.iwram"
	check "gba:save-data" "Export Save Data writes testprog.sav, the cartridge's 32 KB of SRAM ($(wc -c < "$gsav" 2> /dev/null) bytes, A pressed: byte 1 is $(od -An -tu1 -j1 -N1 "$gsav" 2> /dev/null | tr -d ' ')); a project with it begins from it: the count of starts goes on ($(a "$work/gsv2.iwram" starts))" \
		sh -c "[ '$(wc -c < "$gsav" 2> /dev/null)' = 32768 ] && [ '$(od -An -tu1 -j1 -N1 "$gsav" 2> /dev/null | tr -d ' ')' = 1 ] && [ '$(a "$work/gsv2.iwram" starts)' = 1 ]"

	nat gbus v --frames 300 --report 25 --watch 0x04000130:2 --dump-domain bus:0x03000000:8 "$work/gbus.bin" --dump-domain bus:0x04000130:2 "$work/gkeys.bin"
	head -c 8 "$work/gidle.iwram" > "$work/gidle8.bin"
	stream "$work/gbus.out" > "$work/gbus.stream"; stream "$work/gidle.out" > "$work/gidle.stream"
	check "gba:bus" "the system bus at 03000000 holds what IWRAM does ($(od -An -tx1 -N8 "$work/gbus.bin" | tr -d ' ')), KEYINPUT reads through it ($(od -An -tx1 -N2 "$work/gkeys.bin" | tr -d ' '): nothing held), and reading it at every report during the run (KEYINPUT, $(grep -c '^watch' "$work/gbus.out") times) changes nothing in the run, lag frames included" \
		sh -c "cmp -s '$work/gbus.bin' '$work/gidle8.bin' && [ '$(od -An -tx1 -N2 "$work/gkeys.bin" | tr -d ' ')' = ff03 ] && [ \$(grep -c '^watch' '$work/gbus.out') = 12 ] && cmp -s '$work/gbus.stream' '$work/gidle.stream'"

	"$native" "$work/vt" --frames 1 --list-panel > "$work/panel-tilt.out" 2> /dev/null
	nat gtilt0 vt --frames 60 --dump-domain IWRAM "$work/gtilt0.iwram"
	nat gtilt1 vt --frames 60 --axis 0:32767:10:100 --axis 1:-32768:10:100 --dump-domain IWRAM "$work/gtilt1.iwram"
	check "gba:tilt" "a cartridge with a tilt sensor (game code KYGE, as mGBA's table has it) makes P1 Tilt X and Y live and leaves Gyro Z and Light Level not ($(grep '^axis' "$work/panel-tilt.out" | awk '{printf "%s ", $3}')- on the plain program: $(grep '^axis' "$work/panel-gba.out" | awk '{printf "%s ", $3}')); level, the sensor reads $(a "$work/gtilt0.iwram" tiltX) and $(a "$work/gtilt0.iwram" tiltY) (0x3A0 = 928), tilted fully one way and the other, $(a "$work/gtilt1.iwram" tiltX) and $(a "$work/gtilt1.iwram" tiltY)" \
		sh -c "[ \"\$(grep '^axis' '$work/panel-tilt.out' | awk '{printf \"%s \", \$3}')\" = 'active active - - ' ] && [ \"\$(grep '^axis' '$work/panel-gba.out' | awk '{printf \"%s \", \$3}')\" = '- - - - ' ] && [ '$(a "$work/gtilt0.iwram" tiltX) $(a "$work/gtilt0.iwram" tiltY)' = '928 928' ] && [ '$(a "$work/gtilt1.iwram" tiltX) $(a "$work/gtilt1.iwram" tiltY)' = '417 1440' ]"

	# native and sandbox, states: Select held from frame 280 to 320 turns the
	# picture off around the frame where --session moves the machine to a new
	# sandbox (300)
	gall="--frames 600 --report 10 --press 7:50:40 --press 0:80:30 --press 4:200:5 --press 8:220:20 --press 5:280:40 --press 2:330:60 --press $gpw:400:1"
	nat gall v $gall
	nat gidle10 v --frames 600 --report 10
	box gall-box v $gall
	box gall-rr v $gall --rerecord
	box gall-ss v $gall --session
	tall="--frames 300 --report 10 --axis 0:20000:50:100 --axis 1:-9000:120:100"
	nat tall vt $tall
	box tall-box vt $tall
	box tall-rr vt $tall --rerecord
	for n in gall gall-box gall-rr gall-ss gidle10 tall tall-box tall-rr; do stream "$work/$n.out" > "$work/$n.stream"; done
	check "gba:sandbox" "native and sandbox print the same $(wc -l < "$work/gall.stream") digests of memory, picture and sound, with buttons pressed and Power, and the same $(wc -l < "$work/tall.stream") with the tilt sensor moved" \
		sh -c "cmp -s '$work/gall.stream' '$work/gall-box.stream' && cmp -s '$work/tall.stream' '$work/tall-box.stream' && [ -s '$work/gall.stream' ] && [ -s '$work/tall.stream' ]"
	check "gba:presses-change-the-run" "the run with presses differs from the idle one" differ "$work/gall.stream" "$work/gidle10.stream"
	check "gba:state-every-frame" "a state saved and loaded every frame changes nothing ($(cat "$work/gall-rr.out" "$work/gall-rr.err" | grep -o 'stateBytes=[0-9]*' | head -1 | sed 's/stateBytes=//') bytes a state), with the tilt sensor too" \
		sh -c "[ -s '$work/gall-rr.stream' ] && cmp -s '$work/gall-box.stream' '$work/gall-rr.stream' && [ -s '$work/tall-rr.stream' ] && cmp -s '$work/tall-box.stream' '$work/tall-rr.stream'"
	check "gba:state-other-box" "a state moved to a new sandbox half way changes nothing" same "$work/gall-box.stream" "$work/gall-ss.stream"
	box grewind v --frames 1600 --report 5 --rewind --press 5:790:40 --press 5:1190:40
	check "gba:state-rewind" "a state kept at frame 800, with the picture off, and loaded at 1200: the frames after the load repeat those after the save" \
		repeats "$work/grewind.out" 800 1200 380 5

	folder wrong1 "{\"model\":\"GB\",\"bios\":\"off\"}" "$progs/testprog.gba"
	nat wrong1 wrong1 --frames 1
	folder wrong2 "{\"model\":\"GBA\",\"bios\":\"off\"}" "$progs/testprog.gb"
	nat wrong2 wrong2 --frames 1
	check "refused:wrong-machine" "a Game Boy Advance game on a Game Boy model, and a Game Boy game on the Game Boy Advance, are refused, and say which machine to choose" \
		sh -c "grep -q 'Init failed.*error.not_gb' '$work/wrong1.out' '$work/wrong1.err' && grep -q 'Init failed.*error.not_gba' '$work/wrong2.out' '$work/wrong2.err'"
	folder nobios '{"model":"GBA"}' "$progs/testprog.gba"
	nat nobios nobios --frames 1
	check "refused:no-bios" "with BIOS 'on' and no BIOS given, the machine is refused, and says which file it needs" grep -q "Init failed.*error.bios.gba_bios.bin" "$work/nobios.out" "$work/nobios.err"
	"$native" "$work/v" --suggest > "$work/vsug.json" 2> /dev/null
	"$native" "$work/t" --suggest > "$work/tsug.json" 2> /dev/null
	folder csug '{}' "$progs/testprog.gbc"
	"$native" "$work/csug" --suggest > "$work/csug.json" 2> /dev/null
	check "package:suggest" "for the New Project window the core suggests the console the game's file asks for: $(for f in vsug tsug csug; do python3 -c "import json, sys; print(json.load(open(sys.argv[1]))['values'].get('model'), end=' ')" "$work/$f.json" 2> /dev/null; done)(a .gba game, a .gb game, a game whose header says it works on the Game Boy Color)" \
		sh -c "[ \"\$(for f in vsug tsug csug; do python3 -c \"import json, sys; print(json.load(open(sys.argv[1]))['values'].get('model'), end=' ')\" '$work/'\$f.json; done)\" = 'GBA GB GBC ' ]"
else
	for t in package:controls gba:runs gba:buttons gba:lag gba:screen-off gba:colours gba:sound gba:power gba:save-data gba:bus gba:tilt \
		gba:sandbox gba:presses-change-the-run gba:state-every-frame gba:state-other-box gba:state-rewind refused:wrong-machine refused:no-bios package:suggest; do
		report "$t" SKIP "needs arm-none-eabi-as and arm-none-eabi-ld (binutils-arm-none-eabi), which build the Game Boy Advance test program"
	done
fi

if [ -n "$chimera_root" ] && [ -f "$chimera_root/source/ui/qt/key_codes.inc" ]; then
	check "package:key-names" "every host key the package's default bindings name is a key Chimera knows: $(python3 "$root/tests/check-key-names.py" "$chimera_root" "$here/default_keybinds.json" 2>&1)" \
		sh -c "python3 '$root/tests/check-key-names.py' '$chimera_root' '$here/default_keybinds.json' > /dev/null 2>&1"
else
	report "package:key-names" SKIP "needs CHIMERA_ROOT, whose source names the keys Chimera knows"
fi

# ------------------------------------------------- the Game Boy
nat idle t --frames 300 --report 25 --dump-domain WRAM "$work/idle.wram"
check "gb:runs" "the Game Boy test program runs with no boot ROM: it counted $(r "$work/idle.wram" frames) frames in 300, with $(pictures "$work/idle.out") different pictures in 12 reports, at $(size "$work/idle.out")" \
	sh -c "[ '$(r "$work/idle.wram" frames)' -ge 295 ] && [ $(pictures "$work/idle.out") -ge 12 ] && [ '$(size "$work/idle.out")' = 160x144 ]"

: > "$work/buttons.txt"
for ((b = 0; b < 8; b++)); do
	"$native" "$work/t" --frames 100 --press "$b":60:60 --dump-domain WRAM "$work/eb.wram" > /dev/null 2>&1
	echo "$b $(r "$work/eb.wram" padSeen)" >> "$work/buttons.txt"
done
# the program's bits: Down, Up, Left, Right on top, Start, Select, B, A below
check "gb:buttons" "each of the 8 buttons, held alone, is the Game Boy's own bit for it and no other ($(awk '{printf "%s ", $2}' "$work/buttons.txt"))" \
	[ "$(awk '{printf "%s ", $2}' "$work/buttons.txt")" = "64 128 32 16 8 4 2 1 " ]

nat lag q --frames 300 --report 100
check "gb:lag" "a frame is a lag frame when the program did not read the buttons: the program that reads them every frame has $(field "$work/idle.out" lag) in 300, its twin that never does $(field "$work/lag.out" lag)" \
	[ "$(field "$work/idle.out" lag) $(field "$work/lag.out" lag)" = "1 300" ]

nat dark t --frames 200 --report 10 --press 5:50:60 --watch 0xFF44:1 --dump-domain WRAM "$work/dark.wram"
nat dark80 t --frames 80 --report 80 --press 5:50:60 --vid-out "$work/dark80.vid"
# LY (FF44), the line the screen is at, as each report sees it: the program
# reports at the start of the vertical blank, line 144 (90); with the screen
# off the Game Boy holds it at 0
ly_off="$(awk '/^frame/ {f = $2} /^watch/ {if (f >= 60 && f <= 100) printf "%s ", $2}' "$work/dark.out")"
ly_on="$(awk '/^frame/ {f = $2} /^watch/ {if (f == 40 || f == 150) printf "%s ", $2}' "$work/dark.out")"
check "gb:screen-off" "with the screen off (Select held from frame 50 to 109) the screen's line counter stays at 0 (LY at the reports from 60 to 100: $ly_off; at 40 and 150, with it on: $ly_on), mGBA fills the picture with one colour, the first of the palette in use (one colour: $(flat "$work/dark80.vid")), and the program goes on counting ($(r "$work/dark.wram" frames) frames in 200)" \
	sh -c "[ '$ly_off' = '00 00 00 00 00 ' ] && [ '$ly_on' = '90 90 ' ] && [ '$(flat "$work/dark80.vid")' = 1 ] && [ '$(r "$work/dark.wram" frames)' -ge 195 ]"

nat clock t --frames 1200 --report 600 --dump-domain WRAM "$work/clock.wram"
nat clock600 t --frames 600 --report 600 --dump-domain WRAM "$work/clock600.wram"
check "gb:clock" "the cartridge's clock (MBC3) counts the machine's own time: $(r "$work/clock600.wram" clockSeconds) seconds after 600 frames and $(r "$work/clock.wram" clockSeconds) after 1,200 (70,224 cycles of 4,194,304 a frame)" \
	[ "$(r "$work/clock600.wram" clockSeconds) $(r "$work/clock.wram" clockSeconds)" = "10 20" ]

mkdir -p "$work/snd-av" "$work/idle-av"
nat snd t --frames 600 --report 5 --press 7:100:200 --av-stream "$work/snd-av"
nat idleav t --frames 600 --report 5 --av-stream "$work/idle-av"
total="$(( $(wc -c < "$work/snd-av/audio.raw") / 4 ))"
want="$(( 600 * 70224 / 128 ))"
check "gb:sound" "$total sound samples in 600 frames, 32,768 a second (600 frames of 70,224 cycles at 4,194,304 a second would be $want; mGBA hands them over in blocks of 32); the pitch follows the buttons: with A held the sound differs from the run without" \
	sh -c "[ $((want - total)) -ge -64 ] && [ $((want - total)) -le 600 ] && ! cmp -s '$work/snd-av/audio.raw' '$work/idle-av/audio.raw' && [ $(sounds "$work/snd.out") -ge 3 ]"

pw="$(index t Power)"
nat power t --frames 300 --press "$pw":100:1 --dump-domain WRAM "$work/power.wram"
check "gb:power" "Power starts the console again: the program counted $(r "$work/power.wram" frames) frames after it (of 200), and its count of starts in the cartridge's memory is $(r "$work/power.wram" starts) (1 after one start more)" \
	sh -c "[ '$(r "$work/power.wram" frames)' -ge 195 ] && [ '$(r "$work/power.wram" frames)' -le 200 ] && [ '$(r "$work/power.wram" starts)' = 1 ]"

mkdir -p "$work/sv"
nat sv t --frames 300 --press 7:100:5 --savedata-out "$work/sv"
sav="$work/sv/testprog.sav"
folder sv2 "{\"model\":\"GB\",\"bios\":\"off\"}" "$progs/testprog.gb" "$sav"
nat sv2 sv2 --frames 300 --dump-domain WRAM "$work/sv2.wram"
check "gb:save-data" "Export Save Data writes testprog.sav: the 8 KB of memory and the clock's 48 bytes after it, as mGBA lays them out ($(wc -c < "$sav" 2> /dev/null) bytes); a project with it begins from it: the count of starts goes on ($(r "$work/sv2.wram" starts)) and the clock from its 5 seconds ($(r "$work/sv2.wram" clockSeconds) after 300 frames more: no time passes between saving and loading)" \
	sh -c "[ '$(wc -c < "$sav" 2> /dev/null)' = 8240 ] && [ '$(r "$work/sv2.wram" starts)' = 1 ] && [ '$(r "$work/sv2.wram" clockSeconds)' = 10 ]"

nat bus t --frames 300 --report 25 --watch 0xFF00:1 --dump-domain bus:49152:8 "$work/bus.bin" --dump-domain bus:0xFF00:1 "$work/joyp.bin"
head -c 8 "$work/idle.wram" > "$work/idle8.bin"
stream "$work/bus.out" > "$work/bus.stream"; stream "$work/idle.out" > "$work/idle.stream"
check "gb:bus" "the system bus at C000 holds what the work memory does ($(od -An -tx1 -N6 "$work/bus.bin" | tr -d ' ')), and reading it at every report during the run (the keypad register FF00, $(grep -c '^watch' "$work/bus.out") times) changes nothing in the run, lag frames included" \
	sh -c "cmp -s '$work/bus.bin' '$work/idle8.bin' && [ -s '$work/joyp.bin' ] && [ \$(grep -c '^watch' '$work/bus.out') = 12 ] && cmp -s '$work/bus.stream' '$work/idle.stream'"

# ------------------------------------------------- the Game Boy models
folder c '{"bios":"off","model":"GBC"}' "$progs/testprog.gbc"
folder sgb '{"bios":"off","model":"SGB"}' "$progs/testprog.gb"
folder gbcdmg '{"bios":"off","model":"GBC"}' "$progs/testprog.gb"
folder none-model '{"bios":"off"}' "$progs/testprog.gbc"
nat gbc c --frames 300 --report 25 --dump-domain WRAM "$work/gbc.wram"
nat sgb sgb --frames 300 --report 25 --dump-domain WRAM "$work/sgb.wram"
nat gbcdmg gbcdmg --frames 300 --report 25 --dump-domain WRAM "$work/gbcdmg.wram"
nat nomodel none-model --frames 300 --report 25
stream "$work/gbc.out" > "$work/gbc.stream"; stream "$work/nomodel.out" > "$work/nomodel.stream"
check "consoles:models" "GBC, SGB and GBC with a Game Boy game each run the program (frames $(r "$work/gbc.wram" frames), $(r "$work/sgb.wram" frames), $(r "$work/gbcdmg.wram" frames)); the Game Boy, the Game Boy Color and the Super Game Boy each draw a picture of their own; the Super Game Boy's is $(size "$work/sgb.out") with its border; a Game Boy game on the Game Boy Color is another machine than on the Game Boy (its memory differs) and, with no boot ROM to colour it, draws the Game Boy's greys; with no Model given (Chimera always gives one) a .gbc file runs on the Game Boy Color" \
	sh -c "[ '$(r "$work/gbc.wram" frames)' -ge 295 ] && [ '$(r "$work/sgb.wram" frames)' -ge 150 ] && [ '$(r "$work/gbcdmg.wram" frames)' -ge 295 ] && [ '$(size "$work/sgb.out")' = 256x224 ] && [ $(for f in idle gbc sgb; do stream "$work/$f.out" | tail -1 | awk '{print $7}'; done | sort -u | wc -l) = 3 ] && [ '$(field "$work/idle.out" ram)' != '$(field "$work/gbcdmg.out" ram)' ] && cmp -s '$work/gbc.stream' '$work/nomodel.stream'"

allrun="--frames 600 --report 10 --press 7:50:40 --press 0:80:30 --press 4:200:5 --press 5:280:40 --press 2:330:60 --press $pw:400:1"
nat all t $allrun
nat idle10 t --frames 600 --report 10
box all-box t $allrun
box all-rerecord t $allrun --rerecord
box all-session t $allrun --session
for n in all all-box all-rerecord all-session idle10; do stream "$work/$n.out" > "$work/$n.stream"; done
check "gb:sandbox" "native and sandbox print the same $(wc -l < "$work/all.stream") digests of memory, picture and sound, with buttons pressed and Power" \
	same "$work/all.stream" "$work/all-box.stream"
check "gb:presses-change-the-run" "the run with presses differs from the idle one" differ "$work/all.stream" "$work/idle10.stream"
check "gb:state-every-frame" "a state saved and loaded every frame changes nothing ($(cat "$work/all-rerecord.out" "$work/all-rerecord.err" | grep -o 'stateBytes=[0-9]*' | head -1 | sed 's/stateBytes=//') bytes a state)" same "$work/all-box.stream" "$work/all-rerecord.stream"
check "gb:state-other-box" "a state moved to a new sandbox half way changes nothing" same "$work/all-box.stream" "$work/all-session.stream"
box rewind t --frames 1600 --report 5 --rewind --press 5:790:40 --press 5:1190:40
check "gb:state-rewind" "a state kept at frame 800, with the screen off, and loaded at 1200: the frames after the load repeat those after the save" \
	repeats "$work/rewind.out" 800 1200 380 5
for m in gbc sgb; do
	d="$m"; [ "$m" = gbc ] && d=c
	nat "s-$m" "$d" $allrun
	box "s-$m-box" "$d" $allrun
	box "s-$m-rr" "$d" $allrun --rerecord
	for n in "s-$m" "s-$m-box" "s-$m-rr"; do stream "$work/$n.out" > "$work/$n.stream"; done
done
check "consoles:sandbox" "on the Game Boy Color and the Super Game Boy too, native, sandbox and a state saved and loaded every frame print the same digests ($(wc -l < "$work/s-gbc.stream") and $(wc -l < "$work/s-sgb.stream"))" \
	sh -c "cmp -s '$work/s-gbc.stream' '$work/s-gbc-box.stream' && cmp -s '$work/s-gbc.stream' '$work/s-gbc-rr.stream' && cmp -s '$work/s-sgb.stream' '$work/s-sgb-box.stream' && cmp -s '$work/s-sgb.stream' '$work/s-sgb-rr.stream' && [ -s '$work/s-sgb.stream' ]"

# ------------------------------------------------- the Game Boy's hardware models
# Each model starts the program with registers of its own, as the console's
# boot ROM leaves them (mGBA sets them so with no boot ROM): the Game Boy A=01
# C=13, the Pocket A=FF C=13, the Super Game Boy A=01 C=14, the Super Game Boy 2
# A=FF C=14; with a Game Boy Color game, the Game Boy Color A=11 B=00 and a Game
# Boy Advance A=11 B=01. A game reads them to know where it runs.
regs=""
for pair in GB:testprog.gb MGB:testprog.gb SGB:testprog.gb SGB2:testprog.gb GBC:testprog.gbc AGB:testprog.gbc; do
	m="${pair%%:*}"; prog="${pair#*:}"
	folder "hw-$m" "{\"model\":\"$m\",\"bios\":\"off\"}" "$progs/$prog"
	nat "hw-$m" "hw-$m" --frames 30 --report 30 --dump-domain WRAM "$work/hw-$m.wram"
	regs="$regs$m=$(printf '%02X%02X%02X' "$(r "$work/hw-$m.wram" bootA)" "$(r "$work/hw-$m.wram" bootB)" "$(r "$work/hw-$m.wram" bootC)") "
done
check "consoles:registers" "each of the six Game Boy models starts the program with the registers of its own (A B C: $regs)" \
	[ "$regs" = "GB=010013 MGB=FF0013 SGB=010014 SGB2=FF0014 GBC=110000 AGB=110100 " ]
for m in MGB AGB SGB2; do
	box "hw-$m-box" "hw-$m" $allrun
	box "hw-$m-rr" "hw-$m" $allrun --rerecord
	nat "hw-$m-all" "hw-$m" $allrun
	for n in "hw-$m-all" "hw-$m-box" "hw-$m-rr"; do stream "$work/$n.out" > "$work/$n.stream"; done
done
check "consoles:models-sandbox" "on the Game Boy Pocket, the Game Boy Advance in Game Boy mode and the Super Game Boy 2, native, sandbox and a state saved and loaded every frame print the same $(wc -l < "$work/hw-MGB-all.stream") digests each" \
	sh -c "for m in MGB AGB SGB2; do [ -s '$work/'hw-\$m-all.stream ] && cmp -s '$work/'hw-\$m-all.stream '$work/'hw-\$m-box.stream && cmp -s '$work/'hw-\$m-all.stream '$work/'hw-\$m-rr.stream || exit 1; done"

# ------------------------------------------------- the settings
# Idle loops: off (the default) is the setting left out; on lets mGBA skip
# the program's wait for the vertical blank, which gives the same machine
# faster (the setting reaching mGBA shows only in the time a run takes)
folder idle-off "{\"model\":\"GB\",\"bios\":\"off\",\"idleLoops\":\"off\"}" "$progs/testprog.gb"
nat idle-off idle-off $allrun
stream "$work/idle-off.out" > "$work/idle-off.stream"
check "settings:idle-loops-off" "Idle-loop skipping off gives the very run of the setting left out: the same $(wc -l < "$work/idle-off.stream") digests of the Game Boy program with presses" \
	same "$work/all.stream" "$work/idle-off.stream"
if [ "$have_as" = 1 ]; then
	folder gidle-on "{\"model\":\"GBA\",\"bios\":\"off\",\"idleLoops\":\"on\"}" "$progs/testprog.gba"
	folder gidle-off "{\"model\":\"GBA\",\"bios\":\"off\",\"idleLoops\":\"off\"}" "$progs/testprog.gba"
	t0=$(date +%s%N); MGBA_SHOW_IDLE=1 nat gidle-off gidle-off --frames 4000 --report 100; t1=$(date +%s%N)
	MGBA_SHOW_IDLE=1 nat gidle-on gidle-on --frames 4000 --report 100; t2=$(date +%s%N)
	off_ms=$(( (t1 - t0) / 1000000 )); on_ms=$(( (t2 - t1) / 1000000 ))
	stream "$work/gidle-off.out" > "$work/gidle-off.stream"; stream "$work/gidle-on.out" > "$work/gidle-on.stream"
	idle_off="$(grep '^idle' "$work/gidle-off.out")"; idle_on="$(grep '^idle' "$work/gidle-on.out")"
	check "settings:idle-loops-on" "Idle-loop skipping reaches mGBA: off, mGBA's own state says '$idle_off' (-1 is mGBA's 'ignore', and no loop); on, '$idle_on' (1 is mGBA's 'detect': it looks for loops to skip; the program's wait, an ARM loop reading VCOUNT, is not one mGBA skips, so no loop is found); the machine is the same either way ($(cmp -s "$work/gidle-off.stream" "$work/gidle-on.stream" && echo the same || echo NOT the same) 40 digests of 4,000 frames; $on_ms ms with it, $off_ms ms without, on a busy machine)" \
		sh -c "[ '$idle_off' = 'idle optimization -1 loop ffffffff' ] && echo '$idle_on' | grep -q '^idle optimization [01] ' && cmp -s '$work/gidle-off.stream' '$work/gidle-on.stream'"
	folder gopp "{\"model\":\"GBA\",\"bios\":\"off\",\"opposingDirections\":\"blocked\"}" "$progs/testprog.gba"
	nat gopp-a v --frames 100 --press 2:50:10 --press 3:50:10 --press 0:70:10 --press 1:70:10 --dump-domain IWRAM "$work/gopp-a.iwram"
	nat gopp-b gopp --frames 100 --press 2:50:10 --press 3:50:10 --press 0:70:10 --press 1:70:10 --press 7:90:5 --dump-domain IWRAM "$work/gopp-b.iwram"
	gopp_a="$(a "$work/gopp-a.iwram" padSeen)"; gopp_b="$(a "$work/gopp-b.iwram" padSeen)"
else
	report "settings:idle-loops-on" SKIP "needs binutils-arm-none-eabi for the Game Boy Advance test program"
	gopp_a=""; gopp_b=""
fi
folder opp "{\"model\":\"GB\",\"bios\":\"off\",\"opposingDirections\":\"blocked\"}" "$progs/testprog.gb"
nat opp-a t --frames 100 --press 2:50:10 --press 3:50:10 --press 0:70:10 --press 1:70:10 --dump-domain WRAM "$work/opp-a.wram"
nat opp-b opp --frames 100 --press 2:50:10 --press 3:50:10 --press 0:70:10 --press 1:70:10 --press 7:90:5 --dump-domain WRAM "$work/opp-b.wram"
box opp-box opp --frames 100 --report 10 --press 2:50:10 --press 3:50:10 --press 0:70:10 --press 1:70:10
nat opp-nat opp --frames 100 --report 10 --press 2:50:10 --press 3:50:10 --press 0:70:10 --press 1:70:10
stream "$work/opp-box.out" > "$work/opp-box.stream"; stream "$work/opp-nat.out" > "$work/opp-nat.stream"
check "settings:opposing" "Left with Right, and Up with Down, held together: allowed (the default), the program sees all four (Game Boy $(r "$work/opp-a.wram" padSeen), Game Boy Advance ${gopp_a:-not run}: 240); blocked, it sees neither of a pair, and A pressed after them still (Game Boy $(r "$work/opp-b.wram" padSeen), Game Boy Advance ${gopp_b:-not run}: 1); native and sandbox the same blocked" \
	sh -c "[ '$(r "$work/opp-a.wram" padSeen) $(r "$work/opp-b.wram" padSeen)' = '240 1' ] && { [ -z '$gopp_a' ] || [ '$gopp_a $gopp_b' = '240 1' ]; } && cmp -s '$work/opp-box.stream' '$work/opp-nat.stream' && [ -s '$work/opp-box.stream' ]"

# Rumble: on, a frame in which the cartridge's motor ran shows a small sign in
# the picture's top right corner (16 by 10 pixels), and nothing else changes:
# not the rest of the picture, not the memory, not the sound
python3 "$root/tests/make-testprog.py" "$progs/rumble.gb" rumble
folder rmb-on "{\"model\":\"GB\",\"bios\":\"off\",\"rumble\":\"on\"}" "$progs/rumble.gb"
folder rmb-off "{\"model\":\"GB\",\"bios\":\"off\"}" "$progs/rumble.gb"
folder rmb-plain "{\"model\":\"GB\",\"bios\":\"off\",\"rumble\":\"on\"}" "$progs/testprog.gb"
rmbrun="--frames 120 --report 10 --press 7:50:20"
nat rmb-on rmb-on $rmbrun; nat rmb-off rmb-off $rmbrun
box rmb-on-box rmb-on $rmbrun; box rmb-on-rr rmb-on $rmbrun --rerecord
nat rmb-plain rmb-plain --frames 120 --report 10 --press 7:50:20; nat rmb-plain-off t --frames 120 --report 10 --press 7:50:20
nat rmb-on60 rmb-on --frames 60 --report 60 --press 7:50:20 --vid-out "$work/rmb-on60.vid"
nat rmb-off60 rmb-off --frames 60 --report 60 --press 7:50:20 --vid-out "$work/rmb-off60.vid"
# where the two pictures differ: the box around the differing pixels, and how many
rdiff() { python3 - "$1" "$2" <<'PY'
import sys
a = open(sys.argv[1], "rb").read(); b = open(sys.argv[2], "rb").read()
w, h = map(int, a.split(b"\n", 1)[0].split()); a = a.split(b"\n", 1)[1]; b = b.split(b"\n", 1)[1]
d = [(i // 4) for i in range(0, len(a), 4) if a[i:i + 4] != b[i:i + 4]]
if not d:
    print("none"); sys.exit()
xs = [p % w for p in d]; ys = [p // w for p in d]
print("%d pixels in x %d-%d y %d-%d of %dx%d" % (len(d), min(xs), max(xs), min(ys), max(ys), w, h))
PY
}
rmb_where="$(rdiff "$work/rmb-on60.vid" "$work/rmb-off60.vid")"
rmb_frames="$(paste <(stream "$work/rmb-on.out" | awk '{print $2, $7}') <(stream "$work/rmb-off.out" | awk '{print $7}') | awk '$2 != $3 {printf "%s ", $1}')"
for n in rmb-on rmb-off rmb-on-box rmb-on-rr rmb-plain rmb-plain-off; do stream "$work/$n.out" | awk '{$7 = ""; print}' > "$work/$n.machine"; stream "$work/$n.out" > "$work/$n.stream"; done
check "settings:rumble" "a Game Boy MBC5 rumble cartridge of this repository's (the motor runs while A is held, frames 50 to 69, and until the program sees A let go, in frame 70): with Rumble on, the pictures differ from Rumble off at the reports of frames $rmb_frames(only those), at frame 60 in $rmb_where (the sign's corner), and the memory and sound are the same; on a cartridge with no motor Rumble on changes no picture; native, sandbox and a state every frame the same with it on" \
	sh -c "[ '$rmb_frames' = '50 60 70 ' ] && echo '$rmb_where' | grep -qE 'in x 14[0-9]-15[0-9] y [0-9]-[0-9]+ of 160x144' && cmp -s '$work/rmb-on.machine' '$work/rmb-off.machine' && cmp -s '$work/rmb-plain.stream' '$work/rmb-plain-off.stream' && cmp -s '$work/rmb-on.stream' '$work/rmb-on-box.stream' && cmp -s '$work/rmb-on.stream' '$work/rmb-on-rr.stream'"
if [ "$have_as" = 1 ]; then
	python3 "$root/tests/make-gba-testprog.py" "$progs/rumble.gba" rumble
	folder grmb-on "{\"model\":\"GBA\",\"bios\":\"off\",\"rumble\":\"on\"}" "$progs/rumble.gba"
	folder grmb-off "{\"model\":\"GBA\",\"bios\":\"off\"}" "$progs/rumble.gba"
	nat grmb-on grmb-on $rmbrun; nat grmb-off grmb-off $rmbrun
	nat grmb-on60 grmb-on --frames 60 --report 60 --press 7:50:20 --vid-out "$work/grmb-on60.vid"
	nat grmb-off60 grmb-off --frames 60 --report 60 --press 7:50:20 --vid-out "$work/grmb-off60.vid"
	grmb_where="$(rdiff "$work/grmb-on60.vid" "$work/grmb-off60.vid")"
	grmb_frames="$(paste <(stream "$work/grmb-on.out" | awk '{print $2, $7}') <(stream "$work/grmb-off.out" | awk '{print $7}') | awk '$2 != $3 {printf "%s ", $1}')"
	for n in grmb-on grmb-off; do stream "$work/$n.out" | awk '{$7 = ""; print}' > "$work/$n.machine"; done
	check "settings:rumble-gba" "a Game Boy Advance cartridge with a rumble motor (game code RZWE, as mGBA's table has it; the program runs the motor through the cartridge's I/O port while A is held): with Rumble on, the pictures differ from Rumble off at the reports of frames $grmb_frames(only those), at frame 60 in $grmb_where, and the memory and sound are the same" \
		sh -c "[ '$grmb_frames' = '50 60 70 ' ] && echo '$grmb_where' | grep -qE 'in x 22[0-9]-23[0-9] y [0-9]-[0-9]+ of 240x160' && cmp -s '$work/grmb-on.machine' '$work/grmb-off.machine'"
else
	report "settings:rumble-gba" SKIP "needs binutils-arm-none-eabi for the Game Boy Advance test program"
fi
report "game:rumble" SKIP "no game with a rumble motor was at hand (none in the owner's ROM folders); the test programs above stand in for one"

# Clock start: the cartridge's clock starts at the project's date. Export Save
# Data writes, after the clock's registers, the time they hold (mGBA's
# layout): Clock start plus the machine's 10 seconds of 600 frames
folder cst "{\"model\":\"GB\",\"bios\":\"off\",\"clockStart\":1000000000}" "$progs/testprog.gb"
mkdir -p "$work/cst-sv" "$work/cst0-sv"
nat cst cst --frames 600 --savedata-out "$work/cst-sv"
nat cst0 t --frames 600 --savedata-out "$work/cst0-sv"
cst_t="$(python3 -c "import struct, sys; print(struct.unpack('<Q', open(sys.argv[1], 'rb').read()[-8:])[0])" "$work/cst-sv/testprog.sav" 2> /dev/null)"
cst0_t="$(python3 -c "import struct, sys; print(struct.unpack('<Q', open(sys.argv[1], 'rb').read()[-8:])[0])" "$work/cst0-sv/testprog.sav" 2> /dev/null)"
check "settings:clock-start" "the cartridge's clock starts at Clock start: after 600 frames its time is $cst_t with Clock start 1000000000 (2001-09-09 01:46:40 UTC), and $cst0_t with the default, 946684800 (2000-01-01 00:00:00 UTC); both are 10 seconds on" \
	[ "$cst_t $cst0_t" = "1000000010 946684810" ]

# ------------------------------------------------- what is refused
mkdir -p "$work/none"
printf '{"game":[]}' > "$work/none/slots"; printf '{}' > "$work/none/settings"
nat none none --frames 1
check "refused:no-game" "a machine with no game is refused, and says so" grep -q "Init failed.*error.no_file" "$work/none.out" "$work/none.err"
printf 'not a game' > "$work/junk.gb"
folder junk "{\"model\":\"GB\",\"bios\":\"off\"}" "$work/junk.gb"
nat junk junk --frames 1
check "refused:not-a-game" "a file that is not a game is refused, and says so" grep -q "Init failed.*error.not_gb" "$work/junk.out" "$work/junk.err"
folder gnobios '{"model":"GB"}' "$progs/testprog.gb"
nat gnobios gnobios --frames 1
check "refused:no-boot-rom" "with BIOS 'on' and no boot ROM given, a Game Boy is refused, and says which file it needs" grep -q "Init failed.*error.bios.gb_bios.bin" "$work/gnobios.out" "$work/gnobios.err"

# ------------------------------------------------- with the BIOS and boot ROMs
# the frame the program starts at with no boot ROM, from the runs above
nobios_GB=$((300 - $(r "$work/idle.wram" frames))); nobios_GBC=$((300 - $(r "$work/gbc.wram" frames))); nobios_SGB=$((300 - $(r "$work/sgb.wram" frames)))
nobios_MGB=$nobios_GB; nobios_AGB=$nobios_GBC; nobios_SGB2=$nobios_SGB
for pair in "gb_bios.bin:GB:testprog.gb" "gbc_bios.bin:GBC:testprog.gbc" "sgb_bios.bin:SGB:testprog.gb" "mgb_bios.bin:MGB:testprog.gb" "agb_bios.bin:AGB:testprog.gbc" "sgb2_bios.bin:SGB2:testprog.gb"; do
	fw="${pair%%:*}"; rest="${pair#*:}"; model="${rest%%:*}"; prog="${rest#*:}"
	eval "nobios=\$nobios_$model"
	if [ ! -f "$roms/$fw" ]; then
		report "boot:$model" SKIP "no $fw in tests/roms-local"
		continue
	fi
	folder "b-$model" "{\"model\":\"$model\"}" "$progs/$prog" "" "$roms/$fw"
	nat "b-$model" "b-$model" --frames 900 --report 50 --dump-domain WRAM "$work/b-$model.wram"
	box "b-$model-box" "b-$model" --frames 900 --report 50
	stream "$work/b-$model.out" > "$work/b-$model.stream"; stream "$work/b-$model-box.out" > "$work/b-$model-box.stream"
	started=$((900 - $(r "$work/b-$model.wram" frames)))
	check "boot:$model" "the $model boot ROM runs first, then the program, which started at frame $started (at frame $nobios with no boot ROM); the sandbox gives the native build's digests" \
		sh -c "[ $started -ge $((nobios + 20)) ] && [ $started -lt 800 ] && cmp -s '$work/b-$model.stream' '$work/b-$model-box.stream'"
done
logo="$(ls "$games"/*.gba 2> /dev/null | head -1)"
if [ "$have_as" = 0 ]; then
	report "boot:GBA" SKIP "needs binutils-arm-none-eabi for the test program"
elif [ ! -f "$roms/gba_bios.bin" ] || [ -z "$logo" ]; then
	report "boot:GBA" SKIP "needs gba_bios.bin in tests/roms-local and a .gba game in tests/games-local (for the logo the BIOS checks)"
else
	python3 "$root/tests/make-gba-testprog.py" "$progs/logo.gba" "logo=$logo"
	folder b-GBA '{"model":"GBA"}' "$progs/logo.gba" "" "$roms/gba_bios.bin"
	nat b-GBA b-GBA --frames 900 --report 50 --dump-domain IWRAM "$work/b-GBA.iwram"
	box b-GBA-box b-GBA --frames 900 --report 50
	stream "$work/b-GBA.out" > "$work/b-GBA.stream"; stream "$work/b-GBA-box.out" > "$work/b-GBA-box.stream"
	started=$((900 - $(a "$work/b-GBA.iwram" frames)))
	check "boot:GBA" "the Game Boy Advance's BIOS runs first (its logo), then the program, which started at frame $started (at frame $((300 - $(a "$work/gidle.iwram" frames))) on mGBA's own BIOS); the sandbox gives the native build's digests" \
		sh -c "[ $started -ge 100 ] && [ $started -lt 800 ] && cmp -s '$work/b-GBA.stream' '$work/b-GBA-box.stream'"
fi

# ------------------------------------------------- the games of yours
found=0
for g in "$games"/*.gba "$games"/*.gb "$games"/*.gbc; do
	[ -f "$g" ] || continue
	found=1
	n="$(basename "$g")"
	ext="${n##*.}"
	case "$ext" in gba) model=GBA; fw=gba_bios.bin ;; gbc) model=GBC; fw=gbc_bios.bin ;; *) model=GB; fw=gb_bios.bin ;; esac
	if [ -f "$roms/$fw" ]; then st="{\"model\":\"$model\"}"; with="with the BIOS"; else st="{\"model\":\"$model\",\"bios\":\"off\"}"; fw=""; with="with no BIOS"; fi
	folder "g-$n" "$st" "$g" "" ${fw:+"$roms/$fw"}
	gp="--frames 2000 --report 100 --press 4:600:5 --press 4:900:5 --press 7:1100:5 --press 4:1300:5 --press 7:1500:5 --press 3:1600:200"
	nat "g-$n" "g-$n" $gp
	box "g-$n-box" "g-$n" $gp
	stream "$work/g-$n.out" > "$work/g-$n.stream"; stream "$work/g-$n-box.out" > "$work/g-$n-box.stream"
	check "game:$n" "runs 2,000 frames on the $model $with, Start and A pressed: $(pictures "$work/g-$n.out") different pictures and $(sounds "$work/g-$n.out") sounds in 20 reports; the sandbox gives the native build's digests" \
		sh -c "[ \$(wc -l < '$work/g-$n.stream') = 20 ] && [ $(pictures "$work/g-$n.out") -ge 5 ] && cmp -s '$work/g-$n.stream' '$work/g-$n-box.stream'"
	if [ "$model" = GBA ]; then
		# the same with Idle-loop skipping on: what mGBA found, native against
		# sandbox, and whether the machine is the one with it off
		cp -r "$work/g-$n" "$work/gi-$n"
		printf '%s' "${st%\}},\"idleLoops\":\"on\"}" > "$work/gi-$n/settings"
		MGBA_SHOW_IDLE=1 nat "gi-$n" "gi-$n" $gp
		box "gi-$n-box" "gi-$n" $gp
		stream "$work/gi-$n.out" > "$work/gi-$n.stream"; stream "$work/gi-$n-box.out" > "$work/gi-$n-box.stream"
		check "game:$n:idle-on" "with Idle-loop skipping on, mGBA says '$(grep '^idle' "$work/gi-$n.out")'; the sandbox gives the native build's digests; the machine is $(cmp -s "$work/gi-$n.stream" "$work/g-$n.stream" && echo "the one with it off" || echo "NOT the one with it off: $(paste -d'|' "$work/gi-$n.stream" "$work/g-$n.stream" | awk -F'|' '$1 != $2' | wc -l) of 20 reports differ, $(paste <(awk '{print $4}' "$work/gi-$n.stream") <(awk '{print $4}' "$work/g-$n.stream") | awk '$1 != $2' | wc -l) in memory, $(paste <(awk '{print $7}' "$work/gi-$n.stream") <(awk '{print $7}' "$work/g-$n.stream") | awk '$1 != $2' | wc -l) in the picture, $(paste <(awk '{print $12}' "$work/gi-$n.stream") <(awk '{print $12}' "$work/g-$n.stream") | awk '$1 != $2' | wc -l) in lag")" \
			sh -c "cmp -s '$work/gi-$n.stream' '$work/gi-$n-box.stream' && [ -s '$work/gi-$n.stream' ]"
	fi
done
[ "$found" = 1 ] || report "game:*" SKIP "no .gba, .gb or .gbc game in tests/games-local"

# ------------------------------------------------- Chimera's engine
runner="$chimera_root/build/dll/chimera-run"
package="$chimera_root/build/Cores/mgba.chimeraCore"
if [ -n "$chimera_root" ] && [ -x "$runner" ] && [ -f "$package" ] && [ "$have_as" = 1 ]; then
	mkdir -p "$work/proj"
	cp "$progs/testprog.gba" "$work/proj/"
	python3 "$root/tests/make-project.py" "$package" "$work/proj/test.chimeraProject" 300 model=GBA bios=off \
		"press=P1 A:199:101" "press=P1 Down:149:151" panel="$work/panel-gba.out" -- game="$work/proj/testprog.gba" > /dev/null
	"$runner" --project "$work/proj/test.chimeraProject" "$package" --files "$work/proj" --frames 300 \
		--dump "IWRAM=$work/engine.iwram" > "$work/engine.log" 2>&1
	box eng v --frames 300 --press "$(index v "P1 A")":200:101 --press "$(index v "P1 Down")":150:151 --dump-domain IWRAM "$work/eng.iwram"
	check "engine:project" "a project of the Game Boy Advance test program with presses plays in Chimera's headless runner to the sandbox runner's memory ($(wc -c < "$work/eng.iwram" 2> /dev/null) bytes; the program read the buttons as $(a "$work/engine.iwram" padSeen), Down and A)" \
		sh -c "cmp -s '$work/engine.iwram' '$work/eng.iwram' && [ '$(a "$work/engine.iwram" padSeen)' = 129 ]"
	"$runner" --project "$work/proj/test.chimeraProject" "$package" --files "$work/proj" --frames 300 --count-input-polls \
		--dump "IWRAM=$work/polls.iwram" --meta "$work/polls.meta" > "$work/polls.log" 2>&1
	polls=$(sed -n 's/^inputPolls=//p' "$work/polls.meta" 2> /dev/null)
	lags=$(sed -n 's/^lagFrames=//p' "$work/polls.meta" 2> /dev/null)
	check "engine:input-polls" "the program's reads of the buttons reach Chimera as they happen: ${polls:-none} in 300 frames, ${lags:-?} of them lag frames; the memory is the run's without counting" \
		sh -c "[ '${polls:-none}' != none ] && [ '${polls:-0}' -ge $(( 300 - ${lags:-300} )) ] && [ '${lags:-300}' -lt 300 ] && cmp -s '$work/polls.iwram' '$work/engine.iwram'"
	mkdir -p "$work/gproj"
	cp "$progs/testprog.gb" "$work/gproj/"
	python3 "$root/tests/make-project.py" "$package" "$work/gproj/gb.chimeraProject" 300 model=GB bios=off \
		"press=P1 A:199:101" "press=P1 Down:149:151" panel="$work/panel-gb.out" -- game="$work/gproj/testprog.gb" > /dev/null
	"$runner" --project "$work/gproj/gb.chimeraProject" "$package" --files "$work/gproj" --frames 300 \
		--dump "WRAM=$work/engine.wram" > "$work/gengine.log" 2>&1
	box geng t --frames 300 --press "$(index t "P1 A")":200:101 --press "$(index t "P1 Down")":150:151 --dump-domain WRAM "$work/geng.wram"
	check "engine:project-gb" "a project of the Game Boy test program on the GB machine plays in Chimera's headless runner to the sandbox runner's memory (the program read the buttons as $(r "$work/engine.wram" padSeen), Down and A)" \
		sh -c "cmp -s '$work/engine.wram' '$work/geng.wram' && [ '$(r "$work/engine.wram" padSeen)' = 129 ]"
	# Chimera's turbo states check: a state stored after frames run without
	# drawing, as a Turbo seek runs them, is the one stored after them drawn
	rc=0
	"$runner" --project "$work/proj/test.chimeraProject" "$package" --files "$work/proj" \
		--check-turbo-states 100,200,300 > "$work/turbo.log" 2>&1 || rc=$?
	check "engine:turbo-states" "states stored at frames 100, 200 and 300 of the Game Boy Advance test program run without drawing are the ones stored drawing them: $(grep -c ': the same' "$work/turbo.log") of 3 the same$(sed -n 's/^turbo-states   0x[0-9a-f]*, [^:]*: //p' "$work/turbo.log" | sort -u | paste -sd ';' | sed 's/^./; differs in &/')" \
		[ "$rc" -eq 0 ]
else
	for t in engine:project engine:input-polls engine:project-gb engine:turbo-states; do
		report "$t" SKIP "needs CHIMERA_ROOT with build/dll/chimera-run and build/Cores/mgba.chimeraCore, and binutils-arm-none-eabi"
	done
fi

echo
echo "$ok passed, $failed failed, $skipped skipped"
[ "$failed" -eq 0 ]
