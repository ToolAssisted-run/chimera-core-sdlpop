#!/bin/bash
# The frontend half of the gate: the package, as Chimera loads it.
#
# - chimera-run (the engine, no frontend): JaffarPlus's level 1 route from a
#   movie file and from a hand-written project with no files, and a project
#   with a level set in its "levels" slot. The Game State and Level domains and
#   the last picture must be the native reference's. Chimera's turbo states
#   check on the route: a state is the same bytes whether its steps were
#   drawn or not.
# - Chimera's window, run headless (it needs no display): the same project
#   opened and played through Lua, its domains compared with the native
#   reference; the property library (game.list/get/set) tried against the
#   same bytes when this Chimera has it; the core's own refusal reaching the
#   frontend; the package's keybinds becoming the defaults.
#
# Nothing is written under the Chimera checkout: the config, the data home,
# the Base path and the sandbox's log are all in build/frontend.
#
# Usage: ./run-frontend.sh [--chimera-root <path>] [-m <miniBox dir>] [-d <PoP 1.0 dir>]
set -u

here="$(cd "$(dirname "$0")" && pwd)"
wb="$(cd "$here/.." && pwd)"
root="$(cd "$wb/.." && pwd)"
chimera_root=""
mb="${MINIBOX_DIR:-}"
data="${POP10_DIR:-$root/tests/roms-local/pop10}"
while [ $# -gt 0 ]; do
	case "$1" in
		--chimera-root) chimera_root="$2"; shift ;;
		-m) mb="$2"; shift ;;
		-d) data="$2"; shift ;;
		*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
	shift
done
if [ -z "$chimera_root" ]; then
	for candidate in "$root/../chimera" "$HOME/chimera"; do
		[ -d "$candidate" ] && { chimera_root="$candidate"; break; }
	done
fi
[ -n "$chimera_root" ] && [ -d "$chimera_root" ] || { echo "chimera checkout not found; pass --chimera-root" >&2; exit 1; }
chimera_root="$(cd "$chimera_root" && pwd)"
[ -n "$mb" ] || mb="$chimera_root/extern/chimera-common-minibox"

chimera_exe="$chimera_root/build/meson-linux/source/ui/chimera"
crun="$chimera_root/build/dll/chimera-run"
rn="$root/build/native/run-native"
route="$wb/tests/lvl01-route.txt"
work="$root/build/frontend"
rm -rf "$work"
mkdir -p "$work/data"

ok=0
failed=0
skipped=0
report() {
	printf "%-26s %-6s %s\n" "$1" "$2" "$3"
	case "$2" in PASS) ok=$((ok+1)) ;; SKIP) skipped=$((skipped+1)) ;; *) failed=$((failed+1)) ;; esac
}
printf "%-26s %-6s %s\n" "Check" "Result" "Detail"
printf "%-26s %-6s %s\n" "-----" "------" "------"

[ -f "$data/PRINCE.DAT" ] || { echo "no Prince of Persia 1.0 data in $data: nothing for the frontend to play, skipping"; exit 0; }
[ -x "$rn" ] || { echo "native reference not built (make -f native.mk)" >&2; exit 1; }

# ---------------------------------------------------------------- the package
if sh "$wb/build-package.sh" -m "$mb" -o "$work/pkg" > "$work/package.log" 2>&1; then
	report "package" PASS "$(grep 'package sha1' "$work/package.log")"
else
	report "package" FAIL "see build/frontend/package.log"; echo; echo "$ok ok, $failed failed"; exit 1
fi
pkg="$work/pkg/sdlpop.chimeraCore"

