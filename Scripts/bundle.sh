#!/usr/bin/env bash
# Assembles and signs "dist/Just Say.app".
#
#   Scripts/bundle.sh                 # release build, signed with $JUSTSAY_SIGN_IDENTITY
#   Scripts/bundle.sh debug           # debug build
#
# macOS remembers permissions by code signature. Sign every build with the same identity
# (an "Apple Development" or "Developer ID Application" certificate, or a self-signed
# code-signing certificate) or you will be asked to grant permissions again after each
# rebuild. List identities with: security find-identity -v -p codesigning
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
BIN_DIR="$(Scripts/build.sh "$CONFIG" | tail -1)"
APP="dist/Just Say.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/JustSay" "$APP/Contents/MacOS/JustSay"
cp "$BIN_DIR/justsay-probe" "$APP/Contents/MacOS/justsay-probe"
cp Resources/Info.plist "$APP/Contents/Info.plist"

IDENTITY="${JUSTSAY_SIGN_IDENTITY:--}"
if [ "$IDENTITY" = "-" ]; then
  echo "warning: signing ad hoc. macOS will ask for permissions again after every rebuild." >&2
  echo "         Set JUSTSAY_SIGN_IDENTITY to a code-signing identity to avoid this." >&2
fi

codesign --force --options runtime --timestamp=none \
  --entitlements Resources/JustSay.entitlements \
  --sign "$IDENTITY" "$APP/Contents/MacOS/justsay-probe"
codesign --force --options runtime --timestamp=none \
  --entitlements Resources/JustSay.entitlements \
  --sign "$IDENTITY" "$APP"

codesign --verify --strict "$APP"
echo "Built $APP"
