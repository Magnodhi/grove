#!/usr/bin/env bash
# Builds grove from this checkout and installs it, so you can use what you're
# hacking on every day.
#
# Usage: scripts/install.sh
#
# macOS: build/bin/grove.app -> $APPDIR (default /Applications), with `grove`
# linked into $BINDIR (default ~/.local/bin). Linux: build/bin/grove -> $BINDIR.
# The version is `git describe`. Needs the Wails v2 CLI
# (go install github.com/wailsapp/wails/v2/cmd/wails@v2.16.0); on Linux also
# WebKitGTK 4.1 (libgtk-3-dev libwebkit2gtk-4.1-dev).
set -euo pipefail

BINDIR="${BINDIR:-$HOME/.local/bin}"
APPDIR="${APPDIR:-/Applications}"

case "${1:-}" in
  "") ;;
  -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "unknown argument: $1" >&2; exit 2 ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

fail() { echo "error: $1" >&2; exit 1; }
WAILS="$(command -v wails || echo "$HOME/go/bin/wails")"
[ -x "$WAILS" ] || fail "wails is not installed (go install github.com/wailsapp/wails/v2/cmd/wails@v2.16.0)"

VERSION="$(git describe --tags --always --dirty 2>/dev/null || echo dev)"
LDFLAGS="-X main.version=$VERSION"

if [ "$(uname)" = "Darwin" ]; then
  # Go needs macOS 13+; Wails would otherwise link for 10.13 (Info.plist says 13.0).
  CGO_CFLAGS="-mmacosx-version-min=13.0" CGO_LDFLAGS="-mmacosx-version-min=13.0" \
    "$WAILS" build -ldflags "$LDFLAGS"
  mkdir -p "$APPDIR" "$BINDIR"
  rm -rf "$APPDIR/grove.app"
  cp -R build/bin/grove.app "$APPDIR/"
  ln -sf "$APPDIR/grove.app/Contents/MacOS/grove" "$BINDIR/grove"
else
  # Ubuntu 24.04+ and other current distros ship WebKitGTK 4.1.
  "$WAILS" build -tags webkit2_41 -ldflags "$LDFLAGS"
  install -D -m 755 build/bin/grove "$BINDIR/grove"
fi
echo "installed grove $VERSION -> $BINDIR/grove"
