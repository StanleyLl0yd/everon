# Everon

[![Windows CI](https://github.com/StanleyLl0yd/everon/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/StanleyLl0yd/everon/actions/workflows/build.yml)
[![Windows x64](https://img.shields.io/badge/Windows-x64-0078D4?logo=windows11&logoColor=white)](https://github.com/StanleyLl0yd/everon/releases)
[![License](https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-blue)](LICENSE)

[English](README.md) · [Русский](README.ru.md)

A lightweight native Windows tray utility that prevents automatic system sleep while it is enabled. Everon runs without a main window and is controlled from the system tray.

**Source version:** 2.8.2 · **Platform:** Windows x64 · **Language:** C++20

[GitHub Releases](https://github.com/StanleyLl0yd/everon/releases)

## Features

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

When **Respect Battery Saver** is enabled and Windows Battery Saver becomes active, Everon temporarily releases its keep-awake request and suppresses synthetic F15/F16/F17 input until Battery Saver is no longer active. Existing installations keep the previous behavior unless this option is enabled.

The application is portable, requires no installer, and does not require administrator privileges. If **Start with Windows** is enabled, keep `Everon.exe` in a stable location; after moving the executable, enable autostart again so the stored path is updated.

## Usage

1. Download `Everon.exe` from the latest [GitHub Release](https://github.com/StanleyLl0yd/everon/releases).
2. Run it.
3. Use the Everon icon in the Windows system tray:
   - right-click to see live status, enable or disable Everon, start a preset/custom/until-time timer, open **Settings** or **About**, or exit;
   - single-click to open **Settings**.
4. Configure display behavior, battery policy, optional key presses, timer mode, hotkey, notifications, language, and autostart as needed.

## Windows 10/11 Zig migration (development preview)

The next native Windows x64 implementation is being developed in Zig for Windows 10 and Windows 11 only. Stable downloads still use the C++ implementation. The final C++ source remains available on [legacy/cpp](https://github.com/StanleyLl0yd/everon/tree/legacy/cpp) for anyone who wants to maintain it.

The Zig candidate uses direct Win32 APIs and the existing native resources. It is not a production release: security mitigations, desktop compatibility and full behavior verification remain release requirements. See [migration #36](https://github.com/StanleyLl0yd/everon/issues/36).

To build and test the development candidate on Windows x64, use the pinned Zig 0.17.1 toolchain from the [migration workflow](.github/workflows/zig-migration.yml):

```powershell
New-Item -ItemType Directory -Force zig-out | Out-Null
zig test windows/zig/tests.zig -target x86_64-windows.win10 -O ReleaseSafe -lkernel32 -luser32 -ladvapi32 -lshell32 -lgdi32 -lcomctl32
zig build-exe windows/zig/main.zig src/app.rc src/app.manifest -target x86_64-windows.win10 -O ReleaseSafe -fstrip --subsystem windows -lkernel32 -luser32 -ladvapi32 -lshell32 -lgdi32 -lcomctl32 "-femit-bin=zig-out/Everon.exe"
```

The generated executable is a development candidate, not an approved release.

## Build stable C++ from source

Requirements: Visual Studio or Visual Studio Build Tools with **Desktop development with C++**, and CMake 3.21 or newer.

```powershell
cmake -S . -B build -A x64 -DBUILD_TESTING=ON
cmake --build build --config Release --parallel
ctest --test-dir build -C Release --output-on-failure
```

The executable is normally created at:

```text
build\Release\Everon.exe
```

CI covers the Windows x64 Release build, timer behavior, hotkey parsing/serialization, Settings state, PowerManager behavior, battery-policy decisions, and SHA-256 generation for the build artifact.

Main stack: C++20, native Win32 API, CMake, and CTest.

## Verify a release checksum

```powershell
(Get-FileHash .\Everon.exe -Algorithm SHA256).Hash.ToLower()
Get-Content .\Everon.exe.sha256
```

The two SHA-256 values must match.

## Changelog

[English](CHANGELOG.md) · [Русский](CHANGELOG.ru.md)

## License

Licensed under the **PolyForm Noncommercial License 1.0.0**. See [LICENSE](LICENSE) for the full terms.

Copyright © 2026 Stanley Lloyd.

## Author

**Stanley Lloyd**