#!/bin/zsh
# Assembles build/HD Janitor.app from the release build.
set -euo pipefail
cd "${0:A:h}/.."

name="HD Janitor"
identifier="work.cleah.HDJanitor"
app="build/$name.app"

swift build -c release --product HDJanitor
swift build -c release --product HDJanitorHelper
bin="$(swift build -c release --show-bin-path)"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/HDJanitor" "$app/Contents/MacOS/HDJanitor"
# Admin mode starts the helper beside the app's executable through sudo.
cp "$bin/HDJanitorHelper" "$app/Contents/MacOS/HDJanitorHelper"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundleDisplayName</key><string>$name</string>
    <key>CFBundleIdentifier</key><string>$identifier</string>
    <key>CFBundleExecutable</key><string>HDJanitor</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSDesktopFolderUsageDescription</key><string>HD Janitor reads file sizes and dates in your Desktop folder to find unused items. It changes nothing.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>HD Janitor reads file sizes and dates in your Documents folder to find unused items. It changes nothing.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>HD Janitor reads file sizes and dates in your Downloads folder to find unused items. It changes nothing.</string>
</dict>
</plist>
PLIST

# An ad hoc signature needs no certificate. It seals Info.plist, so macOS knows the app by its identifier.
# The helper is signed first, so that the app's signature seals it too.
codesign --force --sign - --identifier "$identifier.helper" "$app/Contents/MacOS/HDJanitorHelper"
codesign --force --sign - --identifier "$identifier" "$app"
echo "Built $app"
