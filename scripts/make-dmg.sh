#!/bin/zsh
# Builds Overture and packs it into build/Overture.dmg, next to a shortcut to Applications.
#
#   --notarize   sign with Developer ID and have Apple notarize it, so it opens without a warning. Needs a one-time
#                `xcrun notarytool store-credentials overture-notary` (OVERTURE_NOTARY_PROFILE picks another name).
set -euo pipefail
cd "$(dirname "$0")/.."

NOTARIZE=0
[[ "${1:-}" == "--notarize" ]] && NOTARIZE=1
PROFILE=${OVERTURE_NOTARY_PROFILE:-overture-notary}
if (( NOTARIZE )); then
  # Fail before a long build rather than after it.
  xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null || { echo "notarytool can't log in with \"$PROFILE\"."; exit 1; }
  ./scripts/build.sh --developer-id
else
  ./scripts/build.sh
fi

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto build/Overture.app "$STAGE/Overture.app"
ln -s /Applications "$STAGE/Applications"
DMG=build/Overture.dmg
rm -f "$DMG"
hdiutil create -volname Overture -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" -quiet

if (( NOTARIZE )); then
  codesign --sign "Developer ID Application" --timestamp "$DMG"
  echo "Sending it to Apple to be notarized (usually a few minutes)…"
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait | tee build/notarize.log
  grep "status: Accepted" build/notarize.log >/dev/null || { echo "Apple didn't accept it."; exit 1; }
  xcrun stapler staple "$DMG"
fi
echo "Built $DMG ($(du -h "$DMG" | cut -f1))"
