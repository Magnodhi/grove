#!/usr/bin/env bash
# Start or stop a throwaway grove window for the see-it skill.
#
#   app.sh start [repo-dir]   build the frontend and a dev binary, then run it with
#                             its own state dir and the browser dev server on :34115
#   app.sh stop               stop it and delete its state
#
# It runs beside your real grove window: GROVE_STATE_DIR gives it its own
# sockets, saved repos and tabs, so it neither hands off to nor clobbers yours.
# The state dir sits in /tmp because unix socket paths are capped at ~104 bytes.
set -euo pipefail

root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
run=/tmp/grove-see-it
url=http://localhost:34115

stop() {
  # The window ignores SIGTERM (it runs its own quit path), so follow up with KILL.
  if [ -f "$run/pid" ]; then
    pid="$(cat "$run/pid")"
    kill "$pid" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
    kill -9 "$pid" 2>/dev/null || true
  fi
  # Anything else still holding the dev server port is a stale see-it window.
  pkill -9 -f "$run/grove gui" 2>/dev/null || true
  rm -rf "$run"
}

case "${1:-}" in
start)
  repo="${2:-$root}"
  stop
  mkdir -p "$run/state"
  (cd "$root/frontend" && { [ -d node_modules ] || npm install --no-audit --no-fund >/dev/null; } && npm run build >/dev/null)
  if [ "$(uname)" = Darwin ]; then
    export CGO_CFLAGS=-mmacosx-version-min=13.0
    export CGO_LDFLAGS="-mmacosx-version-min=13.0 -framework UniformTypeIdentifiers"
    tags=dev
  else
    tags=dev,webkit2_41
  fi
  (cd "$root" && go build -tags "$tags" -o "$run/grove" .)
  [ -d "$(dirname "$0")/node_modules" ] || (cd "$(dirname "$0")" && npm install --no-audit --no-fund >/dev/null)
  cd "$repo"
  GROVE_STATE_DIR="$run/state" devserver=localhost:34115 assetdir="$root/frontend/dist" \
    nohup "$run/grove" gui </dev/null >"$run/log" 2>&1 &
  echo $! >"$run/pid"
  disown
  for _ in $(seq 1 50); do
    if curl -sf -o /dev/null "$url"; then
      echo "grove is up at $url (log: $run/log)"
      exit 0
    fi
    sleep 0.2
  done
  echo "grove did not come up; last of $run/log:" >&2
  tail -20 "$run/log" >&2
  exit 1
  ;;
stop)
  stop
  echo "stopped"
  ;;
*)
  echo "usage: app.sh start [repo-dir] | stop" >&2
  exit 2
  ;;
esac
