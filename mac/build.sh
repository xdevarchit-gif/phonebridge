#!/bin/bash
# Builds PhoneBridge.app. Needs Xcode (or the Xcode Command Line Tools) on macOS 13 or newer.
# UNIVERSAL=1 builds for both Apple Silicon and Intel (needs full Xcode).
set -e
cd "$(dirname "$0")"
FLAGS="-c release"
if [ -n "$UNIVERSAL" ]; then FLAGS="$FLAGS --arch arm64 --arch x86_64"; fi
swift build $FLAGS
APP="build/PhoneBridge.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build $FLAGS --show-bin-path)/PhoneBridge" "$APP/Contents/MacOS/PhoneBridge"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
echo "Built $APP  —  drag it into Applications, then open it."
