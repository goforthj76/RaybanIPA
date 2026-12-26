#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
command -v xcodebuild >/dev/null || { echo 'Requires macOS with Xcode and iPhoneOS SDK.' >&2; exit 1; }
xcodebuild -version
swift test
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
mkdir -p dist
for name in RayVision RayVision-LiveContainer; do
  flags='$(inherited)'
  identifier=com.goforthj76.RayVision
  if [[ $name = RayVision-LiveContainer ]]; then
    flags='$(inherited) LIVECONTAINER'
    identifier=com.goforthj76.RayVisionGuest
  fi
  xcodebuild -quiet -project RayVision.xcodeproj -scheme RayVision \
    -configuration Release -destination 'generic/platform=iOS' -sdk iphoneos \
    -derivedDataPath "$temp/build" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    PRODUCT_BUNDLE_IDENTIFIER="$identifier" SWIFT_ACTIVE_COMPILATION_CONDITIONS="$flags" build
  mkdir -p "$temp/$name/Payload"
  app="$temp/$name/Payload/RayVision.app"
  ditto "$temp/build/Build/Products/Release-iphoneos/RayVision.app" "$app"
  test -x "$app/RayVision"
  xcrun lipo "$app/RayVision" -verify_arch arm64
  plutil -lint "$app/Info.plist"
  test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")" = "$identifier"
  for lib in MWDATCore MWDATCamera; do
    test -f "$app/Frameworks/$lib.framework/$lib"
  done
  (cd "$temp/$name" && zip -qry "$temp/$name.ipa" Payload)
  unzip -tq "$temp/$name.ipa"
  mv "$temp/$name.ipa" "dist/$name.ipa"
  shasum -a 256 "dist/$name.ipa"
done
