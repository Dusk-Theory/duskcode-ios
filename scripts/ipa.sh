#!/bin/bash
# Unsigned device build for subsequent signing. Run after bootstrapping the three native dependencies.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/dusk-ipa.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
output="$PWD/build"
mkdir -p "$output" "$work/Payload"
xcodegen generate
xcodebuild -project DuskCode.xcodeproj -scheme DuskCode -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "${DUSK_DERIVED_DATA:-$work/DerivedData}" \
  CONFIGURATION_BUILD_DIR="$work/products" CODE_SIGNING_ALLOWED=NO build
app="$work/products/DuskCode.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist")
number=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Info.plist")
name="DuskCode-$version-$number-unsigned.ipa"
lipo -verify_arch arm64 "$app/DuskCode"
test -f "$app/bin/pkg"
test -d "$app/Frameworks"
test -d "$app/python"
ditto --norsrc "$app" "$work/Payload/DuskCode.app"
(
  cd "$work"
  /usr/bin/zip -qry "$name" Payload
  unzip -tq "$name"
  unzip -p "$name" Payload/DuskCode.app/DuskCode | cmp - "$app/DuskCode"
  shasum -a 256 "$name" > "$name.sha256"
  mv "$name" "$name.sha256" "$output/"
)
echo "$output/$name"
