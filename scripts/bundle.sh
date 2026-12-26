#!/bin/zsh
# Assembles build/Gari.app from the release build.
set -euo pipefail
cd "${0:A:h}/.."

name="Gari"
identifier="work.cleah.Gari"
app="build/$name.app"

swift build -c release --product Gari
swift build -c release --product GariHelper
bin="$(swift build -c release --show-bin-path)"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp LICENSE BRANDING.md "$app/Contents/Resources/"
cp "$bin/Gari" "$app/Contents/MacOS/Gari"
# Admin mode starts the helper beside the app's executable through sudo.
cp "$bin/GariHelper" "$app/Contents/MacOS/GariHelper"

iconset="build/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    icon="$iconset/icon_${size}x${size}"
    sips -Z "$size" Resources/AppIcon.png --out "$icon.png" >/dev/null
    sips -Z "$((size * 2))" Resources/AppIcon.png --out "$icon@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundleDisplayName</key><string>$name</string>
    <key>CFBundleIdentifier</key><string>$identifier</string>
    <key>CFBundleExecutable</key><string>Gari</string>
    <key>CFBundleIconFile</key><string>AppIcon.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSDesktopFolderUsageDescription</key><string>Gari reads file sizes and dates in your Desktop folder to find unused items. It changes nothing.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>Gari reads file sizes and dates in your Documents folder to find unused items. It changes nothing.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>Gari reads file sizes and dates in your Downloads folder to find unused items. It changes nothing.</string>
</dict>
</plist>
PLIST

# An ad hoc signature needs no certificate. It seals Info.plist, so macOS knows the app by its identifier.
# The helper is signed first, so that the app's signature seals it too.
codesign --force --sign - --identifier "$identifier.helper" "$app/Contents/MacOS/GariHelper"
codesign --force --sign - --identifier "$identifier" "$app"
echo "Built $app"
