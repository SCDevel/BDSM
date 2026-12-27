#!/usr/bin/env bash
# Prints the part of CHANGELOG.md about one version. Fails if there is none.
#
# Usage: scripts/release-notes.sh 9.4.0-beta.1
set -euo pipefail
cd "$(dirname "$0")/.."

awk -v heading="## $1" '
    /^## / { inside = ($0 == heading); next }
    inside { print; found = found || NF }
    END { exit !found }
' CHANGELOG.md || { echo "CHANGELOG.md has nothing about $1" >&2; exit 1; }
