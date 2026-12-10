#!/usr/bin/env python3
"""Create the exact signed update metadata for already verified release artifacts."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile

MAX_ASSET = 32 * 1024 * 1024
ASSETS = (
    ("windows-x64", "Everon.exe"),
    ("windows-arm64", "Everon-arm64.exe"),
    ("macos-universal", "Everon-macOS-universal.zip"),
)
DER_PREFIX = bytes.fromhex("3082018a0282018100")
DER_EXPONENT = bytes.fromhex("0203010001")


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
    parser.add_argument("--verify-only", action="store_true")
    parser.add_argument("--tag")
    parser.add_argument("--commit")
    parser.add_argument("--x64", type=Path)
    parser.add_argument("--arm64", type=Path)
    parser.add_argument("--macos", type=Path)
    parser.add_argument("--public-key", type=Path, help="Pinned lowercase modulus in a text file")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    if not all((args.tag, args.commit, args.x64, args.arm64, args.macos, args.public_key, args.output)):
        parser.error("All release arguments are required")
    key = os.environ.pop("EVERON_UPDATE_SIGNING_KEY", "").encode("ascii")
    modulus = args.public_key.read_text(encoding="ascii").removesuffix("\n")
    message = manifest_bytes(args.tag, args.commit, (args.x64, args.arm64, args.macos))
    if args.verify_only:
        verify_release_metadata(args.output, message, modulus)
        print("Verified signed update metadata for", args.tag)
        return
    signature = sign_and_verify(message, key, modulus)
    args.output.mkdir(parents=True, exist_ok=True)
    metadata_path = args.output / "everon-update-v1.txt"
    signature_path = args.output / "everon-update-v1.sig"
    if metadata_path.exists() or signature_path.exists():
        raise ValueError("Refusing to overwrite an existing manifest or signature")
    with metadata_path.open("xb") as stream:
        stream.write(message)
    with signature_path.open("xb") as stream:
        stream.write(signature)
    print("Signed and verified exact update metadata for", args.tag)


if __name__ == "__main__":
    main()
