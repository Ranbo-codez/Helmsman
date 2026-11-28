#!/bin/zsh
# Rebuilds, reinstalls and relaunches Helmsman with the given arguments (e.g. --keytest).
set -euo pipefail
cd "$(dirname "$0")/.."
./build.sh >/dev/null
pkill -x Helmsman 2>/dev/null || true
while pgrep -x Helmsman >/dev/null; do sleep 0.1; done
rm -rf /Applications/Helmsman.app && cp -R build/Helmsman.app /Applications/
open -n /Applications/Helmsman.app --args "$@"
echo "launched with: $*"
