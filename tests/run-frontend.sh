#!/bin/bash
# The package in Chimera's own window (run headless: it needs no display),
# which the headless runner cannot show:
#  - the Game Boy Advance test program (tests/gba-testprog.s) runs in the
#    window on mGBA's own BIOS and leaves the IWRAM the headless runner
#    leaves at the same frame, with two buttons pressed, at the Game Boy
#    Advance's picture size (240x160);
#  - the Game Boy test program (tests/make-testprog.py) does the same on the
#    Game Boy machine, at 160x144;
#  - the keys the package ships become Chimera's keys for the controls;
#  - the New Project window's question of which console a game is for gets
#    the core's answer;
#  - without its BIOS a project that needs one is not opened, and the file
#    is named; a game of yours (tests/games-local/, the first .gba) runs with
#    the Game Boy Advance's BIOS from Chimera's firmware
#    (tests/roms-local/gba_bios.bin) and leaves the headless runner's memory.
#
# Usage: tests/run-frontend.sh --chimera-root <chimera checkout> [--frames N] [--keep]
#   --keep   leave the work folder (logs, configurations, projects) and say where it is
# Needs: Chimera built with its window (chimera --headless), the package
# installed in that checkout (waterbox/build-package.sh -r <chimera>), and
# binutils-arm-none-eabi for the Game Boy Advance test program.
set -u

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
wb="$root/waterbox"
frames=300
chimera_root=""
keep=""
while [ $# -gt 0 ]; do
	case "$1" in
		--keep) keep=1 ;;
		--chimera-root) chimera_root="$2"; shift ;;
		--frames) frames="$2"; shift ;;
		-*) echo "unknown option: $1" >&2; exit 2 ;;
		*) break ;;
	esac
	shift
done
[ -n "$chimera_root" ] && [ -d "$chimera_root" ] || { echo "say where Chimera is: --chimera-root <chimera checkout>" >&2; exit 2; }
chimera_root="$(cd "$chimera_root" && pwd)"

chimera_exe="$chimera_root/build/meson-linux/source/ui/chimera"
package="$chimera_root/build/Cores/mgba.chimeraCore"
runwbx="$root/build/meson-native/run-wbx"
core="$root/build/meson-guest/core.wbx"
runner="$chimera_root/build/meson-linux/chimera-run"
[ -x "$chimera_exe" ] || { echo "Chimera's window is not built: $chimera_exe" >&2; exit 1; }
[ -f "$package" ] || { echo "the package is not installed: $package (run waterbox/build-package.sh -r $chimera_root)" >&2; exit 1; }
[ -x "$runwbx" ] && [ -f "$core" ] || { echo "the sandbox build is not there: $runwbx, $core" >&2; exit 1; }
[ -x "$runner" ] || { echo "Chimera's headless runner is not built: $runner" >&2; exit 1; }

work="$(mktemp -d)"
cleanup() {
	if [ -n "$keep" ]; then echo "work folder kept: $work"; else rm -rf "$work"; fi
}
trap cleanup EXIT

# run-wbx finds miniBox's host library in Chimera's build/dll
export LD_LIBRARY_PATH="$chimera_root/build/dll${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Chimera's window, run headless: the cores installed in the checkout, its
# settings, cache and recovery files the run's own, and nothing carried over
# from a Chimera installed on this machine
export ALSOFT_DRIVERS=null CHIMERA_CORES_DIR="$chimera_root/build/Cores" CHIMERA_QT_CACHE="$work/qt-cache" CHIMERA_QT_RECOVERY="$work/qt-recovery" \
	CHIMERA_QT_HASHES="$work/qt-file-hashes.txt" CHIMERA_QT_CHIMERA_SETTINGS="$work/no-chimera-config.ini"

ok=0
failed=0
skipped=0
report() {
	printf '%-16s %-5s %s\n' "$1" "$2" "$3"
	case "$2" in PASS) ok=$((ok + 1)) ;; SKIP) skipped=$((skipped + 1)) ;; *) failed=$((failed + 1)) ;; esac
}

