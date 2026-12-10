#!/bin/bash
# Builds a Release MarkdownBrowser.app and packages it into dist/ as a zip and a drag-to-install disk image.
# Signs with DEVELOPER_ID_APPLICATION and notarizes with NOTARY_PROFILE (or NOTARY_KEY_PATH,
# NOTARY_KEY_ID, NOTARY_ISSUER) when set; otherwise the app keeps its ad-hoc signature.
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:?usage: build-release.sh <version, e.g. 1.2.0 or v1.2.0-rc1>}"
VERSION="${TAG#v}"
if [[ ! "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}(-[0-9A-Za-z.]+)?$ ]]; then
  echo "error: '$TAG' is not a version like 1.2.0 or 1.2.0-rc1" >&2
  exit 1
fi
# CFBundleShortVersionString must be numeric, so the pre-release suffix only appears in the file name.
MARKETING_VERSION="${VERSION%%-*}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD)}"

DERIVED=build/release
APP="$DERIVED/Build/Products/Release/MarkdownBrowser.app"
DIST=dist
ZIP="MarkdownBrowser-$VERSION.zip"
DMG="MarkdownBrowser-$VERSION.dmg"

xcodegen generate --quiet
if [[ "${SKIP_TESTS:-0}" != 1 ]]; then
  RESULTS="build/tests-$BUILD_NUMBER-$$.xcresult"
  if xcodebuild -project MarkdownBrowser.xcodeproj -scheme MarkdownBrowser -derivedDataPath build \
    -resultBundlePath "$RESULTS" -quiet test; then
    :
  else
    STATUS=$?
    if [[ -d "$RESULTS" ]]; then
      xcrun xcresulttool get test-results summary --path "$RESULTS"
    fi
    exit "$STATUS"
  fi
fi

rm -rf "$DERIVED"
xcodebuild -project MarkdownBrowser.xcodeproj -scheme MarkdownBrowser -configuration Release \
  -derivedDataPath "$DERIVED" -quiet \
  MARKETING_VERSION="$MARKETING_VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" build

rm -rf "$DIST"
mkdir -p "$DIST"

notary=()
if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
  # Xcode signs Sparkle.framework but not the helpers inside it, so sign them inside-out first
  # (see https://sparkle-project.org/documentation/sandboxing/#code-signing). No --deep: the Downloader
  # service keeps its own entitlements.
  SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
  for item in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
    codesign --force --options runtime --timestamp --preserve-metadata=entitlements \
      --sign "$DEVELOPER_ID_APPLICATION" "$SPARKLE/Versions/B/$item"
  done
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$SPARKLE"

  codesign --force --options runtime --timestamp \
    --entitlements MarkdownBrowser/MarkdownBrowser.entitlements \
    --sign "$DEVELOPER_ID_APPLICATION" "$APP"

  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    notary=(--keychain-profile "$NOTARY_PROFILE")
  elif [[ -n "${NOTARY_KEY_PATH:-}" ]]; then
    notary=(--key "$NOTARY_KEY_PATH" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER:?}")
  fi
  if (( ${#notary[@]} )); then
    ditto -c -k --keepParent "$APP" "$DIST/notarize.zip"
    xcrun notarytool submit "$DIST/notarize.zip" "${notary[@]}" --wait
    xcrun stapler staple "$APP"
    rm "$DIST/notarize.zip"
  fi
fi
codesign --verify --strict "$APP"

ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/$ZIP"

scripts/make-dmg.sh "$APP" "$DIST/$DMG" MarkdownBrowser
if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
  codesign --force --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$DIST/$DMG"
  if (( ${#notary[@]} )); then
    xcrun notarytool submit "$DIST/$DMG" "${notary[@]}" --wait
    xcrun stapler staple "$DIST/$DMG"
  fi
fi
hdiutil verify -quiet "$DIST/$DMG"

(cd "$DIST" && shasum -a 256 "$ZIP" > "$ZIP.sha256" && shasum -a 256 "$DMG" > "$DMG.sha256")
echo "Built $DIST/$ZIP and $DIST/$DMG (version $MARKETING_VERSION, build $BUILD_NUMBER)"
