#!/usr/bin/env bash
# Builds RouteFM for direct download: archive, Developer ID sign, notarize, staple, DMG, sha256.
#
# Usage:
#   scripts/release-macos.sh                     # archive + export + DMG + notarize + staple
#   scripts/release-macos.sh --build 19          # sets CURRENT_PROJECT_VERSION
#   scripts/release-macos.sh --no-notarize       # stop after signing the DMG (no Apple round trip)
#   scripts/release-macos.sh --publish           # notarized build → GitHub release + Homebrew cask
#
# Requirements:
#   - a "Developer ID Application" identity in the keychain (Xcode → Settings → Accounts →
#     Manage Certificates, or developer.apple.com → Certificates → + → Developer ID Application)
#   - notarization credentials in the environment, from App Store Connect → Users and Access →
#     Integrations → App Store Connect API (the .p8 downloads once):
#       NOTARY_KEY=/path/AuthKey_XXXX.p8 NOTARY_KEY_ID=XXXX NOTARY_ISSUER=yyyy
#   - --publish: gh signed in with push access to the tap (TAP_REPO, default 3mincan/homebrew-routefm).
#     The tap is public and holds both the cask and the DMGs (the app's own repo is private), so
#     users install with: brew install --cask 3mincan/routefm/routefm
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

IDENTITY=${ROUTE_IDENTITY:-"Developer ID Application: Redsoft Software And Consultancy ltd (QFY9689V27)"}
BUILD=${ROUTE_BUILD:-"$(date +%Y%m%d%H%M)"}
ARTIFACTS=.asc/artifacts
ARCHIVE="$ARTIFACTS/RouteFM-macOS-Direct.xcarchive"
EXPORT_DIR="$ARTIFACTS/direct"
APP="$EXPORT_DIR/RouteFM.app"
STAGE="$ARTIFACTS/dmg"
DMG="$ARTIFACTS/RouteFM.dmg"
NOTARIZE=1
PUBLISH=0
TAP_REPO=${TAP_REPO:-3mincan/homebrew-routefm}
TAP_DIR="$ARTIFACTS/homebrew-routefm"

usage() {
    cat <<'USAGE'
Builds RouteFM for direct download: archive, Developer ID sign, notarize, staple, DMG, sha256.

Usage:
  scripts/release-macos.sh                     # archive + export + DMG + notarize + staple
  scripts/release-macos.sh --build 19          # sets CURRENT_PROJECT_VERSION
  scripts/release-macos.sh --no-notarize       # stop after signing the DMG (no Apple round trip)
  scripts/release-macos.sh --publish           # notarized build → GitHub release + Homebrew cask

Requirements:
  - a "Developer ID Application" identity in the keychain (Xcode → Settings → Accounts →
    Manage Certificates, or developer.apple.com → Certificates → + → Developer ID Application)
  - an "asc" profile signed in with an App Store Connect API key (asc auth login); notarization
    goes through asc, so no credentials are passed on the command line
  - --publish: gh signed in with push access to the tap (TAP_REPO, default 3mincan/homebrew-routefm).
    It uploads RouteFM.dmg to the tap's release vX.Y (replacing the DMG if the release exists),
    then commits Casks/routefm.rb with the new version and sha256 and pushes it.
USAGE
}

while [ $# -gt 0 ]; do
    case "$1" in
        --build) BUILD=$2; shift 2 ;;
        --identity) IDENTITY=$2; shift 2 ;;
        --no-notarize) NOTARIZE=0; shift ;;
        --publish) PUBLISH=1; shift ;;
        --help|-h) usage; exit 0 ;;
        *) echo "error: unknown option $1" >&2; exit 2 ;;
    esac
done

if [ "$PUBLISH" = 1 ] && [ "$NOTARIZE" = 0 ]; then
    echo "error: --publish needs a notarized build; drop --no-notarize." >&2
    exit 2
fi
if [ "$PUBLISH" = 1 ]; then
    gh auth status >/dev/null 2>&1 || { echo "error: gh is not signed in (gh auth login)." >&2; exit 1; }
    gh repo view "$TAP_REPO" >/dev/null 2>&1 || { echo "error: $TAP_REPO not found or not accessible." >&2; exit 1; }
fi

VERSION=$(awk -F'"' '/^ *MARKETING_VERSION:/{print $2; exit}' project.yml)
[ -n "$VERSION" ] || { echo "error: MARKETING_VERSION not found in project.yml" >&2; exit 1; }
echo "==> RouteFM $VERSION ($BUILD), identity: $IDENTITY"

