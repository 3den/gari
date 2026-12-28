#!/bin/zsh
# Run prepare after the safety review, then notarize only with approval for that digest.
set -euo pipefail
export LC_ALL=C
# mktemp keeps the work directory private. The app itself must be readable after installation.
umask 022

fail() {
    print -ru2 -- "$*"
    exit 1
}

usage() {
    fail $'Usage: scripts/release.sh prepare IDENTITY\n       scripts/release.sh notarize DMG SHA256 PROFILE'
}

digest() {
    shasum -a 256 < "${1:-$image}" | cut -d' ' -f1
}

# Require Apple's Developer ID intermediate and Application leaf on every slice.
requirement='=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
signer=
team=
installer=
package_name='Gari Admin Helper.pkg'
helper_id=work.cleah.Gari.helper
helper_dir=/Library/PrivilegedHelperTools

verify_signature() {
    local file=$1 expected=$2 arch details authority found_team
    local -a slices
    codesign --verify --strict --all-architectures --test-requirement "$requirement" "$file" ||
        fail "Developer ID signature failed for $file"
    if [[ $file == *.dmg ]]; then
        slices=(image)
    else
        slices=(arm64 x86_64)
    fi
    for arch in "${slices[@]}"; do
        if [[ $arch == image ]]; then
            details=$(codesign --display --verbose=4 "$file" 2>&1) || fail "$details"
        else
            details=$(codesign --display --verbose=4 --architecture "$arch" --entitlements - "$file" 2>&1 > "$work/entitlements") || fail "$details"
            [[ ! -s $work/entitlements ]] || fail "Unexpected entitlements in $file ($arch)"
            [[ $details == *'flags='*'(runtime)'* ]] || fail "Hardened runtime missing in $file ($arch)"
        fi
        grep -Fxq "Identifier=$expected" <<< "$details" || fail "Wrong identifier for $file"
        grep -Eq '^Timestamp=.+' <<< "$details" || fail "Missing secure timestamp for $file"
        authority=$(sed -n '/^Authority=/{s/^Authority=//;p;q;}' <<< "$details")
        found_team=$(sed -n 's/^TeamIdentifier=//p' <<< "$details")
        [[ $authority == "Developer ID Application: "*" ($found_team)" && $found_team =~ '^[A-Z0-9]{10}$' ]] ||
            fail "Invalid Developer ID team for $file"
        [[ -n $signer ]] || signer=$authority
        [[ -n $team ]] || team=$found_team
        [[ $authority == "$signer" && $found_team == "$team" ]] || fail "Signer mismatch for $file"
    done
}

helper_hash() {
    local hash
    hash=$(codesign --display --verbose=4 --architecture "$1" "$2" 2>&1 | sed -n 's/^CDHash=//p')
    [[ $hash =~ '^[a-f0-9]{40}$' ]] || fail "No helper code hash for $1"
    print -r -- "$hash"
}

