#!/usr/bin/env bash
# Build the universal macOS app and zip it for GitHub Releases.
#   macos/build.sh                -> version from the Xcode project
#   VERSION=1.2.0 macos/build.sh  -> explicit version
# The app is ad-hoc signed (no Developer ID), so users must allow it once in
# System Settings > Privacy & Security.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/macos/dist"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

settings=(
    ARCHS="arm64 x86_64"
    ONLY_ACTIVE_ARCH=NO
    CODE_SIGN_STYLE=Manual
    CODE_SIGN_IDENTITY=-
    DEVELOPMENT_TEAM=
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
)
if [[ -n "${VERSION:-}" ]]; then
    settings+=(MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$VERSION")
fi

xcodebuild -quiet -project "$ROOT/nKeyboard.xcodeproj" -scheme nKeyboard \
    -configuration Release -destination "generic/platform=macOS" \
    -derivedDataPath "$WORK" "${settings[@]}" build

APP="$WORK/Build/Products/Release/nKeyboard.app"
codesign --verify --deep --strict "$APP"
archs="$(lipo -archs "$APP/Contents/MacOS/nKeyboard")"
[[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || { echo "not universal: $archs" >&2; exit 1; }

mkdir -p "$OUT"
rm -f "$OUT/nKeyboard-macos.zip"
# ditto keeps the bundle's symlinks, permissions and signature intact.
ditto -c -k --keepParent "$APP" "$OUT/nKeyboard-macos.zip"
ls -lh "$OUT"
