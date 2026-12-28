#!/usr/bin/env bash
# Builds the release files into dist/BDSM/: BDSM.exe and run-proton.sh.
#
# Works on Linux (through cargo-xwin) and in Git Bash on Windows. Player files
# in an existing dist/BDSM/ are kept.
set -euo pipefail
# Shows on GitHub which command failed.
trap '[[ -z ${GITHUB_ACTIONS:-} ]] || echo "::error::line $LINENO: $BASH_COMMAND"' ERR

readonly UE4SS_VERSION=v4.0.0
readonly UE4SS_SHA256=251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45
readonly TARGET=x86_64-pc-windows-msvc

cd "$(dirname "$0")/.."
bundle=target/bundle
out=dist/BDSM
build=(cargo xwin build)
[[ ${OS:-} == Windows_NT ]] && build=(cargo build)

zip=target/ue4ss/UE4SS_$UE4SS_VERSION.zip
if [[ ! -f $zip ]]; then
    mkdir -p "$(dirname "$zip")"
    curl -fL --retry 3 -o "$zip.partial" \
        "https://github.com/UE4SS-RE/RE-UE4SS/releases/download/$UE4SS_VERSION/UE4SS_$UE4SS_VERSION.zip"
    mv "$zip.partial" "$zip"
fi
echo "$UE4SS_SHA256  $zip" | sha256sum --check --quiet

# UE4SS is loaded by BDSM.exe, so its dwmapi.dll proxy is left out.
rm -rf "$bundle"
mkdir -p "$bundle/licences"
if command -v unzip >/dev/null; then
    unzip -q "$zip" 'ue4ss/*' -d "$bundle"
else
    # Windows has its own program for this; Git Bash's tar can't read zip files.
    "$(cygpath "$SYSTEMROOT")/System32/tar.exe" -xf "$zip" -C "$bundle" ue4ss
fi
ue4ss_mods=$bundle/ue4ss/Mods
# Of UE4SS's own mods, only those for the console are shipped. BPModLoaderMod uses
# a folder inside the game, and Keybinds can write developer dumps there; BDSM
# must not change the game's folder.
for name in BPModLoaderMod BPML_GenericFunctions Keybinds SplitScreenMod LineTraceMod; do
    rm -r "${ue4ss_mods:?}/$name"
done
printf '%s : 1\n' CheatManagerEnablerMod ConsoleCommandsMod ConsoleEnablerMod >"$ue4ss_mods/mods.txt"
cp -r lua/BDSM "$ue4ss_mods/BDSM"
cp -r lua/shared/BDSM "$ue4ss_mods/shared/BDSM"
# Mods that players get with BDSM. By name, because mods/ can also hold others.
mkdir "$bundle/mods"
cp -r mods/zombies_extended "$bundle/mods/zombies_extended"

cp LICENSE "$bundle/licences/BDSM.txt"
mv "$bundle/ue4ss/LICENSE" "$bundle/licences/UE4SS.txt"
cargo fetch --locked --target "$TARGET"
registry=${CARGO_HOME:-$HOME/.cargo}/registry/src
cargo tree --workspace --locked --target "$TARGET" --edges normal --prefix none --format '{p}' |
    grep -v '(' | sort -u | while read -r name version _; do
    for file in "$registry"/*/"$name-${version#v}"/{LICENSE*,LICENCE*,COPYING*,NOTICE*,minhook/LICENSE*}; do
        # Crates under "MIT OR Apache-2.0" are used under MIT.
        [[ -f $file && $file != *APACHE* ]] || continue
        printf '===== %s %s =====\n\n' "$name" "$version"
        cat "$file"
        printf '\n\n'
    done
done >"$bundle/licences/Rust-crates.txt"

"${build[@]}" --release --package bdsm-guard --locked --target "$TARGET"
cp "target/$TARGET/release/bdsm_guard.dll" "$bundle/"
scripts/check-files.sh "$bundle"
BDSM_BUNDLE=$PWD/$bundle "${build[@]}" --release --package bdsm --locked --target "$TARGET"

mkdir -p "$out"
# Replaced instead of overwritten, so a running copy keeps its own files.
for file in "target/$TARGET/release/BDSM.exe" scripts/run-proton.sh; do
    cp "$file" "$out/.new"
    mv -f "$out/.new" "$out/$(basename "$file")"
done
echo "ready: $out"
