#!/usr/bin/env python3
"""Package the fixed Everon app layout for the native bounded ZIP32 extractor."""
import argparse
from pathlib import Path
import re
import plistlib
import shutil
import stat
import struct
import subprocess
import tempfile
import zipfile

FILES = (
    "Contents/Info.plist", "Contents/MacOS/Everon",
    "Contents/_CodeSignature/CodeResources", "Contents/Resources/Everon.icns",
    "Contents/Resources/Everon-menu.png", "Contents/Resources/Everon-menu-off.png",
    "Contents/Resources/LICENSE.txt",
    *(f"Contents/Resources/{lang}.lproj/Localizable.strings" for lang in ("en", "ru", "de", "fr", "it", "es")),
)
OPTIONAL = "Contents/PkgInfo"
PREFIX = "Everon.app/"
LIMIT = 32 * 1024 * 1024
REPO = Path(__file__).resolve().parents[1]
BUILD = REPO / "build-macos"
APP = BUILD / "Everon.app"
ARCHIVE = BUILD / "release/Everon-macOS-universal.zip"
TEST_EXECUTABLE = BUILD / "EveronUpdateTests"


def write_zip(output, entries):
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED, allowZip64=False) as archive:
        for name, data, mode in entries:
            entry = zipfile.ZipInfo(name)
            entry.create_system = 3
            entry.external_attr = mode << 16
            entry.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(entry, data)


def package(app, output):
    if app.name != "Everon.app" or app.is_symlink() or not app.is_dir():
        raise ValueError("Expected the real Everon.app build")
    found = {}
    for path in app.rglob("*"):
        mode = path.lstat().st_mode
        if stat.S_ISDIR(mode):
            continue
        if not stat.S_ISREG(mode):
            raise ValueError(f"Unexpected bundle entry: {path.name}")
        relative = path.relative_to(app).as_posix()
        if relative not in (*FILES, OPTIONAL):
            raise ValueError(f"Unexpected bundle file: {relative}")
        if not 0 < path.stat().st_size <= LIMIT:
            raise ValueError(f"Invalid file size: {relative}")
        found[relative] = path.read_bytes()
    if not set(FILES).issubset(found) or sum(map(len, found.values())) > 2 * LIMIT:
        raise ValueError("Missing or oversized bundle content")
    write_zip(output, ((PREFIX+name, found[name], stat.S_IFREG | (0o755 if name == FILES[1] else 0o644))
                       for name in (*FILES, OPTIONAL) if name in found))
    if output.stat().st_size > LIMIT:
        raise ValueError("Package exceeds update size limit")


def test():
    source = (REPO / "src/Version.h").read_text(encoding="ascii")
    components = [re.search(rf"^#define VER_{part} ([0-9]{{1,5}})$", source, re.M)[1]
                  for part in ("MAJOR", "MINOR", "PATCH")]
    if any(int(part) > 65535 for part in components):
        raise ValueError("Invalid source version")
    version = ".".join(components)
    if TEST_EXECUTABLE.is_symlink() or not TEST_EXECUTABLE.is_file():
        raise ValueError("Expected the native archive test executable")
    subprocess.run([str(TEST_EXECUTABLE), "--verify-archive", str(ARCHIVE), version], check=True)
    with zipfile.ZipFile(ARCHIVE) as archive:
        original = [(item.filename, archive.read(item), item.external_attr >> 16) for item in archive.infolist()]
    with tempfile.TemporaryDirectory(prefix="everon-zip-test-") as directory:
        root = Path(directory)
        first = original[0]
        for name, replacement in (
            ("traversal", ("../outside", first[1], first[2])),
            ("absolute", ("/everon-rejected-entry", first[1], first[2])),
            ("symlink", (first[0], b"../../outside", stat.S_IFLNK | 0o777)),
            ("unexpected", (PREFIX+"Contents/unexpected", first[1], first[2])),
            ("duplicate", original[1]),
        ):
            candidate = root / (name+".zip")
            write_zip(candidate, [replacement, *original[1:]])
            subprocess.run([str(TEST_EXECUTABLE), "--reject-archive", str(candidate), version], check=True)
        raw = ARCHIVE.read_bytes()
        for name, offset in (("bad-local-crc", 14), ("bad-local-name", 30), ("bad-central-offset", len(raw)-6)):
            changed = bytearray(raw)
            changed[offset] ^= 1
            candidate = root / (name+".zip")
            candidate.write_bytes(changed)
            subprocess.run([str(TEST_EXECUTABLE), "--reject-archive", str(candidate), version], check=True)
        candidate = root / "truncated.zip"
        candidate.write_bytes(raw[:-1])
        subprocess.run([str(TEST_EXECUTABLE), "--reject-archive", str(candidate), version], check=True)
        # Valid ad-hoc signature, but incompatible declared minimum.
        incompatible = root / "Everon.app"
        shutil.copytree(APP, incompatible)
        plist = incompatible / "Contents/Info.plist"
        info = plistlib.loads(plist.read_bytes())
        info["LSMinimumSystemVersion"] = "65535.0"
        plist.write_bytes(plistlib.dumps(info))
        subprocess.run(["codesign", "--force", "--sign", "-", str(incompatible)], check=True)
        subprocess.run(["codesign", "--verify", "--strict", str(incompatible)], check=True)
        candidate = root / "incompatible.zip"
        package(incompatible, candidate)
        subprocess.run([str(TEST_EXECUTABLE), "--reject-archive", str(candidate), version], check=True)
    print("Real package extraction and malformed archive tests passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", action="store_true")
    args = parser.parse_args()
    if args.test:
        test()
    else:
        package(APP, ARCHIVE)
