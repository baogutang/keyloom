#!/bin/sh
# Builds dist/Keyloom.app.
set -e
cd "$(dirname "$0")/.."
. Scripts/env.sh
swift build -c release --sdk "$SDK" </dev/null
app=dist/Keyloom.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/icon
cp .build/out/Products/Release/Keyloom "$app/Contents/MacOS/Keyloom"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [ ! -f .build/icon/AppIcon.icns ] || [ Scripts/make-icon.swift -nt .build/icon/AppIcon.icns ]; then
  swiftc -sdk "$SDK" Scripts/make-icon.swift -o .build/icon/make-icon
  .build/icon/make-icon .build/icon/AppIcon.iconset
  iconutil -c icns .build/icon/AppIcon.iconset -o .build/icon/AppIcon.icns
fi
cp .build/icon/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# Signed by identifier, so macOS keeps the Input Monitoring grant across rebuilds.
codesign --force --sign - --identifier cn.niko.Keyloom -r='designated => identifier "cn.niko.Keyloom"' "$app"
echo "built $app"
