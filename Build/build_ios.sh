#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

LOG_DIR="build-output/logs"
mkdir -p "$LOG_DIR" release

echo "=== [1/6] Dependency Check ==="
command -v xcodebuild >/dev/null 2>&1 || { echo "ERROR: xcodebuild not found. macOS + Xcode required."; exit 1; }
command -v swift >/dev/null 2>&1 || { echo "ERROR: swift not found."; exit 1; }
xcodebuild -version | tee "$LOG_DIR/xcode_version.txt"

echo "=== [2/6] Build Rust Tunnel & Generate Xcode Project ==="
if [ ! -d "Vendor/LayLocDeviceTunnel.xcframework" ]; then
  bash Build/build_rust_xcframework.sh | tee "$LOG_DIR/rust_xcframework.log"
fi
if command -v xcodegen >/dev/null 2>&1; then
  xcodegen generate | tee "$LOG_DIR/xcodegen.log"
else
  echo "xcodegen not found; using deterministic Python generator..."
  python3 Build/generate_xcodeproj.py | tee "$LOG_DIR/xcodegen.log"
fi

echo "=== [3/6] Static Audit ==="
if command -v python3 >/dev/null 2>&1; then
  python3 Tools/LayLocAudit/audit_project.py | tee "$LOG_DIR/static_audit.json"
fi

echo "=== [4/6] Debug Build & Unit Tests (iOS Simulator) ==="
SIM_DEST="platform=iOS Simulator,name=iPhone 16,OS=latest"
xcodebuild build-for-testing \
  -project LayLoc.xcodeproj \
  -scheme LayLoc \
  -configuration Debug \
  -destination "$SIM_DEST" \
  -derivedDataPath build-output/DerivedData \
  | tee "$LOG_DIR/debug_build.log"

xcodebuild test-without-building \
  -project LayLoc.xcodeproj \
  -scheme LayLoc \
  -destination "$SIM_DEST" \
  -derivedDataPath build-output/DerivedData \
  -only-testing:LayLocUnitTests \
  | tee "$LOG_DIR/unit_tests.log"

echo "=== [5/6] Release Build (iphoneos, Unsigned) ==="
xcodebuild build \
  -project LayLoc.xcodeproj \
  -scheme LayLoc \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath build-output/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  | tee "$LOG_DIR/release_build.log"

echo "=== [6/6] Package Unsigned IPA & Verify Checksums ==="
rm -rf build-output/Payload
mkdir -p build-output/Payload
ditto build-output/DerivedData/Build/Products/Release-iphoneos/LayLoc.app build-output/Payload/LayLoc.app
(cd build-output && zip -qr ../release/LayLoc-unsigned.ipa Payload)

shasum -a 256 release/LayLoc-unsigned.ipa | tee release/LayLoc-unsigned.ipa.sha256
echo "Done: release/LayLoc-unsigned.ipa (UNSIGNED - requires developer/self signing before device install)"