# make_project <tag> <frames> <game> [<setting>=<value> | press=...]...
# A project with the game beside it, where Chimera looks, and a movie of
# that many frames over the controls.
make_project() {
	local tag="$1" nframes="$2" gamefile="$3"; shift 3
	local dir="$work/$tag"
	mkdir -p "$dir"
	cp "$gamefile" "$dir/"
	python3 "$here/make-project.py" "$package" "$dir/$tag.chimeraProject" "$nframes" "panel=${PANEL:-$work/panel.out}" "$@" \
		-- "game=$dir/$(basename "$gamefile")" > "$work/$tag.log" 2>&1
}
# run_frontend <tag> <configuration> <frames> <domain or "">: the project in the window
run_frontend() {
	local tag="$1" cfg="$2" nframes="$3" domain="$4" job="$work/job.$1.txt"
	{
		echo "frames=$nframes"
		echo "out=$work/$tag.ram.bin"
		echo "meta=$work/$tag.meta.txt"
		echo "shot="
		echo "domain=$domain"
	} > "$job"
	( cd "$chimera_root" && MINIHAWK_JOB="$job" timeout 900 "$chimera_exe" --headless \
		"--config=$cfg" "--project=$work/$tag/$tag.chimeraProject" "--lua=$here/frontend-ram.lua" ) >> "$work/$tag.log" 2>&1
	[ -f "$work/$tag.meta.txt" ] && grep -q "^status=OK" "$work/$tag.meta.txt"
}
value() { sed -n "s/^$2=//p" "$work/$1.meta.txt" 2>/dev/null; }

python3 "$here/settings-config.py" "$work/settings.base.json" '{}'

# ---- the test programs: need no file of anyone's
a() { python3 "$here/gba-results.py" "$1" "$2" 2> /dev/null; }
r() { python3 "$here/results.py" "$1" "$2" 2> /dev/null; }
mkdir -p "$work/progs" "$work/probe" "$work/gprobe"
python3 "$here/make-gba-testprog.py" "$work/progs/testprog.gba"
python3 "$here/make-testprog.py" "$work/progs/testprog.gb"
cp "$work/progs/testprog.gba" "$work/probe/"
printf '{"game":["testprog.gba"]}' > "$work/probe/slots"; printf '{"model":"GBA","bios":"off"}' > "$work/probe/settings"
"$runwbx" "$core" "$work/probe" --frames 1 --list-panel > "$work/panel.out" 2> /dev/null
cp "$work/progs/testprog.gb" "$work/gprobe/"
printf '{"game":["testprog.gb"]}' > "$work/gprobe/slots"; printf '{"model":"GB","bios":"off"}' > "$work/gprobe/settings"
"$runwbx" "$core" "$work/gprobe" --frames 1 --list-panel > "$work/panel-gb.out" 2> /dev/null
# the movie is longer than the run: a window whose movie ends stops there;
# P1 A is held from frame 100 (row 99) to the end, and P1 Down from 150
make_project tt $((frames + 100)) "$work/progs/testprog.gba" model=GBA bios=off "press=P1 A:99:$frames" "press=P1 Down:149:$frames"
"$runner" --project "$work/tt/tt.chimeraProject" "$package" --files "$work/tt" --frames "$frames" \
	--dump "IWRAM=$work/engine.ram.bin" > "$work/engine.log" 2>&1
seen="$(a "$work/engine.ram.bin" padSeen)"
if ! run_frontend tt "$work/settings.base.json" "$frames" "IWRAM"; then
	report "window:program" FAIL "Chimera did not finish the run: $(value tt detail) $(tail -2 "$work/tt.log" | tr '\n' ' ' | cut -c1-200)"
elif [ "$(value tt frames)" != "$frames" ] || [ "$(value tt width)" != 240 ] || [ "$(value tt height)" != 160 ]; then
	report "window:program" FAIL "frames $(value tt frames) of $frames, picture $(value tt width)x$(value tt height) and not 240x160"
