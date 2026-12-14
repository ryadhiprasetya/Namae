#!/bin/bash
# Fast local development loop for Namae.
#   bash dev.sh          compile (no optimisation) -> selftest -> install --no-login -> tail log
#   bash dev.sh check    only compile + selftest (fastest sanity check)
#   bash dev.sh watch    rebuild and relaunch when Sources/*.swift changes (needs fswatch)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DEV_DIR="$(mktemp -d)"
DEV_BIN="$DEV_DIR/namae-dev"
trap 'rm -rf "$DEV_DIR"' EXIT
LOG="$HOME/Library/Logs/Namae.log"

build() {
  # Explicit checks: in watch mode this runs inside an `if` condition, where `set -e` is
  # disabled for the whole function body and a failed compile used to test a stale binary.
  xcrun swiftc -Onone -swift-version 5 "$HERE"/Sources/*.swift -o "$DEV_BIN" || return 1
  "$DEV_BIN" --selftest >/dev/null || return 1
  echo "compile + selftest ok"
}

relaunch() {
  pkill -x Namae 2>/dev/null || true
  bash "$HERE/install.sh" --no-login
}

case "${1:-run}" in
  check)
    build
    ;;
  watch)
    command -v fswatch >/dev/null 2>&1 || {
      echo "Watch mode needs fswatch: brew install fswatch"
      exit 1
    }
    echo "Watching $HERE/Sources, install.sh, Resources ... (Ctrl-C to stop)"
    fswatch -o "$HERE/Sources" "$HERE/install.sh" "$HERE/Resources" | while read -r _; do
      if build && relaunch; then
        echo "reloaded $(date '+%H:%M:%S')"
      else
        echo "build failed; keeping the previous build"
      fi
    done
    ;;
  run)
    build
    relaunch
    echo "Tailing $LOG (Ctrl-C to stop)"
    tail -F "$LOG"
    ;;
  *)
    echo "Usage: bash dev.sh [run|check|watch]" >&2
    exit 2
    ;;
esac
