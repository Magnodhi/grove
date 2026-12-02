#!/usr/bin/env bash
# Builds, signs and publishes a grove release on GitHub.
#
# Usage: scripts/release.sh <X.Y.Z> [--dry-run]
#
# Run on macOS from a clean `main` that matches origin/main, with
# MAGNODHI_SIGN_IDENTITY set to a code-signing identity in your Keychain. Runs
# the script, frontend and Go tests, writes the version into wails.json, builds
# the universal app, signs it with the hardened runtime, writes the zip and DMG,
# checks the DMG and prints its SHA-256. Then commits "chore: release vX.Y.Z",
# tags vX.Y.Z, pushes both and creates the GitHub Release with the DMG and zip;
# publishing it starts the workflow that adds the Linux builds and updates the
# Homebrew cask. --dry-run stops after the DMG check and commits, tags, pushes
# and publishes nothing.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
# shellcheck source=release-lib.sh
. scripts/release-lib.sh

WAILS_JSON="wails.json"

step() { printf '\n==> %s\n' "$1"; }
fail() { echo "error: $1" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; }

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
have wails3 || fail "wails3 is not installed (go install github.com/wailsapp/wails/v3/cmd/wails3@v3.1.0); it builds the DMG"
have gh || fail "gh is not installed"
gh auth status >/dev/null 2>&1 || fail "gh is not logged in (run: gh auth login)"
[ -n "${MAGNODHI_SIGN_IDENTITY:-}" ] || fail "set MAGNODHI_SIGN_IDENTITY to your code-signing identity (see README \"Signing identity\")"
security find-identity -v -p codesigning | grep -qF "\"$MAGNODHI_SIGN_IDENTITY\"" || fail "no valid code-signing identity named \"$MAGNODHI_SIGN_IDENTITY\""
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
DMG="$(dmg_name "$VERSION")"
package_macos "$VERSION" "$MAGNODHI_SIGN_IDENTITY" || fail "packaging failed"
problem="$(verify_dmg "$DMG" "$VERSION" "$MAGNODHI_SIGN_IDENTITY")" || fail "DMG check failed: $problem"
echo "verified $DMG: signed by $MAGNODHI_SIGN_IDENTITY (hardened runtime), universal, version $VERSION"
SHA256="$(sha256_of "$DMG")" || fail "could not checksum $DMG"
echo "sha256 $SHA256"

if [ "$DRY_RUN" = 1 ]; then
  echo
  echo "dry run: $DMG and $ZIP built and verified; nothing committed, tagged, pushed or published"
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

step "Publishing GitHub Release $TAG"
notes="$(mktemp)"
sed -e "s/{{VERSION}}/$VERSION/g" -e "s/{{SHA256}}/$SHA256/g" scripts/release-notes.md > "$notes"
publish=(gh release create "$TAG" "$DMG" "$ZIP" --verify-tag --title "grove $TAG" --notes-file "$notes" --generate-notes)
if ! "${publish[@]}"; then
  echo >&2
  echo "tag $TAG is pushed but the release failed. Retry with:" >&2
  printf ' %q' "${publish[@]}" >&2
  echo >&2
  exit 1
fi

echo
echo "released: $(gh release view "$TAG" --json url -q .url)"
echo "the release workflow now adds the Linux builds and updates Homebrew:"
echo "  gh run watch \$(gh run list --workflow release.yml --limit 1 --json databaseId -q '.[0].databaseId')"
