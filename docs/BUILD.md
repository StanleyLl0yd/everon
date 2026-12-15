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

See [macOS build and acceptance notes](../macos/README.md). Universal 2 targets macOS 15+ starting with the next release, with hosted CI on macOS 26. The published 3.3.2 remains the last build targeting macOS 13+. The package is ad-hoc signed, not Developer ID signed or notarized. Physical battery, sleep, menu bar, login, hotkey, and Intel hardware acceptance remain separate from CI evidence. Use the OS's normal approval controls and respect organizational policy.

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

The release includes project and Zig notices in `LICENSES.txt`; this file is not required to run the application. See [license](../LICENSE) and [repository rules](../AGENTS.md).
