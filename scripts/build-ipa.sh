#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

build_number="${GITHUB_RUN_NUMBER:-1}"
dest="$PWD/build"
stage="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/forma.XXXXXX")"
app="$stage/Payload/FormaDepth.app"
mkdir -p "$stage/Payload" "$dest"
xcodebuild -version
xcodebuild -project FormaDepth.xcodeproj -target FormaDepth \
  -configuration Release -sdk iphoneos \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CURRENT_PROJECT_VERSION="$build_number" \
  SYMROOT="$stage/products" OBJROOT="$stage/objects" \
  CONFIGURATION_BUILD_DIR="$stage/products/Release-iphoneos" \
  build

ditto "$stage/products/Release-iphoneos/FormaDepth.app" "$app"
plutil -lint "$app/Info.plist"
test -x "$app/FormaDepth"
xcrun lipo "$app/FormaDepth" -verify_arch arm64
if codesign --display "$app" >/dev/null 2>&1; then
  echo "Expected an unsigned iPhone app." >&2
  exit 1
fi
(
  cd "$stage"
  /usr/bin/zip -qry FormaDepth.ipa Payload
)
python3 scripts/check-ipa.py "$stage/FormaDepth.ipa" "$build_number"
cp "$stage/FormaDepth.ipa" "$dest/FormaDepth.ipa"
(cd "$dest" && shasum -a 256 FormaDepth.ipa > FormaDepth.ipa.sha256)
