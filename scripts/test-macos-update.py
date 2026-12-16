#!/usr/bin/env python3
"""Exercise real signed app replacement/restart in disposable hosted macOS builds.

The temporary source copy alone receives an ephemeral trust anchor and a
fixture-only launch hook. No production source, build artifact or key is changed.
"""
import ctypes
import datetime
import hashlib
import importlib.util
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import tempfile
import time

REPO = Path(__file__).resolve().parents[1]
DOMAIN = "io.github.stanleyll0yd.everon"
ANCHOR = "    if (self.statusItem.button) EveronAcknowledgeUpdateReady();"
OLD_HOOK = r"""
    NSURL *fixtureParent = [NSBundle.mainBundle.bundleURL URLByDeletingLastPathComponent];
    NSURL *request = [fixtureParent URLByAppendingPathComponent:@"fixture-request"];
    if ([NSFileManager.defaultManager removeItemAtURL:request error:NULL]) {
        [self persistState];
        if (![NSUserDefaults.standardUserDefaults synchronize]) {
            NSLog(@"Fixture could not persist settings");
            [NSApp terminate:nil];
            return;
        }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSData *manifest = [NSData dataWithContentsOfURL:[fixtureParent URLByAppendingPathComponent:@"everon-update-v1.txt"]];
            NSData *signature = [NSData dataWithContentsOfURL:[fixtureParent URLByAppendingPathComponent:@"everon-update-v1.sig"]];
            NSData *archive = [NSData dataWithContentsOfURL:[fixtureParent URLByAppendingPathComponent:@"Everon-macOS-universal.zip"]];
            NSString *current = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
            NSURL *stage = nil;
            if (manifest && signature && archive)
                stage = EveronStageUpdate(@{@"manifestBytes":manifest, @"signatureBytes":signature}, archive, current);
            BOOL authorized = stage && EveronStartUpdateHelper(stage);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!authorized) NSLog(@"Fixture helper authorization failed");
                [NSApp terminate:nil];
            });
        });
    }
"""
FAIL_HOOK = r"""
    NSArray<NSString *> *fixtureArgs = NSProcessInfo.processInfo.arguments;
    if (fixtureArgs.count == 4 && [fixtureArgs[1] isEqualToString:@"--everon-update-ready-v1"]) {
        [NSApp terminate:nil];
        return;
    }
"""


def run(*args, **kwargs):
    return subprocess.run([str(x) for x in args], check=True, **kwargs)


def output(*args):
    return run(*args, capture_output=True, text=True).stdout.strip()


def exists_state():
    return subprocess.run(["defaults", "read", DOMAIN], stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL).returncode == 0


def everon_pids():
    result = subprocess.run(["pgrep", "-x", "Everon"], capture_output=True, text=True)
    if result.returncode not in (0, 1):
        raise RuntimeError("Cannot enumerate Everon processes")
    return [int(value) for value in result.stdout.split()]


def process_path(pid):
    libproc = ctypes.CDLL("/usr/lib/libproc.dylib")
    function = libproc.proc_pidpath
    function.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
    function.restype = ctypes.c_int
    path = ctypes.create_string_buffer(4096)
    return Path(os.fsdecode(path.value)) if function(pid, path, len(path)) > 0 else None


def owned_pids(root):
    result = []
    for pid in everon_pids():
        path = process_path(pid)
        if path is not None and path.is_relative_to(root):
            result.append(pid)
    return result


def stop_fixture(root):
    # Revalidate process path before signalling; never stop an unrelated app.
    for _ in range(50):
        pids = owned_pids(root)
        if not pids:
            return
        for pid in pids:
            path = process_path(pid)
            if path is not None and path.is_relative_to(root):
                try:
                    os.kill(pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
        time.sleep(0.1)
    if owned_pids(root):
        raise RuntimeError("Fixture process did not exit")


def clear_state():
    subprocess.run(["defaults", "delete", DOMAIN], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)


def seed_state():
    clear_state()
    for key, value in {
        "Enabled": "true", "KeepDisplayAwake": "false", "AutoUpdateCheck": "false",
        "NotifyOnToggle": "false", "LaunchAtLogin": "false", "RespectBatterySaver": "false",
        "AllowDisplayOnBattery": "true",
    }.items():
        run("defaults", "write", DOMAIN, key, "-bool", value)
    for key, value in {"TimerMode": 1, "TimerDuration": 5, "HotkeyPreset": 0, "KeyPress": 0}.items():
        run("defaults", "write", DOMAIN, key, "-int", value)
    run("defaults", "write", DOMAIN, "Language", "-string", "en")
    end = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=4)
    run("defaults", "write", DOMAIN, "TimerEnd", "-date", end.strftime("%Y-%m-%d %H:%M:%S +0000"))
    return output("defaults", "read", DOMAIN, "TimerEnd")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def build_app(source, build):
    run("cmake", "-S", source / "macos", "-B", build,
        "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_OSX_ARCHITECTURES=arm64;x86_64",
        "-DCMAKE_OSX_DEPLOYMENT_TARGET=15.0", "-DEVERON_WARNINGS_AS_ERRORS=ON")
    run("cmake", "--build", build, "--target", "Everon", "--parallel")
    app = build / "Everon.app"
    shutil.copyfile(REPO / "LICENSE", app / "Contents/Resources/LICENSE.txt")
    run("codesign", "--force", "--sign", "-", app)
    run("codesign", "--verify", "--strict", app)
    return app