if ! security find-identity -v -p codesigning | grep -q "$IDENTITY"; then
    echo "error: no \"$IDENTITY\" identity in the keychain." >&2
    echo "       Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application" >&2
    exit 1
fi

rm -rf "$ARCHIVE" "$EXPORT_DIR" "$STAGE"
mkdir -p "$EXPORT_DIR" "$STAGE"

echo "==> Archiving"
xcodebuild archive \
    -project RouteFM.xcodeproj \
    -scheme RouteFM-macOS \
    -configuration Release \
    -archivePath "$ARCHIVE" \
    -skipPackagePluginValidation \
    DEVELOPMENT_TEAM=QFY9689V27 \
    OTHER_CODE_SIGN_FLAGS="--timestamp" \
    CURRENT_PROJECT_VERSION="$BUILD" \
    MARKETING_VERSION="$VERSION" \
    -quiet

echo "==> Exporting with Developer ID"
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist scripts/macos-developerid-export-options.plist \
    -quiet

codesign --verify --deep --strict --verbose=2 "$APP"
echo "==> Signed: $(codesign -dv --verbose=2 "$APP" 2>&1 | awk -F'=' '/^Authority/{print $2; exit}')"

# asc reuses its stored App Store Connect key, so nothing secret goes on the command line.
submit() {
    echo "==> Notarizing $1 (Apple usually answers in 1-5 minutes)"
    local log="$ARTIFACTS/notarize-$(basename "$1").json"
    asc notarization submit --file "$1" --wait --output json > "$log" \
        || { cat "$log" >&2; return 1; }
}

# The ticket is stapled to the bundle/DMG itself; stapler cannot write into a zip, so the zip
# above is only the upload wrapper Apple expects for an app.
staple() {
    echo "==> Stapling $1"
    xcrun stapler staple "$1"
    xcrun stapler validate "$1"
}

if [ "$NOTARIZE" = 1 ]; then
    # The app is notarized and stapled before it goes into the DMG, so it still passes Gatekeeper
    # offline after the user drags it to /Applications.
    ditto -c -k --keepParent "$APP" "$ARTIFACTS/RouteFM.zip"
    submit "$ARTIFACTS/RouteFM.zip"
    staple "$APP"
fi

echo "==> Building the DMG"
ln -s /Applications "$STAGE/Applications"
cp -R "$APP" "$STAGE/"
hdiutil create -volname "RouteFM" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov -quiet "$DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"

if [ "$NOTARIZE" = 1 ]; then
    submit "$DMG"
    staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
fi

SHA=$(shasum -a 256 "$DMG" | awk '{print $1}')
echo
echo "DMG:    $DMG"
echo "SHA256: $SHA"

if [ "$PUBLISH" = 1 ]; then
    TAG="v$VERSION"
    echo "==> Publishing $TAG to $TAP_REPO"
    if gh release view "$TAG" --repo "$TAP_REPO" >/dev/null 2>&1; then
        gh release upload "$TAG" "$DMG" --repo "$TAP_REPO" --clobber
    else
        gh release create "$TAG" "$DMG" --repo "$TAP_REPO" --title "RouteFM $VERSION" \
            --notes "Install with: brew trust --cask ${TAP_REPO%%/*}/routefm/routefm && brew install --cask ${TAP_REPO%%/*}/routefm/routefm"
    fi

    rm -rf "$TAP_DIR"
    gh repo clone "$TAP_REPO" "$TAP_DIR" -- --quiet
    mkdir -p "$TAP_DIR/Casks"
    sed -e "s|@VERSION@|$VERSION|" -e "s|@SHA256@|$SHA|" -e "s|@TAP_REPO@|$TAP_REPO|" \
        scripts/routefm.cask.rb > "$TAP_DIR/Casks/routefm.rb"
    git -C "$TAP_DIR" add Casks/routefm.rb
    if git -C "$TAP_DIR" diff --cached --quiet; then
        echo "Cask already up to date."
    else
        git -C "$TAP_DIR" commit --quiet -m "routefm $VERSION ($BUILD)"
        git -C "$TAP_DIR" push --quiet
    fi
    echo "Cask:   https://github.com/$TAP_REPO/blob/HEAD/Casks/routefm.rb"
    echo "Install: brew trust --cask ${TAP_REPO%%/*}/routefm/routefm && brew install --cask ${TAP_REPO%%/*}/routefm/routefm"
fi
