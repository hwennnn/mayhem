#!/bin/sh
# Builds build/Mayhem.app from a clean checkout. Needs only the Xcode command line tools.
# Set WRAP to run the compile step through a wrapper, for example a build queue.
set -eu

cd "$(dirname "$0")/.."

APP=build/Mayhem.app
RESOURCES=Mayhem_MayhemCore.bundle

${WRAP:-} swift build -c release --product Mayhem
BIN=$(swift build -c release --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Mayhem" "$APP/Contents/MacOS/Mayhem"
# The notes live in Contents/Resources, where ContentStore looks first. Beside the
# executable they would be unsealed content and break the code signature.
cp -R "$BIN/$RESOURCES" "$APP/Contents/Resources/$RESOURCES"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Mayhem</string>
    <key>CFBundleIdentifier</key>
    <string>app.mayhem.overlay</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Mayhem</string>
    <key>CFBundleDisplayName</key>
    <string>Mayhem</string>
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
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
