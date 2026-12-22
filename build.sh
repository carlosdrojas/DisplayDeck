#!/bin/zsh
# Builds DisplayDeck.app into ./build. Pass --install to copy it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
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
  pkill -x DisplayDeck 2>/dev/null || true
  rm -rf /Applications/DisplayDeck.app
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/DisplayDeck.app"
fi
