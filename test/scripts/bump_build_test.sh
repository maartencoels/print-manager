#!/usr/bin/env bash
# Verifies `release.sh --bump-only` increments only the build number.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

printf 'name: x\nversion: 1.0.0+41\nenvironment:\n  sdk: any\n' > "$TMP/pubspec.yaml"
printf 'name: x\nversion: 1.0.0+42\nenvironment:\n  sdk: any\n' > "$TMP/expected.yaml"

"$ROOT/scripts/release.sh" --bump-only "$TMP/pubspec.yaml"
diff "$TMP/expected.yaml" "$TMP/pubspec.yaml"
echo "PASS: bump_build"
