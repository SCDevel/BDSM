#!/usr/bin/env bash
# build.sh   compiles the kit's plugin. UE is Unreal's folder, if it is not ~/UnrealEngine/5.7.4
cd "$(dirname "$0")" || exit 1
UE=${UE:-$HOME/UnrealEngine/5.7.4}
exec "$UE/Engine/Build/BatchFiles/Linux/Build.sh" UnrealEditor Linux Development -Project="$PWD/BDSMDevKit.uproject" -NoUBA -WaitMutex "$@"
