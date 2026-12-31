#!/usr/bin/env bash
# Checks what is, or would be, in the repo: no files, lists or pictures from the game. Doesn't need Unreal.
cd "$(dirname "$0")/.." || exit 1
fail() { echo "FAILED: $*"; exit 1; }

bash -n scripts/*.sh unreal/*.sh || fail "a script has a mistake"
if command -v luac >/dev/null; then luac -p mod/Scripts/*.lua mod/templates/*/Scripts/*.lua || fail "a Lua file has a mistake"; fi
while IFS= read -r file; do
    case $file in
        *.pak|*.ucas|*.utoc|*.ubulk|*.uexp|*.usmap|*assets.txt|*previews/*) fail "$file belongs to the game" ;;
        *.uasset|*.umap) case $file in unreal/Content/*|mod/templates/*/Content/*) ;; *) fail "$file is not in a Content folder" ;; esac ;;
    esac
    case $file in *.uasset|*.umap) grep -qa '/Temp/Bodycam' "$file" && fail "$file has a model of the game" ;; esac
    [ -f "$file" ] && [ "$(stat -c %s "$file")" -gt 20000000 ] && fail "$file is larger than 20 MB"
done < <(git ls-files -co --exclude-standard)
# The templates for Unreal differ only in their levels.
diff -r -x Content mod/templates/unreal-map mod/templates/unreal-zombies || fail "the templates for Unreal have different files"
# Unreal adds this by itself for Android, with a token made on this computer.
git grep -q 'SecurityToken=' -- unreal/Config mod/templates && fail "remove the AndroidFileServer section from DefaultEngine.ini"
echo "The files are fine"
