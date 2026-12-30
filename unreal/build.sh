#!/usr/bin/env bash
# build.sh   compiles the plugin. UE is Unreal's folder, if it is not ~/UnrealEngine/5.7.4
cd "$(dirname "$0")" || exit 1
UE=${UE:-$HOME/UnrealEngine/5.7.4}
"$UE/Engine/Build/BatchFiles/Linux/Build.sh" UnrealEditor Linux Development -Project="$PWD/Development.uproject" -NoUBA -WaitMutex "$@" || exit 1
# Into the plugin, so that new projects get it ready to use.
to=../mod/plugins/BDSMDevKit/Binaries/Linux
mkdir -p "$to" && cp Binaries/Linux/libUnrealEditor-BDSMDevKit.so Binaries/Linux/UnrealEditor.modules "$to/" && rm -f "$to"/*.{debug,sym}
