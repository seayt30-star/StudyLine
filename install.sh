#!/bin/bash
# Builds Study Helper and Stat Bar, puts them in Applications and opens them.
#   ./install.sh            both apps
#   ./install.sh statbar    only Stat Bar
#   ./install.sh study      only Study Helper
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Apple's developer tools aren't installed yet."
  echo "A window will pop up: click Install, wait until it's done, then run this again."
  xcode-select --install >/dev/null 2>&1 || true
  exit 1
fi

# $1 folder  $2 app name  $3 program name inside the app
install_app() {
  echo
  echo "=== $2 ==="
  (cd "$1" && ./build.sh)
  pkill -x "$3" >/dev/null 2>&1 || true   # quit the old copy if it's running
  sleep 1
  rm -rf "/Applications/$2.app"
  mv "$1/$2.app" /Applications/
  open "/Applications/$2.app"
  echo "Installed: /Applications/$2.app"
}

WHICH="${1:-all}"
if [ "$WHICH" = "all" ] || [ "$WHICH" = "study" ]; then
  install_app . "Study Helper" StudyHelper
fi
if [ "$WHICH" = "all" ] || [ "$WHICH" = "statbar" ]; then
  install_app StatBar "Stat Bar" StatBar
fi

echo
echo "All done. Look for the icons in your top bar."
