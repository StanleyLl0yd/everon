#!/usr/bin/env bash
set -euo pipefail
cmake -S macos -B build-macos -DCMAKE_BUILD_TYPE=Release '-DCMAKE_OSX_ARCHITECTURES=arm64;x86_64' -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DEVERON_WARNINGS_AS_ERRORS=ON
cmake --build build-macos --config Release --parallel
ctest --test-dir build-macos --output-on-failure -C Release
app="build-macos/Everon.app"
binary="$app/Contents/MacOS/Everon"
archs=$(lipo -archs "$binary")
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]]
plutil -lint "$app/Contents/Info.plist"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$app/Contents/Info.plist")" == "15.0" ]]
for arch in arm64 x86_64; do
    minos=$(xcrun vtool -arch "$arch" -show-build "$binary" | awk '$1 == "minos" {print $2}')
    [[ "$minos" == "15.0" || "$minos" == "15.0.0" ]]
    echo "Verified $arch minimum macOS: $minos"
done
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == "io.github.stanleyll0yd.everon" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$app/Contents/Info.plist")" == "Everon.icns" ]]
major=$(awk '$2=="VER_MAJOR"{print $3}' src/Version.h)
minor=$(awk '$2=="VER_MINOR"{print $3}' src/Version.h)
patch=$(awk '$2=="VER_PATCH"{print $3}' src/Version.h)
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$major.$minor.$patch" ]]
cmp assets/Everon.icns "$app/Contents/Resources/Everon.icns"
for icon in Everon-menu.png Everon-menu-off.png; do
    cmp "macos/resources/$icon" "$app/Contents/Resources/$icon"
    sips -g pixelWidth -g pixelHeight "$app/Contents/Resources/$icon"
done
for lang in en ru fr de it es; do
    case "$lang" in
        en) update_label='Check for updates daily' ;;
        ru) update_label='Проверять обновления раз в сутки' ;;
        fr) update_label='Rechercher les mises à jour chaque jour' ;;
        de) update_label='Täglich nach Updates suchen' ;;
        it) update_label='Cerca aggiornamenti ogni giorno' ;;
        es) update_label='Buscar actualizaciones a diario' ;;
        *) echo "Unsupported locale: $lang" >&2; exit 1 ;;
    esac
    strings="$app/Contents/Resources/$lang.lproj/Localizable.strings"
    plutil -lint "$strings"
    [[ "$(plutil -extract settings_auto_update raw -o - "$strings")" == "$update_label" ]]
    diff <(sed -n 's/^"\([^"]*\)".*/\1/p' macos/resources/en.lproj/Localizable.strings | sort) <(sed -n 's/^"\([^"]*\)".*/\1/p' "$app/Contents/Resources/$lang.lproj/Localizable.strings" | sort)
done
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
# Ad-hoc signing satisfies the native loader without requiring a paid Developer ID.
codesign --force --sign - "$app"
codesign --verify --strict --verbose=2 "$app"
codesign -dv --verbose=4 "$app" 2>&1 | grep 'Signature=adhoc'
if "$binary" --everon-update-helper-v1; then
    echo "Unbound update helper unexpectedly accepted" >&2
    exit 1
fi
if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${RUNNER_OS:-}" == macOS ]]; then
    bash scripts/test-macos-lifecycle.sh "$app"
fi
mkdir -p build-macos/release
python3 scripts/package-macos-update.py
python3 scripts/package-macos-update.py --test
(cd build-macos/release && shasum -a 256 Everon-macOS-universal.zip > Everon-macOS-universal.zip.sha256)
verify_dir="$(mktemp -d)"
trap 'rm -rf "$verify_dir"' EXIT
ditto -x -k build-macos/release/Everon-macOS-universal.zip "$verify_dir"
codesign --verify --strict --verbose=2 "$verify_dir/Everon.app"
cmp "$binary" "$verify_dir/Everon.app/Contents/MacOS/Everon"
cmp LICENSE "$verify_dir/Everon.app/Contents/Resources/LICENSE.txt"
cmp assets/Everon.icns "$verify_dir/Everon.app/Contents/Resources/Everon.icns"
