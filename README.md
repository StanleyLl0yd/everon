<p align="center">
  <img src="assets/Everon.png" width="128" height="128" alt="Everon">
</p>

<h1 align="center">Everon</h1>

<p align="center"><strong>Stay awake. On your terms.</strong></p>

<p align="center">
  <a href="https://github.com/StanleyLl0yd/everon/actions/workflows/build.yml"><img alt="Build" src="https://github.com/StanleyLl0yd/everon/actions/workflows/build.yml/badge.svg?branch=main"></a>
  <a href="https://github.com/StanleyLl0yd/everon/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/StanleyLl0yd/everon?label=release&amp;sort=semver"></a>
  <a href="https://github.com/StanleyLl0yd/everon/releases/latest"><img alt="Windows x64 and ARM64" src="https://img.shields.io/badge/Windows-x64%20%2F%20ARM64-0078D4?logo=windows11&amp;logoColor=white"></a>
  <a href="https://github.com/StanleyLl0yd/everon/releases/latest"><img alt="macOS Universal 2" src="https://img.shields.io/badge/macOS-Universal%202-555555?logo=apple&amp;logoColor=white"></a>
  <a href="LICENSE"><img alt="PolyForm Noncommercial 1.0.0" src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-blue"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.ru.md">Русский</a> · <a href="https://stanleyll0yd.github.io/en/apps/everon/">Website</a>
</p>

Ever had a big download, a long render or a presentation interrupted by a computer that decided it was bedtime? Everon keeps your computer awake for as long as you need it — and lets it rest when you're done.

It's a small native app for Windows and macOS that lives in your system tray or menu bar. No big window to babysit, no account to create, no unnecessary fuss.

## Get Everon

**Starting with 3.3.3, Everon requires macOS 15 Sequoia or later.** The last release targeting older systems, [3.3.2](https://github.com/StanleyLl0yd/everon/releases/tag/v3.3.2), remains available for macOS 13 Ventura and 14 Sonoma. On those systems, do not install 3.3.3 or later; existing updaters may still offer an incompatible release. Disable daily update checks in Settings if you remain on an older OS. Consult Apple's security release information for the current OS support status.

**Version 3.3.5** — choose the build for your computer.

| Platform | Download |
| --- | --- |
| Windows x64 | [Everon.exe](https://github.com/StanleyLl0yd/everon/releases/latest/download/Everon.exe) |
| Windows ARM64 | [Everon-arm64.exe](https://github.com/StanleyLl0yd/everon/releases/latest/download/Everon-arm64.exe) |
| macOS 15+ (Apple silicon & Intel) | [Everon-macOS-universal.zip](https://github.com/StanleyLl0yd/everon/releases/latest/download/Everon-macOS-universal.zip) |

[All releases, release notes and SHA-256 checksums](https://github.com/StanleyLl0yd/everon/releases/latest)

**Windows:** download the right EXE and run it. No installer or administrator privileges needed. The EXEs are not Authenticode-signed. For first installation or manual replacement, see [verification of the publisher-signed release metadata](docs/BUILD.md#verify-publisher-signed-metadata).

**macOS:** unzip the app and open it. Move Everon to Applications if you want it to launch at login. The package is ad-hoc signed, not notarized; macOS may ask you to approve it through its normal security controls.

## Small app, useful tricks

- **Stay awake your way.** Keep the computer awake indefinitely, for a set duration or until a particular time. Quick timers for 15, 30, 60 and 120 minutes are a couple of clicks away.
- **Keep the screen on — or don't.** Prevent system sleep without keeping the display lit unnecessarily. Battery-aware settings help avoid wasting power.
- **One shortcut is enough.** Toggle Everon using a configurable global hotkey, or use its tray or menu-bar icon.
- **Set it and forget it.** Optional launch at login, saved preferences, timer status and six interface languages: English, Russian, German, French, Italian and Spanish.
- **A little extra, if you need it.** Optional periodic key input is off by default. On macOS, it requires explicit system permission.

## Make yourself comfortable

On Windows, click the sun icon to open settings or right-click for quick actions. On macOS, use the sun in the menu bar. Choose your timer, decide whether to keep the display on, and enable Everon. You can turn it off at any time.

Moving your portable Windows EXE? Register its new path if you use autostart. A Windows Run entry is registration, not proof that Windows permits or performs startup; check Startup apps and verify at your next sign-in. On macOS, login items may require approval in System Settings.

## Updates

**Windows 3.3.0 and 3.3.1:** if the update check fails, exit Everon and manually replace its EXE with the latest official build for your architecture at the same path. A Windows checkout line-ending issue prevented the affected builds from loading the embedded publisher key. The key itself and signature requirements are unchanged. Windows versions before 3.3.0 and macOS versions before 3.3.0 also need an initial manual upgrade. The fixed Windows updater and eligible macOS installations support signed updates. Use **Check for updates** in the tray or menu bar to review a newer stable version and its download size, or open the official release notes. Automatic checks are enabled by default and contact `api.github.com` over HTTPS once per 24 hours while Everon is open (including first launch or a missed check at startup/resume). Disable **Check for updates daily** in Settings to stop automatic checks; manual checks remain available. Checking a newer version also retrieves signed metadata from GitHub. Application binaries are downloaded and installed only on explicit user action.

Everon verifies signed update metadata and the exact platform download before replacing the app. It is designed to preserve settings and an active timer and attempts to restore the previous version if startup fails. If launch or replacement status is uncertain, recovery may require manual action; retain recovery files and follow the [update instructions](docs/UPDATE.md). If the current location cannot be updated safely, download the new version manually. On macOS, use a writable, user-owned application location and follow normal Gatekeeper prompts.

## Quiet by design

Everon works with native operating-system power controls. It doesn't need an online account, a cloud service or a large runtime framework. Your preferences stay on your computer. Update checks use the public GitHub Releases service, which receives ordinary connection information such as your IP address and request headers. Everon does not send your settings or an account identifier, and does not include analytics or telemetry. No update requests are made while the app is closed.

It prevents automatic sleep; it does not override manual lock, sleep, shutdown or organizational security policies. Your computer should still listen to you, not the other way around.

## Under the hood

Native Zig/Win32 on Windows and Objective-C/AppKit on macOS. Small binaries, local settings and a deliberately modest footprint.

Windows ARM64 and the macOS Universal 2 package have hosted CI coverage; actual ARM64 tray registration and interactive menu activation have a documented runner limitation. Physical hardware and Intel runtime acceptance are not implied by compilation. See [build and verification notes](docs/BUILD.md) for details, source builds and checksum verification.

[Changelog](CHANGELOG.md) · [Report an issue](https://github.com/StanleyLl0yd/everon/issues) · [Build from source](docs/BUILD.md)

## License

Available under the [PolyForm Noncommercial License 1.0.0](LICENSE) for noncommercial use.

Made by **Stanley Lloyd**.
