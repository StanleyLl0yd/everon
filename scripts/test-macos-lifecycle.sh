#!/usr/bin/env bash
set -euo pipefail
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${RUNNER_OS:-}" == macOS ]] || {
    echo 'Lifecycle test requires a disposable GitHub-hosted macOS runner' >&2
    exit 1
}
app="$(cd "$1" && pwd)"
binary="$app/Contents/MacOS/Everon"
domain=io.github.stanleyll0yd.everon
if defaults read "$domain" >/dev/null 2>&1 || pgrep -x Everon >/dev/null; then
    echo 'Existing Everon state or process; refusing to alter it' >&2
    exit 1
fi
temp="$(mktemp -d)"
pid=
cleanup() {
    if [[ -n "$pid" ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    defaults delete "$domain" >/dev/null 2>&1 || true
    rm -rf "$temp"
}
trap cleanup EXIT
clang -fobjc-arc -Wall -Wextra -Werror -framework AppKit macos/tests/QuitApplication.m -o "$temp/quit"
seed() {
    local enabled="$1" mode="$2" end="$3" display="$4"
    defaults delete "$domain" >/dev/null 2>&1 || true
    defaults write "$domain" Enabled -bool "$enabled"
    defaults write "$domain" TimerMode -int "$mode"
    defaults write "$domain" TimerDuration -int 5
    defaults write "$domain" KeepDisplayAwake -bool "$display"
    defaults write "$domain" KeyPress -int 0
    defaults write "$domain" HotkeyPreset -int 0
    defaults write "$domain" NotifyOnToggle -bool false
    defaults write "$domain" AutoUpdateCheck -bool false
    defaults write "$domain" RespectBatterySaver -bool false
    defaults write "$domain" AllowDisplayOnBattery -bool true
    defaults write "$domain" Language -string en
    if [[ -n "$end" ]]; then defaults write "$domain" TimerEnd -date "$end"; fi
}
start_app() {
    "$binary" >"$temp/app.log" 2>&1 &
    pid=$!
}
assertions() {
    pmset -g assertions | grep -E "pid[[:space:]]+$pid\(Everon\):" || true
}
wait_assertion() {
    local expected="$1"
    for ((i=0;i<80;i++)); do
        kill -0 "$pid" 2>/dev/null || { cat "$temp/app.log"; return 1; }
        if [[ "$(assertions)" == *"$expected"* ]]; then return 0; fi
        sleep 0.25
    done
    pmset -g assertions
    cat "$temp/app.log"
    return 1
}
measure_idle() {
    local state="$1" rss cpu i
    for ((i=0;i<5;i++)); do
        kill -0 "$pid"
        read -r rss cpu <<< "$(LC_ALL=C ps -p "$pid" -o rss= -o %cpu=)"
        [[ "$rss" =~ ^[0-9]+$ && "$cpu" =~ ^[0-9]+([.][0-9]+)?$ ]]
        printf 'RESOURCE %s sample=%d rss_kib=%s ps_cpu_percent=%s\n' "$state" "$((i+1))" "$rss" "$cpu"
        sleep 1
    done
}
quit_app() {
    "$temp/quit" "$pid"
    for ((i=0;i<40;i++)); do
        if ! kill -0 "$pid" 2>/dev/null; then
            wait "$pid"
            [[ -z "$(assertions)" ]]
            pid=
            return 0
        fi
        sleep 0.25
    done
    echo 'Application did not quit normally' >&2
    return 1
}

seed true 0 '' true
start_app
wait_assertion PreventUserIdleSystemSleep
wait_assertion PreventUserIdleDisplaySleep
measure_idle enabled
quit_app
echo 'PASS: actual app acquires both power assertions and releases them on graceful quit'

seed true 1 "$(date -u -v+12S '+%Y-%m-%d %H:%M:%S +0000')" false
start_app
wait_assertion PreventUserIdleSystemSleep
[[ "$(assertions)" != *PreventUserIdleDisplaySleep* ]]
expired=false
for ((i=0;i<100;i++)); do
    kill -0 "$pid"
    if [[ -z "$(assertions)" ]] && [[ "$(defaults read "$domain" Enabled)" == 0 ]] &&
        ! defaults read "$domain" TimerEnd >/dev/null 2>&1; then
        expired=true
        break
    fi
    sleep 0.25
done
[[ "$expired" == true ]]
measure_idle disabled
quit_app
echo 'PASS: actual app expires persisted duration, clears state and releases assertion'

seed true 1 "$(date -u -v-30S '+%Y-%m-%d %H:%M:%S +0000')" false
start_app
for ((i=0;i<40;i++)); do
    kill -0 "$pid"
    if [[ "$(defaults read "$domain" Enabled)" == 0 ]] &&
        ! defaults read "$domain" TimerEnd >/dev/null 2>&1; then break; fi
    sleep 0.25
done
[[ "$(defaults read "$domain" Enabled)" == 0 ]]
! defaults read "$domain" TimerEnd >/dev/null 2>&1
[[ -z "$(assertions)" ]]
quit_app
echo 'PASS: expired timer on relaunch stays disabled'
