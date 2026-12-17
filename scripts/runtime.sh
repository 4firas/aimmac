#!/bin/bash
# Fetch the official Apple Silicon ONNX Runtime SDK. No Python packages or global installs.
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.32.0
archive="onnxruntime-osx-arm64-$version"
sha256=8ddca23f532b9d4fbb279ba9b08dab6c0ac94fdc9aec2eb44a1db7049216c043
libsha=51c5a25a3dfafd74f62f403e6e0dc7881d97c0e627c703a4d9548c5677abc8fd
check_library() {
    echo "$libsha  $1/lib/libonnxruntime.$version.dylib" | shasum -a 256 --check --status
}
if [[ $(uname -m) != arm64 ]]; then
    echo "Run in an Apple Silicon terminal, with Rosetta disabled." >&2
    exit 1
fi
if [[ -f Vendor/ort/include/onnxruntime_cxx_api.h && -f Vendor/ort/lib/libonnxruntime.$version.dylib ]] &&
    check_library Vendor/ort && [[ -e Vendor/ort/lib/libonnxruntime.dylib && -e Vendor/ort/lib/libonnxruntime.1.dylib ]]; then
    exit 0
fi
mkdir -p Vendor
tmp=$(mktemp -d Vendor/.ort-XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
curl --fail --location --retry 3 --proto '=https' \
    "https://github.com/microsoft/onnxruntime/releases/download/v$version/$archive.tgz" -o "$tmp/ort.tgz"
echo "$sha256  $tmp/ort.tgz" | shasum -a 256 -c -
tar -xzf "$tmp/ort.tgz" -C "$tmp" "$archive/include" "$archive/LICENSE" \
    "$archive/ThirdPartyNotices.txt" "$archive/lib/libonnxruntime.$version.dylib"
check_library "$tmp/$archive"
for link in libonnxruntime.dylib libonnxruntime.1.dylib; do
    ln -s "libonnxruntime.$version.dylib" "$tmp/$archive/lib/$link"
done
if [[ -d Vendor/ort ]]; then
    # Only replace our generated SDK directory.
    [[ -f Vendor/ort/include/onnxruntime_cxx_api.h ]] || { echo "Unknown contents in Vendor/ort" >&2; exit 1; }
    mv Vendor/ort "$tmp/previous"
fi
mv "$tmp/$archive" Vendor/ort
