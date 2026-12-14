# Manual update acceptance (Windows)

Use the actual published stable executable on native Windows x64 and ARM64, in a normal standard-user session with a healthy Explorer shell. Record each architecture separately. Do not mark an unexecuted or unavailable test as passed.

| Test context | Windows x64 | Windows ARM64 |
|---|---|---|
| Date, tester | | |
| Windows version/build, native architecture | | |
| Installed version and EXE SHA-256 | | |
| Offered newer release/tag and SHA-256 | | |
| Standard user, normal Explorer session | | |
| Relevant environment (physical/VM/RDP) | | |

## Normal user journey

Use a user-owned writable folder, the official release page, and the published architecture-specific executable and SHA-256 sidecar. Close the running app before manual replacement. Affected Windows 3.3.0/3.3.1 installations need the one-time manual replacement with 3.3.2 or a later fixed release. Do not run as administrator. Do not change corporate security policy.

| Action | Expected result | x64 result | ARM64 result |
|---|---|---|---|
| Compare the SHA-256 of the downloaded EXE to its official sidecar; start the matching native executable | Hash matches; About shows the expected version; real tray icon appears and its menu/settings work | | |
| Set nondefault language, display/battery options, hotkey, daily update preference and a timer; test optional autostart only if permitted | Settings and current timer are recorded; no unexpected privilege prompt | | |
| Check for updates with the latest stable version installed | Current-version message; no download or installation | | |
| In a disposable or otherwise safe environment, temporarily lose network access and manually check; restore connectivity | Clear failure indication; app remains usable; settings and timer unchanged; subsequent check succeeds | | |
| When a genuinely newer stable release is published, start with the previous fixed updater version, start a timer, and check | New version and platform download size offered only after signed metadata verification | | |
| Choose Later or cancel before installation; check again | Current executable remains unchanged; no forced restart or silent install | | |
| Download, allow verification, then explicitly confirm installation | Verified update replaces the actual executable at the original path and restarts without elevation | | |
| Confirm version, new EXE SHA-256, tray/hotkey/settings, remaining timer and autostart | Correct new release; settings, original location, timer deadline and configured autostart preserved; no duplicate running instances | | |
| Quit normally; if practical, restart Explorer or sign out/in with configured autostart | No stale power request on quit; ordinary shell recovery/autostart works when tested | | |

Use PASS, FAIL, SKIP (with reason), or NOT TESTED. If no newer genuine release exists, defer the newer-version steps; do not request an artificial release solely for testing. A successful current-version check is discovery evidence only.

## Negative acceptance (isolated fixtures only)

Do not damage installed executables, alter ACLs, intercept HTTPS, substitute production signing keys or induce failure on a working user installation. Existing disposable CI acceptance exercises these cases using temporary sources, test keys and profiles, with the original release executable unchanged. Record the exact CI run and outcome.

| Scenario | Expected result | x64 evidence | ARM64 evidence |
|---|---|---|---|
| Invalid signature or altered signed metadata | Update rejected; no installation | | |
| Incorrect size, hash or architecture | Payload rejected; no replacement | | |
| Signed candidate starts but fails readiness | Previous executable restored and restarted; settings preserved; rejected image retained as designed | | |
| Unwritable or unsafe destination | Safe refusal/manual download path; no elevation or unrelated file writes | | |

See [update protocol](UPDATE.md), [acceptance evidence](UPDATE-ACCEPTANCE-LOG.md), [build and checksum verification](BUILD.md) and [macOS native acceptance](../macos/README.md). Hosted Combined Native Acceptance and its narrowly scoped Shell skips are not equivalent to physical full-application acceptance.
