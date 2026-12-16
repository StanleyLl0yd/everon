# Build and verification

Everon uses native Zig/Win32 on Windows and Objective-C/AppKit/IOKit on macOS. Both platforms share the release version, canonical artwork and six interface languages. The active source is on `main`; C++ 2.8.2 is preserved on [legacy/cpp](https://github.com/StanleyLl0yd/everon/tree/legacy/cpp). Migration of old settings is not guaranteed.

## Windows

Install Zig 0.17.1 for your architecture and PowerShell 7. From the repository root:

```powershell
./scripts/build.ps1
# On native ARM64 Windows:
./scripts/build.ps1 -Architecture arm64
```

The local output is `build/Release/Everon.exe` on either architecture; the ARM64 release asset is named `Everon-arm64.exe`. CI uses ReleaseSafe, runs unit tests and checks PE resources and native lifecycle scenarios.

Windows power requests use `SetThreadExecutionState`. Optional F15/F16/F17 input uses `SendInput`, with a configurable interval from one second to 24 hours. Respect Battery Saver suspends the keep-awake request and synthetic input while Battery Saver is active, including when AC status is unknown but the saver state is available. If the power source is unavailable or not recognized, keep the system awake when enabled but do not keep the display awake unless the user allows it on battery. Duration timers use a monotonic clock and persist a UTC deadline for restart. Until-time mode indicates when the selected time means tomorrow. Explorer restart recovery, single-instance settings activation, hotkeys, notifications, and current-user autostart and settings are supported. Settings live under `HKCU\Software\Everon`. The app does not intercept manual lock, sleep, sign-out or shutdown.

### Hosted ARM64 verification limitation

Native ARM64 compilation, unit tests, PE and icon checks, independent timer, settings, hotkey, menu command outcomes and lifecycle/resource checks are mandatory. GitHub-hosted ARM64 Windows independently rejects notification-icon registration with error 0x80004005. Only when this exact failure is reproduced, a separate test executable substitutes the unavailable notification API and selects existing enabled commands from the actual native HMENU, without interactive MSAA/UI Automation activation. Each command outcome is checked. The release executable uses the real Windows Shell unchanged. Actual tray registration and interactive popup activation remain unverified under this exception. A healthy Shell requires the full native path. Physical Windows battery, Explorer and DPI acceptance remain separate from hosted evidence.

Self-update acceptance is defined in [UPDATE.md](UPDATE.md) and AGENTS.md. Combined Native Acceptance preserves the native application checks and requires both real signed installation and startup-failure rollback under a standard user. The exact independently verified cross-user hosted Shell error 5 may skip only the additional full application update scenarios, not any native lifecycle or transaction check. Full application update acceptance runs whenever the standard-user Shell is healthy; the JSON report explicitly distinguishes skipped scenarios from passes. No production security exception or test-only code in release binaries.

## macOS

See [macOS build and acceptance notes](../macos/README.md). Universal 2 targets macOS 15+ starting with 3.3.3, with hosted CI on macOS 26. The published 3.3.2 remains the last build targeting macOS 13+. The package is ad-hoc signed, not Developer ID signed or notarized. Physical battery, sleep, menu bar, login, hotkey, and Intel hardware acceptance remain separate from CI evidence. Use the OS's normal approval controls and respect organizational policy.

## Verify downloads

Get the matching executable or ZIP and checksum file from [the release](https://github.com/StanleyLl0yd/everon/releases/latest).

Windows x64:

```powershell
(Get-FileHash .\Everon.exe -Algorithm SHA256).Hash.ToLower()
Get-Content .\Everon.exe.sha256
```

Windows ARM64:

```powershell
(Get-FileHash .\Everon-arm64.exe -Algorithm SHA256).Hash.ToLower()
Get-Content .\Everon-arm64.exe.sha256
```

The hashes must match. On macOS:

```sh
shasum -a 256 -c Everon-macOS-universal.zip.sha256
```

### Verify publisher-signed metadata

The checksums above detect corruption but are not independent publisher authentication if downloaded from the same release page. Windows binaries have no Authenticode signature; macOS ad-hoc signing is not Developer ID authentication or notarization. The pinned RSA-3072 signature protects the update envelope, not OS launch approval. Protected Git tags alone do not make the release assets immutable.

For manual installation, the existing independent verifier can authenticate all three payloads together. On a trusted macOS/Linux environment with Python 3, OpenSSL and GitHub CLI, use a trusted source revision and confirm the tag/commit against an independently trusted record. For example, for 3.3.3 the recorded source is `e5a350fe82196ff51dff0645a8f6078b6d3b5b0b`:

```sh
git clone --branch v3.3.3 --depth 1 https://github.com/StanleyLl0yd/everon.git everon-verify
cd everon-verify
test "$(git rev-parse HEAD)" = e5a350fe82196ff51dff0645a8f6078b6d3b5b0b || exit 1
mkdir -p release/build/Release release/arm64 release/macos release/update
gh release download v3.3.3 --repo StanleyLl0yd/everon -D release/build/Release -p Everon.exe
gh release download v3.3.3 --repo StanleyLl0yd/everon -D release/arm64 -p Everon-arm64.exe
gh release download v3.3.3 --repo StanleyLl0yd/everon -D release/macos -p Everon-macOS-universal.zip
gh release download v3.3.3 --repo StanleyLl0yd/everon -D release/update -p 'everon-update-v1.*'
python3 scripts/sign-update-manifest.py --verify-only --tag v3.3.3 --commit e5a350fe82196ff51dff0645a8f6078b6d3b5b0b
```

Run in a fresh directory and stop on any error. Substitute only the intended official tag and independently established exact source SHA for another release; never use a public key from the downloaded payload or metadata as the trust anchor. This verifier needs no private key. It checks the signed metadata against the expected source/version, exact three payloads and configured publisher pin. Do not install files that fail verification, remove quarantine, or bypass OS or organization controls. If no independently trusted publisher key/source is available, first-install trust still depends on obtaining it authentically.

The release includes project and Zig notices in `LICENSES.txt`; this file is not required to run the application. See [license](../LICENSE) and [repository rules](../AGENTS.md).
