#!/usr/bin/env bash
# Submits a Developer ID-signed DMG to Apple's notary service and staples the ticket.
#
# One-time setup (stores credentials in your login keychain):
#   xcrun notarytool store-credentials "notchpulse-notary" \
#       --apple-id "you@example.com" --team-id "TEAMID" --password "<app-specific-password>"
#
# Usage:
#   ./scripts/notarize.sh dist/NotchPulse-1.0.0.dmg
set -euo pipefail

DMG="${1:?usage: notarize.sh path/to/NotchPulse-x.y.z.dmg}"
PROFILE="${NOTARY_PROFILE:-notchpulse-notary}"

echo "==> Submitting $DMG for notarization (usually a few minutes)"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait

echo "==> Stapling ticket"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

echo "Notarized. This DMG now opens cleanly on any Mac, even offline."
