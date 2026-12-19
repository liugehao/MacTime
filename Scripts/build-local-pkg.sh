#!/bin/zsh
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$TASK_ROOT"
SIGNING_IDENTITY=- ./Scripts/build-app.sh
chmod 755 Scripts/local-package/postinstall
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$TASK_ROOT/dist/MacTime.app/Contents/Info.plist")"
pkgbuild --component "$TASK_ROOT/dist/MacTime.app" --install-location /Applications --ownership recommended --scripts "$TASK_ROOT/Scripts/local-package" --identifier com.leo.mactime.local --version "$VERSION" "$TASK_ROOT/dist/MacTime-Local.pkg"
cp "$TASK_ROOT/Scripts/uninstall-local.command" "$TASK_ROOT/dist/Uninstall-MacTime.command"
chmod 755 "$TASK_ROOT/dist/Uninstall-MacTime.command"