elif [ -s "$work/engine.ram.bin" ] && cmp -s "$work/engine.ram.bin" "$work/tt.ram.bin" && [ "$seen" = 129 ]; then
	report "window:program" PASS "the Game Boy Advance test program ran $frames frames in Chimera's window, 240x160, with P1 A held from frame 100 and P1 Down from 150 (the program saw $seen: Down and A); its IWRAM ($(wc -c < "$work/tt.ram.bin") bytes) is what the headless runner leaves"
else
	report "window:program" FAIL "the memory differs from the headless runner's (or one of the two is missing), or P1 A and Down did not reach the program ($seen)"
fi

PANEL="$work/panel-gb.out" make_project gt $((frames + 100)) "$work/progs/testprog.gb" model=GB bios=off "press=P1 A:99:$frames" "press=P1 Down:149:$frames"
"$runner" --project "$work/gt/gt.chimeraProject" "$package" --files "$work/gt" --frames "$frames" \
	--dump "WRAM=$work/gengine.ram.bin" > "$work/gengine.log" 2>&1
gseen="$(r "$work/gengine.ram.bin" padSeen)"
if ! run_frontend gt "$work/settings.base.json" "$frames" "WRAM"; then
	report "window:program-gb" FAIL "Chimera did not finish the run: $(value gt detail) $(tail -2 "$work/gt.log" | tr '\n' ' ' | cut -c1-200)"
elif [ "$(value gt frames)" = "$frames" ] && [ "$(value gt width)x$(value gt height)" = 160x144 ] && [ -s "$work/gengine.ram.bin" ] && cmp -s "$work/gengine.ram.bin" "$work/gt.ram.bin" && [ "$gseen" = 129 ]; then
	report "window:program-gb" PASS "the Game Boy test program ran $frames frames in the window on the GB machine, 160x144, with P1 A and P1 Down held (it saw $gseen); its work memory is what the headless runner leaves"
else
	report "window:program-gb" FAIL "frames $(value gt frames) of $frames, picture $(value gt width)x$(value gt height), or the memory differs from the headless runner's ($gseen)"
fi

# the keys the package ships are the machine's when nobody changed them (the
# window keeps only the keys a person changed; fresh settings have none)
mkdir -p "$work/keys"; cp "$work/tt/testprog.gba" "$work/keys/"; python3 -c 'import json, sys, zipfile; z = zipfile.ZipFile(sys.argv[1]); d = json.loads(z.read("project.json")); d["id"] = sys.argv[3]; o = zipfile.ZipFile(sys.argv[2], "w", zipfile.ZIP_DEFLATED); o.writestr("project.json", json.dumps(d, indent="\t")); [o.writestr(n, z.read(n)) for n in z.namelist() if n != "project.json"]; o.close()' "$work/tt/tt.chimeraProject" "$work/keys/keys.chimeraProject" mgba-test-keys
printf 'out=%s/keys.controls.json\nmeta=%s/keys.meta.txt\n' "$work" "$work" > "$work/job.keys.txt"
( cd "$chimera_root" && MINIHAWK_JOB="$work/job.keys.txt" timeout 900 "$chimera_exe" --headless \
	"--config=$work/settings.keys.json" "--project=$work/keys/keys.chimeraProject" "--lua=$here/dump-controls.lua" ) >> "$work/keys.log" 2>&1
if [ -f "$work/keys.meta.txt" ] && grep -q "^status=OK" "$work/keys.meta.txt"; then
	if python3 "$here/check-keybinds.py" "$work/keys.controls.json" "$wb/default_keybinds.json" "Game Boy Advance Controls" "P1 A" > "$work/keys.txt" 2>&1; then
		report "window:keys" PASS "$(cat "$work/keys.txt")"
	else
		report "window:keys" FAIL "$(head -1 "$work/keys.txt")"
	fi
else
	report "window:keys" FAIL "Chimera did not finish the run: $(tail -2 "$work/keys.log" | tr '\n' ' ' | cut -c1-200)"
fi

# ---- the New Project window's suggestion, through Chimera's own helper
# (chimera-run --suggest asks the core about a project's files)
python3 "$here/make-testprog.py" "$work/progs/testprog.gbc"
mkdir -p "$work/sg"
cp "$work/progs/testprog.gbc" "$work/sg/"
python3 "$here/make-project.py" "$package" "$work/sg/sg.chimeraProject" 1 model=GB bios=off \
	-- "game=$work/sg/testprog.gbc" > "$work/sg.log" 2>&1
