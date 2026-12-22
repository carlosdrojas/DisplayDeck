#!/bin/zsh
# Builds DisplayDeck.app into ./build. Pass --install to copy it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Install Apple's command line tools first: xcode-select --install" >&2
  exit 1
fi
swift build -c release
APP=build/DisplayDeck.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/DisplayDeck "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/TileSafari.applescript "$APP/Contents/Resources/"
codesign --force --deep --sign - "$APP"
echo "Built $APP"
if [[ "${1:-}" == "--install" ]]; then
  # Quit normally so displays are reconnected and colors restored before the app is replaced.
  if pgrep -x DisplayDeck >/dev/null; then
    osascript -e 'tell application "DisplayDeck" to quit' || true
    for _ in {1..20}; do pgrep -x DisplayDeck >/dev/null || break; sleep 0.25; done
    if pgrep -x DisplayDeck >/dev/null; then echo "Quit DisplayDeck, then run this again." >&2; exit 1; fi
  fi
  rm -rf /Applications/DisplayDeck.app
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/DisplayDeck.app"
fi
