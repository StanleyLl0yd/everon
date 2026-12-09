# Native macOS

Objective-C/AppKit, IOKit assertions, native menu bar and six interface languages. This port reconciles PR #29 with the current Zig Windows source version and canonical icon, without restoring legacy C++. Build on macOS 15 with `bash scripts/build-macos.sh` (Universal 2, deployment target macOS 13, ad-hoc signed, not notarized). No additional runtime packages.

CI verifies compilation, native policy/assertion tests, actual application startup, assertion acquisition and release on normal quit, expiration and restart, architecture, bundle resources and packaging. Physical acceptance: verify Finder and menu-bar artwork; toggle and expire each timer mode; sleep/wake and clock changes; battery and Low Power Mode; login item and hotkey registration; accessibility permission for optional synthetic input; all languages; repeated settings/menu use and quit. Do not enable synthetic input on shared or managed machines without explicit permission. Check system assertions with `pmset -g assertions`; no assertion should remain after quitting. Intel execution and physical hardware acceptance remain separate from universal compilation.

Release builds are gated by both platform CI checks. The ZIP is ad-hoc signed, not Developer ID signed or notarized. Use only normal macOS approval mechanisms and comply with organizational policy.
