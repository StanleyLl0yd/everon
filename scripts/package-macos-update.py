#!/usr/bin/env python3
"""Package the fixed Everon app layout for the native bounded ZIP32 extractor."""
import argparse
from pathlib import Path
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


def test(executable, package_path, version):
    subprocess.run([executable, "--verify-archive", str(package_path), version], check=True)
    with zipfile.ZipFile(package_path) as archive:
        original = [(item.filename, archive.read(item), item.external_attr >> 16) for item in archive.infolist()]
    with tempfile.TemporaryDirectory(prefix="everon-zip-test-") as directory:
        root = Path(directory)
        first = original[0]
        for name, replacement in (
            ("traversal", ("../outside", first[1], first[2])),
            ("absolute", ("/tmp/outside", first[1], first[2])),
            ("symlink", (first[0], b"../../outside", stat.S_IFLNK | 0o777)),
            ("unexpected", (PREFIX+"Contents/unexpected", first[1], first[2])),
            ("duplicate", original[1]),
        ):
            candidate = root / (name+".zip")
            write_zip(candidate, [replacement, *original[1:]])
            subprocess.run([executable, "--reject-archive", str(candidate), version], check=True)
        raw = package_path.read_bytes()
        for name, offset in (("bad-local-crc", 14), ("bad-local-name", 30), ("bad-central-offset", len(raw)-6)):
            changed = bytearray(raw)
            changed[offset] ^= 1
            candidate = root / (name+".zip")
            candidate.write_bytes(changed)
            subprocess.run([executable, "--reject-archive", str(candidate), version], check=True)
        candidate = root / "truncated.zip"
        candidate.write_bytes(raw[:-1])
        subprocess.run([executable, "--reject-archive", str(candidate), version], check=True)
    print("Real package extraction and malformed archive tests passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", action="store_true")
    parser.add_argument("paths", nargs="+")
    args = parser.parse_args()
    if args.test and len(args.paths) == 3:
        test(args.paths[0], Path(args.paths[1]), args.paths[2])
    elif not args.test and len(args.paths) == 2:
        package(Path(args.paths[0]), Path(args.paths[1]))
    else:
        parser.error("Expected app and output, or --test executable archive version")
