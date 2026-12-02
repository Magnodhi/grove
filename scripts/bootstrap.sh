#!/usr/bin/env bash
# Get a fresh clone or worktree ready to build and test: frontend dependencies
# and frontend/dist (the Go binary embeds it, so Go builds and tests need it),
# and a check for the tools the README lists. Safe to re-run.
# grove runs this for each new worktree (`setup` in .grove.toml).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

missing=""
for t in go node npm; do command -v "$t" >/dev/null || missing+=" $t"; done
command -v wails >/dev/null || missing+=" wails (go install github.com/wailsapp/wails/v2/cmd/wails@v2.16.0)"
[ -z "$missing" ] || echo "bootstrap: missing:$missing" >&2

# Git hooks run scripts/check.sh (fast before a commit, full before a push).
# core.hooksPath is repo config, so this covers every worktree.
git config core.hooksPath .githooks
echo "bootstrap: git hooks enabled (.githooks)"

cd frontend
if [ ! -d node_modules ] || [ package-lock.json -nt node_modules/.package-lock.json ]; then
  echo "bootstrap: npm ci in frontend/"
  npm ci --no-audit --no-fund
fi
npm run build
echo "bootstrap: ready (scripts/check.sh runs every check)"
