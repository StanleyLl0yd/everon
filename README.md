# Everon

[![CI](https://github.com/StanleyLl0yd/everon/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/StanleyLl0yd/everon/actions/workflows/build.yml)
[![Windows x64 / ARM64](https://img.shields.io/badge/Windows-x64%20%2F%20ARM64-0078D4?logo=windows11&logoColor=white)](https://github.com/StanleyLl0yd/everon/releases)
[![macOS Universal 2](https://img.shields.io/badge/macOS-Universal%202-555555?logo=apple&logoColor=white)](https://github.com/StanleyLl0yd/everon/releases)
[![License](https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-blue)](LICENSE)

[English](README.md) · [Русский](README.ru.md)

A lightweight native utility that prevents automatic system sleep while enabled. Everon runs in the Windows system tray or macOS menu bar, without a main window.

**Source version:** 3.2.0 · **Platforms:** Windows x64 / ARM64 (Zig) and macOS Universal 2 (Objective-C/AppKit)

**Downloads:** [Windows x64](https://github.com/StanleyLl0yd/everon/releases/latest/download/Everon.exe) · [Windows ARM64](https://github.com/StanleyLl0yd/everon/releases/latest/download/Everon-arm64.exe) · [macOS Universal 2](https://github.com/StanleyLl0yd/everon/releases/latest/download/Everon-macOS-universal.zip)

[All releases and checksums](https://github.com/StanleyLl0yd/everon/releases) · [Official product page](https://stanleyll0yd.github.io/en/apps/everon/)

## Windows features

- Prevents automatic system sleep using the Windows `SetThreadExecutionState` API.
- Can optionally keep the display active.
- Battery-aware options can respect Windows Battery Saver and suppress display keep-awake while running on battery.
- Can optionally send F15, F16, or F17 through `SendInput` at a configurable interval from **1 second to 24 hours**.
- Three timer modes: **Indefinitely**, **For duration**, and **Until time**.
- Quick tray timers for **15 minutes**, **30 minutes**, **1 hour**, and **2 hours**, plus native **Custom...** and **Until time...** dialogs.
- Choosing a quick timer enables Everon immediately and replaces the current timer mode.
- **Until time** clearly indicates when the selected time means tomorrow.
- Duration timers use a monotonic clock while Everon is running, so changing the Windows clock does not change the active duration; a persisted UTC deadline is used to restore the timer after a restart.
- Live tray status keeps active timer information current and the tray menu shows the current Everon state.
- Active quick-duration presets are marked in the tray menu.
- Power-source changes and resume events immediately refresh the active timer and keep-awake state.
- Enable or disable Everon from the tray menu.
- Single-click the tray icon to open **Settings**.
- Uses a visually muted tray icon while Everon is disabled.
- Optional configurable global hotkey to enable or disable Everon.
- Optional start with Windows for the current user.
- Optional notifications when Everon is enabled or disabled; timer expiration and relevant errors are also reported through notifications.
- Retries the requested Windows power state after a transient `SetThreadExecutionState` failure and reports the problem once while retrying.
- Six interface languages: English, Russian, French, German, Italian, and Spanish.
- Single-instance operation: starting Everon again opens **Settings** in the running instance.
- Restores its tray icon after Windows Explorer restarts.
- Stores settings for the current user under `HKCU\Software\Everon`.
- **About** dialog with the installed version, purpose, author, license, application website, and Privacy Policy links.

## System behavior

Everon is a keep-awake utility. It prevents automatic system sleep while enabled, but does **not** intercept manual lock, sleep, sign-out, or shutdown commands and is not intended to bypass system or organization policies.

When **Respect Battery Saver** is enabled and Windows Battery Saver becomes active, Everon temporarily releases its keep-awake request and suppresses synthetic F15/F16/F17 input until Battery Saver is no longer active.

The application is portable, requires no installer, and does not require administrator privileges. If **Start with Windows** is enabled, keep the downloaded executable in a stable location; after moving the executable, enable autostart again so the stored path is updated.

## Usage

1. Download `Everon.exe` (x64) or `Everon-arm64.exe` (ARM64) from the latest [GitHub Release](https://github.com/StanleyLl0yd/everon/releases).
2. Run it.
3. Use the Everon icon in the Windows system tray:
   - right-click to see live status, enable or disable Everon, start a preset/custom/until-time timer, open **Settings** or **About**, or exit;
   - single-click to open **Settings**.
4. Configure display behavior, battery policy, optional key presses, timer mode, hotkey, notifications, language, and autostart as needed.

## Windows ARM64

Choose `Everon-arm64.exe` on Windows ARM64. It uses the same native Zig/Win32 code and ReleaseSafe compiler settings as x64. Verify its checksum against `Everon-arm64.exe.sha256`. Native ARM64 compilation, unit tests, PE and icon checks are mandatory. GitHub-hosted ARM64 Windows currently rejects independent notification-icon registration with 0x80004005; the unavailable notification API is substituted in a separate test build when independently reproduced. On that build, native menu commands are selected from the actual enabled HMENU entries without interactive MSAA/UI Automation activation; every command outcome is checked. The published EXE uses the real Windows Shell unchanged. Actual ARM64 tray registration, interactive popup activation and physical hardware acceptance remain unverified under that exception.

## macOS

Download `Everon-macOS-universal.zip` from the latest release. Extract `Everon.app`, move it to Applications if using Start at Login, and open it. Control the app from its sun icon in the menu bar. Native IOKit assertions, timer modes, display and battery policies, optional keyboard input, hotkeys, login item and six languages are supported. Synthetic keyboard input is off by default and requires explicit macOS permission.

The Universal 2 package targets macOS 13 or later; hosted CI tests on macOS 15. It is ad-hoc signed, not Developer ID signed or notarized. Gatekeeper may restrict opening it; use only the approval options provided by macOS and organizational policy. Physical battery, sleep, menu-bar appearance and Intel hardware acceptance remain separate from CI evidence. See [macOS build and acceptance notes](macos/README.md).

Verify the package with `shasum -a 256 -c Everon-macOS-universal.zip.sha256`.

## Build from source

Install Zig 0.17.1 for the native Windows architecture and PowerShell 7. From the repository root:

```powershell
./scripts/build.ps1
# On native ARM64 Windows:
./scripts/build.ps1 -Architecture arm64
```

The executable is `build/Release/Everon.exe`. CI verifies the native ReleaseSafe build, tests, PE resources and core UI scenarios. C++ v2.8.2 remains available on [legacy/cpp](https://github.com/StanleyLl0yd/everon/tree/legacy/cpp). Migration of old settings is not guaranteed.

## Verify a release checksum

```powershell
(Get-FileHash .\Everon.exe -Algorithm SHA256).Hash.ToLower()
Get-Content .\Everon.exe.sha256
```

For ARM64, use `Everon-arm64.exe` and its matching `.sha256` file instead. The two SHA-256 values must match.

## Changelog

[English](CHANGELOG.md) · [Русский](CHANGELOG.ru.md)

## License

Licensed under the **PolyForm Noncommercial License 1.0.0**. See [LICENSE](LICENSE) for the full terms.

Project and Zig notices are included in the release's `LICENSES.txt`; it is not required to run the application.

Copyright © 2026 Stanley Lloyd.

## Author

**Stanley Lloyd**