# the data files, as --firmware id=path, and as a work dir for the reference:
# the ones the package declares for 1.0 (its PRINCE.EXE too; not the CGA and
# EGA files the release also has)
firmware=()
mkdir -p "$work/native"
for b in $(python3 -c "
import json, zipfile
cfg = json.loads(zipfile.ZipFile('$pkg').read('waterbox.config'))
print(' '.join(sorted({f['name'] for f in cfg['firmware'] if '1.0' in json.dumps(f.get('requiredWhen', {}))})))"); do
	[ -f "$data/$b" ] || continue
	firmware+=("$b=$data/$b")
	cp "$data/$b" "$work/native/"
done
settings='{"skip_title":true,"enable_copyprot":false}'
printf '%s' "$settings" > "$work/native/settings"
frames=274

# the native reference: the route, its domains after the last row and its last picture
"$rn" "$work/native" --frames "$frames" --movie "$route" --dump-domain "Game State" "$work/native.gs.bin" \
	--screenshot "$((frames - 1)):$work/native.last.tga" > /dev/null 2>&1
"$rn" "$work/native" --frames "$frames" --movie "$route" --dump-domain "Level" "$work/native.level.bin" > /dev/null 2>&1

same() { cmp -s "$work/native.gs.bin" "$1" && cmp -s "$work/native.level.bin" "$2"; }

# ---------------------------------------------------------------- chimera-run
if [ ! -x "$crun" ]; then
	report "engine" SKIP "no chimera-run at $crun"
else
	fwargs=(); for f in "${firmware[@]}"; do fwargs+=(--firmware "$f"); done
	python3 "$here/make-project.py" "$pkg" "$work/route.chimeraProject" "$frames" --movie "$route" \
		--settings "$settings" --log-out "$work/route.log"
	# a game runs only in a project (Chimera, 2026-10-26): the route made into
	# one by chimera-run, with no game file, the game's files its firmware
	( cd "$work" && "$crun" --new-project "$work/run.chimeraProject" "$pkg" --movie route.log --settings "$settings" "${fwargs[@]}" \
		> "$work/run.make.log" 2>&1 && "$crun" --project "$work/run.chimeraProject" "$pkg" "${fwargs[@]}" \
		--dump "Game State=$work/run.gs.bin" --dump "Level=$work/run.level.bin" \
		--screenshot "$((frames - 1))=$work/run.last.tga" --meta "$work/run.meta" > "$work/run.log" 2>&1 )
	if grep -q '^status=OK' "$work/run.meta" 2>/dev/null && same "$work/run.gs.bin" "$work/run.level.bin" &&
	   python3 "$here/compare-pictures.py" "$work/native.last.tga" "$work/run.last.tga" > "$work/run.pic" 2>&1; then
		report "engine:route" PASS "$frames frames from a movie made into a project: Game State, Level and the last picture are the reference's"
	else
		report "engine:route" FAIL "$(grep -m1 detail= "$work/run.meta" 2>/dev/null) $(cat "$work/run.pic" 2>/dev/null) (build/frontend/run.log)"
	fi

	# Chimera's Turbo seek runs steps without drawing them and stores states on
	# the way: each must be the same bytes as a state stored after the same
	# steps drawn (the picture handed out and the drawing switch are in no state)
	( cd "$work" && "$crun" --project "$work/run.chimeraProject" "$pkg" "${fwargs[@]}" --check-turbo-states 100,200,274 > "$work/turbo.log" 2>&1 )
	turbo_rc=$?; turbo_same="$(grep -c ': the same' "$work/turbo.log")"
	if [ "$turbo_rc" = 0 ] && [ "$turbo_same" = 3 ]; then
		report "engine:turbo-states" PASS "states stored at steps 100, 200 and 274 of the route are the same bytes drawn or not, as a Turbo seek runs them"
	else
		report "engine:turbo-states" FAIL "$turbo_same of 3 the same$(sed -n 's/^turbo-states   [^:]*: /; differs: /p' "$work/turbo.log" | sort -u | head -3 | tr -d '\n') (build/frontend/turbo.log)"
	fi

	( cd "$work" && "$crun" --project "$work/route.chimeraProject" "$pkg" "${fwargs[@]}" \
		--dump "Game State=$work/proj.gs.bin" --dump "Level=$work/proj.level.bin" --meta "$work/proj.meta" > "$work/proj.log" 2>&1 )
	if grep -q '^status=OK' "$work/proj.meta" 2>/dev/null && same "$work/proj.gs.bin" "$work/proj.level.bin"; then
		report "engine:project" PASS "a project with no files: the settings and the movie from it, the same machine"
	else
		report "engine:project" FAIL "$(grep -m1 detail= "$work/proj.meta" 2>/dev/null) (build/frontend/proj.log)"
	fi

	# a level set in the "levels" slot: room 1's tile 10 made plain floor
	mkdir -p "$work/levels"
	python3 "$here/make-levels.py" "$data/LEVELS.DAT" "$work/levels/MYLEVELS.DAT" 1 1 10 1
	python3 "$here/make-project.py" "$pkg" "$work/levels.chimeraProject" 10 --settings "$settings" \
		--file "levels=$work/levels/MYLEVELS.DAT"
	lfw=(); for f in "${firmware[@]}"; do case "$f" in LEVELS.DAT=*) ;; *) lfw+=(--firmware "$f") ;; esac; done
	( cd "$work" && "$crun" --project "$work/levels.chimeraProject" "$pkg" --files "$work/levels" "${lfw[@]}" \
		--dump "Level=$work/levels.level.bin" --meta "$work/levels.meta" > "$work/levels.log" 2>&1 )
	tile="$(od -An -tu1 -j10 -N1 "$work/levels.level.bin" 2>/dev/null | tr -d ' ')"
	orig="$(od -An -tu1 -j10 -N1 "$work/native.level.bin" 2>/dev/null | tr -d ' ')"
	if grep -q '^status=OK' "$work/levels.meta" 2>/dev/null && [ "$tile" = "$(( (orig & 224) | 1 ))" ]; then
		report "engine:levels-slot" PASS "MYLEVELS.DAT from the project's slot, no LEVELS.DAT: room 1 tile 10 is byte $tile (was $orig)"
	else
		report "engine:levels-slot" FAIL "tile byte ${tile:-?} (original ${orig:-?}): $(grep -m1 detail= "$work/levels.meta" 2>/dev/null)"
	fi