"$runner" --project "$work/sg/sg.chimeraProject" "$package" --files "$work/sg" --suggest > "$work/suggest.out" 2> "$work/suggest.err"
if python3 -c "import json, sys; v = json.load(open(sys.argv[1]))['values']; sys.exit(0 if v == {'model': 'GBC'} else 1)" "$work/suggest.out" 2> /dev/null; then
	report "window:suggest" PASS "asked as the New Project window asks, the core suggests the Game Boy Color for a game whose header says it works on it: $(cat "$work/suggest.out" | cut -c1-120)"
else
	report "window:suggest" FAIL "the answer was: $(cat "$work/suggest.out" "$work/suggest.err" | tr '\n' ' ' | cut -c1-200)"
fi

# ---- a game of yours, with the Game Boy Advance's BIOS from Chimera's firmware
game="$(ls "$root"/tests/games-local/*.gba 2> /dev/null | head -1)"
bios="$root/tests/roms-local/gba_bios.bin"
if [ -z "$game" ] || [ ! -f "$bios" ]; then
	report "window:refusal" SKIP "needs a .gba game in tests/games-local and gba_bios.bin in tests/roms-local"
	report "window:game" SKIP "needs a .gba game in tests/games-local and gba_bios.bin in tests/roms-local"
else
	# the BIOS lives in a folder of its own, which Chimera is told of only
	# by the configuration of the run that is meant to find it
	fwdir="$(mktemp -d)"
	cp "$bios" "$fwdir/gba_bios.bin"
	make_project nobios 100 "$game" model=GBA "firmware=gba_bios.bin=$fwdir/gba_bios.bin"
	if run_frontend nobios "$work/settings.base.json" 1 ""; then
		report "window:refusal" FAIL "the project opened without the BIOS"
	elif grep -q "gba_bios.bin" "$work/nobios.log"; then
		report "window:refusal" PASS "without the BIOS the project is not opened, and the file is named: $(grep -o "[^.]*gba_bios\.bin[^.]*" "$work/nobios.log" | head -1 | cut -c1-120)"
	else
		report "window:refusal" FAIL "refused, but the file is not named: $(tail -2 "$work/nobios.log" | tr '\n' ' ' | cut -c1-200)"
	fi
	python3 "$here/settings-config.py" "$work/settings.fw.json" '{}' "{\"gba_bios.bin\": \"$fwdir/gba_bios.bin\"}"
	gframes=1500
	make_project gm $((gframes + 100)) "$game" model=GBA "firmware=gba_bios.bin=$fwdir/gba_bios.bin" "press=P1 Start:599:5" "press=P1 A:899:5" "press=P1 Start:1099:5"
	"$runner" --project "$work/gm/gm.chimeraProject" "$package" --files "$work/gm" --firmware "gba_bios.bin=$fwdir/gba_bios.bin" \
		--frames "$gframes" --dump "IWRAM=$work/gm-engine.ram.bin" > "$work/gm-engine.log" 2>&1
	if ! run_frontend gm "$work/settings.fw.json" "$gframes" "IWRAM"; then
		report "window:game" FAIL "Chimera did not finish the run: $(value gm detail) $(tail -2 "$work/gm.log" | tr '\n' ' ' | cut -c1-200)"
	elif [ "$(value gm frames)" = "$gframes" ] && [ -s "$work/gm-engine.ram.bin" ] && cmp -s "$work/gm-engine.ram.bin" "$work/gm.ram.bin"; then
		report "window:game" PASS "a project of $(basename "$game") took the BIOS from Chimera's firmware, ran $gframes frames in the window with Start and A pressed, $(value gm width)x$(value gm height), and left the IWRAM the headless runner leaves"
	else
		report "window:game" FAIL "frames $(value gm frames) of $gframes, or the IWRAM differs from the headless runner's"
	fi
	rm -rf "$fwdir"
fi

echo
echo "$ok passed, $failed failed, $skipped skipped"
[ "$failed" -eq 0 ]
