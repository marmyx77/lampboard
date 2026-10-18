#!/bin/bash
#
# Archives the app for App Store Connect, signed with the Apple Distribution
# identity and the App Store profile, and validates it; with --upload it also
# sends it to TestFlight. Runs on the Mac, in the account that holds the
# signing identity (w0/apple-fatto.md of the mobile plan); never in the
# simulators' account.
#
#   Apps/iOS/Scripts/archive.sh <build-number>            archive, export, validate
#   Apps/iOS/Scripts/archive.sh <build-number> --upload   and upload to TestFlight
#
# From the folder of project.yml, in a copy of the repository (the Core sits two
# folders up). Secrets are read from where the Apple session left them, never
# from this repository:
#
#   LAMPBOARD_IOS_SIGNING   folder of the API key (default: the account's
#                           Application Support/clawd-light/signing/ios)
#   LAMPBOARD_IOS_KEYCHAIN  the signing keychain (default lampboard-release)
#   LAMPBOARD_ASC_KEY_ID, LAMPBOARD_ASC_ISSUER   the App Store Connect API key
#
# The last line is the verdict: RESULT: PASS or FAIL.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$HERE" || exit 2
# The signing account has XcodeGen from Homebrew, not in ~/bin as the simulators'
# account does, and a shell from ssh does not have Homebrew on its PATH.
export PATH="$HOME/bin:/opt/homebrew/bin:$PATH"

BUILD="${1:?the build number, always higher than the last one uploaded}"
case "$BUILD" in *[!0-9]*) echo "archive: the build number is a whole number"; exit 2 ;; esac
UPLOAD=0
[ "${2:-}" = "--upload" ] && UPLOAD=1

SIGN="${LAMPBOARD_IOS_SIGNING:-$HOME/Library/Application Support/clawd-light/signing/ios}"
KC="${LAMPBOARD_IOS_KEYCHAIN:-$HOME/Library/Keychains/lampboard-release.keychain-db}"
KEY_ID="${LAMPBOARD_ASC_KEY_ID:?set LAMPBOARD_ASC_KEY_ID}"
ISSUER="${LAMPBOARD_ASC_ISSUER:?set LAMPBOARD_ASC_ISSUER}"
OUT="$HERE/build/archive"

bounded() { local seconds=$1; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$seconds" "$@"; }

security unlock-keychain -p "$(cat "$HOME/.config/lampboard-release/keychain-password")" "$KC" \
    || { echo "RESULT: FAIL (keychain)"; exit 1; }

# The project is XcodeGen 2.46.0's (Q12): another version makes another project.
XCODEGEN_VERSION="$(xcodegen --version 2>/dev/null | awk '{print $2}')"
[ "$XCODEGEN_VERSION" = "2.46.0" ] || { echo "archive: XcodeGen 2.46.0 needed, found '${XCODEGEN_VERSION:-none}'"; echo "RESULT: FAIL (xcodegen)"; exit 1; }

rm -rf "$OUT" && mkdir -p "$OUT"
bounded 300 xcodegen generate --spec project.yml --quiet || { echo "RESULT: FAIL (xcodegen)"; exit 1; }
Scripts/check-project.sh --stamp >/dev/null
Scripts/check-core-package.sh || { echo "RESULT: FAIL (core package gate)"; exit 1; }
mkdir -p LampBoardMobile.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp Package.resolved LampBoardMobile.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

echo "== archive (build $BUILD)"
bounded 3600 xcodebuild -project LampBoardMobile.xcodeproj -scheme LampBoardMobile -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$OUT/LampBoard.xcarchive" -derivedDataPath "$OUT/dd" \
    -onlyUsePackageVersionsFromResolvedFile -skipPackagePluginValidation -skipMacroValidation \
    OTHER_CODE_SIGN_FLAGS="--keychain $KC" CURRENT_PROJECT_VERSION="$BUILD" archive > "$OUT/archive.log" 2>&1 \
    || { grep -E "error:" "$OUT/archive.log" | sort -u | head -20; echo "RESULT: FAIL (archive)"; exit 1; }

# A device build must hold no software key: the simulator's branch is compiled out.
BINARY="$OUT/LampBoard.xcarchive/Products/Applications/LampBoardMobile.app/LampBoardMobile"
# Nor the read key's test path: on a device the read key is the Keychain's alone.
if strings "$BINARY" | grep -qE "LAMPBOARD_TEST_(ACTION|READ)_KEY"; then
    echo "RESULT: FAIL (the archive carries the simulator's test key path)"; exit 1
fi
# Nor a check's relay or token (W4): a TestFlight build talks to push.lampboard.site.
if strings "$BINARY" | grep -qE -- "-push-(relay|token)"; then
    echo "RESULT: FAIL (the archive carries a check's relay or token switch)"; exit 1
fi

# The privacy manifest travels in the app (App Store Connect checks the reasons
# for the APIs the binary links: UserDefaults, stat/lstat/fstat).
APP="$OUT/LampBoard.xcarchive/Products/Applications/LampBoardMobile.app"
[ -f "$APP/PrivacyInfo.xcprivacy" ] || { echo "RESULT: FAIL (the archive has no PrivacyInfo.xcprivacy)"; exit 1; }
# And each extension carries its own (§6.2, «Manifesto della privacy»).
for extension in LampBoardNotifications LampBoardWidgets; do
    [ -f "$APP/PlugIns/$extension.appex/PrivacyInfo.xcprivacy" ] \
        || { echo "RESULT: FAIL ($extension has no PrivacyInfo.xcprivacy)"; exit 1; }
done
# The entitlements the profiles carry: production push and Time Sensitive for
# the app, the group for all three.
codesign -d --entitlements :- "$APP" 2>/dev/null | grep -A1 "aps-environment" | grep -q production \
    || { echo "RESULT: FAIL (the app is not signed for production push)"; exit 1; }

cat > "$OUT/ExportOptions.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>33Z4MPR4FF</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key>
  <dict>
    <key>com.lampboard.ios</key><string>LampBoard iOS App Store</string>
    <key>com.lampboard.ios.notifications</key><string>LampBoard iOS Notifications App Store</string>
    <key>com.lampboard.ios.widgets</key><string>LampBoard iOS Widgets App Store</string>
  </dict>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

echo "== export"
bounded 1200 xcodebuild -exportArchive -archivePath "$OUT/LampBoard.xcarchive" -exportPath "$OUT/export" \
    -exportOptionsPlist "$OUT/ExportOptions.plist" > "$OUT/export.log" 2>&1 \
    || { tail -20 "$OUT/export.log"; echo "RESULT: FAIL (export)"; exit 1; }
IPA="$(ls "$OUT"/export/*.ipa | head -1)"

export API_PRIVATE_KEYS_DIR="$SIGN"
echo "== validate"
bounded 1200 xcrun altool --validate-app -f "$IPA" -t ios --apiKey "$KEY_ID" --apiIssuer "$ISSUER" \
    --output-format json > "$OUT/validate.json" 2>&1 \
    || { cat "$OUT/validate.json" | head -40; echo "RESULT: FAIL (validate)"; exit 1; }
echo "  validated: $IPA"

if [ "$UPLOAD" = 1 ]; then
    echo "== upload to TestFlight"
    bounded 3600 xcrun altool --upload-app -f "$IPA" -t ios --apiKey "$KEY_ID" --apiIssuer "$ISSUER" \
        --output-format json > "$OUT/upload.json" 2>&1 \
        || { cat "$OUT/upload.json" | head -40; echo "RESULT: FAIL (upload)"; exit 1; }
    echo "  uploaded build $BUILD"
fi
echo "RESULT: PASS"
