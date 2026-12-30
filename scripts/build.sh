#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/runtime.sh
swift build -c release
bin="$(swift build -c release --show-bin-path)"
destination="${1:-$PWD/.build/Aimmy.app}"
if [[ -e "$destination" || -L "$destination" ]]; then
    echo "Destination exists. Choose a new path ending in .app or move the previous build aside." >&2
    exit 1
fi
[[ "$destination" == *.app ]] || { echo "Use a destination ending in .app" >&2; exit 1; }
mkdir -p "$(dirname "$destination")"
# A file provider can attach Finder data to an app while codesign is sealing it.
# Stage on the local temporary volume so even synced source trees build reliably.
stage="$(mktemp -d "${TMPDIR:-/tmp}/AimmyBuild.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Aimmy.app"
contents="$app/Contents"
mkdir -p "$contents"/{MacOS,Frameworks,Resources} "$stage/Aimmy.iconset"
cp -X Resources/Info.plist "$contents/"
plutil -lint "$contents/Info.plist"
cp -X Resources/{AIOv10.onnx,Catalog.json,NOTICES.txt,MODEL-AGPL-3.0.txt} LICENSE "$contents/Resources/"
cp -X Vendor/ort/LICENSE "$contents/Resources/ONNX-LICENSE.txt"
cp -X Vendor/ort/ThirdPartyNotices.txt "$contents/Resources/"
swift scripts/icon.swift "$stage/Aimmy.iconset"
iconutil -c icns "$stage/Aimmy.iconset" -o "$contents/Resources/Aimmy.icns"
lib="$contents/Frameworks/libonnxruntime.1.dylib"
cp -XL Vendor/ort/lib/libonnxruntime.1.dylib "$lib"
codesign --force --sign - "$lib"
for item in Aimmy aimmy-cli; do
    binary="$contents/MacOS/$item"
    cp -X "$bin/$item" "$binary"
    # SwiftPM leaves the local checkout path in its debugging symbols.
    /usr/bin/codesign --remove-signature "$binary"
    xcrun strip -S -x "$binary"
    # Remove development search paths before ad-hoc signing. Keep the bundled runtime first.
    while IFS= read -r search; do
        case "$search" in
            /usr/lib/swift|@executable_path/../Frameworks) ;;
            *) install_name_tool -delete_rpath "$search" "$binary" ;;
        esac
    done < <(otool -l "$binary" | awk '/cmd LC_RPATH/ {getline; getline; sub(/^ *path /,""); sub(/ \(offset [0-9]+\)$/,""); print}')
    codesign --force --sign - "$binary"
done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
"$contents/MacOS/aimmy-cli" inspect >/dev/null
mv "$app" "$destination"
echo "Built $destination"
