#!/bin/zsh
# Builds dist/SilenceCutter.app from the release binary: icon, bundle,
# Info.plist, code signature (Developer ID if present, ad-hoc otherwise).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="2.0"
APP="dist/SilenceCutter.app"

echo "==> release build"
swift build -c release

echo "==> icon"
mkdir -p dist/AppIcon.iconset
swift Scripts/make-icon.swift dist/AppIcon-1024.png
for px in 16 32 128 256 512; do
    sips -z $px $px dist/AppIcon-1024.png --out "dist/AppIcon.iconset/icon_${px}x${px}.png" >/dev/null
    px2=$((px * 2))
    sips -z $px2 $px2 dist/AppIcon-1024.png --out "dist/AppIcon.iconset/icon_${px}x${px}@2x.png" >/dev/null
done
iconutil -c icns dist/AppIcon.iconset -o dist/AppIcon.icns

echo "==> bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/SilenceCutterApp "$APP/Contents/MacOS/SilenceCutter"
cp dist/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>SilenceCutter</string>
    <key>CFBundleDisplayName</key><string>SilenceCutter</string>
    <key>CFBundleExecutable</key><string>SilenceCutter</string>
    <key>CFBundleIdentifier</key><string>dev.sankew.SilenceCutter</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© 2026 Sankeshwar Sivakumar</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Movie</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.movie</string>
                <string>public.mpeg-4</string>
                <string>com.apple.quicktime-movie</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "==> sign"
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | grep -o '"Developer ID Application[^"]*"' | head -1 | tr -d '"' || true)
if [[ -n "${IDENTITY}" ]]; then
    echo "    using: ${IDENTITY}"
    codesign --force --options runtime --sign "${IDENTITY}" "$APP"
else
    echo "    no Developer ID found — ad-hoc signing (fine for this Mac)"
    codesign --force --sign - "$APP"
fi
codesign --verify --deep "$APP" && echo "    signature OK"

rm -rf dist/AppIcon.iconset dist/AppIcon-1024.png
echo "==> done: $APP"
