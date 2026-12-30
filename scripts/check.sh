#!/usr/bin/env bash
# Runs every lint and test: natively on Linux, and the Windows build through Wine.
# Needs cargo-xwin, wine and lua. Independent parts run at the same time.
set -uo pipefail
cd "$(dirname "$0")/.."

readonly TARGET=x86_64-pc-windows-msvc
export WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml="
export WINEPREFIX=${BDSM_TEST_PREFIX:-$PWD/target/wine}
mkdir -p "$WINEPREFIX"
logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT

style() {
    cargo fmt --all --check && luac -p lua/BDSM/Scripts/*.lua lua/shared/*/*.lua dev/*/Scripts/*.lua mods/{bug_fixes,online_play,zombies_extended}/Scripts/*.lua && bash -n scripts/*.sh tests/*.sh && tests/run_proton.sh && scripts/check-files.sh
}
native() {
    cargo clippy --quiet --workspace --all-targets --locked -- -D warnings &&
        cargo test --quiet --workspace --locked && lua tests/lua/run.lua && lua tests/lua/menu.lua && lua tests/lua/share.lua && lua tests/lua/window.lua && lua tests/lua/commands.lua && lua tests/lua/downloads.lua && lua tests/lua/zombies.lua && lua tests/lua/live_start.lua && lua tests/lua/hot_reload.lua && lua tests/lua/api.lua && lua tests/lua/media.lua && lua tests/lua/game_assets.lua && lua tests/lua/maps.lua && lua tests/lua/map_files.lua && lua tests/lua/map_things.lua && lua tests/lua/map_match.lua && lua tests/lua/map_moves.lua
}
windows() {
    local flags=(--quiet --workspace --all-targets --locked --target "$TARGET" --target-dir target/xw)
    cargo xwin clippy "${flags[@]}" -- -D warnings && cargo xwin build "${flags[@]}" || return 1
    # Prints the newest build of a test program.
    newest() { find target/xw/$TARGET/debug -name "$1-*.exe" -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2; }
    local launch
    launch=$(newest guarded_launch)
    timeout 60 wine "$(newest bdsm)" &&
        timeout 60 wine "$launch" &&
        timeout 60 wine "$launch" --ignored --exact steam_and_listed_hosts_are_reachable
}

declare -A jobs
for part in style native windows; do
    "$part" >"$logs/$part" 2>&1 &
    jobs[$part]=$!
done
failed=0
for part in style native windows; do
    if wait "${jobs[$part]}"; then
        echo "ok      $part"
    else
        echo "FAILED  $part"
        cat "$logs/$part"
        failed=1
    fi
done
exit $failed
