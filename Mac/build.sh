#!/bin/bash
# Builds "Alexander Acoustic Test.app" next to this script (macOS command-line tools, ad-hoc signed).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$here/Alexander Acoustic Test.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$here/Info.plist" "$app/Contents/Info.plist"
cp "$here/../iPhone/Resources/speech.aiff" "$here/Assets/level-match.json" "$app/Contents/Resources/"
xcrun swiftc -O "$here/Sources/main.swift" -o "$app/Contents/MacOS/AlexanderAudioTest"
codesign --force --sign - "$app"
echo "Built $app"
