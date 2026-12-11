#!/bin/bash
# Builds the app, installs it in /Applications and registers it as a login item.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="/Applications/Kysona M600.app"

"$ROOT/scripts/build-app.sh"
osascript -e 'tell application id "io.github.gsllucas.KysonaM600" to quit' 2>/dev/null || true
rm -rf "$TARGET"
cp -R "$ROOT/dist/Kysona M600.app" "$TARGET"
"$TARGET/Contents/MacOS/KysonaM600" --enable-autostart
open "$TARGET"
echo "Installed $TARGET"