fi

# ---------------------------------------------------------------- Chimera itself
if [ ! -x "$chimera_exe" ]; then
	report "frontend" SKIP "Chimera not built: $chimera_exe"
	echo; echo "$ok ok, $failed failed, $skipped skipped"; [ "$failed" -eq 0 ]; exit
fi
# Chimera's window, run headless: the cores installed in the checkout, its
# settings, cache and recovery files the run's own, and nothing carried over
# from a Chimera installed on this machine
export ALSOFT_DRIVERS=null CHIMERA_CORES_DIR="$chimera_root/build/Cores" CHIMERA_QT_CACHE="$work/qt-cache" CHIMERA_QT_RECOVERY="$work/qt-recovery" \
	CHIMERA_QT_HASHES="$work/qt-file-hashes.txt" CHIMERA_QT_CHIMERA_SETTINGS="$work/no-chimera-config.ini"
export MINIBOX_LOG="$work/minibox.log"

# settings of its own, with the Base path (and so every folder Chimera
# writes by default) in the work dir
config="$work/settings.json"
python3 - "$config" "$work" <<'EOF'
import json, sys
json.dump({"paths.base": sys.argv[2]}, open(sys.argv[1], "w"), indent=2)
EOF
# what the home check counts from
touch "$work/configured"

gui() {
	# gui <tag> <config> <project> <frames> [firmware...]
	local tag="$1" cfg="$2" project="$3" nframes="$4"; shift 4
	local fw=(); for f in "$@"; do fw+=("--firmware=$f"); done
	mkdir -p "$work/$tag"
	printf 'frames=%s\nout=%s\nmeta=%s\nshot=%s\nsave=%s\n' "$nframes" "$work/$tag" "$work/$tag/meta.txt" "$work/$tag/shot.png" "${GUI_SAVE:-0}" > "$work/$tag/job.txt"
	( cd "$work" && MINIHAWK_JOB="$work/$tag/job.txt" timeout 300 "$chimera_exe" --headless "--config=$cfg" \
		"--core=$pkg" "${fw[@]}" "--project=$project" "--lua=$here/frontend.lua" ) > "$work/$tag.log" 2>&1
	echo $?
}
meta() { sed -n "s/^$2=//p" "$work/$1/meta.txt" 2>/dev/null; }

cp "$work/route.chimeraProject" "$work/gui.chimeraProject"
GUI_SAVE=1 gui gui "$config" "$work/gui.chimeraProject" "$frames" "${firmware[@]}" > /dev/null
if [ "$(meta gui status)" = "OK" ] && same "$work/gui/gamestate.bin" "$work/gui/level.bin"; then
	report "gui:project" PASS "the project opened in Chimera: after $(meta gui frames) frames ($(meta gui lag) lag) Game State and Level are the reference's"
else
	report "gui:project" FAIL "status $(meta gui status) $(meta gui detail) (build/frontend/gui.log)"
fi

