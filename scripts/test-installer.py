"""Local release checks, with a fake home, no network, and no app launches.

python3 scripts/test-installer.py PATH_TO_0.1.0_ZIP [--release PATH_TO_0.2.0_ZIP]
Optionally use --scratch to choose where temporary homes are created.
"""
import argparse
from contextlib import contextmanager
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
ARCHIVE = "Aimmy-macOS-arm64.zip"
SCRIPT = (HERE / "install.sh").read_text()
# Substitute only the transport. The real installer takes no URL or target overrides.
assert SCRIPT.count("/usr/bin/curl ") == 1
MOCKED = r'''
mock_download() {
    while [[ $# -gt 0 && $1 != --output ]]; do shift; done
    [[ $# == 3 && "$3" == "https://github.com/4firas/aimmac/releases/download/v0.2.0/${2##*/}" ]] || return 1
    cp -X "$FIXTURES/${2##*/}" "$2"
}
''' + SCRIPT.replace("/usr/bin/curl ", "mock_download ")


def run(*args):
    subprocess.run(args, check=True)


@contextmanager
def signed_fixture(old, release):
    # Signing happens in the system temp directory, outside file-provider folders.
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        if release:
            yield release
            return
        run("/usr/bin/tar", "-xf", old, "-C", root)
        app = root / "Aimmy.app"
        contents = app / "Contents"
        run("cp", "-X", HERE.parent / "Resources/Info.plist", contents / "Info.plist")
        for binary in (contents / "MacOS").iterdir():
            run("codesign", "--remove-signature", binary)
            run("xcrun", "strip", "-S", "-x", binary)
            run("codesign", "--force", "--sign", "-", binary)
        run("codesign", "--force", "--sign", "-", app)
        run(HERE / "package.sh", app, root / "release")
        yield root / "release" / ARCHIVE


def version(app):
    return plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]


def check(old, release, root):
    fixtures = root / "fake GitHub"
    fixtures.mkdir()
    archive = fixtures / ARCHIVE
    checksum = fixtures / (ARCHIVE + ".sha256")
    shutil.copyfile(release, archive)
    shutil.copyfile(Path(str(release) + ".sha256"), checksum)
    good_hash = checksum.read_bytes()

    def install(home, expected, success=True, script=MOCKED):
        assert home.parent == root
        home.mkdir(exist_ok=True)
        result = subprocess.run(["/bin/bash", "-c", script], text=True, capture_output=True,
                                env=dict(HOME=str(home), FIXTURES=str(fixtures), PATH="/bin:/usr/bin"))
        output = result.stdout + result.stderr
        assert (result.returncode == 0) == success and expected in output, output
        assert not list((home / "Applications").glob(".Aimmy-install.*")), "stale work area"
        print("PASS", expected)

    home = root / "A user's home $()"
    apps = home / "Applications"
    target = apps / "Aimmy.app"
    install(home, "Installed Aimmy 0.2.0")
    assert version(target) == "0.2.0"
    install(home, "already installed")

    upgrade = root / "Upgrade"
    paths = upgrade / "Applications"
    paths.mkdir(parents=True)
    run("/usr/bin/tar", "-xf", old, "-C", paths)
    previous = paths / "Aimmy.app"
    assert version(previous) == "0.1.0"
    checksum.write_text("0" * 64 + "  " + ARCHIVE + "\n")
    install(upgrade, "SHA-256", False)
    assert version(previous) == "0.1.0"
    checksum.write_bytes(good_hash)
    with (previous / "Contents/MacOS/Aimmy").open("rb"):
        install(upgrade, "Quit Aimmy", False)
    interrupted = MOCKED.replace('mv "$new" "$ready/Aimmy.app" ||', 'false ||')
    assert interrupted != MOCKED
    install(upgrade, "Could not stage", False, interrupted)
    assert version(previous) == "0.1.0" and not list(paths.glob("Aimmy Backup.*"))
    failing = MOCKED.replace('mv "$new" "$target" ||', 'false ||')
    assert failing != MOCKED
    install(upgrade, "Could not install the new app", False, failing)
    assert version(previous) == "0.1.0" and not list(paths.glob("Aimmy Backup.*"))
    install(upgrade, "previous app is in")
    assert version(previous) == "0.2.0"
    backups = list(paths.glob("Aimmy Backup.*/Aimmy.app"))
    assert len(backups) == 1 and version(backups[0]) == "0.1.0"

    conflict = root / "Unrelated"
    folder = conflict / "Applications/Aimmy.app"
    folder.mkdir(parents=True)
    marker = folder / "KEEP"
    marker.write_text("untouched")
    install(conflict, "Move the existing item", False)
    assert marker.read_text() == "untouched"

    def rehash():
        checksum.write_text(hashlib.sha256(archive.read_bytes()).hexdigest() + "  " + ARCHIVE + "\n")

    shutil.copyfile(old, archive)
    rehash()
    install(home, "does not match release", False)
    # A matching archive hash alone must not admit a broken app signature.
    with zipfile.ZipFile(release) as source, zipfile.ZipFile(archive, "w") as z:
        for item in source.infolist():
            data = source.read(item)
            if item.filename.endswith("/Catalog.json"):
                data += b" "
            z.writestr(item, data, compress_type=zipfile.ZIP_STORED)
    rehash()
    install(home, "signature is invalid", False)
    with zipfile.ZipFile(archive, "w") as z:
        z.writestr("Aimmy.app/../unexpected", b"no")
    rehash()
    install(home, "unexpected layout", False)
    with zipfile.ZipFile(archive, "w") as z:
        info = zipfile.ZipInfo("Aimmy.app/Contents/Secret")
        info.external_attr = 0o120777 << 16
        z.writestr(info, b"../")
    rehash()
    install(home, "unexpected links", False)
    with zipfile.ZipFile(archive, "w") as z:
        z.writestr("Aimmy.app/Contents/Info.plist", b"bad")
    rehash()
    install(home, "incomplete", False)
    assert version(target) == "0.2.0"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("old", type=Path)
    parser.add_argument("--release", type=Path)
    parser.add_argument("--scratch", type=Path, default=None)
    opts = parser.parse_args()
    with signed_fixture(opts.old, opts.release) as release:
        with tempfile.TemporaryDirectory(dir=opts.scratch, prefix="Aimmy Test ") as temp:
            check(opts.old, release, Path(temp).resolve())
