#!/bin/zsh
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ ! -d "$TASK_ROOT/dist/MacTime.app" ]]; then
  "$TASK_ROOT/Scripts/build-app.sh"
fi
open -n "$TASK_ROOT/dist/MacTime.app" --args --preview
