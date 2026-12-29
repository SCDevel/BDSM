#!/usr/bin/env bash
# Starts BDSM.exe or BDSM_PACKED.exe on Linux through Proton. Steam must be running and signed in.
#
# Usage: ./run-proton.sh [BDSM options]
#   PROTONPATH=/path/to/proton-folder    use this Proton instead of the newest one
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fail() { printf 'BDSM: %s\n' "$*" >&2; exit 1; }

exe=
# The packed one first, because it also works when the other can't download its files.
for name in BDSM_PACKED.exe BDSM.exe; do
    [[ -f $here/$name ]] && { exe=$here/$name; break; }
done
[[ -f $here/BDSM.exe && -f $here/BDSM_PACKED.exe ]] &&
    echo "BDSM: starting BDSM_PACKED.exe. Delete it to use BDSM.exe."
[[ -n $exe ]] || fail "BDSM.exe or BDSM_PACKED.exe must be next to this script"

steam=
for folder in "${STEAM_COMPAT_CLIENT_INSTALL_PATH:-}" "$HOME/.local/share/Steam" "$HOME/.steam/steam"; do
    [[ -n $folder && -f $folder/steamapps/libraryfolders.vdf ]] && { steam=$folder; break; }
done
[[ -n $steam ]] || fail "Steam was not found (Flatpak Steam is not supported yet)"

mapfile -t libraries < <(sed -nE 's/^[[:space:]]*"path"[[:space:]]+"(.*)"$/\1/p' "$steam/steamapps/libraryfolders.vdf")

# Prints the folder of an installed Steam tool, by its app ID.
tool_folder() {
    local library name
    for library in "${libraries[@]}"; do
        name=$(sed -nE 's/^[[:space:]]*"installdir"[[:space:]]+"(.*)"$/\1/p' \
            "$library/steamapps/appmanifest_$1.acf" 2>/dev/null) || continue
        [[ -n $name && -d $library/steamapps/common/$name ]] &&
            { printf '%s\n' "$library/steamapps/common/$name"; return; }
    done
    return 1
}

newest_proton() {
    local folder
    # GE-Proton is preferred, because BDSM is tested with it.
    for folder in "$HOME/.steam/root" "$steam" /usr/share/steam /usr/local/share/steam; do
        printf '%s\n' "$folder"/compatibilitytools.d/*/proton
    done | grep -iE '/(GE-Proton|proton-ge)[^/]*/proton$' | while read -r file; do
        [[ -x $file ]] && printf '%s\n' "$file"
    done | sort -V | tail -1 | grep . && return
    for folder in "${libraries[@]}"; do
        printf '%s\n' "$folder"/steamapps/common/Proton*/proton
    done | while read -r file; do
        [[ -x $file ]] && printf '%s\n' "$file"
    done | sort -V | tail -1 | grep .
}

if [[ -n ${PROTONPATH:-} ]]; then
    proton=$PROTONPATH/proton
else
    proton=$(newest_proton) || fail "no Proton found; install GE-Proton, or any Proton in Steam"
fi
[[ -x $proton ]] || fail "$proton does not exist"

# Each Proton names the Linux runtime it needs.
runtime_id=$(sed -nE 's/.*"require_tool_appid"[[:space:]]+"([0-9]+)".*/\1/p' "$(dirname "$proton")/toolmanifest.vdf")
runtime_verb=waitforexitandrun
proton_verb=waitforexitandrun
# These start no game, and must not wait for a running one to exit.
if [[ ${1:-} == --collect-logs || ${1:-} == --make-modpack ]]; then
    runtime_verb=run
    # "runinprefix" returns while the game runs, but only "run" can create the prefix.
    proton_verb=run
    [[ -f $here/data/proton/pfx/system.reg ]] && proton_verb=runinprefix
fi
command=("$proton" "$proton_verb" "$exe" "$@")
if [[ -n $runtime_id ]]; then
    runtime=$(tool_folder "$runtime_id") ||
        fail "the Steam Linux Runtime for this Proton is missing; install it with: steam steam://install/$runtime_id"
    command=("$runtime/_v2-entry-point" --verb="$runtime_verb" -- "${command[@]}")
fi

mkdir -p "$here/data/proton"
export STEAM_COMPAT_DATA_PATH=$here/data/proton
export STEAM_COMPAT_CLIENT_INSTALL_PATH=$steam
export STEAM_COMPAT_INSTALL_PATH=$here
# Makes the drives with the game visible inside the runtime.
STEAM_COMPAT_LIBRARY_PATHS=$(IFS=:; printf '%s' "${libraries[*]}")
export STEAM_COMPAT_LIBRARY_PATHS
# BDSM.exe sets Bodycam's own ID for the game process.
export SteamAppId=${SteamAppId:-0} SteamGameId=${SteamGameId:-0}

echo "BDSM: using $(dirname "$proton")"
exec "${command[@]}"
