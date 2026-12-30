#!/usr/bin/env bash
# export.sh <level> <mod folder>   checks a level and exports it, without opening the editor
# export.sh <level>                only checks it
# export.sh project:<id> <BDSM>      opens a project of this BDSM folder and exports into it
# Example: ./export.sh /Game/Example/Example ../BDSM/mods/example-map
cd "$(dirname "$0")" || exit 1
[ $# -ge 1 ] && [ $# -le 2 ] || { sed -n '2,5s/^# //p' "$0"; exit 2; }
UE=${UE:-$HOME/UnrealEngine/5.7.4}
log=$(mktemp -t bdsm-export-XXXX.log)
# Materials are drawn onto textures. A check alone doesn't need the graphics card.
args=(-nullrhi)
[ -n "$2" ] && args=(-RenderOffscreen -AllowCommandletRendering "-Mod=$(realpath -m "$2")")
what=-Map=$1
case $1 in project:*) what=-ModProject=${1#project:}; args=(-RenderOffscreen -AllowCommandletRendering "-BDSMFolder=$(realpath -m "$2")") ;; esac
"$UE/Engine/Binaries/Linux/UnrealEditor-Cmd" "$PWD/BDSMDevKit.uproject" -run=BDSMMap "$what" "${args[@]}" \
    -unattended -nosplash -nosound "-abslog=$log" >/dev/null 2>&1
grep -o 'LogBDSM: .*' "$log" | sed -E 's/^LogBDSM: (Display: |Error: )?//'
grep -Eq 'LogBDSM: Display: RESULT: (exported|fine)' "$log" || { echo "Not successful. The full log is $log"; exit 1; }
rm "$log"
