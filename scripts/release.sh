#!/usr/bin/env bash
# Build a release of Print Manager and install it in /Applications.
set -euo pipefail

APP_NAME="Print Manager"
DEST="/Applications/$APP_NAME.app"

cd "$(dirname "$0")/.."

# Increment the build number in `version: X.Y.Z+N` of the given pubspec.
bump_build() {
  local file="$1" current next
  current="$(sed -nE 's/^version: [0-9]+\.[0-9]+\.[0-9]+\+([0-9]+)$/\1/p' "$file")"
  if [[ -z "$current" ]]; then
    echo "No 'version: X.Y.Z+N' line in $file" >&2
    return 1
  fi
  next=$((current + 1))
  sed -E -i '' "s/^(version: [0-9]+\.[0-9]+\.[0-9]+\+)[0-9]+$/\1$next/" "$file"
  echo "Build $next"
}

if [[ "${1:-}" == "--bump-only" ]]; then
  bump_build "${2:?usage: release.sh --bump-only <pubspec>}"
  exit 0
fi

# Refresh the bundled OpenSCAD first: a failure with no cached copy aborts
# before a build number is used.
scripts/fetch-deps.sh

bump_build pubspec.yaml

flutter build macos --release
BUILT="build/macos/Build/Products/Release/$APP_NAME.app"

# A stale seal (e.g. after a vendor update) must fail the release, not ship.
if ! codesign --verify --deep --strict "$BUILT"; then
  echo "Built app fails codesign verification; try: rm -rf build/macos" >&2
  exit 1
fi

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
