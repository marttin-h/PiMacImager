#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(bash scripts/git-version.sh)
root="$PWD/.build"
mkdir -p "$root/distribution"
if [[ "${1:-}" != --skip-build ]]; then
    Tests/run.sh
    xcodebuild -project PiMacImagerNative.xcodeproj -scheme PiMacImagerNative \
        "RELEASE_TAG=$version" "ARCHS=arm64 x86_64" ONLY_ACTIVE_ARCH=NO -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$root" build
fi
app="${APP_PATH:-$root/Build/Products/Release/PiMacImagerNative.app}"
archs=$(lipo -archs "$app/Contents/MacOS/PiMacImagerNative")
for arch in arm64 x86_64; do
    [[ " $archs " == *" $arch "* ]] || { echo "Missing architecture: $arch" >&2; exit 1; }
done
codesign --verify --deep --strict "$app"
for document in LICENSE NOTICE; do
    cmp "$document" "$app/Contents/Resources/$document"
done
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" = "$version"
stage=$(mktemp -d "$root/pack.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/files"
ditto "$app" "$stage/files/PiMacImagerNative.app"
ln -s /Applications "$stage/files/Applications"
name="PiMacImager-$version.dmg"
hdiutil makehybrid -hfs -hfs-volume-name "PiMac Imager $version" -o "$stage/master.dmg" "$stage/files"
hdiutil convert "$stage/master.dmg" -format UDZO -o "$stage/$name"
hdiutil verify "$stage/$name"
mv "$stage/$name" "$root/distribution/$name"
(cd "$root/distribution" && shasum -a 256 "$name" > "$name.sha256")
echo "$root/distribution/$name"
