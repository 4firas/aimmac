#!/bin/bash
# Package an already built, signed app. Signing and compilation belong to build.sh.
set -euo pipefail
export LC_ALL=C
[[ $# == 2 ]] || { echo "Usage: scripts/package.sh /path/to/Aimmy.app OUTPUT_DIRECTORY" >&2; exit 1; }
app=$(cd "$1" && pwd -P)
[[ ${app##*/} == Aimmy.app ]] || { echo "Expected an Aimmy.app bundle" >&2; exit 1; }
mkdir -p "$2"
out=$(cd "$2" && pwd -P)
archive=Aimmy-macOS-arm64.zip
for name in "$archive" "$archive.sha256"; do
    if [[ -e "$out/$name" || -L "$out/$name" ]]; then
        echo "Move the previous $name aside before packaging." >&2
        exit 1
    fi
done

stage=$(mktemp -d "${TMPDIR:-/tmp}/AimmyPackage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
if [[ -n $(find "$app" ! -type d ! -type f -print -quit) ]]; then
    echo "Expected a self-contained bundle of regular files and directories." >&2
    exit 1
fi
# Omit extended attributes, local UID/GID, Finder metadata and unrelated dotfiles.
(cd "${app%/*}" && /usr/bin/zip -X -qr "$stage/$archive" Aimmy.app -x '*/.*')
cd "$stage"
/usr/bin/tar -xf "$archive"
/usr/bin/codesign --verify --deep --strict --arch arm64 Aimmy.app
for binary in Aimmy.app/Contents/MacOS/{Aimmy,aimmy-cli} Aimmy.app/Contents/Frameworks/libonnxruntime.1.dylib; do
    /usr/bin/codesign --verify --strict --arch arm64 "$binary"
    # The official runtime contains its own CI paths. Check it for our home only.
    pattern=/Users/
    if [[ "$binary" == *.dylib ]]; then pattern="$HOME/"; fi
    if grep -aqF "$pattern" "$binary"; then
        echo "Local build paths remain in $binary. Repackage from scripts/build.sh." >&2
        exit 1
    fi
done
/usr/bin/shasum -a 256 "$archive" > "$archive.sha256"
cp -Xn "$archive" "$archive.sha256" "$out/"
(cd "$out" && /usr/bin/shasum -a 256 -c "$archive.sha256")
