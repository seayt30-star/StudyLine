#!/bin/bash
# Builds "Study Helper.app" and StudyHelper.zip (to share). Run on a Mac:  ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null; then
  echo "Swift isn't installed. Run:  xcode-select --install   then run ./build.sh again."
  exit 1
fi

APP="Study Helper.app"
rm -rf "$APP" build StudyHelper.zip
mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"

FLAGS=(-O -parse-as-library -framework AppKit -framework SwiftUI -framework Carbon -framework Security -framework ScreenCaptureKit -framework Vision)

# Apple Intelligence (free, on-device AI) needs the macOS 26 SDK. It's linked "weakly" so
# the app still opens on older Macs; there it uses a Claude API key instead.
AI_FLAGS=()
if [ -d "$(xcrun --show-sdk-path)/System/Library/Frameworks/FoundationModels.framework" ]; then
  AI_FLAGS=(-Xlinker -weak_framework -Xlinker FoundationModels)
  echo "Apple Intelligence support: on"
else
  echo "Apple Intelligence support: off (your developer tools are older than macOS 26; update them in System Settings → Software Update)"
fi

echo "Building for Apple silicon..."
swiftc "${FLAGS[@]}" ${AI_FLAGS[@]+"${AI_FLAGS[@]}"} -target arm64-apple-macos13 Sources/*.swift -o build/arm64
echo "Building for Intel (no Apple Intelligence on Intel Macs)..."
swiftc "${FLAGS[@]}" -D NO_APPLE_AI -target x86_64-apple-macos13 Sources/*.swift -o build/x86_64

# One app that runs on both kinds of Mac
lipo -create build/arm64 build/x86_64 -output "$APP/Contents/MacOS/StudyHelper"
cp Info.plist "$APP/Contents/Info.plist"

# Sign with the hardened runtime: macOS then blocks other programs from injecting code into
# Study Helper. Set SIGN_IDENTITY to your "Developer ID Application" certificate to sign for
# sharing; otherwise it's signed just for this Mac ("-").
codesign --force --options runtime --entitlements StudyHelper.entitlements \
  --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"

ditto -c -k --keepParent "$APP" StudyHelper.zip
rm -rf build

echo
echo "Done: \"$APP\" (drag it into Applications) and StudyHelper.zip (to share)."