# with the cheats setting the project has the cheats' 16 columns as well (29),
# and one of them pressed - More Time on row 50 - reaches the game: the route
# ends with 61 minutes, as the reference pressing the same key does
mkdir -p "$work/nativecheats"; cp "$work/native/"* "$work/nativecheats/"
csettings='{"skip_title":true,"enable_copyprot":false,"cheats":true}'
printf '%s' "$csettings" > "$work/nativecheats/settings"
"$rn" "$work/nativecheats" --frames "$frames" --movie "$route" --press 50:+:1 --dump-domain "Game State" "$work/cheats.gs.bin" > /dev/null 2>&1
python3 "$here/make-project.py" "$pkg" "$work/cheats.chimeraProject" "$frames" --movie "$route" \
	--settings "$csettings" --press "50:Cheat More Time"
gui cheatsgui "$config" "$work/cheats.chimeraProject" "$frames" "${firmware[@]}" > /dev/null
ncols="$(python3 -c "import json, sys, zipfile; p = json.loads(zipfile.ZipFile(sys.argv[1]).read('project.json')); print(sum(len(g) for g in p['inputs']['columns']))" "$work/cheats.chimeraProject")"
if [ "$(meta cheatsgui status)" = "OK" ] && [ "$ncols" = "29" ] && cmp -s "$work/cheats.gs.bin" "$work/cheatsgui/gamestate.bin" &&
   ! cmp -s "$work/native.gs.bin" "$work/cheats.gs.bin"; then
	report "gui:cheats-project" PASS "a project with the cheats on ($ncols columns): More Time on row 50 reaches the game, Game State is the reference's"
else
	report "gui:cheats-project" FAIL "status $(meta cheatsgui status) $(meta cheatsgui detail), $ncols columns (build/frontend/cheatsgui.log)"
fi

# the game's own timer (the table's gameTimer, Time.IGT Ms): Chimera reads it
# after every frame, and the project saved at the movie's end carries it -
# the native reference's, and as a timer shows it
"$rn" "$work/native" --frames "$frames" --movie "$route" --trace "$work/igt.trace" --trace-props "Time.IGT Ms,Time.IGT Ticks" > /dev/null 2>&1
want_ms="$(awk -v s=$((frames - 1)) '$1 == s { print $4 }' "$work/igt.trace")"
want_ticks="$(awk -v s=$((frames - 1)) '$1 == s { print $5 }' "$work/igt.trace")"
hdr() { python3 -c "import json,sys,zipfile; print(json.loads(zipfile.ZipFile(sys.argv[1]).read('project.json'))['headers'].get(sys.argv[2], ''))" "$work/gui.chimeraProject" "$1"; }
want_text="$(printf '%02d:%02d.%03d' $((want_ms / 60000)) $((want_ms / 1000 % 60)) $((want_ms % 1000)))"
if [ "$(meta gui saved)" = "1" ] && [ -n "$want_ms" ] && [ "$want_ms" = "$(( want_ticks * 1000 / 12 ))" ] && [ "$want_ticks" -gt 0 ] &&
   [ "$(meta gui game_igt_ms)" = "$want_ms" ] && [ "$(hdr GameTimeMs)" = "$want_ms" ] && [ "$(hdr GameTime)" = "$want_text" ] &&
   [ "$(hdr GameTimeFrame)" = "$frames" ]; then
	report "gui:game-time" PASS "IGT $want_text ($want_ticks ticks) after $frames frames: game.get, and the saved project's GameTime headers, are the reference's"
else
	report "gui:game-time" FAIL "saved $(meta gui saved); reference $want_ms ms ($want_ticks ticks); lua $(meta gui game_igt_ms); headers $(hdr GameTimeMs) '$(hdr GameTime)' @ $(hdr GameTimeFrame)"
fi

# the property library, where this Chimera has it: the table is the one the
# core exports, a value read by name is the byte in the domain, a bit field
# element reads, a set takes, and a name the core does not have is nil
nprops="$("$rn" "$work/native" --frames 1 --props-json "$work/props.json" > /dev/null 2>&1; python3 -c "import json; print(len(json.load(open('$work/props.json'))['properties']))")"
if [ "$(meta gui game_list)" = "absent" ]; then
	report "gui:game-properties" SKIP "this Chimera has no game.* library"
