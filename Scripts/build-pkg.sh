#!/bin/zsh
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$TASK_ROOT"
if [[ "${SIGNING_IDENTITY:--}" == "-" ]]; then
  print -u2 "Set SIGNING_IDENTITY to your Developer ID Application identity before creating a system-service installer."
  exit 64
fi
"$TASK_ROOT/Scripts/build-app.sh"
PKG_SIGN_ARGS=()
if [[ -n "${INSTALLER_IDENTITY:-}" ]]; then
  PKG_SIGN_ARGS=(--sign "$INSTALLER_IDENTITY")
fi
pkgbuild --component "$TASK_ROOT/dist/MacTime.app" --install-location /Applications --ownership recommended "${PKG_SIGN_ARGS[@]}" "$TASK_ROOT/dist/MacTime-0.1.0.pkg"
print "Created installer; no installation or service registration has been performed."
