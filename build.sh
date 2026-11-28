#!/bin/zsh
# Builds Helmsman.app into ./build (no Xcode project needed).
#   ./build.sh            build only
#   ./build.sh --install  also copy to /Applications and open it
#   ./build.sh --dmg      universal build (Apple silicon + Intel) packaged as build/Helmsman.dmg
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Helmsman.app
rm -rf "$APP" build/Helmsman.iconset && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/Helmsman.iconset

swift Icon/make_icon.swift build/icon_1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon_1024.png --out build/Helmsman.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon_1024.png --out build/Helmsman.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/Helmsman.iconset -o "$APP/Contents/Resources/Helmsman.icns"

if [[ "${1:-}" == "--dmg" ]]; then
  swiftc -O -swift-version 5 -target arm64-apple-macos14 Sources/*.swift -o build/Helmsman-arm64
  swiftc -O -swift-version 5 -target x86_64-apple-macos14 Sources/*.swift -o build/Helmsman-x86_64
  lipo -create build/Helmsman-arm64 build/Helmsman-x86_64 -output "$APP/Contents/MacOS/Helmsman"
  rm build/Helmsman-arm64 build/Helmsman-x86_64
else
  swiftc -O -swift-version 5 -target arm64-apple-macos14 Sources/*.swift -o "$APP/Contents/MacOS/Helmsman"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Helmsman</string>
  <key>CFBundleDisplayName</key><string>Helmsman</string>
  <key>CFBundleIdentifier</key><string>com.ranbirdhall.helmsman</string>
  <key>CFBundleExecutable</key><string>Helmsman</string>
  <key>CFBundleIconFile</key><string>Helmsman</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>© Ranbir Dhall. PolyForm Noncommercial 1.0.0.</string>
  <key>NSScreenCaptureUsageDescription</key><string>Helmsman looks at the Roblox window to steer your boat around rocks.</string>
</dict>
</plist>
PLIST

# Fixed designated requirement (the bundle ID) instead of the per-build hash,
# so Screen Recording + Accessibility permissions survive rebuilds.
codesign --force --sign - -r='designated => identifier "com.ranbirdhall.helmsman"' "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Helmsman"))"

if [[ "${1:-}" == "--dmg" ]]; then
  STAGE=build/dmg && rm -rf $STAGE && mkdir -p $STAGE && cp -R "$APP" $STAGE/ && ln -s /Applications $STAGE/Applications
  hdiutil create -quiet -volname Helmsman -srcfolder $STAGE -fs HFS+ -format UDZO -ov build/Helmsman.dmg
  rm -rf $STAGE
  echo "Packaged build/Helmsman.dmg"
fi

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Helmsman 2>/dev/null || true
  while pgrep -x Helmsman >/dev/null; do sleep 0.1; done
  rm -rf /Applications/Helmsman.app
  cp -R "$APP" /Applications/
  open /Applications/Helmsman.app
  echo "Installed /Applications/Helmsman.app"
fi