elif [ "$(meta gui game_list)" = "$nprops" ] && [ "$(meta gui game_kid_x)" = "$(meta gui game_kid_x_byte)" ] &&
     [ "$(meta gui game_level_next)" = "2" ] && [ "$(meta gui game_tile)" = "19" ] &&
     [ "$(meta gui game_set)" = "true" ] && [ "$(meta gui game_kid_x_after_set)" = "120" ] && [ "$(meta gui game_unknown)" = "nil" ]; then
	report "gui:game-properties" PASS "game.list() has the core's $nprops; Kid.X by name is its byte; Room 1.Tile[10] = 19; set Kid.X 120 took"
else
	report "gui:game-properties" FAIL "list $(meta gui game_list)/$nprops, Kid.X $(meta gui game_kid_x)/$(meta gui game_kid_x_byte), tile $(meta gui game_tile), set $(meta gui game_set)->$(meta gui game_kid_x_after_set) $(meta gui game_error)"
fi

# the core's own refusal reaches the frontend: a Player Name with nothing the
# game can show, which Chimera passes on as a string and only the core refuses
# (the data files are no refusal since any file may take an original's place)
python3 - "$work/gui.chimeraProject" "$work/noname.chimeraProject" <<'EOF'
import json, sys, zipfile
# a project is a zip (Chimera's since 2026-11-02): project.json and the input's lines
z = zipfile.ZipFile(sys.argv[1])
p = json.loads(z.read("project.json"))
p["settings"]["player_name"] = "   "
with zipfile.ZipFile(sys.argv[2], "w", zipfile.ZIP_DEFLATED) as o:
    o.writestr("project.json", json.dumps(p, indent="\t"))
    for name in z.namelist():
        if name != "project.json":
            o.writestr(name, z.read(name))
EOF
code="$(gui refuse "$config" "$work/noname.chimeraProject" 10 "${firmware[@]}")"
# the core refuses with a key of its language tables; Chimera shows the key's English text
want="$(python3 -c "import json, sys; print(json.load(open(sys.argv[1]))['texts']['error.no_player_name'])" "$wb/languages/en.json")"
if [ "$code" = "64" ] && [ -n "$want" ] && grep -qF "$want" "$work/refuse.log"; then
	report "gui:refusal" PASS "the core's load error is what Chimera shows (headless: exit 64 with the text)"
else
	report "gui:refusal" FAIL "exit $code; $(grep -m1 -i 'player name\|error' "$work/refuse.log" | cut -c1-100)"
fi

# the bindings the package ships are the machine's when nobody changed them
# (the window keeps only the keys a person changed; fresh settings have none)
printf 'out=%s/keys.controls.json\nmeta=%s/keys.meta.txt\n' "$work" "$work" > "$work/job.keys.txt"
rm -f "$work/keys.controls.json" "$work/keys.meta.txt"
( cd "$work" && MINIHAWK_JOB="$work/job.keys.txt" timeout 300 "$chimera_exe" --headless "--config=$work/settings.keys.json" \
	"--core=$pkg" $(for f in "${firmware[@]}"; do printf -- "--firmware=%s " "$f"; done) "--project=$work/gui.chimeraProject" "--lua=$here/dump-controls.lua" ) > "$work/keys.log" 2>&1
if grep -q "^status=OK" "$work/keys.meta.txt" 2>/dev/null && python3 "$here/check-keybinds.py" "$work/keys.controls.json" "$wb/default_keybinds.json" "Prince of Persia" > "$work/keys.txt" 2>&1; then
	report "gui:keybinds" PASS "$(cat "$work/keys.txt")"
else
	report "gui:keybinds" FAIL "$(head -1 "$work/keys.txt" 2>/dev/null) (build/frontend/keys.log)"
fi

# nothing written under the Chimera checkout
if [ -z "$(find "$chimera_root/build" -maxdepth 2 -newer "$work/configured" \( -name 'config*.ini' -o -name 'Movies' -o -name 'Firmware' -o -name 'CoreCache' -o -name 'ChimeraMono_last*' \) 2>/dev/null)" ]; then
	report "gui:writes-nothing-home" PASS "config, data home, Base path and logs all in build/frontend"
else
	report "gui:writes-nothing-home" FAIL "$(find "$chimera_root/build" -maxdepth 2 -newer "$work/configured" | head -3 | tr '\n' ' ')"
fi

echo
echo "$ok ok, $failed failed, $skipped skipped"
[ "$failed" -eq 0 ]
