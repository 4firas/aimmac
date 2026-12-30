#!/bin/bash
# Install the prebuilt Apple Silicon app with macOS system tools only.
# Keep this script self-contained so it can run directly from a pinned Git tag.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
umask 077

fail() { printf 'Aimmy installation stopped. %s\n' "$*" >&2; exit 1; }

download() {
    /usr/bin/curl -q --fail --silent --show-error --location --proto '=https' \
        --connect-timeout 20 --retry 3 --max-filesize "$2" --output "$stage/$1" "$base/$1" ||
        fail "Could not download $1. Check your connection and try again."
}

read_key() { /usr/bin/plutil -extract "$2" raw -o - "$1/Contents/Info.plist"; }

check_app() {
    local app=$1 contents="$1/Contents" item strict=$2
    [[ -d "$app" && ! -L "$app" && -f "$contents/Info.plist" ]] || return 1
    [[ $(read_key "$app" CFBundleIdentifier) == com.4firas.AimmyMac &&
       $(read_key "$app" CFBundleExecutable) == Aimmy &&
       $(read_key "$app" CFBundlePackageType) == APPL &&
       -s "$contents/Resources/AIOv10.onnx" && -s "$contents/Resources/Catalog.json" ]] || return 1
    /usr/bin/codesign --verify --deep "$strict" --arch arm64 "$app" || return 1
    for item in "$contents"/MacOS/{Aimmy,aimmy-cli} "$contents/Frameworks/libonnxruntime.1.dylib"; do
        [[ -f "$item" && -x "$item" && ! -L "$item" ]] || return 1
        /usr/bin/codesign --verify "$strict" --arch arm64 "$item" || return 1
    done
}

cleanup() {
    if [[ -n "$backup" && -d "$backup/Aimmy.app" && ! -e "$target" && ! -L "$target" ]]; then
        mv "$backup/Aimmy.app" "$target" || printf 'Previous copy saved in %s\n' "$backup" >&2
    fi
    if [[ -n "$backup" ]]; then rmdir "$backup" 2>/dev/null || true; fi
    if [[ -n "$ready" ]]; then rm -rf "$ready"; fi
    rm -rf "$stage"
    if [[ "$locked" == yes ]]; then rmdir "$lock" || true; fi
}

install_aimmy() {
    version=0.2.0
    base="https://github.com/4firas/aimmac/releases/download/v$version"
    archive=Aimmy-macOS-arm64.zip
    [[ $(uname -s) == Darwin && $(sysctl -n hw.optional.arm64 2>/dev/null) == 1 ]] ||
        fail "Aimmy needs a Mac with Apple silicon."
    macos=$(sw_vers -productVersion)
    [[ ${macos%%.*} -ge 14 ]] || fail "Aimmy requires macOS 14 or later."
    [[ $EUID -ne 0 && ${HOME:-} == /* && "$HOME" != / ]] ||
        fail "Run as your usual Mac user without sudo."
    apps="$HOME/Applications"
    target="$apps/Aimmy.app"
    lock="$apps/.Aimmy-install.lock"
    [[ ! -L "$apps" ]] || fail "Your Applications folder is a symbolic link. Install manually."
    mkdir -p "$apps"
    backup=
    ready=
    locked=no
    # File providers can add Finder data to files in synced folders on extraction.
    stage=$(mktemp -d "${TMPDIR:-/tmp}/Aimmy-install.XXXXXXXX")
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM

    printf 'Downloading Aimmy %s for Apple silicon…\n' "$version"
    download "$archive.sha256" 1024
    download "$archive" 268435456
    expected=$(awk -v name="$archive" 'NR == 1 && NF == 2 && $2 == name { print $1 }' "$stage/$archive.sha256")
    actual=$(shasum -a 256 < "$stage/$archive" | awk '{print $1}')
    [[ "$expected" =~ ^[a-f0-9]{64}$ && "$expected" == "$actual" ]] ||
        fail "The download failed its SHA-256 check. Try again."

    # Inspect all paths and entry types before extracting. No links or special files.
    /usr/bin/tar -tf "$stage/$archive" | awk '
        !/^Aimmy[.]app\// || /\\/ || /\/[.][.]?(\/|$)/ || seen[$0]++ { exit 1 }
        END { if (!NR) exit 1 }
    ' || fail "The ZIP has an unexpected layout."
    /usr/bin/tar -tvf "$stage/$archive" | awk '!/^[-d]/ {exit 1}' ||
        fail "The ZIP contains unexpected links or special files."
    /usr/bin/tar -xf "$stage/$archive" -C "$stage" || fail "Could not unpack the ZIP."
    new="$stage/Aimmy.app"
    check_app "$new" --strict || fail "The downloaded app is incomplete or its signature is invalid."
    [[ $(read_key "$new" CFBundleShortVersionString) == "$version" ]] ||
        fail "The app does not match release v$version."

    # Finish any cross-volume transfer before touching the destination. Both
    # the backup and the final rename now take place inside ~/Applications.
    ready=$(mktemp -d "$apps/.Aimmy-install.XXXXXXXX")
    mv "$new" "$ready/Aimmy.app" || fail "Could not stage the app in your Applications folder."
    new="$ready/Aimmy.app"
    # Synced folders can add Finder tags after the full strict check above.
    check_app "$new" --strict=symlinks || fail "The staged app failed signature verification."
    mkdir "$lock" 2>/dev/null || fail "Another installation is in progress."
    locked=yes
    if [[ -e "$target" || -L "$target" ]]; then
        check_app "$target" --strict=symlinks || fail "Move the existing item at $target aside first."
        old=$(read_key "$target" CFBundleShortVersionString)
        if [[ "$old" == "$version" ]] && diff -qr "$target" "$new" >/dev/null; then
            printf 'Aimmy %s is already installed in %s.\n' "$version" "$apps"
            return
        fi
        [[ "$old" == 0.1.0 || "$old" == "$version" ]] ||
            fail "An unrecognised or newer Aimmy is already installed. Move it aside first."
        # lsof can return nonzero when only one of the two files is open.
        if [[ -n $(/usr/sbin/lsof -t "$target/Contents/MacOS/Aimmy" "$target/Contents/MacOS/aimmy-cli" 2>/dev/null || true) ]]; then
            fail "Quit Aimmy before upgrading, then try again."
        fi
        backup=$(mktemp -d "$apps/Aimmy Backup.XXXXXXXX")
        mv "$target" "$backup/Aimmy.app"
    fi
    mv "$new" "$target" || fail "Could not install the new app."
    printf 'Installed Aimmy %s. Open %s in Finder.\n' "$version" "$target"
    if [[ -n "$backup" ]]; then printf 'Your previous app is in %s.\n' "$backup"; fi
}

install_aimmy
