#!/usr/bin/env bash
# Build DimScan archive and export App Store IPA (TestFlight) on a signed-in Mac.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

XCODEGEN="$(command -v xcodegen 2>/dev/null || true)"
if [ -z "$XCODEGEN" ]; then
  XCODEGEN="$(find "$ROOT/.tools" -path '*/bin/xcodegen' -type f 2>/dev/null | head -n 1)"
fi
if [ -z "$XCODEGEN" ] || [ ! -x "$XCODEGEN" ]; then
  echo "XcodeGen required (brew install xcodegen or keep .tools/xcodegen)" >&2
  exit 1
fi

TEAM_ID="${DEVELOPMENT_TEAM:-72462NK7J3}"
ARCHIVE_PATH="$ROOT/build/DimScan.xcarchive"
EXPORT_PATH="$ROOT/build/export"
IPA_DIR="$ROOT/build/ipa"

"$XCODEGEN" generate

rm -rf "$ARCHIVE_PATH" "$EXPORT_PATH" "$IPA_DIR"
mkdir -p "$IPA_DIR"

echo "→ Archive (team $TEAM_ID)…"
xcodebuild \
  -project FitScan.xcodeproj \
  -scheme FitScan \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  archive

echo "→ Export IPA…"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$EXPORT_PATH" \
  -exportOptionsPlist "$ROOT/ci/ExportOptions-appstore.plist" \
  -allowProvisioningUpdates

mv "$EXPORT_PATH"/*.ipa "$IPA_DIR/DimScan.ipa" 2>/dev/null || cp "$EXPORT_PATH"/*.ipa "$IPA_DIR/DimScan.ipa"
echo "IPA: $IPA_DIR/DimScan.ipa"
echo "Upload with Transporter app or: xcrun altool --upload-app -f \"$IPA_DIR/DimScan.ipa\" -t ios --apiKey … --apiIssuer …"