#!/bin/zsh
# Publishes a GitHub release with Overture.dmg and the signed appcast.xml that Sparkle reads. Run it from main.
# The version is MARKETING_VERSION in project.yml, and the notes are its section in CHANGELOG.md.
#
#   ./scripts/release.sh                       notarized by Apple (needs a Developer ID certificate)
#   ./scripts/release.sh --without-notarizing  signed with your Apple Development certificate; install.sh opens it without a warning
#   ./scripts/release.sh --dry-run             makes and checks everything, on any branch, but publishes nothing
#
# The appcast is signed with the "Overture" Sparkle key in your keychain. Without that key, copies already out there
# can't update, so back it up: `generate_keys --account Overture -x overture-sparkle-key.txt` (see the README).
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="Pallepadehat/Overture"
NOTARIZE=1 DRY=0
for arg in "$@"; do
  case "$arg" in
    --without-notarizing) NOTARIZE=0 ;;
    --dry-run) DRY=1; NOTARIZE=0 ;;
    *) echo "Unknown option: $arg"; exit 1 ;;
  esac
done

VERSION=$(sed -nE 's/^ *MARKETING_VERSION: *"?([0-9.]+)"?.*/\1/p' project.yml | head -1)
TAG="v$VERSION"
if (( ! DRY )); then
  [[ "$(git symbolic-ref --quiet --short HEAD)" == main ]] || { echo "Releases are made from main."; exit 1; }
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first, so the release matches the code."; exit 1; }
  git fetch origin main --tags --quiet
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "Your main isn't the same as origin/main."; exit 1; }
  # Overture can only read the appcast without a login.
  [[ "$(gh repo view "$REPO" --json visibility -q .visibility)" == PUBLIC ]] || { echo "$REPO is private, so nobody could update from it."; exit 1; }
  ! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || { echo "$TAG already exists. Raise MARKETING_VERSION in project.yml first."; exit 1; }
fi

NOTES=$(awk -v version="$VERSION" '/^## / { if (found) exit; if (index($0, "[" version "]")) { found = 1; next } } found { print }' CHANGELOG.md)
[[ -n "$NOTES" ]] || { echo "Add a \"## [$VERSION]\" section to CHANGELOG.md first."; exit 1; }

xcodegen -q
xcodebuild -project Overture.xcodeproj -scheme Overture -derivedDataPath build test > build/test.log 2>&1 \
  || { grep -E "error:" build/test.log | sort -u; echo "The tests failed. See build/test.log."; exit 1; }
if (( NOTARIZE )); then ./scripts/make-dmg.sh --notarize; else ./scripts/make-dmg.sh; fi

GENERATE_APPCAST=$(find build/release/SourcePackages/artifacts -name generate_appcast -type f -perm -u+x | head -1)
rm -rf build/appcast
mkdir -p build/appcast
cp build/Overture.dmg build/appcast/
# Named like the disk image, so its text is embedded as this version's notes and shows in the update window.
swift scripts/release-notes.swift "$VERSION" <<< "$NOTES" > build/appcast/Overture.html
"$GENERATE_APPCAST" --account Overture --embed-release-notes --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
  --link "https://github.com/$REPO/releases/tag/$TAG" --maximum-versions 1 build/appcast
grep -q "sparkle:edSignature" build/appcast/appcast.xml || { echo "The appcast isn't signed."; exit 1; }
grep -q "<description" build/appcast/appcast.xml || { echo "The appcast has no release notes."; exit 1; }
if (( DRY )); then echo "Ready: build/Overture.dmg and build/appcast/appcast.xml for $TAG. Nothing was published."; exit 0; fi

(( NOTARIZE )) || NOTES+=$'\n\n> This build isn\'t notarized by Apple. The line below installs it without a warning.'
NOTES+=$'\n\n### Install\n\n```sh\ncurl -fsSL https://raw.githubusercontent.com/'"$REPO"$'/main/install.sh | bash\n```'
git tag "$TAG"
git push origin "$TAG"
gh release create "$TAG" build/Overture.dmg build/appcast/appcast.xml --repo "$REPO" --title "Overture $VERSION" --notes "$NOTES"
echo "Released $TAG."
