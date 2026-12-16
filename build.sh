#!/bin/bash
# Builds and assembles M6Battery.app in this folder.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP="M6Battery.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp .build/release/M6Battery "$APP/Contents/MacOS/M6Battery"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>M6Battery</string>
    <key>CFBundleDisplayName</key><string>M6 Battery</string>
    <key>CFBundleIdentifier</key><string>local.m6battery</string>
    <key>CFBundleExecutable</key><string>M6Battery</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - "$APP"
echo "Built: $(pwd)/$APP"

# `./build.sh install` also copies the app into /Applications and relaunches it.
if [ "${1:-}" = "install" ]; then
    pkill -f "M6Battery.app/Contents/MacOS/M6Battery" || true
    ditto "$APP" "/Applications/$APP"
    open "/Applications/$APP"
    echo "Installed: /Applications/$APP"
fi
