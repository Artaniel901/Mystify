#!/usr/bin/env bash
set -euo pipefail

# Builds libmystify_ios.a for iOS device (aarch64-apple-ios) and optionally iOS Simulator.
# Works identically on GitHub Actions macOS runners, native Macs, and mxhm11cr/WSM.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
FRAMEWORKS_DIR="$REPO_ROOT/ios/MystifyiOS/Frameworks"
PROFILE="${PROFILE:-release}"
MODE="${1:-device}" # device | sim-x86 | sim-arm64 | all

export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}"

CARGO_FLAGS=()
if [[ "$PROFILE" == "release" ]]; then
  CARGO_FLAGS+=(--release)
fi

build_target() {
  local rust_target="$1"
  local platform_dir="$2"
  echo "==> Building mystify-ios for $rust_target ($PROFILE)"
  rustup target add "$rust_target" >/dev/null
  (
    cd "$REPO_ROOT"
    cargo build -p mystify-ios --target "$rust_target" "${CARGO_FLAGS[@]}"
  )
  mkdir -p "$FRAMEWORKS_DIR/$platform_dir"
  cp "$REPO_ROOT/target/$rust_target/$PROFILE/libmystify_ios.a" "$FRAMEWORKS_DIR/$platform_dir/libmystify_ios.a"
  echo "==> Installed $FRAMEWORKS_DIR/$platform_dir/libmystify_ios.a"
}

case "$MODE" in
  device)
    build_target "aarch64-apple-ios" "iphoneos"
    ;;
  sim-x86)
    build_target "x86_64-apple-ios" "iphonesimulator"
    ;;
  sim-arm64)
    build_target "aarch64-apple-ios-sim" "iphonesimulator"
    ;;
  all)
    build_target "aarch64-apple-ios" "iphoneos"
    if [[ "$(uname -m)" == "arm64" ]]; then
      build_target "aarch64-apple-ios-sim" "iphonesimulator"
    else
      build_target "x86_64-apple-ios" "iphonesimulator"
    fi
    ;;
  *)
    echo "Usage: $0 [device|sim-x86|sim-arm64|all]" >&2
    exit 1
    ;;
esac
