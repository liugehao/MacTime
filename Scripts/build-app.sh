#!/bin/zsh
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$TASK_ROOT"
BUILD_CONFIGURATION="${BUILD_CONFIGURATION:-release}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
BUILD_ARGS=(-c "$BUILD_CONFIGURATION")
if [[ -n "${BUILD_ARCH:-}" ]]; then
  case "$BUILD_ARCH" in
    arm64|x86_64) BUILD_ARGS+=(--arch "$BUILD_ARCH") ;;
    *) print -u2 "Unsupported BUILD_ARCH: $BUILD_ARCH"; exit 64 ;;
  esac
fi
swift build "${BUILD_ARGS[@]}"
BIN_PATH="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
APP_PATH="$TASK_ROOT/dist/MacTime.app"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Library/LaunchDaemons" "$APP_PATH/Contents/Library/LaunchAgents"
mkdir -p "$APP_PATH/Contents/Resources"
cp Resources/AppIcon.icns "$APP_PATH/Contents/Resources/AppIcon.icns"
cp Resources/AppIcon.png "$APP_PATH/Contents/Resources/AppIcon.png"
cp Resources/LockWarning.wav "$APP_PATH/Contents/Resources/LockWarning.wav"
cp Configuration/Info.plist "$APP_PATH/Contents/Info.plist"
cp "$BIN_PATH/MacTime" "$APP_PATH/Contents/MacOS/MacTime"
cp "$BIN_PATH/MacTimeDaemon" "$APP_PATH/Contents/MacOS/MacTimeDaemon"
cp Configuration/com.leo.mactime.daemon.plist "$APP_PATH/Contents/Library/LaunchDaemons/"
cp Configuration/com.leo.mactime.agent.plist "$APP_PATH/Contents/Library/LaunchAgents/"
codesign --force --options runtime --sign "$SIGNING_IDENTITY" --identifier com.leo.mactime.daemon "$APP_PATH/Contents/MacOS/MacTimeDaemon"
codesign --force --options runtime --sign "$SIGNING_IDENTITY" "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"
print "Built: $APP_PATH"
if [[ "$SIGNING_IDENTITY" == "-" ]]; then
  print "Ad-hoc build: use preview mode; protected system service requires Developer ID signing."
fi
