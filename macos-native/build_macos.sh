#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
VERSION="${1:-2.2.11}"
ARCH_MODE="${2:-native}" # "native" | "universal"

cd "$SCRIPT_DIR"

echo "-> Building Xiao Audio Stage macOS Native v${VERSION} (${ARCH_MODE})..."
if [[ "$ARCH_MODE" == "universal" ]]; then
    swift build -c release --arch arm64 --arch x86_64
    BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/XiaoAudioStage"
else
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)/XiaoAudioStage"
fi

DIST_DIR="$SCRIPT_DIR/dist"
APP_DIR="$DIST_DIR/Xiao Audio Stage.app"
ZIP_PATH="$DIST_DIR/XiaoAudioStage_Mac.zip"
DMG_PATH="$DIST_DIR/XiaoAudioStage_Mac.dmg"

rm -rf "$APP_DIR" "$ZIP_PATH" "$DMG_PATH"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/XiaoAudioStage"
chmod +x "$APP_DIR/Contents/MacOS/XiaoAudioStage"

if [[ -f "$SCRIPT_DIR/../src-tauri/icons/icon.icns" ]]; then
    cp "$SCRIPT_DIR/../src-tauri/icons/icon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
if [[ -f "$SCRIPT_DIR/../src-tauri/icons/128x128@2x.png" ]]; then
    cp "$SCRIPT_DIR/../src-tauri/icons/128x128@2x.png" "$APP_DIR/Contents/Resources/AppLogo.png"
fi

cat << EOF > "$APP_DIR/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Xiao Audio Stage</string>
    <key>CFBundleDisplayName</key>
    <string>Xiao Audio Stage</string>
    <key>CFBundleIdentifier</key>
    <string>com.xiao.audiostage.native</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleExecutable</key>
    <string>XiaoAudioStage</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Xiao Audio Stage Set</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.xiao.audiostage.xas</string>
            </array>
        </dict>
    </array>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.xiao.audiostage.xas</string>
            <key>UTTypeDescription</key>
            <string>Xiao Audio Stage Set</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.json</string>
                <string>public.data</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>xas</string>
                </array>
                <key>public.mime-type</key>
                <array>
                    <string>application/x-xiao-audio-stage</string>
                </array>
            </dict>
        </dict>
    </array>
</dict>
</plist>
EOF

# Ad-hoc sign bundle so Gatekeeper / self-updater behaves consistently
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

# Create ZIP for in-app 1-click auto-updater (ditto preserves macOS bundle attributes)
/usr/bin/ditto -c -k --keepParent "$APP_DIR" "$ZIP_PATH"

# Create DMG installer
hdiutil create -volname "Xiao Audio Stage" -srcfolder "$APP_DIR" -ov -format UDZO "$DMG_PATH" >/dev/null

# Register with LaunchServices locally
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR" >/dev/null 2>&1 || true

echo "✅ Built macOS Native bundles:"
ls -lh "$APP_DIR/Contents/MacOS/XiaoAudioStage" "$ZIP_PATH" "$DMG_PATH"
