#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/build/FocusBar.app"
mkdir -p "$app/Contents/MacOS"
cp "$root/Info.plist" "$app/Contents/Info.plist"
swiftc -O -target "$(uname -m)-apple-macosx12.0" "$root/Sources/main.swift" -o "$app/Contents/MacOS/FocusBar" -framework AppKit
resources="$app/Contents/Resources"
mkdir -p "$resources"
xcrun actool --compile "$resources" --platform macosx --minimum-deployment-target 12.0 \
    --app-icon AppIcon --output-partial-info-plist "$root/build/icon-info.plist" "$root/Icon/AppIcon.icon"
test -s "$resources/Assets.car"
test -s "$resources/AppIcon.icns"
codesign --force --sign - "$app"
echo "Built $app"
