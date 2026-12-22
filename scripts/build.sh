#!/bin/zsh
# Builds Overture.app into build/.
#
#   (default)      signed with your Apple Development certificate
#   --developer-id signed with your Developer ID certificate, which notarization needs
set -euo pipefail
cd "$(dirname "$0")/.."

SIGNING=()
if [[ "${1:-}" == "--developer-id" ]]; then
  # No get-task-allow entitlement: Apple refuses to notarize apps that have it.
  SIGNING=(CODE_SIGN_IDENTITY="Developer ID Application" OTHER_CODE_SIGN_FLAGS=--timestamp CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
fi

xcodegen -q
APP="build/release/Build/Products/Release/Overture.app"
# A failed build must never leave an older app behind to be picked up below.
rm -rf "$APP" build/Overture.app
# The build number counts commits, so every release has a higher one. Sparkle compares it to decide what's newer.
if ! xcodebuild -project Overture.xcodeproj -scheme Overture -configuration Release -derivedDataPath build/release \
  -destination 'generic/platform=macOS' CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" "${SIGNING[@]}" build > build/xcodebuild.log 2>&1; then
  grep -E "error:" build/xcodebuild.log | sort -u | head -20
  echo "Build failed. The whole log is in build/xcodebuild.log"
  exit 1
fi

if (( ${#SIGNING} )); then
  # Sparkle's helpers come signed ad hoc and Xcode only signs the framework around them, but Apple wants every piece signed.
  SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
  sign() { codesign --force --sign "Developer ID Application" --options runtime --timestamp "$@"; }
  sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
  sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
  sign "$SPARKLE/Versions/B/Autoupdate"
  sign "$SPARKLE/Versions/B/Updater.app"
  sign "$SPARKLE"
  sign --preserve-metadata=entitlements,requirements,flags "$APP"
fi
codesign --verify --deep --strict "$APP"
ditto "$APP" build/Overture.app
echo "Built build/Overture.app"
