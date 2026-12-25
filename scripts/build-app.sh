#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
OUTPUT_APP="$PROJECT_DIR/dist/ChatX.app"
INSTALL_DIR="$HOME/Applications"

cd "$PROJECT_DIR"
swift build -c release
rm -rf "$OUTPUT_APP"
mkdir -p "$OUTPUT_APP/Contents/MacOS" "$OUTPUT_APP/Contents/Resources"
cp .build/release/ChatX "$OUTPUT_APP/Contents/MacOS/ChatX"
cp -R Sources/ChatX/Transcript "$OUTPUT_APP/Contents/Resources/"
cat > "$OUTPUT_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>ChatX</string>
  <key>CFBundleIdentifier</key><string>com.chatx.desktop</string>
  <key>CFBundleName</key><string>ChatX</string>
  <key>CFBundleDisplayName</key><string>ChatX</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>0.1.0</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
codesign --force --deep --sign - \
  --identifier com.chatx.desktop \
  --requirements '=designated => identifier "com.chatx.desktop"' \
  "$OUTPUT_APP" >/dev/null
echo "Built: $OUTPUT_APP"
if [[ "${1:-}" == --build-only ]] || pgrep -x ChatX >/dev/null; then
    echo "Installation skipped. Quit ChatX before installing."
    exit 0
fi
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/ChatX.app"
cp -R "$OUTPUT_APP" "$INSTALL_DIR/ChatX.app"
echo "Installed: $INSTALL_DIR/ChatX.app"
