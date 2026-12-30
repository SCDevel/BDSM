#!/usr/bin/env bash
# make_template.sh Template   makes the level and materials of the template unreal-map again: Tools/make_levels.py, then its Level Blueprint
# make_template.sh Zombies    the same for unreal-zombies. It has assets of Bodycam: BDSM must have made its list of them (UPDATE on the DEVKIT page)
# BDSM_FOLDER=<folder>        where BDSM.exe and its folder data are; ../../main/dist/map-test if left out
case $1 in Template) name=unreal-map ;; Zombies) name=unreal-zombies ;; *) sed -n '2,4s/^# //p' "$0"; exit 2 ;; esac
cd "$(dirname "$0")" || exit 1
UE=${UE:-$HOME/UnrealEngine/5.7.4}
bdsm=$(realpath "${BDSM_FOLDER:-../../main/dist/map-test}")
[ $1 = Template ] || [ -s "$bdsm/data/devkit/assets.txt" ] || { echo "$bdsm has no list of Bodycam's assets"; exit 1; }
content=$(realpath ../mod/templates/$name)/Content
work=$(mktemp -d) || exit 1
# The same places in the development project, where the commandlet that makes Blueprints is.
own=$PWD/Content
[ ! -e "$own/Levels" ] && [ ! -e "$own/Materials" ] || { echo "$own already has Levels or Materials"; exit 1; }
trap 'rm -rf "$work" "$own/Levels" "$own/Materials"' EXIT
./new.sh "$work/template" "$name" && rm -rf "$work/template/Content" || exit 1
"$UE/Engine/Binaries/Linux/UnrealEditor-Cmd" "$work/template/template.uproject" -run=pythonscript -script="$PWD/Tools/make_levels.py $1" "-BDSMFolder=$bdsm" \
    -EnablePlugins=PythonScriptPlugin -nullrhi -unattended -notracethreading -nosplash -nosound -abslog="$work/unreal.log" >/dev/null 2>&1
[ -s "$work/template/Content/Levels/Map.umap" ] || { grep -E "Error" "$work/unreal.log"; exit 1; }
mkdir -p "$work/template/Content/Materials" # Zombies has none
cp -r "$work/template/Content/Levels" "$work/template/Content/Materials" "$own/" || exit 1
"$UE/Engine/Binaries/Linux/UnrealEditor-Cmd" "$PWD/Development.uproject" -run=MakeBlueprints -Only=$1 \
    -nullrhi -unattended -notracethreading -nosplash -nosound -abslog="$work/unreal.log" >/dev/null 2>&1; made=$?
[ $made = 0 ] && ! grep -q "LogTests: Error" "$work/unreal.log" || { grep -o "LogTests: .*" "$work/unreal.log"; exit 1; }
cp "$own/Levels/Map.umap" "$work/template/Content/Levels/"
rm -rf "$content" && mkdir -p "$content"/{Levels,Blueprints} && touch "$content/Blueprints/.gitkeep" && cp "$work/template/Content/Levels/Map.umap" "$content/Levels/" || exit 1
[ $1 = Zombies ] || cp -r "$work/template/Content/Materials" "$content/"
ls -lA "$content"/*
