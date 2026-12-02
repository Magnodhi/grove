#!/usr/bin/env bash
# Builds grove from this checkout and installs it, so you can use what you're
# hacking on every day.
#
# Usage: scripts/install.sh [--dest <dir>] [--bindir <dir>] [--no-open]
#
# Checks prerequisites and installs what it can: Go and Node with Homebrew on
# macOS, and the pinned Wails v2 CLI. Builds with version `git describe`.
# macOS: grove.app -> --dest (default $APPDIR or /Applications), `grove` linked
# into --bindir (default $BINDIR or ~/.local/bin), then opens grove.
# Linux: `grove` -> --bindir. Needs WebKitGTK 4.1 (libgtk-3-dev libwebkit2gtk-4.1-dev).
set -euo pipefail

WAILS_VERSION="v2.16.0"
GO_MIN="1.25"
BINDIR="${BINDIR:-$HOME/.local/bin}"
APPDIR="${APPDIR:-/Applications}"
OPEN_AFTER=1
RESTART_NEEDED=0

while [ $# -gt 0 ]; do
  case "$1" in
    --dest) APPDIR="${2:?--dest needs a directory}"; shift 2 ;;
    --bindir) BINDIR="${2:?--bindir needs a directory}"; shift 2 ;;
    --no-open) OPEN_AFTER=0; shift ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

step() { printf '\n==> %s\n' "$1"; }
fail() { echo "error: $1" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# version_ge A B: true when version A >= version B (major.minor[.patch]).
version_ge() {
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

OS="$(uname -s)"

# need <command> <package>: installs a missing tool with Homebrew on macOS,
# otherwise fails with a hint.
need() {
  have "$1" && return 0
  if [ "$OS" = "Darwin" ] && have brew; then
    echo "installing $2 with Homebrew"
    brew install "$2"
  else
    fail "$1 is missing. Install $2 (e.g. with your package manager) and re-run."
  fi
}

step "Checking platform"
case "$OS" in
  Darwin) echo "macOS $(sw_vers -productVersion) on $(uname -m)" ;;
  Linux) echo "Linux on $(uname -m)" ;;
  *) fail "grove builds on macOS and Linux only (found $OS)." ;;
esac

if [ "$OS" = "Darwin" ]; then
  step "Checking Xcode command line tools"
  if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install || true
    fail "Xcode command line tools are installing. Finish the installer dialog, then re-run this script."
  fi
  echo "found at $(xcode-select -p)"
else
  step "Checking WebKitGTK 4.1"
  if ! have pkg-config || ! pkg-config --exists gtk+-3.0 webkit2gtk-4.1; then
    fail "GTK 3 / WebKitGTK 4.1 headers missing. Run: sudo apt install pkg-config libgtk-3-dev libwebkit2gtk-4.1-dev (or your distro's equivalents)"
  fi
  echo "webkit2gtk-4.1 $(pkg-config --modversion webkit2gtk-4.1)"
fi

step "Checking Go (>= $GO_MIN)"
need go go
go_version="$(go env GOVERSION | sed 's/^go//')"
version_ge "$go_version" "$GO_MIN" || fail "Go $GO_MIN or later required (found $go_version)."
echo "go $go_version"

step "Checking Node and npm"
need npm node
echo "node $(node --version), npm $(npm --version)"

step "Checking Wails CLI ($WAILS_VERSION)"
GOBIN_DIR="$(go env GOBIN)"
[ -n "$GOBIN_DIR" ] || GOBIN_DIR="$(go env GOPATH)/bin"
export PATH="$GOBIN_DIR:$PATH"
if ! have wails; then
  echo "installing wails $WAILS_VERSION"
  go install "github.com/wailsapp/wails/v2/cmd/wails@$WAILS_VERSION"
fi
echo "wails at $(command -v wails)"

VERSION="$(git describe --tags --always --dirty 2>/dev/null || echo dev)"
LDFLAGS="-X main.version=$VERSION"

step "Building grove $VERSION"
if [ "$OS" = "Darwin" ]; then
  # Go needs macOS 13+; Wails would otherwise link for 10.13 (Info.plist says 13.0).
  CGO_CFLAGS="-mmacosx-version-min=13.0" CGO_LDFLAGS="-mmacosx-version-min=13.0" \
    wails build -ldflags "$LDFLAGS"
else
  # Ubuntu 24.04+ and other current distros ship WebKitGTK 4.1.
  wails build -tags webkit2_41 -ldflags "$LDFLAGS"
fi

if [ "$OS" = "Darwin" ]; then
  BUILT="$REPO_ROOT/build/bin/grove.app"
  [ -d "$BUILT" ] || fail "build finished but $BUILT is missing."
  TARGET="$APPDIR/grove.app"

  step "Installing to $APPDIR"
  # Only quit a grove running from the copy being replaced. It asks before
  # quitting while panes are open, so give the user time to answer rather
  # than killing their sessions. -a: macOS pgrep otherwise skips our own
  # ancestors, which hides the grove whose pane is running this script.
  running() { pgrep -aqf "^$TARGET/Contents/MacOS/grove"; }

  # inside_grove: true when this script runs in a pane of that grove.
  # Quitting it would kill this script mid-install, so install over it
  # instead (the running process keeps its open files) and ask for a restart.
  inside_grove() {
    local p=$$ cmd
    while [ "${p:-1}" -gt 1 ]; do
      cmd="$(ps -o command= -p "$p" 2>/dev/null)" || return 1
      case "$cmd" in "$TARGET/Contents/MacOS/grove"*) return 0 ;; esac
      p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
    done
    return 1
  }

  if inside_grove; then
    echo "running inside grove from $TARGET; installing over it (restart grove afterwards)"
    RESTART_NEEDED=1
    OPEN_AFTER=0
  elif running; then
    echo "asking running grove to quit (confirm in its window if asked)"
    osascript -e "quit app \"$TARGET\"" >/dev/null 2>&1 || true
    for _ in $(seq 1 60); do running || break; sleep 0.5; done
    running && fail "grove is still running from $TARGET. Quit it and re-run."
  fi

  SUDO=""
  mkdir -p "$APPDIR" 2>/dev/null || true
  [ -w "$APPDIR" ] || SUDO="sudo"
  if [ -e "$TARGET" ]; then
    echo "replacing existing $TARGET"
    $SUDO rm -rf "$TARGET"
  fi
  $SUDO ditto "$BUILT" "$TARGET"
  # Locally built, so no quarantine flag is expected; clear it anyway so
  # Gatekeeper doesn't block the ad-hoc signed app.
  $SUDO xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
  codesign --verify --deep --strict "$TARGET" || fail "codesign verify failed on installed copy."
  echo "installed $TARGET"

  mkdir -p "$BINDIR"
  ln -sf "$TARGET/Contents/MacOS/grove" "$BINDIR/grove"
else
  step "Installing to $BINDIR"
  install -D -m 755 build/bin/grove "$BINDIR/grove"
fi
echo "installed grove $VERSION -> $BINDIR/grove"

case ":$PATH:" in
  *":$BINDIR:"*) ;;
  *) echo "note: $BINDIR is not on your PATH; add it to use the \`grove\` command." ;;
esac

if [ "$OS" = "Darwin" ] && [ "$RESTART_NEEDED" -eq 1 ]; then
  echo
  echo "grove is still running the old version. Quit it (Cmd-Q) and reopen it to use $VERSION."
fi

if [ "$OS" = "Darwin" ] && [ "$OPEN_AFTER" -eq 1 ]; then
  open "$TARGET"
fi
