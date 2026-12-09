# Everon Update v1

Target: next product release 3.3.0, Windows x64/ARM64 and macOS Universal 2. Not a released feature. Same user-visible flow on all platforms: check, review stable release, download, verify, explicit install/restart, recover on failure. Manual checks plus automatic daily checks enabled by default, no resident service, no elevation or paid dependency.

## Signed metadata

Fixed public GitHub repository StanleyLl0yd/everon. Each eligible stable release has exactly three expected platform assets and two additional assets: `everon-update-v1.txt` and `everon-update-v1.sig`. The latter contains exactly 384 raw signature bytes (not text). Manifest is ASCII, LF only, final LF required, exact ordered six lines:

```text
everon-update-v1
version=3.3.1
commit=0123456789abcdef0123456789abcdef01234567
windows-x64=967168:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
windows-arm64=851456:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
macos-universal=1170588:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
```

Fields are canonical decimal version components 0–65535 (three components, no leading zeroes), exact 40-character lowercase commit SHA, decimal positive byte count up to 32 MiB, colon, 64 lowercase SHA-256 hex characters. No alternate keys, optional fields, duplicate lines, URL fields, whitespace, CR, extra lines or algorithm negotiation. Maximum manifest 1024 bytes. Asset filenames are fixed by platform: Everon.exe, Everon-arm64.exe, Everon-macOS-universal.zip. Stable tag must equal v<version>; reject same version and downgrade. Authenticate exact manifest bytes before trusting content. Verify expected asset size/hash before execution and again at the install boundary.

Use RSA-3072, exponent 65537, PKCS#1 v1.5/SHA-256 (native Windows CNG and macOS Security.framework). This deliberately supersedes the earlier Ed25519 preference: both platforms have documented native APIs for this format, no additional library or Swift bridge. The one public modulus can be represented as 384 bytes; test fixtures use a throwaway key whose private key is not retained. The test key MUST NOT be a production trust anchor. Production key must be separately provisioned as the sole authoritative lowercase modulus file `windows/zig/update_public_key.hex` (768 hex characters followed by LF). Windows embeds it directly; macOS CMake embeds the same source value; release signer reads that file. `UNCONFIGURED` permits development CI only and cannot authenticate production updates. The pinned APIs accept no caller-provided key. No fallback to test key, arbitrary public keys, unsigned metadata or hashes alone. Private key never committed or printed. Release publication must sign the exact verified payload and verify signatures against the embedded production key before publishing. The repository's signing tool, `scripts/sign-update-manifest.py`, takes the verified artifact paths and exact tag/commit, reads the signing key only from the `EVERON_UPDATE_SIGNING_KEY` environment variable, checks its public modulus against the pinned source key, and verifies its own generated signature. Run `python3 scripts/sign-update-manifest.py --self-test` on a Unix host with OpenSSL; that test uses an ephemeral throwaway key. The production signer is not connected to release publication until the production key and native install paths are ready. Initial updater release is manually acquired; plan a separately reviewed key rotation mechanism before rotating. Without production signing key, installation remains disabled.

## Daily check policy

Automatic update checks are enabled by default on all platforms, once per 24 hours while Everon is running. Check on first launch or after a missed interval at startup/resume; persist the last attempted check in local settings so restarting does not cause repeated network requests. Schedule a single next-due wakeup, not frequent polling. Use a monotonic interval in-process and bounded UTC reconciliation across restarts, including clock changes. Manual checks remain available at any time and a completed attempt resets the next daily interval; coalesce concurrent requests. If offline or the API fails, keep running silently and try at the next daily opportunity; report errors for manual checks. Notify once per newly authenticated newer stable version; no duplicate notification on each daily check. Provide a localized settings checkbox to disable automatic checks. No network activity while the application is closed, no service or scheduled OS task. Download, install and restart only on explicit user action.

## Release discovery

The native check uses the fixed public GitHub latest-release API with HTTPS certificate validation, no redirects, no authentication/cookies, bounded response (512 KiB) and request/resource timeouts. Ignore supplied URLs and reject non-stable tags, drafts and prereleases. For a newer numeric version, request only the fixed GitHub release paths for the manifest and signature, accept at most one HTTPS redirect to an exact allowlisted GitHub asset host, enforce 1024/384-byte bounds, authenticate the manifest with the embedded key and require equality with the discovered stable tag. Native backends return only verified newer manifests; unsigned or unconfigured responses fail closed. Native daily scheduling, persisted opt-out/attempt and notification state, manual menu checks and localized results are wired on both platforms. This draft exposes only an official release-page action for a verified new version; actual download/install UI and payload transport are not yet implemented. The Linux signing self-test is a Build gate.

## Native replacement

Windows: bounded WinHTTP, fixed HTTPS endpoints/allowed asset redirects; stage on the original EXE volume, validate PE target and installation identity, trusted short-lived helper from current executable, wait for graceful exit, ReplaceFileW with backup, restart at original path and validate readiness, recover old EXE on failure. Preserve registry settings, original filename, autostart and timer deadline.

macOS: bounded URLSession with redirect validation, stage in same-volume item replacement location, verify archive bytes before extraction, reject path traversal, symlinks/special files and unexpected bundle contents; validate bundle ID, version, both Mach-O slices and strict ad-hoc code-signing integrity (not independent publisher trust), use trusted short-lived helper and documented same-volume replacement retaining backup. Wait for old app exit, replace the whole .app bundle at its actual writable path, launch and validate readiness, roll back on failure. Preserve defaults, login item identity and timer state. Do not remove quarantine, bypass Gatekeeper, request admin privileges, or overwrite arbitrary paths. If translocated/read-only/managed, offer manual installation.

## Acceptance

Real successful replacement/restart and failure recovery on each platform (including ARM64 within existing scoped Shell test limitations); negative signatures, hashes, sizes, versions, architecture, extraction paths and redirects; interrupted/locked/read-only installs; settings/timer/login preservation; six locales; first launch, due/not-due, restart, sleep/resume, clock adjustment, offline, disabled automatic checks, manual reset of interval, concurrent check coalescing, and notification deduplication. Existing security and release gates unchanged. Production updater is not enabled until trusted release signing and real replacement tests pass.
