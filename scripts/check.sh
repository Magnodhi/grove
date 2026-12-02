#!/usr/bin/env bash
# The project's checks, in one place: git hooks, scripts/release.sh and CI all
# run this. `fast` is the pre-commit set; `full` (the default) is everything.
#
# Tools run through `go run module@version`, so nothing needs installing; the
# first run downloads them into the Go module cache.
#
# ponytail: `fast` checks the working tree, not the staged snapshot (only
# gitleaks reads the index), so unstaged edits can hide or cause a failure.
# Stash first if that matters.
set -euo pipefail

GOLANGCI=github.com/golangci/golangci-lint/v2/cmd/golangci-lint@v2.15.0
GOVULN=golang.org/x/vuln/cmd/govulncheck@v1.10.0
GITLEAKS=github.com/zricethezav/gitleaks/v8@v8.30.1

mode="${1:-full}"
case "$mode" in fast|full) ;; *) echo "usage: scripts/check.sh [fast|full]" >&2; exit 2 ;; esac

cd "$(cd "$(dirname "$0")/.." && pwd)"
step() { echo "check: $*"; }

tags=""
if [ "$(uname)" = Linux ]; then
  tags=webkit2_41
else
  # Go needs macOS 13+; without this cgo links for an older target and warns.
  export CGO_CFLAGS="${CGO_CFLAGS:--mmacosx-version-min=13.0}"
  export CGO_LDFLAGS="${CGO_LDFLAGS:--mmacosx-version-min=13.0}"
fi

if [ ! -d frontend/node_modules ]; then
  echo "check: frontend/node_modules is missing: run scripts/bootstrap.sh first" >&2
  exit 1
fi

step gofmt
unformatted="$(gofmt -l $(git ls-files '*.go'))"
if [ -n "$unformatted" ]; then
  echo "check: gofmt needed on:" >&2
  echo "$unformatted" >&2
  exit 1
fi

if [ "$mode" = fast ]; then
  # The Go binary embeds frontend/dist; full rebuilds it below.
  if [ ! -f frontend/dist/index.html ]; then
    echo "check: frontend/dist is missing: run scripts/bootstrap.sh first" >&2
    exit 1
  fi
  step go vet
  go vet -tags "$tags" ./...
  step gitleaks staged
  go run "$GITLEAKS" git --staged --redact --no-banner
  step tsc
  (cd frontend && npx tsc --noEmit)
  echo "check: fast passed"
  exit 0
fi

step gitleaks history
go run "$GITLEAKS" git --redact --no-banner

step frontend build and tests
(cd frontend && npm run build && npm test)

step npm audit
(cd frontend && npm audit --omit=dev --audit-level=high)

if [ "$(uname)" = Darwin ]; then
  # Uses plutil, so macOS only.
  step release-lib tests
  bash scripts/release-lib_test.sh >/dev/null
fi

step go vet
go vet -tags "$tags" ./...

step golangci-lint
go run "$GOLANGCI" run --build-tags "$tags"

step go test
# A hung test dumps its goroutines after 5m instead of holding the run.
go test -race -timeout 5m -tags "$tags" ./...

step govulncheck
go run "$GOVULN" -tags "$tags" ./...

step go build
go build -tags "desktop,production${tags:+,$tags}" -o /dev/null .

echo "check: full passed"
