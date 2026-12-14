#!/usr/bin/env python3
"""Create the exact signed update metadata for already verified release artifacts."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import zipfile

MAX_ASSET = 32 * 1024 * 1024
ASSETS = (
    ("windows-x64", "Everon.exe"),
    ("windows-arm64", "Everon-arm64.exe"),
    ("macos-universal", "Everon-macOS-universal.zip"),
)
DER_PREFIX = bytes.fromhex("3082018a0282018100")
DER_EXPONENT = bytes.fromhex("0203010001")
REPO = Path(__file__).resolve().parents[1]
RELEASE = REPO / "release"
PUBLIC_KEY = REPO / "windows/zig/update_public_key.hex"
RELEASE_ASSETS = (RELEASE / "build/Release/Everon.exe", RELEASE / "arm64/Everon-arm64.exe",
                  RELEASE / "macos/Everon-macOS-universal.zip")
METADATA = RELEASE / "update"


def stable_version(tag):
    if not re.fullmatch(r"v(?:0|[1-9][0-9]{0,4})\.(?:0|[1-9][0-9]{0,4})\.(?:0|[1-9][0-9]{0,4})", tag):
        raise ValueError("Invalid stable version tag")
    if any(int(part) > 65535 for part in tag[1:].split(".")):
        raise ValueError("Version component out of range")
    return tag[1:]


def public_der(modulus):
    if not re.fullmatch(r"[0-9a-f]{768}", modulus):
        raise ValueError("Expected canonical 384-byte public modulus")
    raw = bytes.fromhex(modulus)
    if raw[0] < 128 or not raw[-1] & 1:
        raise ValueError("Invalid RSA-3072 public modulus")
    return DER_PREFIX + raw + DER_EXPONENT


def configured_modulus(key_bytes):
    if not re.fullmatch(rb"[0-9a-f]{768}\n", key_bytes):
        raise ValueError("Expected canonical LF-terminated publisher key file")
    modulus = key_bytes[:-1].decode("ascii")
    public_der(modulus)
    return modulus


def verify_windows_pin(payload, modulus):
    # The compiler can retain the canonical embedded text or fold it to bytes.
    if modulus.encode("ascii") + b"\n" not in payload and bytes.fromhex(modulus) not in payload:
        raise ValueError("Expected publisher key missing from Windows executable")


def verify_macos_pins(payload, modulus):
    if len(payload) < 8:
        raise ValueError("Truncated Universal 2 executable")
    magic, count = struct.unpack_from(">II", payload)
    wide = magic == 0xCAFEBABF
    record = 32 if wide else 20
    header = 8 + 2 * record
    if magic not in (0xCAFEBABE, 0xCAFEBABF) or count != 2 or len(payload) < header:
        raise ValueError("Expected two Mach-O architectures")
    ranges = []
    cpus = set()
    for i in range(2):
        cpu, _, offset, size, *_ = struct.unpack_from(">IIQQII" if wide else ">IIIII", payload, 8 + i * record)
        if cpu not in (0x01000007, 0x0100000C) or cpu in cpus or offset < header or size < 32 or offset + size > len(payload):
            raise ValueError("Invalid Universal 2 slice")
        cpus.add(cpu)
        ranges.append((offset, offset + size))
        part = payload[offset:offset + size]
        if struct.unpack_from("<II", part) != (0xFEEDFACF, cpu) or struct.unpack_from("<I", part, 12)[0] != 2:
            raise ValueError("Invalid Mach-O executable slice")
        if modulus.encode("ascii") + b"\0" not in part:
            raise ValueError("Expected publisher key missing from Mach-O slice")
    if max(ranges[0][0], ranges[1][0]) < min(ranges[0][1], ranges[1][1]):
        raise ValueError("Overlapping Universal 2 slices")


def verify_payload_keys(paths, modulus):
    public_der(modulus)
    for (platform, name), path in zip(ASSETS, paths, strict=True):
        if path.name != name or path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= MAX_ASSET:
            raise ValueError(f"Unexpected {platform} release artifact")
        if platform.startswith("windows-"):
            verify_windows_pin(path.read_bytes(), modulus)
        else:
            with zipfile.ZipFile(path) as archive:
                entries = [item for item in archive.infolist() if item.filename == "Everon.app/Contents/MacOS/Everon"]
                if len(entries) != 1 or not 0 < entries[0].file_size <= MAX_ASSET:
                    raise ValueError("Missing or oversized macOS executable")
                verify_macos_pins(archive.read(entries[0]), modulus)
        print(f"PASS: {platform} artifact contains expected publisher key")


def manifest_bytes(tag, commit, paths):
    version = stable_version(tag)
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("Invalid release commit")
    lines = ["everon-update-v1", f"version={version}", f"commit={commit}"]
    for (platform, filename), path in zip(ASSETS, paths, strict=True):
        if path.name != filename or path.is_symlink() or not path.is_file():
            raise ValueError(f"Unexpected {platform} release artifact")
        size = path.stat().st_size
        if not 0 < size <= MAX_ASSET:
            raise ValueError(f"Invalid {platform} asset size")
        digest = hashlib.sha256()
        count = 0
        with path.open("rb") as stream:
            while chunk := stream.read(65536):
                count += len(chunk)
                if count > size:
                    raise ValueError("Artifact grew during hashing")
                digest.update(chunk)
        if count != size:
            raise ValueError("Artifact size changed during hashing")
        lines.append(f"{platform}={size}:{digest.hexdigest()}")
    return ("\n".join(lines) + "\n").encode("ascii")


def openssl(args, data=None):
    env = dict(os.environ)
    env.pop("EVERON_UPDATE_SIGNING_KEY", None)
    result = subprocess.run(
        ["openssl", *args], input=data, capture_output=True, check=False,
        timeout=30, env=env,
    )
    if result.returncode:
        # Never include private-key material or raw process output in errors.
        raise RuntimeError(f"OpenSSL operation failed: {args[0]}")
    return result.stdout


def sign_and_verify(manifest, key, modulus):
    if not key:
        raise ValueError("Production signing key is not configured")
    expected = public_der(modulus)
    actual = openssl(["rsa", "-RSAPublicKey_out", "-outform", "DER"], key)
    if actual != expected:
        raise ValueError("Signing key does not match the pinned public key")
    with tempfile.TemporaryDirectory(prefix="everon-sign-") as directory:
        root = Path(directory)
        message = root / "manifest.txt"
        signature = root / "manifest.sig"
        public = root / "public.pem"
        message.write_bytes(manifest)
        public.write_bytes(openssl(["rsa", "-RSAPublicKey_in", "-inform", "DER", "-pubout"], expected))
        openssl(["dgst", "-sha256", "-sign", "/dev/stdin", "-out", str(signature), str(message)], key)
        signed = signature.read_bytes()
        if len(signed) != 384:
            raise ValueError("Unexpected signature size")
        openssl(["dgst", "-sha256", "-verify", str(public), "-signature", str(signature), str(message)])
        return signed


def verify_signature(manifest, signature, modulus):
    if len(signature) != 384:
        raise ValueError("Unexpected signature size")
    expected = public_der(modulus)
    with tempfile.TemporaryDirectory(prefix="everon-verify-") as directory:
        root = Path(directory)
        message = root / "manifest.txt"
        signed = root / "manifest.sig"
        public = root / "public.pem"
        message.write_bytes(manifest)
        signed.write_bytes(signature)
        public.write_bytes(openssl(["rsa", "-RSAPublicKey_in", "-inform", "DER", "-pubout"], expected))
        openssl(["dgst", "-sha256", "-verify", str(public), "-signature", str(signed), str(message)])


def verify_release_metadata(output, expected, modulus):
    manifest_path = output / "everon-update-v1.txt"
    signature_path = output / "everon-update-v1.sig"
    if (manifest_path.is_symlink() or signature_path.is_symlink() or
            manifest_path.stat().st_size != len(expected) or signature_path.stat().st_size != 384):
        raise ValueError("Unexpected update metadata files")
    actual = manifest_path.read_bytes()
    if actual != expected:
        raise ValueError("Signed manifest does not describe the exact release artifacts")
    verify_signature(actual, signature_path.read_bytes(), modulus)


def self_test():
    with tempfile.TemporaryDirectory(prefix="everon-update-test-") as directory:
        root = Path(directory)
        paths = []
        for i, (_, name) in enumerate(ASSETS):
            path = root / name
            path.write_bytes(bytes([65 + i]) * (20 + i))
            paths.append(path)
        message = manifest_bytes("v3.3.1", "a" * 40, paths)
        assert message.startswith(b"everon-update-v1\nversion=3.3.1\ncommit=")
        assert message.endswith(b"\n")
        key = openssl(["genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:3072", "-pkeyopt", "rsa_keygen_pubexp:65537"])
        der = openssl(["rsa", "-RSAPublicKey_out", "-outform", "DER"], key)
        assert der.startswith(DER_PREFIX) and der.endswith(DER_EXPONENT)
        modulus = der[len(DER_PREFIX):-len(DER_EXPONENT)].hex()
        # Exercise the artifact gate independently of signature generation.
        canonical = modulus.encode("ascii") + b"\n"
        assert configured_modulus(canonical) == modulus
        verify_windows_pin(canonical, modulus)
        verify_windows_pin(bytes.fromhex(modulus), modulus)
        try:
            configured_modulus(canonical[:-1] + b"\r\n")
        except ValueError:
            pass
        else:
            raise AssertionError("CRLF publisher key accepted")
        for invalid in (canonical[:-1] + b"\r\n", b"UNCONFIGURED\n", b"missing"):
            try:
                verify_windows_pin(invalid, modulus)
            except ValueError:
                pass
            else:
                raise AssertionError("Invalid embedded Windows key accepted")
        cpus = (0x01000007, 0x0100000C)
        slices = [struct.pack("<IIII", 0xFEEDFACF, cpu, 0, 2) + bytes(16) +
                  modulus.encode("ascii") + b"\0" for cpu in cpus]
        offset = 48
        fat = struct.pack(">II", 0xCAFEBABE, 2)
        for cpu, part in zip(cpus, slices, strict=True):
            fat += struct.pack(">IIIII", cpu, 0, offset, len(part), 0)
            offset += len(part)
        binary = fat + b"".join(slices)
        verify_macos_pins(binary, modulus)
        try:
            verify_macos_pins(binary[:-769] + bytes(769), modulus)
        except ValueError:
            pass
        else:
            raise AssertionError("Missing publisher key in one Mach-O slice accepted")
        paths[0].write_bytes(canonical)
        paths[1].write_bytes(bytes.fromhex(modulus))
        with zipfile.ZipFile(paths[2], "w") as archive:
            archive.writestr("Everon.app/Contents/MacOS/Everon", binary)
        verify_payload_keys(paths, modulus)
        for i, path in enumerate(paths):
            path.write_bytes(bytes([65 + i]) * (20 + i))
        signature = sign_and_verify(message, key, modulus)
        assert len(signature) == 384
        verify_signature(message, signature, modulus)
        metadata = root / "metadata"
        metadata.mkdir()
        (metadata / "everon-update-v1.txt").write_bytes(message)
        (metadata / "everon-update-v1.sig").write_bytes(signature)
        verify_release_metadata(metadata, manifest_bytes("v3.3.1", "a" * 40, paths), modulus)
        paths[0].write_bytes(b"Z" * 20)
        try:
            verify_release_metadata(metadata, manifest_bytes("v3.3.1", "a" * 40, paths), modulus)
        except ValueError:
            pass
        else:
            raise AssertionError("Changed publication payload accepted")
        paths[0].write_bytes(b"A" * 20)
        (metadata / "everon-update-v1.sig").write_bytes(bytes([signature[0] ^ 1]) + signature[1:])
        try:
            verify_release_metadata(metadata, message, modulus)
        except RuntimeError:
            pass
        else:
            raise AssertionError("Changed publication signature accepted")
        (metadata / "everon-update-v1.sig").write_bytes(signature)
        try:
            verify_signature(message + b'X', signature, modulus)
        except RuntimeError:
            pass
        else:
            raise AssertionError('Modified signed metadata accepted')
        wrong = modulus[:2] + ("00" if modulus[2:4] != "00" else "01") + modulus[4:]
        try:
            sign_and_verify(message, key, wrong)
        except ValueError:
            pass
        else:
            raise AssertionError("Wrong pinned key accepted")
        for tag in ("v3.03.1", "v3.3.1-rc1", "3.3.1", "v65536.0.0"):
            try:
                stable_version(tag)
            except ValueError:
                pass
            else:
                raise AssertionError("Invalid version accepted")
    print("Signed update manifest self-test passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify-only", action="store_true")
    mode.add_argument("--verify-build-keys", action="store_true")
    parser.add_argument("--tag")
    parser.add_argument("--commit")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    key_bytes = PUBLIC_KEY.read_bytes()
    if args.verify_build_keys and key_bytes == b"UNCONFIGURED\n":
        print("SKIP: explicitly unconfigured development publisher key; publication is disabled")
        return
    modulus = configured_modulus(key_bytes)
    if args.verify_build_keys:
        verify_payload_keys(RELEASE_ASSETS, modulus)
        return
    if not args.tag or not args.commit:
        parser.error("Release tag and commit are required")
    key = os.environ.pop("EVERON_UPDATE_SIGNING_KEY", "").encode("ascii")
    message = manifest_bytes(args.tag, args.commit, RELEASE_ASSETS)
    verify_payload_keys(RELEASE_ASSETS, modulus)
    if args.verify_only:
        verify_release_metadata(METADATA, message, modulus)
        print("Verified signed update metadata for", args.tag)
        return
    signature = sign_and_verify(message, key, modulus)
    METADATA.mkdir(parents=True, exist_ok=True)
    metadata_path = METADATA / "everon-update-v1.txt"
    signature_path = METADATA / "everon-update-v1.sig"
    if metadata_path.exists() or signature_path.exists():
        raise ValueError("Refusing to overwrite an existing manifest or signature")
    with metadata_path.open("xb") as stream:
        stream.write(message)
    with signature_path.open("xb") as stream:
        stream.write(signature)
    print("Signed and verified exact update metadata for", args.tag)


if __name__ == "__main__":
    main()
