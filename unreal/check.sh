#!/usr/bin/env bash
# check.sh   checks the repo, and checks and exports the example without opening the editor
cd "$(dirname "$0")" || exit 1
fail() { echo "FAILED: $*"; exit 1; }

../scripts/check-files.sh || exit 1
out=$(mktemp -d) || exit 1
trap 'rm -r "$out"' EXIT
# One Unreal at a time: two need more memory than many computers have free.
./export.sh /Game/Example/Example "$out/example-map" || fail "the example can't be exported"
# A new project, as the DEVKIT page makes it.
new=$out/projects/check-map
./new.sh "$new" || fail "no project can be made"
mkdir -p "$out/data/devkit"
./export.sh "$new" "$out"; project=$?
for file in mod.toml Scripts/main.lua map/map.glb map/map.json; do [ -s "$out/example-map/$file" ] || fail "no $file"; done
[ $project = 0 ] || fail "a new project can't be exported"
for file in map/map.glb map/map.json; do [ -s "$new/$file" ] || fail "no $file in a new project"; done
[ -f "$new/.install" ] && [ "$(cat "$out/data/devkit/install.txt")" = check-map ] || fail "BDSM is not asked to install a project"
zombies=$out/projects/check-zombies
./new.sh "$zombies" unreal-zombies && ./export.sh "$zombies" || fail "the template for zombies can't be exported"
grep -q 'match:open_gate("gate_exit")' "$zombies/Scripts/blueprint.lua" || fail "the template for zombies has no Level Blueprint"
# Blueprints: Unreal runs them, and Lua runs their scripts.
if command -v lua >/dev/null; then
    log=$out/blueprints.log
    # A made-up list of the game's assets, for the character in the test levels.
    mkdir -p "$out/bdsm/data/devkit" && cp ../tests/made_up_list.tsv "$out/bdsm/data/devkit/assets.txt" || fail "no list"
    # The Lua Blueprint runtime formats numbers with US English separators and defaults.
    "${UE:-$HOME/UnrealEngine/5.7.4}/Engine/Binaries/Linux/UnrealEditor-Cmd" "$PWD/Development.uproject" -run=MakeBlueprints "-BDSMFolder=$out/bdsm" \
        -culture=en-US -unattended -notracethreading -nosplash -nosound -nullrhi "-abslog=$log" >/dev/null 2>&1 \
        || { grep -o 'LogTests: .*' "$log"; fail "the test Blueprints have mistakes"; }
    (cd .. && lua tests/blueprint.lua unreal/Saved/Blueprints) || fail "a script does something else than its Blueprint"
fi
# With BDSM's branch main next to this folder, its own reader decides.
bdsm=${BDSM:-../../main}
if [ -f "$bdsm/lua/shared/BDSM/map_file.lua" ] && command -v lua >/dev/null; then
    for map in "$out/example-map/map" "$new/map" "$zombies/map"; do lua - "$bdsm" "$map" <<'LUA' || fail "BDSM refuses $map"; done
package.path = arg[1] .. "/lua/shared/?.lua"
local map_file = require("BDSM.map_file")
map_file.read(assert(io.open(arg[2] .. "/map.json")):read("a"))
-- A map of Bodycam's assets alone has no model.
local model = io.open(arg[2] .. "/map.glb", "rb")
if model then map_file.check_model(model) end
LUA
    ./export.sh /Game/Tests/Nodes "$out/nodes" >/dev/null || fail "the test level Nodes can't be exported"
    (cd .. && lua tests/map.lua "$(realpath --relative-to=. "unreal/$bdsm")" "$out/nodes/map") || fail "the map of a test level is wrong"
    (cd .. && lua tests/mod.lua "$(realpath --relative-to=. "unreal/$bdsm")") || fail "the mod has a mistake"
else
    echo "BDSM was not found, so its reader was not used"
fi
echo "All fine"
