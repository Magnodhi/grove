# Helpers for scripts/release.sh and scripts/package-macos.sh. Sourced, not
# run; the caller sets shell options. macOS bash 3.2 compatible.

# normalize_version <arg>: prints X.Y.Z, accepting one leading "v". Fails otherwise.
normalize_version() {
  local v="${1#v}"
  if printf '%s' "$v" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    printf '%s\n' "$v"
  else
    return 1
  fi
}

# version_gt <a> <b>: true when a > b, comparing each X.Y.Z part as a number.
# An empty b (no earlier release) is always lower.
version_gt() {
  [ -z "$2" ] && return 0
  local a1 a2 a3 b1 b2 b3
  IFS=. read -r a1 a2 a3 <<EOF
$1
EOF
  IFS=. read -r b1 b2 b3 <<EOF
$2
EOF
  [ "$a1" -ne "$b1" ] && { [ "$a1" -gt "$b1" ]; return; }
  [ "$a2" -ne "$b2" ] && { [ "$a2" -gt "$b2" ]; return; }
  [ "$a3" -gt "$b3" ]
}

# latest_tag_version: prints the highest vX.Y.Z tag without its "v", or nothing.
latest_tag_version() {
  git tag -l 'v*' | sed 's/^v//' | { grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' || true; } | sort -t. -k1,1n -k2,2n -k3,3n | tail -n1
}

# stamp_version <version> <wails.json>: sets info.productVersion, which Wails
# writes into the app's Info.plist (CFBundleVersion, CFBundleShortVersionString).
# Replaces an existing "productVersion" line, else adds one just above
# "productName" with the same indent. Edits text, not JSON, so the rest of the
# file keeps its layout.
stamp_version() {
  local v="$1" file="$2" tmp
  grep -q '"productName"' "$file" 2>/dev/null || return 1
  tmp="$(mktemp)"
  awk -v v="$v" '
    /"productVersion"[[:space:]]*:/ { sub(/"productVersion"[[:space:]]*:[[:space:]]*"[^"]*"/, "\"productVersion\": \"" v "\""); seen = 1 }
    /"productName"[[:space:]]*:/ && !seen && !added {
      match($0, /^[[:space:]]*/)
      print substr($0, 1, RLENGTH) "\"productVersion\": \"" v "\","
      added = 1
    }
    { print }
  ' "$file" > "$tmp" || { rm -f "$tmp"; return 1; }
  cat "$tmp" > "$file"
  rm -f "$tmp"
  [ "$(plutil -extract info.productVersion raw "$file" 2>/dev/null)" = "$v" ]
}

APP="build/bin/grove.app"
ZIP="grove-darwin-universal.zip"

# dmg_name <version>: the DMG file name for a release.
dmg_name() { printf 'grove-%s.dmg\n' "$1"; }

# package_macos <version>: ad-hoc signs build/bin/grove.app, then writes
# grove-darwin-universal.zip (for the Homebrew cask) and grove-<version>.dmg
# (the app beside an Applications link) in the current directory.
package_macos() {
  local v="$1" stage dmg
  dmg="$(dmg_name "$v")"
  [ -d "$APP" ] || { echo "no $APP; build it first" >&2; return 1; }
  codesign --force --deep --sign - "$APP" || return 1
  rm -f "$ZIP" "$dmg"
  ditto -c -k --keepParent "$APP" "$ZIP" || return 1
  stage="$(mktemp -d)"
  ditto "$APP" "$stage/grove.app" || { rm -rf "$stage"; return 1; }
  ln -s /Applications "$stage/Applications"
  hdiutil create -quiet -volname "grove $v" -srcfolder "$stage" -ov -format UDZO "$dmg"
  local rc=$?
  rm -rf "$stage"
  return $rc
}

# verify_dmg <dmg> <version>: the DMG is sound and holds a signed universal
# grove.app with that version. Prints the problem and fails otherwise.
verify_dmg() {
  local dmg="$1" want="$2" mnt app got archs problem=""
  hdiutil verify -quiet "$dmg" || { echo "hdiutil verify failed"; return 1; }
  mnt="$(mktemp -d)"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mnt" "$dmg" || { rmdir "$mnt"; echo "could not mount"; return 1; }
  app="$mnt/grove.app"
  if [ ! -d "$app" ]; then
    problem="no grove.app inside"
  elif [ ! -L "$mnt/Applications" ]; then
    problem="no Applications link inside"
  elif ! codesign --verify --deep --strict "$app" 2>/dev/null; then
    problem="app inside is not validly signed"
  else
    got="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
    archs="$(lipo -archs "$app/Contents/MacOS/grove")"
    [ "$got" = "$want" ] || problem="app inside is version $got, want $want"
    [ -n "$problem" ] || [ "$archs" = "x86_64 arm64" ] || problem="app inside is $archs, want x86_64 arm64"
  fi
  hdiutil detach -quiet "$mnt" || true
  rmdir "$mnt" 2>/dev/null || true
  [ -z "$problem" ] || { echo "$problem"; return 1; }
}
