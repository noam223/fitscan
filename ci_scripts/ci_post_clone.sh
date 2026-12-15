#!/bin/sh
# Xcode Cloud: generate FitScan.xcodeproj (DimScan app) from project.yml after clone.
set -euo pipefail
cd "$CI_PRIMARY_REPOSITORY_PATH"

if ! command -v xcodegen >/dev/null 2>&1; then
  brew install xcodegen
fi

xcodegen generate
echo "XcodeGen: created FitScan.xcodeproj for team signing / archive"
