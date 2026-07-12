#!/bin/sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT_DIR/.build/SmartLight.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
BRIDGE="$ROOT_DIR/LightBridge/smartlight-bridge"

cd "$ROOT_DIR"

# Build the bridge binary if needed
if [ ! -f "$BRIDGE" ]; then
    echo "Error: $BRIDGE not found."
    echo "Run: cd LightBridge && pyinstaller --onefile --name smartlight-bridge --distpath . smartlight_cli.py"
    exit 1
fi

swift build -c release

if [ ! -f "$ROOT_DIR/SmartLight.icns" ]; then
    echo "Error: SmartLight.icns not found at project root."
    exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$CONTENTS_DIR/Resources"
cp "$ROOT_DIR/.build/release/SmartLight" "$MACOS_DIR/SmartLight"
cp "$BRIDGE" "$MACOS_DIR/smartlight-bridge"
cp "$ROOT_DIR/SmartLight.icns" "$CONTENTS_DIR/Resources/SmartLight.icns"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>SmartLight</string>
  <key>CFBundleIconFile</key>
  <string>SmartLight</string>
  <key>CFBundleIdentifier</key>
  <string>local.smartlight.menu</string>
  <key>CFBundleName</key>
  <string>SmartLight</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
</dict>
</plist>
PLIST

# Ad-hoc code signing. Required for SMAppService (launch at login) to work.
codesign --force --sign - "$APP_DIR"

echo "Packaged $APP_DIR"
