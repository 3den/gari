#!/bin/zsh
# Release preparation shares bundle assembly and the final link.
set -euo pipefail

assemble_bundle() {
    local app=$1 bin=$2 iconset=$3 name=Gari identifier=work.cleah.Gari size icon
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp LICENSE BRANDING.md "$app/Contents/Resources/"
    cp "$bin/GariHelper" "$app/Contents/MacOS/GariHelper"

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
    <key>CFBundleShortVersionString</key><string>0.1.1</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSDesktopFolderUsageDescription</key><string>Gari reads file sizes and dates in your Desktop folder to find unused items. It changes nothing.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>Gari reads file sizes and dates in your Documents folder to find unused items. It changes nothing.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>Gari reads file sizes and dates in your Downloads folder to find unused items. It changes nothing.</string>
</dict>
</plist>
PLIST
}

# Bind the signed helper to the running executable. A fresh linker argument forces SwiftPM to relink on updates.
link_app() {
    local app=$1 kind=$2 binding hash
    shift 2
    hash=$(shasum -a 256 < "$app/Contents/MacOS/GariHelper" | cut -d' ' -f1)
    [[ $hash =~ '^[a-f0-9]{64}$' ]] || return 1
    binding=$(mktemp "$PWD/build/helper.XXXXXXXX")
    printf '%s:%s' "$kind" "$hash" > "$binding"
    swift build -c release --product Gari "$@" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __gari_helper -Xlinker "$binding"
    rm -f "$binding"
}

if [[ $ZSH_EVAL_CONTEXT == toplevel ]]; then
    cd "${0:A:h}/.."
    swift build -c release --product GariHelper
    app=build/Gari.app
    rm -rf "$app"
    bin=$(swift build -c release --show-bin-path)
    assemble_bundle "$app" "$bin" build/AppIcon.iconset

    # Development stays ad hoc, including machines with a release identity.
    codesign --force --sign - --options runtime --identifier work.cleah.Gari.helper "$app/Contents/MacOS/GariHelper"
    link_app "$app" local
    cp "$bin/Gari" "$app/Contents/MacOS/Gari"
    codesign --force --sign - --options runtime --identifier work.cleah.Gari "$app"
    codesign --verify --strict --deep "$app"
    echo "Built $app"
fi