build_installer() {
    local payload="$work/payload" info="$1/Contents/Info.plist"
    local package="$1/Contents/Resources/$package_name" helper="$1/Contents/MacOS/GariHelper"
    verify_signature "$helper" "$helper_id"
    installer=$(security find-identity -v -p basic | awk -F'"' -v team="$team" '
        $2 ~ /^Developer ID Installer: / && $2 ~ (" \\(" team "\\)$") {print $2}')
    [[ -n $installer && $installer != *$'\n'* ]] || fail "Expected one Developer ID Installer identity for team $team"
    mkdir "$payload"
    cp "$helper" "$payload/$helper_id"
    chmod 755 "$payload/$helper_id"
    pkgbuild --root "$payload" --install-location "$helper_dir" --identifier "$helper_id" \
        --version "$(plutil -extract CFBundleVersion raw "$info")" --ownership recommended \
        --sign "$installer" --timestamp "$package" || fail "Could not build the signed helper installer"
    # The application signature seals these values together with the installer.
    plutil -insert GariInstallerSigner -string "$installer" "$info"
    plutil -insert GariInstallerSHA256 -string "$(digest "$package")" "$info"
    plutil -insert GariHelperArm64 -string "$(helper_hash arm64 "$helper")" "$info"
    plutil -insert GariHelperX86_64 -string "$(helper_hash x86_64 "$helper")" "$info"
}

verify_installer() {
    local info="$1/Contents/Info.plist" package="$1/Contents/Resources/$package_name"
    local helper="$1/Contents/MacOS/GariHelper" details found dir payload files_in_bom arm intel hash
    [[ -f $package && ! -L $package ]] || fail "Missing or linked installer"
    hash=$(digest "$package")
    arm=$(helper_hash arm64 "$helper")
    intel=$(helper_hash x86_64 "$helper")
    [[ $hash =~ '^[a-f0-9]{64}$' && $(plutil -extract GariInstallerSHA256 raw "$info") == "$hash" &&
       $(plutil -extract GariHelperArm64 raw "$info") == "$arm" &&
       $(plutil -extract GariHelperX86_64 raw "$info") == "$intel" ]] ||
        fail "Helper or installer does not match the signed app"
    details=$(pkgutil --check-signature "$package") || fail "Invalid installer signature"
    found=$(sed -n 's/^[[:space:]]*1\. //p' <<< "$details")
    [[ $details == *'Status: signed by a developer certificate issued by Apple for distribution'* &&
       $details == *'Signed with a trusted timestamp on:'* &&
       $found == "Developer ID Installer: "*" ($team)" && $found == "$(plutil -extract GariInstallerSigner raw "$info")" &&
       ( -z $installer || $found == "$installer" ) ]] || fail "Unexpected installer signer or timestamp"
    installer=$found

    dir="$(mktemp -d "$work/check.XXXXXXXX")/package"
    pkgutil --expand-full "$package" "$dir" || fail "Cannot inspect helper installer"
    payload="$dir/Payload/$helper_id"
    # pkgbuild can record AppleDouble metadata which macOS folds into the one installed file.
    files_in_bom=$(lsbom -f "$dir/Bom" | cut -f1-3 | awk -v metadata="./._$helper_id" '$1 != metadata')
    local -a entries=("$dir"/*(DN)) files=("$dir"/Payload/*(DN))
    [[ ${#entries} == 3 && ${#files} == 1 && -f $payload && ! -L $payload &&
       $(xmllint --nonet --xpath "boolean(/pkg-info[@install-location='$helper_dir' and @identifier='$helper_id' and @auth='root' and @relocatable='false' and not(scripts)])" "$dir/PackageInfo") == true &&
       $files_in_bom == "./$helper_id"$'\t100755\t0/0' ]] ||
        fail "Unexpected helper installer contents, destination or permissions"
    cmp -s "$helper" "$payload" || fail "Installer payload differs from the signed helper"
}

verify_app() {
    local app=$1 bin="$1/Contents/MacOS" binary arches
    [[ -f $app/Contents/Info.plist && -f $app/Contents/Resources/AppIcon.icns &&
       -f $app/Contents/Resources/LICENSE && -f $app/Contents/Resources/BRANDING.md ]] ||
        fail "Missing Gari bundle resources"
    for binary in "$bin/Gari" "$bin/GariHelper"; do
        [[ -f $binary && ! -L $binary ]] || fail "Missing or linked executable: $binary"
        arches=$(lipo -archs "$binary")
        [[ $arches == 'arm64 x86_64' || $arches == 'x86_64 arm64' ]] || fail "Expected arm64 and x86_64 in $binary, got $arches"
    done
    verify_signature "$bin/GariHelper" "$helper_id"
    verify_signature "$app" work.cleah.Gari
    verify_installer "$app"
}

verify_image() {
    local mount="$work/mount" format
    verify_signature "$image" work.cleah.Gari.dmg
    format=$(hdiutil imageinfo -plist "$image" | plutil -extract Format raw -)
    [[ $format == UDZO ]] || fail "Expected a read-only UDZO disk image"
    mkdir -p "$mount"
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$image" >/dev/null
    mounted=$mount
    local -a entries=("$mount"/*(N))
    [[ ${#entries} == 2 && -d $mount/Gari.app && ! -L $mount/Gari.app && $(readlink "$mount/Applications") == /Applications ]] ||
        fail "Expected Gari.app and the Applications link"
    verify_app "$mount/Gari.app"
    if [[ $1 == stapled ]]; then
        spctl --assess --type open --context context:primary-signature -vv "$image" || fail "Gatekeeper rejected the DMG"
        spctl --assess --type execute -vv "$mount/Gari.app" || fail "Gatekeeper rejected Gari.app"
        spctl --assess --type install -vv "$mount/Gari.app/Contents/Resources/$package_name" ||
            fail "Gatekeeper rejected the helper installer"
    fi
    hdiutil detach "$mount" >/dev/null
    mounted=
}

prepare() {
    local identity=$1 fingerprint arch app="$work/volume/Gari.app"
    local -a bins
    fingerprint=$(security find-identity -v -p codesigning | awk -F'"' -v requested="$identity" '
        $2 ~ /^Developer ID Application: / {
            split($1, fields, " ")
            if ($2 == requested || fields[2] == toupper(requested)) print fields[2]
        }')
    [[ -n $fingerprint ]] || fail "No valid Developer ID Application identity matches"
    [[ $fingerprint =~ '^[A-Fa-f0-9]{40}$' ]] || fail "Ambiguous signing identity, use the certificate fingerprint"
    requirement+=" and certificate leaf = H\"$fingerprint\""

    source scripts/bundle.sh
    for arch in arm64 x86_64; do
        swift build -c release --arch "$arch" --product GariHelper
        bins+=("$(swift build -c release --arch "$arch" --show-bin-path)")
    done
    mkdir "$work/bin"
    lipo -create "$bins[1]/GariHelper" "$bins[2]/GariHelper" -output "$work/bin/GariHelper"
    assemble_bundle "$app" "$work/bin" "$work/AppIcon.iconset"
    codesign --force --sign "$fingerprint" --timestamp --options runtime --identifier "$helper_id" "$app/Contents/MacOS/GariHelper" ||
        fail "Could not sign GariHelper"
    build_installer "$app"
    for arch in arm64 x86_64; do
        link_app "$app" release --arch "$arch"
    done
    lipo -create "$bins[1]/Gari" "$bins[2]/Gari" -output "$app/Contents/MacOS/Gari"
    codesign --force --sign "$fingerprint" --timestamp --options runtime --identifier work.cleah.Gari "$app" ||
        fail "Could not sign Gari.app"
    verify_app "$app"
    ln -s /Applications "$work/volume/Applications"
    hdiutil create -quiet -format UDZO -volname Gari -srcfolder "$work/volume" "$image"
    codesign --sign "$fingerprint" --timestamp --identifier work.cleah.Gari.dmg "$image" || fail "Could not sign DMG"
    verify_image prepared
}

notarize() {
    local source_image=$1 expected=$2 profile=$3 response submission state result=0
    cp "$source_image" "$image"
    chmod u+w "$image"
    [[ $(digest) == "${expected:l}" ]] || fail "SHA-256 mismatch, review the image again"
    verify_image prepared
    [[ $(digest) == "${expected:l}" ]] || fail "Image changed during verification"
    response=$(xcrun notarytool submit "$image" --keychain-profile "$profile" --output-format json) || result=$?
    submission=$(plutil -extract id raw - <<< "$response" 2>/dev/null) ||
        fail "Submission status unknown. Check xcrun notarytool history --keychain-profile ${(q)profile} before retrying"
    print -r -- "Submission ID: $submission"
    print -r -- "Check: xcrun notarytool info $submission --keychain-profile ${(q)profile}"
    print -r -- "Log: xcrun notarytool log $submission --keychain-profile ${(q)profile}"
    (( result == 0 )) || fail "Upload failed or interrupted. Status unknown."
    response=$(xcrun notarytool wait "$submission" --keychain-profile "$profile" --timeout 1h --output-format json) || result=$?
    state=$(plutil -extract status raw - <<< "$response" 2>/dev/null) || fail "Status unknown. Wait failed or interrupted."
    print -r -- "Status: $state"
    [[ $result == 0 && $state == Accepted ]] || fail "Notarization incomplete"
    [[ $(plutil -extract id raw - <<< "$response") == "$submission" ]] || fail "Unexpected submission ID"
    [[ $(digest) == "${expected:l}" ]] || fail "Image changed while waiting"
    xcrun stapler staple "$image" || fail "Stapling failed"
    xcrun stapler validate "$image" || fail "Ticket validation failed"
    verify_image stapled
}

case ${1:-} in
    prepare) [[ $# == 2 && -n $2 ]] || usage ;;
    notarize)
        [[ $# == 4 && -f $2 && $2 == *.dmg && $3 =~ '^[a-fA-F0-9]{64}$' && -n $4 && $4 != -* ]] || usage
        original=${2:A} ;;
    *) usage ;;
esac

cd "${0:A:h}/.."
for tool in codesign hdiutil pkgbuild pkgutil lsbom xmllint; do
    command -v "$tool" >/dev/null || fail "Missing $tool"
done
for tool in notarytool stapler; do
    xcrun --find "$tool" >/dev/null || fail "Missing $tool"
done

mkdir -p build
work=$(mktemp -d "$PWD/build/release.XXXXXXXX")
image="$work/Gari.dmg"
mounted=
trap 'if [[ -n $mounted ]]; then hdiutil detach "$mounted" >/dev/null; fi' EXIT
trap 'fail "Interrupted. If submission began, check xcrun notarytool history before retrying."' INT TERM
if [[ $1 == prepare ]]; then
    prepare "$2"
    outcome="Prepared for review. No submission made."
else
    notarize "$original" "$3" "$4"
    outcome="Notarization and validation passed."
fi
checksum=$(digest)
print -r -- "$outcome"
print -r -- "Signer: $signer"
print -r -- "Installer: $installer"
print -r -- "DMG: $image"
print -r -- "SHA-256: $checksum"
