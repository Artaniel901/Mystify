#!/usr/bin/env bash
set -euo pipefail

# One-command macOS/WSM/CI build producing an unsigned .ipa ready for
# Sideloadly, SideStore, AltStore, or vphone-windows testing.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
IOS_DIR="$REPO_ROOT/ios/MystifyiOS"
DERIVED_DIR="$REPO_ROOT/target/ios-derived"
DIST_DIR="$REPO_ROOT/dist"
STAGE_DIR="$REPO_ROOT/target/ipa-stage"

echo "==> [1/3] Compiling Rust engine (aarch64-apple-ios release)"
PROFILE=release bash "$SCRIPT_DIR/build-ios-rust.sh" device

echo "==> [2/3] Building Mystify.app with Xcode (iphoneos, unsigned)"
rm -rf "$DERIVED_DIR" "$STAGE_DIR"
mkdir -p "$DIST_DIR" "$STAGE_DIR/Payload"

xcodebuild \
  -project "$IOS_DIR/MystifyiOS.xcodeproj" \
  -scheme MystifyiOS \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED_DIR" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  AD_HOC_CODE_SIGNING_ALLOWED=YES \
  clean build

APP_BUNDLE="$DERIVED_DIR/Build/Products/Release-iphoneos/Mystify.app"
if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "ERROR: Expected app bundle not found at $APP_BUNDLE" >&2
  exit 1
fi

echo "==> [3/3] Packaging MystifyiOS-unsigned.ipa"
cp -R "$APP_BUNDLE" "$STAGE_DIR/Payload/Mystify.app"
IPA_PATH="$DIST_DIR/MystifyiOS-unsigned.ipa"
rm -f "$IPA_PATH"
(
  cd "$STAGE_DIR"
  zip -qry "$IPA_PATH" Payload
)

shasum -a 256 "$IPA_PATH" | tee "$DIST_DIR/MystifyiOS-unsigned.ipa.sha256"
echo "==> Done: $IPA_PATH"
