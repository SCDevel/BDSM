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

# The commands of editors that BDSM can open a project with, by the names it uses for them.
editor_command() {
    local names name
    case $1 in
        vscode) names="code code-oss" ;;
        vscodium) names="codium vscodium" ;;
        zed) names="zeditor zed zedit" ;;
        kate) names="kate" ;;
        sublime) names="subl sublime_text" ;;
        *) return 1 ;;
    esac
    for name in $names; do command -v "$name" && return; done
    return 1
}

# Prints the program of an installed Unreal 5.7. Unreal keeps this list itself.
unreal_program() {
    local folder
    while IFS== read -r _ folder; do
        [[ -x $folder/Engine/Binaries/Linux/UnrealEditor ]] || continue
        [[ $(tr -d '[:space:]' <"$folder/Engine/Build/Build.version") == *'"MajorVersion":5,"MinorVersion":7,'* ]] &&
            { echo "$folder/Engine/Binaries/Linux/UnrealEditor"; return; }
    done <"$HOME/.config/Epic/UnrealEngine/Install.ini"
    return 1
} 2>/dev/null

# Opens a project in Unreal, if it isn't. src/unreal.rs does the same on Windows.
declare -A unreal_started
open_unreal() {
    local folder=$here/projects/$1 program file
    file=$(printf '%s\n' "$folder"/*.uproject | head -1)
    [[ -f $file ]] || { echo "this project is not for Unreal"; return; }
    # The plugin of BDSM DevKit holds the file "running", but needs a while until it does.
    if { [[ -n ${unreal_started[$1]:-} ]] && runs "${unreal_started[$1]}"; } ||
        { [[ -f $folder/Saved/running ]] && ! flock -n "$folder/Saved/running" true; }; then
        echo "$1 is open in Unreal already"
        return
    fi
    program=$(unreal_program) || { echo "Unreal Engine 5.7 was not found. Open any project in it once"; return; }
    # KDE closed the connection of Unreal as a Wayland program while it was used.
    # About 1 of 10 starts crashed in the thread of Unreal's profiler. It isn't needed.
    # Without the click-through, SDL ignores the click that also moves the focus to a menu.
    SDL_VIDEO_DRIVER=${SDL_VIDEO_DRIVER:-x11} SDL_MOUSE_FOCUS_CLICKTHROUGH=1 setsid "$program" "$file" -notracethreading </dev/null >/dev/null 2>&1 &
    unreal_started[$1]=$!
    echo ok
}

# Starts what a request asks for, or prints why it can't. The game can write requests too, so
# they only have the name of an editor and the ID of a project, never a command or a path.
open_project() {
    local editor=$1 project=$2 program
    [[ $project =~ ^[a-z0-9_-]+$ && -d $here/projects/$project ]] || { echo "there is no such project"; return; }
    [[ $editor == unreal ]] && { open_unreal "$project"; return; }
    program=$(editor_command "$editor") || { echo "this editor was not found"; return; }
    setsid "$program" "$here/projects/$project" </dev/null >/dev/null 2>&1 &
    echo ok
}

# Whether a process still runs. One that ended can stay in the list until its parent has looked.
runs() {
    local state
    state=$(sed -nE 's/^State:[[:space:]]*(.).*/\1/p' "/proc/$1/status" 2>/dev/null) || return 1
    [[ -n $state && $state != Z ]]
}

# Programs of the desktop can't be started from Steam's runtime, so this part of the script
# stays outside, until the game (the process $1) has closed.
serve_requests() {
    local folder=$here/data/run/open file name editor project
    # What started this script may wait until all its programs have closed what they got from it.
    for file in "/proc/$BASHPID/fd/"*; do
        name=${file##*/}
        ((name > 2 && name != 255)) && eval "exec $name>&-"
    done
    rm -f "$folder"/* # of an earlier start
    while runs "$1"; do
        for file in "$folder"/*.open; do
            [[ -f $file ]] || continue
            name=${file%.open} editor='' project=''
            read -r editor project <"$file" || true
            rm -f "$file"
            open_project "$editor" "$project" >"$name.new"
            mv "$name.new" "$name.done"
        done
        sleep 0.5
    done
}

if [[ $proton_verb == waitforexitandrun ]]; then
    BDSM_EDITORS=
    for name in vscode vscodium zed kate sublime; do
        editor_command "$name" >/dev/null && BDSM_EDITORS+="$name "
    done
    serve_requests $$ </dev/null >/dev/null 2>&1 &
    # Tells BDSM.exe that this script answers, and what it found.
    export BDSM_EDITORS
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
