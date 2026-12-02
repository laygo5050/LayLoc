#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CRATE_DIR="$ROOT_DIR/Rust/LayLocDeviceTunnel"
OUT_XCFW="$ROOT_DIR/Vendor/LayLocDeviceTunnel.xcframework"

export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}"

echo "=== Building Rust LayLocDeviceTunnel static library ==="
pushd "$CRATE_DIR" >/dev/null

cargo build --release --target aarch64-apple-ios

SIM_X86_LIB="$CRATE_DIR/target/x86_64-apple-ios/release/liblayloc_device_tunnel.a"
SIM_ARM_LIB="$CRATE_DIR/target/aarch64-apple-ios-sim/release/liblayloc_device_tunnel.a"
SIM_FAT_DIR="$CRATE_DIR/target/ios-sim-universal/release"
SIM_FAT_LIB="$SIM_FAT_DIR/liblayloc_device_tunnel.a"

cargo build --release --target x86_64-apple-ios
if rustup target list --installed | grep -q "^aarch64-apple-ios-sim$"; then
  cargo build --release --target aarch64-apple-ios-sim
  mkdir -p "$SIM_FAT_DIR"
  lipo -create "$SIM_X86_LIB" "$SIM_ARM_LIB" -output "$SIM_FAT_LIB"
  SIM_LIB="$SIM_FAT_LIB"
else
  SIM_LIB="$SIM_X86_LIB"
fi

popd >/dev/null

rm -rf "$OUT_XCFW"
mkdir -p "$(dirname "$OUT_XCFW")"

xcodebuild -create-xcframework \
  -library "$CRATE_DIR/target/aarch64-apple-ios/release/liblayloc_device_tunnel.a" \
  -headers "$CRATE_DIR/include" \
  -library "$SIM_LIB" \
  -headers "$CRATE_DIR/include" \
  -output "$OUT_XCFW"

echo "Generated XCFramework at $OUT_XCFW"
