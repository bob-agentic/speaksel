#!/bin/zsh
# Build and install to /Applications/SpeakSel.app
set -euo pipefail
cd "${0:A:h}"

APP=build/SpeakSel.app
rm -rf build && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp icon/AppIcon.icns $APP/Contents/Resources/
swiftc -O -swift-version 5 -target arm64-apple-macos15.0 main.swift -o $APP/Contents/MacOS/SpeakSel

cat > $APP/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.bob.speaksel</string>
  <key>CFBundleName</key><string>SpeakSel</string>
  <key>CFBundleExecutable</key><string>SpeakSel</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

# A stable signing identity keeps the Accessibility grant across rebuilds; ad-hoc signing loses it every time.
SIGN_ID="${SIGN_ID:-SpeakSel Local Signing}"
security find-identity -p codesigning | grep -q "\"$SIGN_ID\"" || SIGN_ID=-
codesign --force --sign "$SIGN_ID" --identifier com.bob.speaksel $APP
pkill -x SpeakSel || true
rm -rf /Applications/SpeakSel.app && cp -R $APP /Applications/
open /Applications/SpeakSel.app
echo "Installed and launched /Applications/SpeakSel.app"
