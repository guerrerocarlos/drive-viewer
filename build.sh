#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
version="$(cat VERSION)"
swift build -c release
app="dist/Drive Viewer.app"
icons=".build/DriveViewer.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cp .build/release/DriveViewer "$app/Contents/MacOS/DriveViewer.new"
mv "$app/Contents/MacOS/DriveViewer.new" "$app/Contents/MacOS/DriveViewer"
cp Scripts/Info.plist "$app/Contents/"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
swift Scripts/Icon.swift "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/DriveViewer.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"
