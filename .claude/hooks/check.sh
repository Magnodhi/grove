#!/usr/bin/env bash
# Stop hook: before Claude finishes a turn, make sure what it changed still
# builds. Fast checks only (go vet, tsc), scoped to what changed against HEAD,
# so it stays cheap with many sessions running. Exit 2 sends the errors back
# and Claude keeps working.
#
# Runs in the session's own worktree: $CLAUDE_PROJECT_DIR points at the main
# checkout even inside a linked worktree, so use the hook input's cwd.
input="$(cat)"
cwd="$(jq -r '.cwd // empty' <<<"$input")"
cd "${cwd:-.}" 2>/dev/null || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
cd "$root" || exit 0

changed="$( { git diff --name-only HEAD; git ls-files --others --exclude-standard; } 2>/dev/null)"
[ -n "$changed" ] || exit 0

fail=""
if grep -q '\.go$' <<<"$changed" && command -v go >/dev/null; then
  if [ ! -f frontend/dist/index.html ]; then
    fail+=$'frontend/dist is missing, so Go cannot build: run `scripts/bootstrap.sh` first.\n'
  else
    tags=""
    [ "$(uname)" = Linux ] && tags="-tags webkit2_41"
    # shellcheck disable=SC2086
    if ! out="$(go vet $tags ./... 2>&1)"; then
      fail+=$'go vet failed:\n'"$out"$'\n'
    fi
  fi
fi
if grep -q '^frontend/src/.*\.tsx\?$' <<<"$changed" && [ -x frontend/node_modules/.bin/tsc ]; then
  if ! out="$(cd frontend && node_modules/.bin/tsc --noEmit 2>&1)"; then
    fail+=$'tsc failed:\n'"$out"$'\n'
  fi
fi

if [ -n "$fail" ]; then
  printf '%s' "$fail" | head -60 >&2
  exit 2
fi
