#!/usr/bin/env bash
# build.sh -- one-shot: compile the tweak, make the deb, build a Sileo repo.
# Run on macOS (Xcode CLI tools) or Linux (clang + Theos). Not on Windows.
set -euo pipefail

export THEOS="${THEOS:-$HOME/theos}"
BASE="${1:-http://127.0.0.1:8080}"

[ -x "$THEOS/bin/make" ] || true
make clean || true
make package FINALPACKAGE=1

./tools/mkrepo.sh packages repo "$BASE" "念影游戏厅" "念影游戏厅-复刻源"

echo
echo "deb:   $(ls packages/*.deb)"
echo "repo:  repo/"
echo "serve: python3 -m http.server 8080 --directory repo"
echo "sileo: $BASE"
