#!/bin/bash
# Builds EpubLook and installs it to /Applications.
#   ./build.sh            build + install
#   ./build.sh --no-install
set -euo pipefail
cd "$(dirname "$0")"

command -v xcodegen >/dev/null || { echo "Missing xcodegen: brew install xcodegen"; exit 1; }
xcodegen generate --quiet
xcodebuild -project EpubLook.xcodeproj -scheme EpubLook -configuration Release \
  -derivedDataPath build/dd build -quiet

APP=build/dd/Build/Products/Release/EpubLook.app
codesign --verify --deep --strict "$APP"
echo "Built: $APP"

if [[ "${1:-}" != "--no-install" ]]; then
  rm -rf /Applications/EpubLook.app
  ditto "$APP" /Applications/EpubLook.app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R /Applications/EpubLook.app
  pluginkit -a /Applications/EpubLook.app/Contents/PlugIns/EpubPreview.appex
  pluginkit -a /Applications/EpubLook.app/Contents/PlugIns/EpubThumbnail.appex
  qlmanage -r >/dev/null 2>&1 || true
  echo "Installed: /Applications/EpubLook.app"
fi
