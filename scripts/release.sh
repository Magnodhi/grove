#!/usr/bin/env bash
# Checks, versions and tags a grove release; the release workflow publishes it.
#
# Usage: scripts/release.sh <X.Y.Z> [--dry-run]
#
# Run from a clean `main` that matches origin/main. Runs the script, frontend
# and Go tests, writes the version into wails.json, builds the universal macOS
# app and packages and checks it exactly as the release workflow will. Then
# commits "chore: release vX.Y.Z", tags vX.Y.Z and pushes both together; the
# tag starts the workflow that publishes the DMG, zip, Linux builds and the
# Homebrew cask. --dry-run stops after the DMG check and commits, tags and
# pushes nothing.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
# shellcheck source=release-lib.sh
. scripts/release-lib.sh

WAILS_JSON="wails.json"

step() { printf '\n==> %s\n' "$1"; }
fail() { echo "error: $1" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; }

VERSION=""
DRY_RUN=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    *)
      [ -z "$VERSION" ] || { echo "only one version allowed" >&2; exit 2; }
      VERSION="$(normalize_version "$1")" || { echo "version must be X.Y.Z, got '$1'" >&2; usage >&2; exit 2; }
      shift ;;
  esac
done
[ -n "$VERSION" ] || { usage >&2; exit 2; }
TAG="v$VERSION"

step "Checking release $TAG"
[ "$(uname)" = "Darwin" ] || fail "releases are cut on macOS"
have wails || fail "wails is not installed (go install github.com/wailsapp/wails/v2/cmd/wails@v2.16.0)"
have npm || fail "npm is not installed"
have go || fail "go is not installed"
[ -z "$(git status --porcelain)" ] || fail "working tree is not clean"
branch="$(git rev-parse --abbrev-ref HEAD)"
[ "$branch" = "main" ] || fail "not on main (on $branch)"
git fetch -q origin main --tags
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || fail "main is not in sync with origin/main"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || [ -n "$(git ls-remote --tags origin "refs/tags/$TAG")" ]; then
  fail "tag $TAG already exists"
fi
latest="$(latest_tag_version)"
version_gt "$VERSION" "$latest" || fail "$VERSION is not greater than latest release $latest"
echo "releasing $VERSION (latest release: ${latest:-none})"

step "Running tests"
bash scripts/release-lib_test.sh >/dev/null || fail "tests failed (scripts/release-lib_test.sh)"
# The Go binary embeds frontend/dist, so the frontend is built before Go tests.
(cd frontend && npm ci --no-audit --no-fund >/dev/null && npm run build >/dev/null && npm test >/dev/null) || fail "tests failed (frontend)"
go vet ./... || fail "go vet failed"
go test ./... || fail "tests failed (go test)"

# From here the version is stamped into wails.json. On any exit before the
# push: put wails.json back from HEAD (staged or not) until the release commit
# owns it, and after that say how to drop the local commit and tag.
MADE_COMMIT=0
TAGGED=0
PUSHED=0
cleanup() {
  [ "$PUSHED" = 1 ] && return
  if [ "$MADE_COMMIT" != 1 ]; then
    git reset -q HEAD -- "$WAILS_JSON" 2>/dev/null || true
    git checkout -q HEAD -- "$WAILS_JSON" 2>/dev/null || true
  fi
  if [ "$MADE_COMMIT" = 1 ] || [ "$TAGGED" = 1 ]; then
    echo >&2
    echo "nothing was published. To undo locally:" >&2
    if [ "$TAGGED" = 1 ]; then echo "  git tag -d $TAG" >&2; fi
    if [ "$MADE_COMMIT" = 1 ]; then echo "  git reset --hard HEAD~1" >&2; fi
  fi
}
trap cleanup EXIT

step "Building grove $VERSION"
stamp_version "$VERSION" "$WAILS_JSON" || fail "could not write version $VERSION into $WAILS_JSON"
# Go needs macOS 13+; Wails would otherwise link for 10.13 (Info.plist says 13.0).
CGO_CFLAGS="-mmacosx-version-min=13.0" CGO_LDFLAGS="-mmacosx-version-min=13.0" \
  wails build -platform darwin/universal -clean -ldflags "-s -w -X main.version=$VERSION"

step "Packaging and checking"
scripts/package-macos.sh "$VERSION" || fail "packaging failed"

if [ "$DRY_RUN" = 1 ]; then
  echo
  echo "dry run: $(dmg_name "$VERSION") built and verified; nothing committed, tagged or pushed"
  exit 0
fi

step "Committing and tagging $TAG"
git add "$WAILS_JSON"
if ! git diff --cached --quiet; then
  git commit -q -m "chore: release $TAG" || fail "could not commit the release"
  MADE_COMMIT=1
fi
git tag -a "$TAG" -m "grove $VERSION" || fail "could not tag $TAG"
TAGGED=1

step "Pushing main and $TAG"
git push --atomic origin main "$TAG" || fail "push failed"
PUSHED=1

echo
echo "pushed $TAG; the release workflow now builds and publishes it."
if have gh; then
  echo "watch it with: gh run watch \$(gh run list --workflow release.yml --limit 1 --json databaseId -q '.[0].databaseId')"
fi
