#!/usr/bin/env bash
# Builds a universal dist/renamer.app signed with Developer ID, notarized by Apple and stapled,
# and packs it as dist/renamer-<version>.zip to open on other Macs without a Gatekeeper warning.
#
# Needs the "Developer ID Application" certificate in the keychain and notary credentials saved once:
#   xcrun notarytool store-credentials <profile> --apple-id <your Apple ID> --team-id <team>
# Usage: scripts/release.sh
#   RENAMER_NOTARY_PROFILE  saved notarytool profile (default LadaNotary)
#   RENAMER_SIGN_IDENTITY   signing identity (default "Developer ID Application")
set -euo pipefail

cd "$(dirname "$0")/.."
profile="${RENAMER_NOTARY_PROFILE:-LadaNotary}"
identity="${RENAMER_SIGN_IDENTITY:-Developer ID Application}"
version="$(tr -d '[:space:]' < VERSION)"
app="dist/renamer.app"
upload="dist/renamer-$version-notarize.zip"
final="dist/renamer-$version.zip"

if ! check="$(xcrun notarytool history --keychain-profile "$profile" 2>&1 >/dev/null)"; then
    echo "Apple's notary service can't be reached with the profile \"$profile\":" >&2
    echo "$check" >&2
    echo "If the profile is missing or its password expired, save it with xcrun notarytool store-credentials." >&2
    exit 1
fi

# One certificate must match: after a renewal the old one may still be in the keychain.
matches="$(security find-identity -v -p codesigning | grep -cF -- "$identity" || true)"
if [[ "$matches" != 1 ]]; then
    echo "\"$identity\" matches $matches signing certificates; set RENAMER_SIGN_IDENTITY to the full name or SHA-1:" >&2
    security find-identity -v -p codesigning >&2
    exit 1
fi

scripts/build-app.sh

echo "Signing with $identity …"
codesign --force --options runtime --timestamp --sign "$identity" "$app"
codesign --verify --strict --verbose=2 "$app"

echo "Sending to Apple for notarization (this takes a few minutes) …"
rm -f "$upload" "$final"
trap 'rm -f "$upload"' EXIT
ditto -c -k --norsrc --noextattr --keepParent "$app" "$upload"
result="$(xcrun notarytool submit "$upload" --keychain-profile "$profile" --wait --output-format json)" || true
status="$(plutil -extract status raw - <<< "$result" 2>/dev/null || echo unknown)"
if [[ "$status" != "Accepted" ]]; then
    echo "Notarization ended with status: $status" >&2
    echo "$result" >&2
    id="$(plutil -extract id raw - <<< "$result" 2>/dev/null || true)"
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$profile" >&2
    exit 1
fi

xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"

ditto -c -k --norsrc --noextattr --keepParent "$app" "$final"
echo "Notarized $app (version $version) and packed $final"
