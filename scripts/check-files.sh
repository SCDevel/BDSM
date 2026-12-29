#!/usr/bin/env bash
# Makes sure that no game files get into the repository or into BDSM.exe.
#
# Usage: scripts/check-files.sh            checks the repository
#        scripts/check-files.sh <folder>   checks the files packed into BDSM.exe
set -euo pipefail

fail() { printf 'not allowed here:\n%s\n' "$1" >&2; exit 1; }

if [[ $# -eq 0 ]]; then
    cd "$(dirname "$0")/.."
    # Only text, and only the kinds of files BDSM is made of.
    binary=$(git ls-files --eol | grep '^i/-text' || true)
    [[ -z $binary ]] || fail "$binary"
    unknown=$(git ls-files | grep -vE '\.(rs|lua|toml|lock|md|sh|yml|txt)$|(^|/)(LICENSE|\.gitignore|\.gitattributes)$' || true)
    [[ -z $unknown ]] || fail "$unknown"
else
    # Two libraries: BDSM's guard and UE4SS. Everything else is text. A new mod,
    # of BDSM or of UE4SS, has to be added here before it can be shipped.
    cd "$1"
    unknown=$(find . -type f | grep -vE '^\./(bdsm_guard\.dll|ue4ss/UE4SS\.dll|mods/(built_in_mods|(bug_fixes|online_play|zombies_extended)/mod)\.toml)$|\.(lua|txt|ini|json)$' || true)
    [[ -z $unknown ]] || fail "$unknown"
    unknown=$(find mods ue4ss/Mods -mindepth 1 -maxdepth 1 -printf '%p\n' |
        grep -vE '^(mods/(built_in_mods\.toml|bug_fixes|online_play|zombies_extended)|ue4ss/Mods/(mods\.txt|shared|BDSM|ConsoleEnablerMod|ConsoleCommandsMod|CheatManagerEnablerMod))$' || true)
    [[ -z $unknown ]] || fail "$unknown"
    binary=$(find . -type f ! -name '*.dll' -size +0 -exec grep -IL . {} + || true)
    [[ -z $binary ]] || fail "$binary"
fi
