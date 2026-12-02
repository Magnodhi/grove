#!/usr/bin/env bash
# Unit tests for scripts/release-lib.sh. Run: bash scripts/release-lib_test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck source=release-lib.sh
. "$HERE/release-lib.sh"

failures=0
pass() { printf 'PASS %s\n' "$1"; }
failed() { printf 'FAIL %s\n' "$1"; failures=$((failures + 1)); }

assert_eq() { # name want got
  if [ "$2" = "$3" ]; then pass "$1"; else failed "$1: want '$2', got '$3'"; fi
}
assert_ok() { # name cmd...
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$name"; else failed "$name: expected success"; fi
}
assert_fails() { # name cmd...
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then failed "$name: expected failure"; else pass "$name"; fi
}

# normalize_version
assert_eq "normalize plain" "0.2.0" "$(normalize_version 0.2.0)"
assert_eq "normalize strips v" "1.10.3" "$(normalize_version v1.10.3)"
assert_fails "normalize rejects two parts" normalize_version 0.2
assert_fails "normalize rejects letters" normalize_version 1.2.x
assert_fails "normalize rejects empty" normalize_version ""

# version_gt
assert_ok "gt minor" version_gt 0.2.0 0.1.0
assert_ok "gt numeric not lexical" version_gt 0.10.0 0.9.9
assert_fails "gt equal is false" version_gt 0.1.0 0.1.0
assert_fails "gt lower is false" version_gt 0.1.0 0.2.0
assert_ok "gt against no prior tag" version_gt 0.1.0 ""

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# latest_tag_version
repo="$tmp/repo"
git init -q "$repo"
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
assert_eq "latest tag with no tags" "" "$(cd "$repo" && latest_tag_version)"
assert_ok "latest tag with no tags succeeds" bash -c "cd '$repo' && set -o pipefail && . '$HERE/release-lib.sh' && latest_tag_version"
git -C "$repo" tag v0.9.0
git -C "$repo" tag v0.10.0
git -C "$repo" tag notes
assert_eq "latest tag numeric" "0.10.0" "$(cd "$repo" && latest_tag_version)"

# stamp_version on wails.json as checked in (whether or not it has a version yet)
w="$tmp/wails.json"
cp "$ROOT/wails.json" "$w"
assert_ok "stamp sets version" stamp_version 1.2.3 "$w"
assert_eq "stamped version" "1.2.3" "$(plutil -extract info.productVersion raw "$w")"
assert_ok "stamped file is valid JSON" python3 -I -c 'import json, sys; json.load(open(sys.argv[1]))' "$w"
assert_eq "stamp keeps product name" "grove" "$(plutil -extract info.productName raw "$w")"
assert_ok "re-stamp" stamp_version 1.2.4 "$w"
assert_eq "re-stamped version" "1.2.4" "$(plutil -extract info.productVersion raw "$w")"
assert_eq "one productVersion line" "1" "$(grep -c '"productVersion"' "$w")"
norm() { grep -v '"productVersion"' "$1"; }
assert_eq "stamp touches only the version line" "" "$(diff <(norm "$ROOT/wails.json") <(norm "$w"))"
assert_fails "stamp rejects a file without info.productName" stamp_version 1.0.0 /dev/null

# sha256_of
f="$tmp/hello.txt"; printf 'hello\n' > "$f"
assert_eq "sha256 of hello" "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03" "$(sha256_of "$f")"
assert_fails "sha256 of missing file" sha256_of "$tmp/missing"

if [ "$failures" -gt 0 ]; then
  printf '%d failed\n' "$failures"
  exit 1
fi
echo "all passed"
