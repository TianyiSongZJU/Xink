#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
app="$PWD/build.noindex/Xink.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$PWD/build.noindex/module-cache"
swiftc -swift-version 5 -O -module-cache-path "$PWD/build.noindex/module-cache" \
  -target arm64-apple-macosx14.2 Sources/Core.swift Sources/PeerDiscovery.swift Sources/Notice.swift Sources/main.swift \
  -framework AppKit -framework Security -o "$app/Contents/MacOS/Xink"
cp Assets/xink-cloud.icns "$app/Contents/Resources/xink-cloud.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.songtianyi.xink</string>
<key>CFBundleName</key><string>Xink</string>
<key>CFBundleDisplayName</key><string>Xink</string>
<key>CFBundleExecutable</key><string>Xink</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>xink-cloud.icns</string>
<key>CFBundleShortVersionString</key><string>1.1.1</string>
<key>CFBundleVersion</key><string>10</string>
<key>LSMinimumSystemVersion</key><string>14.2</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Xink asks Oink to connect to your Windows computer on the campus network.</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built: $app"
