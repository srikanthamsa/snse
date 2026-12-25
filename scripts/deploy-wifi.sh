#!/usr/bin/env bash
set -euo pipefail

# Build, install, and launch Checkmate over local Wi-Fi using Xcode wireless pairing.
# No USB cable required as long as the iPhone is paired and on the same Wi-Fi network.
#
# Usage:
#   ./scripts/deploy-wifi.sh          # uses paired iPhone 17 UDID by default
#   UDID=<id> ./scripts/deploy-wifi.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
STAGE_DIR="/tmp/snse-build"
DD_DIR="/tmp/snse-dd"
UDID="${UDID:-00008150-0019490E1A28401C}"
BUNDLE_ID="ai.snse.app"

echo "Checking wireless pairing for $UDID..."
if ! xcrun devicectl list devices | grep -q "$UDID.*available (paired)"; then
    echo "Device $UDID is not currently available over local Wi-Fi."
    echo "Make sure your iPhone is unlocked, on the same Wi-Fi, and paired in Xcode -> Window -> Devices and Simulators."
    exit 1
fi

echo "Staging source to $STAGE_DIR..."
mkdir -p "$STAGE_DIR"
rsync -a --delete \
    --exclude='.build' \
    --exclude='.git' \
    --exclude='*.xcodeproj' \
    --exclude='* 2.*' \
    --exclude='* 3.*' \
    --exclude='* 4.*' \
    --exclude='* 5.*' \
    --exclude='* 6.*' \
    "$REPO_DIR/" "$STAGE_DIR/"

cd "$STAGE_DIR"
echo "Generating Xcode project..."
xcodegen generate

echo "Building SNSE for iPhone ($UDID)..."
xcodebuild \
    -project SNSE.xcodeproj \
    -scheme SNSE \
    -destination "id=$UDID" \
    -derivedDataPath "$DD_DIR" \
    -allowProvisioningUpdates \
    build

echo "Installing over Wi-Fi..."
xcrun devicectl device install app \
    --device "$UDID" \
    "$DD_DIR/Build/Products/Debug-iphoneos/SNSE.app"

echo "Launching $BUNDLE_ID..."
xcrun devicectl device process launch --device "$UDID" "$BUNDLE_ID" || true
echo "Done — Checkmate installed and launched over Wi-Fi."
