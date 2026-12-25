#!/bin/bash
# Builds build/Eris.app and runs its self-check. To install it as well, use install.sh.
set -euo pipefail
cd "$(dirname "$0")"
app=build/Eris.app
mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp Info.plist $app/Contents/
cp Eris.icns voice/server.py $app/Contents/Resources/
swiftc -O -swift-version 5 -target arm64-apple-macosx15.0 Sources/*.swift -o $app/Contents/MacOS/Eris
# shortcut: this fixed identity keeps macOS permissions across updates, but any app claiming it could reuse them; use a Developer ID to ship ready-built apps.
codesign --force --sign - -r='designated => identifier "app.eris.assistant"' $app
$app/Contents/MacOS/Eris --self-check
