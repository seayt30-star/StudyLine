#!/bin/bash
# Builds "Stat Bar.app" and StatBar.zip (to share). Run on a Mac:  ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null; then
  echo "Swift isn't installed. Run:  xcode-select --install   then run ./build.sh again."
  exit 1
fi

APP="Stat Bar.app"
rm -rf "$APP" build StatBar.zip
mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"

FLAGS=(-O -parse-as-library -framework AppKit -framework SwiftUI -framework ServiceManagement)

echo "Building for Apple silicon..."
swiftc "${FLAGS[@]}" -target arm64-apple-macos13 Sources/*.swift -o build/arm64
echo "Building for Intel..."
swiftc "${FLAGS[@]}" -target x86_64-apple-macos13 Sources/*.swift -o build/x86_64

# One app that runs on both kinds of Mac
lipo -create build/arm64 build/x86_64 -output "$APP/Contents/MacOS/StatBar"
cp Info.plist "$APP/Contents/Info.plist"

# Hardened runtime: macOS blocks other programs from injecting code into Stat Bar.
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"

ditto -c -k --keepParent "$APP" StatBar.zip
rm -rf build

echo
echo "Done: \"$APP\" (drag it into Applications) and StatBar.zip (to share)."
