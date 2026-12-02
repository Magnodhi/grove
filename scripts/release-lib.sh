# Helpers for scripts/release.sh. Sourced, not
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

# sha256_of <file>: prints the lowercase hex SHA-256 digest of the file, nothing else.
sha256_of() {
  [ -f "$1" ] || return 1
  shasum -a 256 "$1" | awk '{print $1}'
}

APP="build/bin/grove.app"
ZIP="grove-darwin-universal.zip"

# dmg_name <version>: the DMG file name for a release.
dmg_name() { printf 'grove-%s.dmg\n' "$1"; }

# package_macos <version> <identity>: signs build/bin/grove.app with the
# hardened runtime as <identity>, then writes grove-darwin-universal.zip (for
# the Homebrew cask) and grove-<version>.dmg in the current directory. The DMG
# comes from `wails3 tool package`, as freeboard's does: the app beside an
# Applications link in a sized Finder window, with grove's icon on the volume.
package_macos() {
  local v="$1" identity="$2" dmg
  dmg="$(dmg_name "$v")"
  [ -d "$APP" ] || { echo "no $APP; build it first" >&2; return 1; }
  codesign --force --deep --options runtime --sign "$identity" "$APP" || return 1
  rm -f "$ZIP" "$dmg" build/bin/grove.dmg
  ditto -c -k --keepParent "$APP" "$ZIP" || return 1
  wails3 tool package --format dmg --name grove --out build/bin \
    --volume-icon "$APP/Contents/Resources/iconfile.icns" || return 1
  mv build/bin/grove.dmg "$dmg"
}

# verify_dmg <dmg> <version> <identity>: the DMG is sound and holds a universal
# grove.app with that version, signed by <identity> with the hardened runtime.
# Prints the problem and fails otherwise.
verify_dmg() {
  local dmg="$1" want="$2" identity="$3" mnt app got archs info problem=""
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
  elif ! info="$(codesign -dv --verbose=2 "$app" 2>&1)" \
    || ! printf '%s\n' "$info" | grep -Eq 'flags=.*runtime' \
    || ! printf '%s\n' "$info" | grep -qxF "Authority=$identity"; then
    problem="app inside is not signed with the hardened runtime by $identity"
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
