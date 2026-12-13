#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(cat VERSION)"
app="Drive Viewer.app"
archive="DriveViewer-$version-macos-arm64.tar.gz"
[[ "$(lipo -archs "dist/$app/Contents/MacOS/DriveViewer")" == arm64 ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "dist/$app/Contents/Info.plist")" == "$version" ]]
codesign --verify --deep --strict "dist/$app"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
COPYFILE_DISABLE=1 tar -czf "dist/$archive" -C dist "$app"
tar -xzf "dist/$archive" -C "$stage"
codesign --verify --deep --strict "$stage/$app"
(cd dist && shasum -a 256 "$archive" > SHA256SUMS.txt)
