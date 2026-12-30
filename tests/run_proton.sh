#!/usr/bin/env bash
# Tests run-proton.sh with stand-ins for Steam, Proton and an editor. Needs no Steam.
set -uo pipefail
script=$(cd "$(dirname "$0")/.." && pwd)/scripts/run-proton.sh
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
fail() { echo "FAILED: $*"; exit 1; }

bdsm="$root/my mods" steam=$root/steam proton=$root/proton bin=$root/bin
mkdir -p "$bdsm"/{projects/my-mod,data/run/open} "$steam/steamapps" "$proton" "$bin"
cp "$script" "$bdsm/"; touch "$bdsm/BDSM.exe"
echo '"libraryfolders" { }' >"$steam/steamapps/libraryfolders.vdf"
echo '"manifest" { }' >"$proton/toolmanifest.vdf"
# The game: asks for programs, waits for the answers and closes with a code of its own.
cat >"$proton/proton" <<'P'
#!/usr/bin/env bash
cd "$STEAM_COMPAT_INSTALL_PATH/data/run/open" || exit 1
echo "$BDSM_EDITORS" >../editors
number=0
while IFS= read -r line; do
    number=$((number + 1))
    echo "$line" >$number.part && mv $number.part $number.open
done <../asks
for _ in $(seq 100); do [[ $(ls ./*.done 2>/dev/null | wc -l) == "$number" ]] && break; sleep 0.1; done
exit 7
P
cat >"$bin/zeditor" <<P
#!/usr/bin/env bash
printf '%s|%s|%s\n' "\$#" "\$1" "\${STEAM_COMPAT_DATA_PATH:-none}" >>"$root/opened"
sleep 3; touch "$root/still-open"
P
chmod +x "$proton/proton" "$bin/zeditor"
printf '%s\n' "zed my-mod" "zed ../my-mod" "zed gone" "sh my-mod" "zed my-mod; touch $root/bad" "" >"$bdsm/data/run/asks"

env -u BDSM_EDITORS HOME="$root" PATH="$bin:/usr/bin:/bin" STEAM_COMPAT_CLIENT_INSTALL_PATH="$steam" PROTONPATH="$proton" \
    bash "$bdsm/run-proton.sh" >/dev/null &
pid=$!
wait $pid; code=$?
[[ $code == 7 ]] || fail "the exit code is $code"
cd "$bdsm/data/run" || exit 1
grep -qw zed editors || fail "zed was not found"
[[ $(cat open/1.done) == ok ]] || fail "zed was not opened: $(cat open/1.done)"
for number in 2 3 4 5 6; do [[ $(cat open/$number.done) != ok ]] || fail "request $number was not refused"; done
[[ $(cat "$root/opened") == "1|$bdsm/projects/my-mod|none" ]] || fail "zed got $(cat "$root/opened")"
[[ ! -e $root/bad ]] || fail "a command was run"
for _ in $(seq 30); do pgrep -f "$bdsm/run-proton.sh" >/dev/null || break; sleep 0.1; done
pgrep -f "$bdsm/run-proton.sh" && fail "the script is still running"
for _ in $(seq 50); do [[ -e $root/still-open ]] && break; sleep 0.1; done
[[ -e $root/still-open ]] || fail "the editor was closed with the game"
echo "run-proton: ok"
