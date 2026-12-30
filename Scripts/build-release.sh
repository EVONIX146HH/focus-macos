#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
output=${1:-"$repo/dist"}
expected_version=${2:-}
mkdir -p "$output"
output=$(cd "$output" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/luma-release.XXXXXX")
mountpoint="$work/mounted"
attached=false
cleanup() {
    if [[ "$attached" == true ]]; then
        hdiutil detach "$mountpoint" -quiet || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT

xcodebuild -project "$repo/Focus.xcodeproj" -scheme Focus -configuration Release \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$work/DerivedData" test

xcodebuild -project "$repo/Focus.xcodeproj" -scheme Focus -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/DerivedData" \
    ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO build

built_app="$work/DerivedData/Build/Products/Release/Focus.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$built_app/Contents/Info.plist")
if [[ -n "$expected_version" && "$version" != "$expected_version" ]]; then
    echo "Expected version $expected_version but built $version" >&2
    exit 1
fi

name="Luma-$version-macOS-universal"
dmg="$output/$name.dmg"
zip="$output/$name.zip"
checksums="$output/SHA256SUMS.txt"
if [[ -e "$dmg" || -e "$zip" || -e "$checksums" ]]; then
    echo "Release output already exists. Choose an empty output directory." >&2
    exit 1
fi

mkdir -p "$work/installer" "$work/unzipped" "$mountpoint"
app="$work/installer/Luma.app"
ditto "$built_app" "$app"
ln -s /Applications "$work/installer/Applications"

verify_architectures() {
    local architectures
    architectures=$(lipo -archs "$1")
    if [[ " $architectures " != *" arm64 "* || " $architectures " != *" x86_64 "* ]]; then
        echo "Expected arm64 and x86_64, got $architectures" >&2
        exit 1
    fi
}

codesign --verify --deep --strict "$app"
verify_architectures "$app/Contents/MacOS/Focus"
verify_architectures "$app/Contents/PlugIns/LumaWidgets.appex/Contents/MacOS/LumaWidgets"
hdiutil create -quiet -volname Luma -srcfolder "$work/installer" -fs HFS+ -format UDZO "$dmg"
hdiutil verify -quiet "$dmg"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mountpoint" "$dmg"
attached=true
codesign --verify --deep --strict "$mountpoint/Luma.app"
test "$(readlink "$mountpoint/Applications")" = /Applications
hdiutil detach -quiet "$mountpoint"
attached=false

ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
ditto -x -k "$zip" "$work/unzipped"
codesign --verify --deep --strict "$work/unzipped/Luma.app"
verify_architectures "$work/unzipped/Luma.app/Contents/MacOS/Focus"
verify_architectures "$work/unzipped/Luma.app/Contents/PlugIns/LumaWidgets.appex/Contents/MacOS/LumaWidgets"

(cd "$output" && shasum -a 256 "$name.dmg" "$name.zip" > SHA256SUMS.txt)
echo "Verified release assets in $output"
