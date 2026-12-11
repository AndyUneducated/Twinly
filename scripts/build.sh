#!/bin/sh
# Builds a Release copy of Twinly into build/Release/Twinly.app.
# Usage: scripts/build.sh [--install]   (--install also copies it to /Applications)
set -eu
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "XcodeGen is required: brew install xcodegen"; exit 1; }
xcodegen generate --quiet

xcodebuild -project Twinly.xcodeproj -scheme Twinly -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath build/DerivedData build | grep -E "error:|BUILD" || true

app=build/DerivedData/Build/Products/Release/Twinly.app
[ -d "$app" ] || { echo "Build failed"; exit 1; }
mkdir -p build/Release
rm -rf build/Release/Twinly.app
cp -R "$app" build/Release/
echo "Built build/Release/Twinly.app"

if [ "${1:-}" = "--install" ]; then
  # Quit the running copy; force it if a dialog blocks the normal quit, so the new build is what runs.
  osascript -e 'quit app "Twinly"' 2>/dev/null || true
  for _ in 1 2 3 4 5; do pgrep -x Twinly >/dev/null || break; sleep 1; done
  pkill -x Twinly 2>/dev/null || true
  rm -rf /Applications/Twinly.app
  cp -R build/Release/Twinly.app /Applications/
  open /Applications/Twinly.app
  echo "Installed /Applications/Twinly.app"
fi
