# Changelog

[![en](https://img.shields.io/badge/lang-en-red.svg)](CHANGELOG.md)
[![ru](https://img.shields.io/badge/lang-ru-blue.svg)](CHANGELOG.ru.md)

All notable changes to Everon are documented in this file.

---

## 3.3.7

- Windows: simplified how Everon reads its built-in version and selects the x64 or ARM64 update.
- macOS: consolidated timer persistence, update scheduling and dialog setup.

## 3.3.6

- Windows: show a persistent native review for verified automatic updates when the desktop permits it, with a safe Later action and tray fallback.
- macOS: repeat native update reminders at daily checks and retain the available version in the menu without forced activation. Neither platform immediately repeats an overdue review after dismissal.

## 3.3.5

- Windows: repeat daily update reminders for a still-available signed version, show the verified offer in the tray even if notification delivery is missed, and display last/next local check times in settings. The existing explicit signed installation and rollback flow is unchanged.

## 3.3.4

- Correct Windows autostart path recognition after signed self-update, including equivalent extended local paths. Preserve enabled and disabled Run registration across replacement and rollback; distinguish other-path, unavailable and oversized registrations without silently rewriting them. Registration alone does not guarantee actual sign-in startup.
- Fail closed when a persisted timer configuration is damaged or incomplete. Reconcile duration deadlines after clock changes and before update handoff; cap restored duration to its configured maximum. Guard linked profile writes so a partial save cannot re-enable an inconsistent timer, and report failed settings restoration.
- Report failed Windows execution-state requests in the tray instead of claiming normal operation. Suspend optional synthetic input while power requests are failing and resume it after recovery.
- On macOS, distinguish login registration from pending system approval and provide access to Login Items settings. Reject signed update bundles with incompatible or invalid declared or Mach-O deployment minimums before replacement. Use continuous-clock launch deadlines, retain private recovery instructions and avoid unsafe rollback on uncertain launch completion.
- Extend native regression coverage to 42 Windows unit tests, 12 timer lifecycle cases, enabled/disabled signed update and rollback transactions on both Windows architectures, and four signed macOS application replacement/recovery scenarios. Clarify independent publisher verification, release serialization and pre-auto-merge checks.
- Preserve macOS 15+ Universal 2, the existing RSA-3072 publisher pin, signed metadata format, licensing and native architecture. Documented hosted Shell exceptions and separate physical acceptance limits remain. Windows binaries are not Authenticode-signed; macOS remains ad-hoc signed, not notarized.

## 3.3.3

- Raise the minimum macOS version to 15 Sequoia; keep Universal 2 (Apple Silicon and Intel). Validate the deployment target in both Mach-O slices and the bundle plist. On macOS 13/14, stay on [3.3.2](https://github.com/StanleyLl0yd/everon/releases/tag/v3.3.2) until the OS is upgraded; do not install the new release even if an older updater offers it.
- Verify the pinned publisher key in all three actual build artifacts, including both macOS slices, before signing and publication. Use macOS 26 hosted CI without relaxing native acceptance.
- Respect the user's display-on-battery preference when the power source is unknown on Windows and macOS: keep the display awake only when explicitly permitted on battery or external AC power is identified. The battery-display setting is enabled by default. Windows now honors a reported active Battery Saver state even when AC status is unknown. This can affect PCs, virtual machines and remote desktop sessions with unavailable power-source information.
- Name existing Win32 dialog, notification, initialization and language constants without changing their values; verify them against the SDK.
- Preserve LF checkout for shell/Python scripts, the version header and release request markers. Document safe manual update acceptance separately from disposable negative tests.

## 3.3.2

- Fix Windows update discovery: preserve canonical LF in the embedded publisher public-key file across Git checkouts. Add a native regression test for the configured key format.
- Confirm actual public 3.3.1 discovery and pinned signature verification on native Windows x64 and ARM64 after the fix. Keep the existing publisher key, signed metadata format and all security checks unchanged.
- Windows users affected by the 3.3.0/3.3.1 update-check failure must exit Everon and manually replace the executable at its existing path with the official 3.3.2 build for their architecture. No key change or security bypass is needed. Eligible macOS installations can continue using signed updates.
- No new features. Existing hosted Shell and physical acceptance limitations remain; end-user installation of the published fix is not yet demonstrated.

## 3.3.1

- Maintenance release following a complete two-pass review of the Windows and macOS codebase, build and release tooling, tests and resources.
- Simplify equivalent Windows timer handlers and updater staging error cleanup, and consolidate macOS timer activation and fixed ZIP/Mach-O parsing logic without changing intended behavior.
- Remove unreachable update-prompt translations while preserving all six supported languages; update build and release documentation.
- Preserve the existing publisher trust anchor, signed update format, security checks, settings, active timers and rollback behavior. Native CI and SonarCloud verification passed for the reviewed refactoring; existing hosted Shell and physical acceptance limitations remain.
- Eligible installations of 3.3.0 can use the built-in updater to install this release. Manual downloads remain available.

## 3.3.0

- Check for stable updates on Windows x64, Windows ARM64 and macOS Universal 2. Daily checks are enabled by default and contact `api.github.com` over HTTPS once per 24 hours while the app is open. Disable automatic checks in Settings; manual checks remain available. GitHub receives ordinary connection information; no settings, account identifier or telemetry are sent by Everon.
- Review the current and available versions, download size and official release notes. Downloads and installations require explicit confirmation; downloads can be cancelled.
- Authenticate update metadata with the embedded publisher key and verify the exact platform payload before installation. No administrator privileges, resident updater service, additional runtime or account required.
- Replace the application at its existing path, preserve preferences, timer deadlines and startup settings, and retain a recoverable backup for startup-failure rollback. Unsafe or unwritable installations fall back to the official release page.
- Install this first self-update-capable version manually from the official release. Subsequent eligible stable releases carry a signed update manifest. The macOS package remains ad-hoc signed, not notarized.
- Windows CI uses Combined Native Acceptance: existing native application checks plus actual signed installation and rollback under a standard user. The independently reproduced cross-user hosted Shell access-denied condition may skip only the additional full application update scenarios; that integrated interactive experience is not verified when skipped. The previous ARM64 hosted Shell limitation remains separately scoped. macOS full signed application replacement and rollback remain required.

## 3.2.0

- Add native Windows ARM64 release executable and SHA-256 alongside Windows x64 and macOS Universal 2.
- Preserve the same Zig/Win32 production code, ReleaseSafe settings and canonical resources.
- Native ARM64 unit tests, PE/icon verification and independent lifecycle tests are required. The known hosted Shell registration error 0x80004005 has an explicitly approved, conditional test-only exception: a separate executable substitutes the unavailable notification API and selects enabled commands from the actual native HMENU tree, without interactive popup activation. All command outcomes remain checked. Real ARM64 tray registration, interactive popup activation and physical hardware acceptance remain unverified when this exception applies; the published executable does not contain the substitution.

## 3.1.0

- Add native macOS Universal 2 support alongside Windows x64: menu-bar app, IOKit power assertions, three timer modes, battery policies, settings, hotkeys, login item and six languages.
- Preserve canonical Awake Sun artwork with transparent active and disabled menu-bar variants.
- Use event-driven power and timer handling; keep optional keyboard input disabled by default and require native permission.
- Verify native macOS startup, assertion ownership, expiration, graceful quit, architecture, resources and package integrity in CI. The bundle is ad-hoc signed, not notarized; physical hardware acceptance remains separate.

## 3.0.3

- Transparent golden Awake Sun tray icon and transparent gray disabled variant; preserve the canonical app/file icon.
- Explicit dialog icons and final-executable Windows Shell extraction checks on a fresh file path, including small/large icon rendering and both tray states.

## 3.0.2

- New canonical Awake Sun icon for the executable, tray and dialogs, with ten Windows icon sizes and macOS raster assets for future integration.
- Load only Everon's own icon in the tray; no unrelated system icon fallback. Use 32-bit bitmap frames for small tray sizes and verify every embedded icon frame against the source ICO.

## 3.0.1

- Fixed switching and saving timer modes in Settings.
- Register the tray icon by window and ID so the unsigned portable executable can move; retry registration during startup.
- Preserve the periodic key deadline across ordinary power notifications.
- Show hours and minutes in time pickers, refresh autostart on opening Settings, and handle version-4 tray callbacks once.
- Removed the system-reserved Win+Pause hotkey; existing Win+Pause settings are treated as disabled.
- Keep Enable/Disable and Exit accessible from the tray while a dialog is open. Clicking the icon brings the existing dialog forward; exiting discards pending edits.
- Added native regression checks for all six timer mode transitions, launching the executable from another directory, external autostart changes and tray actions with Settings open.

## 3.0.0

- Rewritten in native Zig/Win32 for Windows 10/11 x64, retaining the user-facing features, interface and six languages.
- One portable EXE without additional runtime installation.
- Fixed the single-instance mutex lifetime.
- The final C++ version remains on `legacy/cpp`; old settings migration is not guaranteed.

## 2.8.2 — 2026-09-03

### Changed

- Replaced the GitHub repository link in the About dialog with the Everon application website.
- Added a localized Privacy Policy link to the About dialog.
- Regular About-dialog navigation now stays on the public Everon website instead of sending users to GitHub.

## 2.8.1 — 2026-09-02

### Changed

- Replaced the Everon application icon with a new modern high-contrast design optimized for both large and small Windows icon sizes.

### Maintenance

- Refreshed the native Windows icon resource without changing application behavior.

## 2.8.0 — 2026-08-27

### Added

- Added live tray status refresh so active timer information remains current while Everon runs.
- Added a status line to the tray menu and check marks for active quick-duration presets.
- Added native `Custom...` duration and dedicated `Until time...` quick-timer dialogs.
- Added battery-aware options to respect Windows Battery Saver and optionally allow display keep-awake while on battery.
- Added explicit power/resume handling so active timers and keep-awake state are refreshed after resume or power-source changes.
- Added battery-policy regression tests and expanded Settings coverage.

### Changed

- Quick timers no longer require opening the full Settings dialog for custom duration or until-time selection.
- Synthetic F15/F16/F17 input pauses while Battery Saver policy is actively suspending keep-awake behavior.
- The Settings dialog now exposes battery behavior without changing existing defaults for upgraded users.

### Security and maintenance

- Pinned GitHub Actions to immutable commit SHAs and current Node 24 action versions.
- Split release build/test and publish into separate least-privilege jobs.
- Manual releases now build the exact workflow-dispatch commit through `github.sha`.
- Added protected `v*` release-tag rules and expanded regression coverage for Settings and power handling.

## 2.7.0 — 2026-08-26

### Added

- Added quick tray timers for 15 minutes, 30 minutes, 1 hour, and 2 hours.
- Added a localized Tomorrow indicator when an Until time selection resolves to the next day.
- Added automatic retry and a single warning notification when Windows temporarily rejects the requested power state.

### Changed

- Duration timers now use a monotonic clock while Everon is running, so system clock changes do not alter the active duration. A persisted UTC deadline remains the restart recovery source.
- Power-state bookkeeping now changes only after `SetThreadExecutionState` succeeds.
- Expanded timer regression coverage for monotonic timing, restart recovery, and next-day time selection.
- Removed obsolete localization entries that were no longer used by the current interface.

## 2.6.1 — 2026-08-26

### Changed

- Replaced the About message box with a compact native Win32 dialog.
- Made the GitHub repository URL in About a keyboard-accessible clickable `SysLink` that opens in the default browser.

## 2.6.0 — 2026-08-26

### Changed

- Refreshed the native Settings dialog with a wider Segoe UI layout and removed runtime control repositioning.
- Simplified global hotkey configuration: selecting `None` disables it; any selected hotkey enables it.
- Disabled the key-press interval controls when synthetic key presses are turned off.
- A single tray-icon click now opens Settings; keyboard tray activation is also supported.
- Added a visually muted tray icon for the disabled state.
- Simplified About to show the version, purpose, author, license, and GitHub repository.

## 2.5.1 — 2026-08-26

### Fixed

- Preserved unsaved key-press and hotkey selections when changing the interface language.
- Hardened registry string parsing against malformed non-terminated values.
- Removed the `MAX_PATH` limitation from executable-path detection used by autostart.

### Security and reliability

- Added explicit `asInvoker` / `uiAccess=false` execution policy to the application manifest.
- Enabled MSVC SDL, Control Flow Guard, and CET compatibility hardening.
- Added HotkeyManager regression tests and stricter validation of persisted hotkey values.
- Made GitHub releases tag-driven and immutable: existing release assets are no longer overwritten.

## 2.5 — 2026-08-26

### Changed

- Standardized all application and executable metadata on the PolyForm Noncommercial License 1.0.0.
- Updated the application version to 2.5.
- Refined the settings dialog layout to give localized labels more room.
- Updated product metadata to describe Everon accurately as a utility that keeps the PC awake.
- Expanded English and Russian documentation with build, testing, compatibility, and portable-use information.

### Added

- CMake-based reproducible Windows build.
- GitHub Actions workflow for x64 Release builds.
- CTest-based `TimerMode` regression tests.
- Automatic SHA-256 generation for CI build artifacts.

### Maintenance

- Removed the generated Visual Studio resource-editor cache file `src/app.aps` from version control.

## 2.4 — 2026-02-10

- Tray utility for preventing automatic sleep.
- Optional display keep-awake mode.
- Optional F15/F16/F17 key presses.
- Indefinite, duration, and until-time timer modes.
- Global toggle hotkey.
- Optional Windows autostart.
- Six interface languages: English, Russian, French, German, Italian, and Spanish.
- Reliability improvements for tray restoration, timer persistence, DST handling, and WinAPI error checking.
