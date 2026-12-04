#!/usr/bin/env bash
# Fetch the latest OpenSCAD snapshot into vendor/openscad/ (gitignored).
# The Xcode "Embed OpenSCAD" phase copies it into the app bundle.
# On any failure a cached copy is kept (exit 0); with no cache, exit 1.
set -euo pipefail

cd "$(dirname "$0")/.."

URL="${OPENSCAD_SNAPSHOTS_URL:-https://files.openscad.org/snapshots/}"
URL="${URL%/}/"
DIR="vendor/openscad"
APP="$DIR/OpenSCAD.app"
BIN="$APP/Contents/MacOS/OpenSCAD"

cached=""
if [[ -x "$BIN" && -f "$DIR/VERSION" ]]; then
  cached="$(cat "$DIR/VERSION")"
fi

TMP=""
MNT=""
REASON=""
cleanup() {
  if [[ -n "$MNT" ]]; then hdiutil detach -quiet -force "$MNT" 2>/dev/null || true; fi
  if [[ -n "$TMP" ]]; then rm -rf "$TMP"; fi
}
trap cleanup EXIT

# Prints the latest snapshot version; on failure sets REASON (runs in the main shell so cleanup sees TMP/MNT).
latest_version() {
  local listing v
  listing="$(curl -fsL --max-time 30 "$URL" 2>/dev/null)" || { echo "cannot fetch $URL" >&2; return 1; }
  v="$(printf '%s' "$listing" | grep -oE 'OpenSCAD-[0-9]{4}\.[0-9]{2}\.[0-9]{2}\.dmg' \
    | sed -E 's/OpenSCAD-(.*)\.dmg/\1/' | sort -u | tail -n 1)" || true
  [[ -n "$v" ]] || { echo "no snapshot found in listing" >&2; return 1; }
  echo "$v"
}

# Download, verify and install version $1; on failure sets REASON (runs in the main shell so cleanup sees TMP/MNT).
install_snapshot() {
  local v="$1" dmg="OpenSCAD-$1.dmg" expected actual
  TMP="$(mktemp -d)"
  echo "Downloading $dmg..." >&2
  curl -fL --progress-bar --max-time 900 -o "$TMP/$dmg" "$URL$dmg" || { REASON="download failed"; return 1; }
  curl -fsSL --max-time 30 -o "$TMP/$dmg.sha256" "$URL$dmg.sha256" || { REASON="checksum download failed"; return 1; }
  expected="$(awk '{print $1}' "$TMP/$dmg.sha256")"
  actual="$(shasum -a 256 "$TMP/$dmg" | awk '{print $1}')"
  [[ -n "$expected" && "$expected" == "$actual" ]] || { REASON="checksum mismatch"; return 1; }

  MNT="$TMP/mnt"
  mkdir "$MNT"
  hdiutil attach -nobrowse -readonly -quiet -mountpoint "$MNT" "$TMP/$dmg" \
    || { MNT=""; REASON="cannot mount dmg"; return 1; }
  mkdir -p "$DIR"
  rm -rf "$APP.new"
  ditto "$MNT/OpenSCAD.app" "$APP.new" || { REASON="cannot copy OpenSCAD.app"; return 1; }
  hdiutil detach -quiet "$MNT" || { REASON="cannot unmount dmg"; return 1; }
  MNT=""
  # The snapshot ships no GPL text; the app redistributes it, so add it.
  if [[ -z "$(find "$APP.new" -maxdepth 3 -name 'COPYING' -print -quit)" ]]; then
    curl -fsL --max-time 30 -o "$APP.new/Contents/Resources/COPYING" \
      https://raw.githubusercontent.com/openscad/openscad/master/COPYING \
      || { REASON="cannot download COPYING"; return 1; }
    # Adding a file breaks the bundle's seal; re-sign ad hoc or it is killed.
    codesign --force --deep -s - "$APP.new" 2>/dev/null \
      || { REASON="cannot re-sign OpenSCAD.app"; return 1; }
  fi
  rm -rf "$APP"
  mv "$APP.new" "$APP"
  echo "$v" > "$DIR/VERSION"
}

# Keep the cached copy (exit 0) or fail when there is none.
fail() {
  if [[ -n "$cached" ]]; then
    echo "warning: keeping OpenSCAD $cached: $1"
  else
    echo "error: $1" >&2
    exit 1
  fi
}

if latest="$(latest_version 2>&1)"; then
  if [[ "$latest" == "$cached" ]]; then
    echo "OpenSCAD $cached (up to date)"
  elif ! install_snapshot "$latest"; then
    rm -rf "$APP.new"
    fail "$REASON"
  else
    cached="$latest"
  fi
else
  fail "$latest"
fi

[[ -x "$BIN" ]] || { echo "error: $BIN missing" >&2; exit 1; }
"$BIN" --version 2>&1