def package(app, output_path):
    spec = importlib.util.spec_from_file_location("packager", REPO / "scripts/package-macos-update.py")
    packager = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(packager)
    packager.package(app, output_path)


def run_case(root, old_app, candidate_zip, tag, modulus, key, signer, rollback, quit_tool,
             case="success", uncertain=False):
    install = root / (case + " тест")
    install.mkdir(mode=0o700)
    original = install / "Renamed Everon.app"
    shutil.copytree(old_app, original)
    binary = original / "Contents/MacOS/Everon"
    old_hash = sha(binary)
    archive = install / "Everon-macOS-universal.zip"
    shutil.copyfile(candidate_zip, archive)
    for name in ("Everon.exe", "Everon-arm64.exe"):
        (install / name).write_bytes(b"unused other-platform test fixture")
    message = signer.manifest_bytes(tag, "a" * 40,
        (install / "Everon.exe", install / "Everon-arm64.exe", archive))
    signature = signer.sign_and_verify(message, key, modulus)
    (install / "everon-update-v1.txt").write_bytes(message)
    (install / "everon-update-v1.sig").write_bytes(signature)
    (install / "fixture-request").touch()
    import zipfile
    with zipfile.ZipFile(archive) as zipped:
        candidate_hash = hashlib.sha256(zipped.read("Everon.app/Contents/MacOS/Everon")).hexdigest()
    assert candidate_hash != old_hash
    timer_end = seed_state()
    with (install / "original.log").open("wb") as log:
        process = subprocess.Popen([str(binary)], stdout=log, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 100
            expected = old_hash if rollback else candidate_hash
            while time.monotonic() < deadline:
                # The replacement is complete only after the initiating process
                # and helper exit and the new (or restored) app is initialized.
                active = owned_pids(install)
                stage = list(install.glob(".everon-update-*"))
                if (process.poll() is not None and len(active) == 1 and active[0] != process.pid
                        and binary.exists() and sha(binary) == expected
                        and (bool(stage) == (rollback or uncertain))):
                    assertions = output("pmset", "-g", "assertions")
                    if re.search(rf"pid\s+{active[0]}\(Everon\):.*PreventUserIdleSystemSleep", assertions):
                        break
                time.sleep(0.2)
            else:
                print((install / "original.log").read_text(errors="replace")[-6000:])
                raise RuntimeError("Real update/rollback did not reach expected initialized state")
            run("codesign", "--verify", "--strict", original)
            assert output("defaults", "read", DOMAIN, "Enabled") == "1"
            assert output("defaults", "read", DOMAIN, "TimerEnd") == timer_end
            assert output("defaults", "read", DOMAIN, "AutoUpdateCheck") == "0"
            if rollback or uncertain:
                assert len(stage) == 1
                retained = stage[0] / "install/Everon.app/Contents/MacOS/Everon"
                assert retained.is_file() and sha(retained) == (old_hash if uncertain else candidate_hash)
                note = stage[0] / "Recovery.txt"
                assert note.is_file() and note.stat().st_mode & 0o777 == 0o600
                assert "https://github.com/StanleyLl0yd/everon/releases" in note.read_text()
            run(quit_tool, active[0])
            deadline = time.monotonic() + 10
            while owned_pids(install) and time.monotonic() < deadline:
                time.sleep(0.1)
            assert not owned_pids(install), "Relaunched app did not quit normally"
            assert not re.search(rf"pid\s+{active[0]}\(Everon\):", output("pmset", "-g", "assertions"))
            print("PASS:", case, "exact image, native startup, timer and recovery state")
        finally:
            stop_fixture(install)
            process.wait(timeout=10)
            clear_state()


def main():
    if (os.environ.get("GITHUB_ACTIONS"), os.environ.get("RUNNER_ENVIRONMENT"), os.environ.get("RUNNER_OS")) != ("true", "github-hosted", "macOS"):
        raise RuntimeError("Requires a disposable GitHub-hosted macOS runner")
    if os.geteuid() == 0 or exists_state() or everon_pids():
        raise RuntimeError("Existing Everon state/process or elevated runner; refusing fixture")
    spec = importlib.util.spec_from_file_location("signer", REPO / "scripts/sign-update-manifest.py")
    signer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(signer)
    # Ephemeral private key remains in memory; no release credentials are read.
    key = signer.openssl(["genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:3072",
                          "-pkeyopt", "rsa_keygen_pubexp:65537"])
    der = signer.openssl(["rsa", "-RSAPublicKey_out", "-outform", "DER"], key)
    assert der.startswith(signer.DER_PREFIX) and der.endswith(signer.DER_EXPONENT)
    modulus = der[len(signer.DER_PREFIX):-len(signer.DER_EXPONENT)].hex()
    with tempfile.TemporaryDirectory(prefix="everon-native-update-") as directory:
        root = Path(directory).resolve()
        source = root / "source"
        source.mkdir(mode=0o700)
        for name in ("macos", "assets", "src"):
            shutil.copytree(REPO / name, source / name)
        pin = source / "windows/zig/update_public_key.hex"
        pin.parent.mkdir(parents=True)
        pin.write_text(modulus + "\n", encoding="ascii")
        version_file = source / "src/Version.h"
        original_version = version_file.read_text()
        version = [int(re.search(rf"^#define VER_{part} (\d+)$", original_version, re.M)[1])
                   for part in ("MAJOR", "MINOR", "PATCH")]
        if version[2] == 65535:
            raise RuntimeError("Fixture version cannot increment patch")
        tag = "v" + ".".join(map(str, (version[0], version[1], version[2] + 1)))
        new_version = re.sub(r"^#define VER_PATCH \d+$", f"#define VER_PATCH {version[2] + 1}",
                             original_version, flags=re.M)
        delegate = source / "macos/src/AppDelegate.m"
        original_delegate = delegate.read_text()
        assert original_delegate.count(ANCHOR) == 1
        delegate.write_text(original_delegate.replace(ANCHOR, ANCHOR + OLD_HOOK))
        old_app = build_app(source, root / "old-build")
        version_file.write_text(new_version)
        delegate.write_text(original_delegate)
        candidate = build_app(source, root / "candidate-build")
        candidate_zip = root / "candidate.zip"
        package(candidate, candidate_zip)
        delegate.write_text(original_delegate.replace(ANCHOR, FAIL_HOOK + ANCHOR))
        failed = build_app(source, root / "failure-build")
        failed_zip = root / "failure.zip"
        package(failed, failed_zip)
        # Candidate starts normally but deliberately never emits the readiness marker.
        delegate.write_text(original_delegate.replace(ANCHOR, "    /* fixture: omit readiness acknowledgement */"))
        no_ready = build_app(source, root / "no-ready-build")
        no_ready_zip = root / "no-ready.zip"
        package(no_ready, no_ready_zip)
        # The old helper receives a launch that actually starts, but its completion is withheld.
        # This simulates an ambiguous NSWorkspace completion, not a real API failure.
        version_file.write_text(original_version)
        delegate.write_text(original_delegate.replace(ANCHOR, ANCHOR + OLD_HOOK))
        helper = source / "macos/src/UpdateInstall.m"
        original_helper = helper.read_text()
        marker = "        dispatch_async(dispatch_get_main_queue(), ^{ launched = app; done = YES; });"
        assert original_helper.count(marker) == 1
        helper.write_text(original_helper.replace(marker,
            "        if (arguments.count == 0) " + marker.strip()))
        uncertain_old = build_app(source, root / "uncertain-old-build")
        helper.write_text(original_helper)
        quit_tool = root / "quit"
        run("clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror", "-framework", "AppKit",
            REPO / "macos/tests/QuitApplication.m", "-o", quit_tool)
        try:
            run_case(root, old_app, candidate_zip, tag, modulus, key, signer, False, quit_tool)
            run_case(root, old_app, failed_zip, tag, modulus, key, signer, True, quit_tool, "startup-failure")
            run_case(root, old_app, no_ready_zip, tag, modulus, key, signer, True, quit_tool, "no-ready")
            run_case(root, uncertain_old, candidate_zip, tag, modulus, key, signer, False, quit_tool,
                     "missing-completion", uncertain=True)
        finally:
            stop_fixture(root)
            clear_state()
    print("Native macOS signed installation acceptance passed")


if __name__ == "__main__":
    main()
