"""Local release checks, with a fake home, no network, and no app launches.

python3 scripts/test-installer.py PATH_TO_0.1.0_ZIP --previous PATH_TO_0.2.0_ZIP [--release PATH_TO_0.2.1_ZIP]
Optionally use --scratch to choose where temporary homes are created.
"""
import argparse
from contextlib import contextmanager
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
ARCHIVE = "Aimmy-macOS-arm64.zip"
SCRIPT = (HERE / "install.sh").read_text()
# Substitute the transport and system-wide app lookup. Production takes no overrides.
assert SCRIPT.count("/usr/bin/curl ") == 1
assert SCRIPT.count("system=/Applications/Aimmy.app") == 1
MOCKED = r'''
mock_download() {
    while [[ $# -gt 0 && $1 != --output ]]; do shift; done
    [[ $# == 3 && "$3" == "https://github.com/4firas/aimmac/releases/download/v0.2.1/${2##*/}" ]] || return 1
    cp -X "$FIXTURES/${2##*/}" "$2"
}
''' + SCRIPT.replace("/usr/bin/curl ", "mock_download ").replace(
    "system=/Applications/Aimmy.app", 'system="$FIXTURES/System Applications/Aimmy.app"')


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


def check(old, previous_zip, release, root):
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
        return output

    def verify_backup(paths, source, old_version):
        backups = list(paths.glob("Aimmy Backup.*/Aimmy-*.zip"))
        assert len(backups) == 1 and backups[0].name == f"Aimmy-{old_version}.zip"
        assert list(paths.rglob("*.app")) == [paths / "Aimmy.app"]
        with tempfile.TemporaryDirectory() as tmp:
            unpacked = Path(tmp)
            run("/usr/bin/ditto", "-x", "-k", backups[0], unpacked / "backup")
            run("/usr/bin/tar", "-xf", source, "-C", unpacked)
            restored = unpacked / "backup/Aimmy.app"
            assert version(restored) == old_version
            run("/usr/bin/diff", "-qr", restored, unpacked / "Aimmy.app")
            run("/usr/bin/codesign", "--verify", "--deep", "--strict=symlinks", restored)

    home = root / "A user's home $()"
    apps = home / "Applications"
    target = apps / "Aimmy.app"
    first = install(home, "Installed Aimmy 0.2.1")
    assert version(target) == "0.2.1"
    assert f"Open {target} directly in Finder" in first and "Another copy" not in first
    shared = fixtures / "System Applications/Aimmy.app"
    shared.mkdir(parents=True)
    marker = shared / "KEEP"
    marker.write_text("untouched")
    duplicate = install(home, "already installed")
    assert f"Another copy was left untouched at {shared}" in duplicate
    assert str(target) in duplicate and "Privacy & Security" in duplicate
    assert marker.read_text() == "untouched"
    legacy = apps / "Aimmy Backup.legacy/Aimmy.app"
    legacy.mkdir(parents=True)
    legacy_marker = legacy / "KEEP"
    legacy_marker.write_text("untouched")
    install(home, f"Another copy was left untouched at {legacy}")
    assert legacy_marker.read_text() == "untouched"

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
    bad_backup = MOCKED.replace('/usr/bin/ditto -x -k "$recovery"', 'false')
    assert bad_backup != MOCKED
    install(upgrade, "Could not verify the backup", False, bad_backup)
    assert version(previous) == "0.1.0" and not list(paths.glob("Aimmy Backup.*"))
    failing = MOCKED.replace('mv "$new" "$target" ||', 'false ||')
    assert failing != MOCKED
    install(upgrade, "Could not install the new app", False, failing)
    assert version(previous) == "0.1.0" and not list(paths.glob("Aimmy Backup.*"))
    install(upgrade, "previous app is in")
    assert version(previous) == "0.2.1"
    verify_backup(paths, old, "0.1.0")

    recent = root / "Recent upgrade"
    recent_apps = recent / "Applications"
    recent_apps.mkdir(parents=True)
    run("/usr/bin/tar", "-xf", previous_zip, "-C", recent_apps)
    assert version(recent_apps / "Aimmy.app") == "0.2.0"
    install(recent, "Aimmy-0.2.0.zip")
    assert version(recent_apps / "Aimmy.app") == "0.2.1"
    verify_backup(recent_apps, previous_zip, "0.2.0")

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
    assert version(target) == "0.2.1"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("old", type=Path)
    parser.add_argument("--previous", type=Path, required=True)
    parser.add_argument("--release", type=Path)
    parser.add_argument("--scratch", type=Path, default=None)
    opts = parser.parse_args()
    with signed_fixture(opts.old, opts.release) as release:
        with tempfile.TemporaryDirectory(dir=opts.scratch, prefix="Aimmy Test ") as temp:
            check(opts.old, opts.previous, release, Path(temp).resolve())
