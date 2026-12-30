#!/usr/bin/env bash
# new.sh <folder> [template]   makes a project of a template, or of unreal-map, as BDSM does for the DEVKIT page. The folder's name is the ID
cd "$(dirname "$0")/../mod" || exit 1
[ $# -ge 1 ] && [ $# -le 2 ] && [ ! -e "$1" ] || { echo "Usage: new.sh <new folder> [template]"; exit 2; }
id=$(basename "$1")
mkdir -p "$1/Plugins" && cp -r "templates/${2:-unreal-map}/." "$1/" && cp -r plugins/BDSMDevKit "$1/Plugins/" || exit 1
rm -rf "$1/Plugins/BDSMDevKit/Intermediate" "$1"/Plugins/BDSMDevKit/Binaries/*/*.{debug,sym}
mv "$1/project-id.uproject" "$1/${id//-/_}.uproject"
sed -i "s/project-id/$id/g; s/project-name/$id/g; s/^name = .*/name = \"$id\"/" "$1/mod.toml" "$1/Scripts/main.lua"
