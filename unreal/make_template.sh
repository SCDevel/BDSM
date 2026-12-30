#!/usr/bin/env bash
# make_template.sh   makes the level and materials of the template again: Tools/make_levels.py, then its Level Blueprint
cd "$(dirname "$0")" || exit 1
UE=${UE:-$HOME/UnrealEngine/5.7.4}
content=$(realpath ../mod/templates/unreal-map)/Content
work=$(mktemp -d) || exit 1
# The same places in the development project, where the commandlet that makes Blueprints is.
own=$PWD/Content
[ ! -e "$own/Levels" ] && [ ! -e "$own/Materials" ] || { echo "$own already has Levels or Materials"; exit 1; }
trap 'rm -rf "$work" "$own/Levels" "$own/Materials"' EXIT
./new.sh "$work/template" && rm -rf "$work/template/Content" || exit 1
"$UE/Engine/Binaries/Linux/UnrealEditor-Cmd" "$work/template/template.uproject" -run=pythonscript -script="$PWD/Tools/make_levels.py Template" \
    -EnablePlugins=PythonScriptPlugin -nullrhi -unattended -notracethreading -nosplash -nosound -abslog="$work/log" >/dev/null 2>&1
[ -s "$work/template/Content/Levels/Map.umap" ] || { grep -E "Error" "$work/log"; exit 1; }
cp -r "$work/template/Content/Levels" "$work/template/Content/Materials" "$own/" || exit 1
"$UE/Engine/Binaries/Linux/UnrealEditor-Cmd" "$PWD/Development.uproject" -run=MakeBlueprints -Only=Template \
    -nullrhi -unattended -notracethreading -nosplash -nosound -abslog="$work/log" >/dev/null 2>&1 || { grep -o "LogTests: .*" "$work/log"; exit 1; }
cp "$own/Levels/Map.umap" "$work/template/Content/Levels/"
rm -rf "$content" && mkdir -p "$content"/{Levels,Materials,Blueprints} && touch "$content/Blueprints/.gitkeep" && cp "$work/template/Content/Levels/Map.umap" "$content/Levels/" && cp "$work"/template/Content/Materials/*.uasset "$content/Materials/"
ls -lA "$content"/*
