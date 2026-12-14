#!/bin/bash
# Builds VoxelPulse.app (and a zip for releases) into ./build.
# Run on a Mac with Xcode or the Command Line Tools (macOS 14.4+ SDK).
#   VERSION=1.2.0 ./build.sh     # override the version in ./VERSION
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${VERSION:-$(tr -d '[:space:]' < VERSION)}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
UPDATE_REPO=""
UPDATE_PUBLIC_KEY=""
# shellcheck disable=SC1091
[ -f release.config ] && source release.config

# Universal (Apple Silicon + Intel) when UNIVERSAL=1, as the release build does.
ARCHS=()
if [ "${UNIVERSAL:-0}" = 1 ]; then ARCHS=(--arch arm64 --arch x86_64); fi
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/VoxelPulse"

APP="build/VoxelPulse.app"
rm -rf "$APP" build/VoxelPulse.zip
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/VoxelPulse"
cp Resources/Info.plist "$APP/Contents/Info.plist"

PLIST="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
if [ -n "$UPDATE_REPO" ] && [ -n "$UPDATE_PUBLIC_KEY" ]; then
  /usr/libexec/PlistBuddy -c "Set :VPUpdateRepo $UPDATE_REPO" "$PLIST"
  /usr/libexec/PlistBuddy -c "Set :VPUpdatePublicKey $UPDATE_PUBLIC_KEY" "$PLIST"
fi

# Ad-hoc signature whose identity is the bundle ID, so macOS keeps the audio
# and Automation permissions when an update replaces the app.
codesign --force --deep --sign - \
  -r '=designated => identifier "app.voxelpulse.VoxelPulse"' "$APP"

ditto -c -k --keepParent "$APP" build/VoxelPulse.zip

echo "Built $APP (version $VERSION)"
echo "Run it with:  open $APP"
