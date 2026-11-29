#!/usr/bin/env bash
# Packages an already-built build/bin/grove.app for release and checks it.
#
# Usage: scripts/package-macos.sh <X.Y.Z>
#
# Ad-hoc signs the app, writes grove-darwin-universal.zip (the Homebrew cask's
# download) and grove-X.Y.Z.dmg in the repo root, then mounts the DMG to check
# the app inside is signed, universal (x86_64 + arm64) and version X.Y.Z.
# Used by scripts/release.sh and by the release workflow, so both agree.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
# shellcheck source=release-lib.sh
. scripts/release-lib.sh

[ $# -eq 1 ] || { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
VERSION="$(normalize_version "$1")" || { echo "version must be X.Y.Z, got '$1'" >&2; exit 2; }
DMG="$(dmg_name "$VERSION")"

package_macos "$VERSION" || { echo "error: packaging failed" >&2; exit 1; }
problem="$(verify_dmg "$DMG" "$VERSION")" || { echo "error: DMG check failed: $problem" >&2; exit 1; }
echo "verified $DMG: signed, universal, version $VERSION"
echo "packaged $ZIP and $DMG"
