#!/bin/zsh
# Builds the app and packs it as a zip for a GitHub Release.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "build/Teleprompter Studio.app/Contents/Info.plist")
mkdir -p dist
ZIP="dist/Teleprompter-Studio-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "build/Teleprompter Studio.app" "$ZIP"
shasum -a 256 "$ZIP"
echo "Ready: $ZIP"
