#!/usr/bin/env bash
# export.sh <level> <mod folder>   checks a level of the development project and exports it, without a window
# export.sh <level>                only checks it
# export.sh <project folder>       exports the level Levels/Map of a project from BDSM
# export.sh <project folder> <BDSM folder>   also asks BDSM to install it
# Example: ./export.sh /Game/Example/Example ../BDSM/mods/example-map
[ $# -ge 1 ] && [ $# -le 2 ] || { sed -n '2,6s/^# //p' "$0"; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
UE=${UE:-$HOME/UnrealEngine/5.7.4}
log=$(mktemp -t bdsm-export-XXXX.log)
export=(-RenderOffscreen -AllowCommandletRendering)
case $1 in
    /Game/*)
        project=$here/Development.uproject level=$1
        # Materials are drawn onto textures. A check alone doesn't need the graphics card.
        if [ -n "$2" ]; then args=("${export[@]}" "-Mod=$(realpath -m "$2")"); else args=(-nullrhi); fi ;;
    *) project=$(realpath "$1"/*.uproject) level=/Game/Levels/Map args=("${export[@]}" -Export)
        [ -n "$2" ] && args+=(-Install "-BDSMFolder=$(realpath "$2")") ;;
esac
# Without -notracethreading, about 1 of 10 starts crashes in the thread of Unreal's profiler.
"$UE/Engine/Binaries/Linux/UnrealEditor-Cmd" "$project" -run=BDSMMap "-Map=$level" "${args[@]}" \
    -unattended -notracethreading -nosplash -nosound "-abslog=$log" >/dev/null 2>&1
grep -o 'LogBDSM: .*' "$log" | sed -E 's/^LogBDSM: (Display: |Error: )?//'
grep -Eq 'LogBDSM: Display: RESULT: (exported|fine)' "$log" || { echo "Not successful. The full log is $log"; exit 1; }
rm "$log"
