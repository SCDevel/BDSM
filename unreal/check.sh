#!/usr/bin/env bash
# check.sh   checks the repo, and checks and exports the example without opening the editor
cd "$(dirname "$0")" || exit 1
fail() { echo "FAILED: $*"; exit 1; }

../scripts/check-files.sh || exit 1
out=$(mktemp -d) || exit 1
trap 'rm -r "$out"' EXIT
./export.sh /Game/Example/Example "$out/example-map" || fail "the example can't be exported"
for file in mod.toml Scripts/main.lua map/map.glb map/map.json; do [ -s "$out/example-map/$file" ] || fail "no $file"; done
# With BDSM's branch main next to this folder, its own reader decides.
bdsm=${BDSM:-../../main}
if [ -f "$bdsm/lua/shared/BDSM/map_file.lua" ] && command -v lua >/dev/null; then
    lua - "$bdsm" "$out/example-map/map" <<'LUA' || fail "BDSM refuses the example"
package.path = arg[1] .. "/lua/shared/?.lua"
local map_file = require("BDSM.map_file")
map_file.read(assert(io.open(arg[2] .. "/map.json")):read("a"))
map_file.check_model(assert(io.open(arg[2] .. "/map.glb", "rb")))
LUA
    (cd .. && lua tests/mod.lua "$(realpath --relative-to=. "unreal/$bdsm")") || fail "the mod has a mistake"
else
    echo "BDSM was not found, so its reader was not used"
fi
echo "All fine"
