#!/usr/bin/env bash
# Build a release of Print Manager and install it in /Applications.
set -euo pipefail

APP_NAME="Print Manager"
DEST="/Applications/$APP_NAME.app"

cd "$(dirname "$0")/.."

flutter build macos --release
BUILT="build/macos/Build/Products/Release/$APP_NAME.app"

# Quit a running copy so it can be replaced.
if pgrep -xq "$APP_NAME"; then
  echo "Quitting running $APP_NAME..."
  osascript -e "quit app \"$APP_NAME\"" || true
  for _ in {1..20}; do pgrep -xq "$APP_NAME" || break; sleep 0.25; done
fi

rm -rf "$DEST"
ditto "$BUILT" "$DEST"
echo "Installed $DEST"

if [[ "${1:-}" == "--open" ]]; then
  open "$DEST"
fi
