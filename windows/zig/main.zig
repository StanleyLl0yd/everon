const std = @import("std");
const a = @import("win32.zig");
const l = @import("localization.zig");
const cfg = @import("settings.zig");
const tm = @import("timer.zig");
const p = @import("power.zig");
const tr = @import("tray.zig");
const dialogs = @import("dialogs.zig");
const update = @import("update_check.zig");
const manifest = @import("update_manifest.zig");
const schedule = @import("update_schedule.zig");
const install = @import("update_stage.zig");
const H = a.Handle;
const w = a.w;
const class = w("EveronMainWindow");
const WndClass = extern struct {
    style: u32 = 0,
    proc: a.Proc,
    cls_extra: i32 = 0,
    wnd_extra: i32 = 0,
    instance: H,
    icon: H = null,
    cursor: H = null,
    background: H = null,
    menu: ?a.Wide = null,
    name: a.Wide,
};
const Msg = extern struct { hwnd: H, message: u32, wp: usize, lp: isize, time: u32, point: a.Point, private: u32 };
const Controls = extern struct { size: u32 = 8, flags: u32 = a.ICC_DATE_CLASSES | a.ICC_STANDARD_CLASSES | a.ICC_LINK_CLASS };
extern "kernel32" fn GetModuleHandleW(?a.Wide) callconv(.c) H;
extern "kernel32" fn CreateMutexW(?*anyopaque, i32, a.Wide) callconv(.c) H;
extern "kernel32" fn GetLastError() callconv(.c) u32;
extern "kernel32" fn CloseHandle(H) callconv(.c) i32;
extern "kernel32" fn Sleep(u32) callconv(.c) void;
extern "kernel32" fn CreateThread(?*anyopaque, usize, *const fn (?*anyopaque) callconv(.c) u32, ?*anyopaque, u32, ?*u32) callconv(.c) H;
extern "kernel32" fn WaitForSingleObject(H, u32) callconv(.c) u32;
extern "shell32" fn SetCurrentProcessExplicitAppUserModelID(a.Wide) callconv(.c) i32;
extern "shell32" fn SHQueryUserNotificationState(*i32) callconv(.c) i32;
extern "comctl32" fn InitCommonControlsEx(*const Controls) callconv(.c) i32;
extern "user32" fn RegisterClassW(*const WndClass) callconv(.c) u16;
extern "user32" fn RegisterWindowMessageW(a.Wide) callconv(.c) u32;
extern "user32" fn CreateWindowExW(u32, a.Wide, a.Wide, u32, i32, i32, i32, i32, H, H, H, ?*anyopaque) callconv(.c) H;
extern "user32" fn DestroyWindow(H) callconv(.c) i32;
extern "user32" fn FindWindowW(a.Wide, ?a.Wide) callconv(.c) H;
extern "user32" fn PostMessageW(H, u32, usize, isize) callconv(.c) i32;
extern "user32" fn PostQuitMessage(i32) callconv(.c) void;
extern "user32" fn DefWindowProcW(H, u32, usize, isize) callconv(.c) isize;
extern "user32" fn GetMessageW(*Msg, H, u32, u32) callconv(.c) i32;
extern "user32" fn TranslateMessage(*const Msg) callconv(.c) i32;
extern "user32" fn DispatchMessageW(*const Msg) callconv(.c) isize;
extern "user32" fn SetTimer(H, usize, u32, ?*anyopaque) callconv(.c) usize;
extern "user32" fn KillTimer(H, usize) callconv(.c) i32;
extern "user32" fn RegisterHotKey(H, i32, u32, u32) callconv(.c) i32;
extern "user32" fn UnregisterHotKey(H, i32) callconv(.c) i32;
extern "user32" fn RegisterPowerSettingNotification(H, *const a.Guid, u32) callconv(.c) H;
extern "user32" fn UnregisterPowerSettingNotification(H) callconv(.c) i32;
extern "user32" fn LoadIconW(H, a.ResourceName) callconv(.c) H;
const source_guid: a.Guid = .{ .a = 0x5d3e9a59, .b = 0xe9d5, .c = 0x4b00, .d = .{ 0xa6, 0xbd, 0xff, 0x34, 0xff, 0x51, 0x65, 0x48 } };
const saver_guid: a.Guid = .{ .a = 0xe00958c0, .b = 0xc213, .c = 0x4ace, .d = .{ 0xac, 0x77, 0xfe, 0xcc, 0xed, 0x2e, 0xee, 0xa5 } };
const key_timer = 1;
const deadline_timer = 2;
const refresh_timer = 3;
const retry_timer = 4;
const update_timer = 5;
const update_finish_timer = 6;
const update_done = a.WM_APP + 3;
comptime {
    if (update_done != 0x8003) @compileError("Unexpected update message ID");
}
const show_message = a.WM_APP + 2;

fn powerEventResetsKey(event: usize) ?bool {
    return switch (event) {
        a.PBT_APMRESUMESUSPEND, a.PBT_APMRESUMEAUTOMATIC => true,
        a.PBT_APMPOWERSTATUSCHANGE, a.PBT_POWERSETTINGCHANGE => false,
        else => null,
    };
}

fn keyWait(due: u64, now: u64) u32 {
    return @intCast(@min(due -| now, std.math.maxInt(u32)));
}

const key_errors = blk: {
    @setEvalBranchQuota(100000);
    break :blk [_][:0]const u16{
        w("Periodic key input failed. Everon will keep preventing sleep without synthetic key presses."),
        w("Не удалось отправить периодическое нажатие клавиши. Everon продолжит предотвращать сон без эмуляции клавиш."),
        w("L'envoi périodique de la touche a échoué. Everon continuera d'empêcher la veille sans frappe synthétique."),
        w("Das periodische Tastensignal ist fehlgeschlagen. Everon verhindert den Ruhezustand weiterhin ohne simulierte Tastendrücke."),
        w("L'invio periodico del tasto non è riuscito. Everon continuerà a impedire la sospensione senza pressioni simulate."),
        w("Falló el envío periódico de la tecla. Everon seguirá evitando la suspensión sin pulsaciones simuladas."),
    };
};
const UpdateResult = union(enum) { failure, current, available: update.Offer };
var update_result: UpdateResult = .failure;
fn updateWorker(hwnd: ?*anyopaque) callconv(.c) u32 {
    const current = manifest.parseVersion(l.version) catch unreachable;
    update_result = if (update.fetchVerified(current)) |found|
        if (found) |available| .{ .available = available } else .current
    else |_|
        .failure;
    _ = PostMessageW(hwnd, update_done, 0, 0);
    return 0;
}
const UpdatePresentation = enum { silent, shell, dialog };
const quns_accepts_notifications = 5;
const tdf_allow_dialog_cancellation = 0x0008;
fn updatePresentation(manual: bool, busy: bool, query_result: i32, notification_state: i32) UpdatePresentation {
    if (manual) return if (busy) .shell else .dialog;
    if (query_result != 0 or notification_state != quns_accepts_notifications) return .silent;
    return if (busy) .shell else .dialog;
}
fn versionCode(version: manifest.Version) u64 {
    return (@as(u64, version[0]) << 32) | (@as(u64, version[1]) << 16) | version[2];
}
fn appendVersion(text: *a.Text, version: manifest.Version) void {
    for (version, 0..) |part, i| {
        if (i != 0) text.add(w("."));
        text.number(part, 1);
    }
}
// commctrl.h declares these two structures with one-byte packing.
const TaskDialogCallback = *const fn (H, u32, usize, isize, isize) callconv(.c) i32;
const TaskDialogButton = extern struct { id: i32 align(1), text: a.Wide align(1) };
const TaskDialog = extern struct {
    size: u32 align(1) = @sizeOf(TaskDialog),
    parent: H align(1),
    instance: H align(1) = null,
    flags: u32 align(1) = 0,
    common: u32 align(1) = 0,
    title: ?a.Wide align(1) = null,
    icon: H align(1) = null,
    instruction: ?a.Wide align(1) = null,
    content: ?a.Wide align(1) = null,
    button_count: u32 align(1) = 0,
    buttons: ?[*]const TaskDialogButton align(1) = null,
    default_button: i32 align(1) = 0,
    radio_count: u32 align(1) = 0,
    radios: ?[*]const TaskDialogButton align(1) = null,
    default_radio: i32 align(1) = 0,
    verification: ?a.Wide align(1) = null,
    expanded: ?a.Wide align(1) = null,
    expanded_control: ?a.Wide align(1) = null,
    collapsed_control: ?a.Wide align(1) = null,
    footer_icon: H align(1) = null,
    footer: ?a.Wide align(1) = null,
    callback: ?TaskDialogCallback align(1) = null,
    data: isize align(1) = 0,
    width: u32 align(1) = 0,
};
extern "comctl32" fn TaskDialogIndirect(*const TaskDialog, ?*i32, ?*i32, ?*i32) callconv(.c) i32;
const Work = struct {
    offer: update.Offer,
    stage: ?install.Stage = null,
    cancelled: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    phase: enum { download, authorize } = .download,
    thread: H = null,
    authorized: bool = false,
    completed_click: bool = false,
    fn run(raw: ?*anyopaque) callconv(.c) u32 {
        const self: *Work = @ptrCast(@alignCast(raw orelse return 1));
        const current = manifest.parseVersion(l.version) catch unreachable;
        switch (self.phase) {
            .download => {
                const payload = update.fetchPayload(&self.offer, current, &self.cancelled) catch return 1;
                defer payload.deinit();
                if (self.cancelled.load(.acquire)) return 1;
                self.stage = install.prepare(&self.offer, current, payload.bytes()) catch return 1;
            },
            .authorize => {
                install.startHelper(&self.stage.?, current) catch return 1;
                self.authorized = true;
            },
        }
        return 0;
    }
    fn callback(hwnd: H, notice: u32, wp: usize, lp: isize, data: isize) callconv(.c) i32 {
        _ = lp;
        const self: *Work = @ptrFromInt(@as(usize, @bitCast(data)));
        switch (notice) {
            a.TDN_CREATED => {
                _ = a.SendMessageW(hwnd, a.TDM_SET_PROGRESS_BAR_MARQUEE, 1, 50);
            },
            a.TDN_BUTTON_CLICKED => {
                if (!self.completed_click and self.phase == .download and wp == a.IDCANCEL)
                    self.cancelled.store(true, .release);
                if (WaitForSingleObject(self.thread, 0) == 0) return 0;
                if (self.phase == .download and wp == a.IDCANCEL)
                    _ = a.SendMessageW(hwnd, a.TDM_ENABLE_BUTTON, a.IDCANCEL, 0);
                return 1;
            },
            a.TDN_TIMER => if (WaitForSingleObject(self.thread, 0) == 0) {
                self.completed_click = true;
                const button: usize = if (self.phase == .download) a.IDCANCEL else a.IDOK;
                _ = a.SendMessageW(hwnd, a.TDM_ENABLE_BUTTON, button, 1);
                _ = a.SendMessageW(hwnd, a.TDM_CLICK_BUTTON, button, 0);
            },
            else => {},
        }
        return 0;
    }
    fn execute(self: *Work, hwnd: H, lang: l.Language) bool {
        self.completed_click = false;
        self.thread = CreateThread(null, 0, run, self, 0, null) orelse return false;
        defer {
            _ = CloseHandle(self.thread);
            self.thread = null;
        }
        // Native modal progress keeps the app's message pump alive. Cancellation
        // is accepted only before the helper receives installation authorization.
        const config: TaskDialog = .{
            .parent = hwnd,
            .flags = a.TDF_POSITION_RELATIVE_TO_WINDOW | a.TDF_CALLBACK_TIMER | a.TDF_SHOW_MARQUEE_PROGRESS_BAR,
            .common = if (self.phase == .download) a.TDCBF_CANCEL_BUTTON else a.TDCBF_OK_BUTTON,
            .title = w("Everon"),
            .instruction = l.get(lang, if (self.phase == .download) .UpdateDownloading else .UpdatePreparing).ptr,
            .callback = callback,
            .data = @bitCast(@intFromPtr(self)),
        };
        if (TaskDialogIndirect(&config, null, null, null) < 0) {
            if (self.phase == .download) self.cancelled.store(true, .release);
            // Do not return while the worker still references stack storage.
            _ = WaitForSingleObject(self.thread, a.INFINITE);
        }
        return WaitForSingleObject(self.thread, a.INFINITE) == 0;
    }
    fn dispose(self: *Work) void {
        if (self.stage) |*stage| {
            if (!self.authorized) stage.discard();
        }
    }
};
const App = struct {
    instance: H = null,
    hwnd: H = null,
    taskbar: u32 = 0,
    settings: cfg.Settings = .{},
    power: p.Power = .{},
    tray: tr.Tray = .{},
    paused: bool = false,
    key_failed: bool = false,
    power_failed: bool = false,
    hotkey_registered: bool = false,
    ac: H = null,
    saver: H = null,
    modal: bool = false,
    menu_open: bool = false,
    exit_pending: bool = false,
    closing: bool = false,
    ready: bool = false,
    key_due: u64 = 0,
    update_schedule: schedule.Schedule = .{},
    update_history: cfg.UpdateHistory = .{},
    available_version: ?manifest.Version = null,
    update_thread: H = null,
    installing: bool = false,
    fn updateStatus(self: *App) dialogs.UpdateStatus {
        return .{
            .last = self.update_history.actual_attempt_ms,
            .next = tm.utcNow() / 10000 +| self.update_schedule.remaining(tm.tickNow()),
            .automatic = self.settings.auto_update,
            .checking = self.update_schedule.running,
        };
    }
    fn armUpdateCheck(self: *App) void {
        dialogs.refreshUpdateStatus(self.updateStatus());
        self.cancel(update_timer);
        if (!self.settings.auto_update or self.update_schedule.running or self.closing or self.installing) return;
        _ = self.set(update_timer, @intCast(@max(1, self.update_schedule.remaining(tm.tickNow()))));
    }
    fn restoreUpdates(self: *App) void {
        self.update_history = cfg.UpdateHistory.load(cfg.path);
        if (cfg.loadUpdateCache(cfg.path)) |bytes| {
            const cached = update.Offer.decode(&bytes);
            if (cached.authenticate(manifest.parseVersion(l.version) catch unreachable)) |verified| {
                self.available_version = verified.version;
            } else |_| {
                cfg.saveUpdateCache(cfg.path, null);
            }
        }
        const now = tm.utcNow() / 10000;
        self.update_schedule.restore(self.update_history.last_attempt_ms, now, tm.tickNow());
        if (self.update_history.last_attempt_ms > now) {
            self.update_history.last_attempt_ms = now;
            _ = self.update_history.save(cfg.path);
        }
        self.armUpdateCheck();
    }
    fn updateClockChanged(self: *App) void {
        if (self.update_history.last_attempt_ms != 0) {
            self.update_history.last_attempt_ms = self.update_schedule.reconciledAttempt(tm.utcNow() / 10000, tm.tickNow());
            _ = self.update_history.save(cfg.path);
        }
        self.armUpdateCheck();
    }
    fn startUpdateCheck(self: *App, manual: bool) void {
        if (self.installing) return;
        if (!self.update_schedule.start(self.settings.auto_update, manual, tm.tickNow())) {
            if (manual and self.update_schedule.running) self.notify(.UpdateChecking);
            self.armUpdateCheck();
            return;
        }
        self.cancel(update_timer);
        self.update_history.last_attempt_ms = tm.utcNow() / 10000;
        self.update_history.actual_attempt_ms = self.update_history.last_attempt_ms;
        _ = self.update_history.save(cfg.path);
        dialogs.refreshUpdateStatus(self.updateStatus());
        update_result = .failure;
        self.update_thread = CreateThread(null, 0, updateWorker, self.hwnd, 0, null);
        if (self.update_thread == null) {
            self.finishUpdateCheck();
        } else if (manual) self.notify(.UpdateChecking);
    }
    fn finishUpdateCheck(self: *App) void {
        if (!self.update_schedule.running) return;
        self.cancel(update_finish_timer);
        if (self.update_thread != null) {
            const state = WaitForSingleObject(self.update_thread, 0);
            if (state != 0) {
                // A completion message can arrive just before the worker returns.
                _ = self.set(update_finish_timer, 50);
                return;
            }
            _ = CloseHandle(self.update_thread);
            self.update_thread = null;
        }
        const manual = self.update_schedule.complete(tm.tickNow());
        self.update_history.last_attempt_ms = tm.utcNow() / 10000;
        const result = update_result;
        var text: a.Text = .{};
        var offer: ?update.Offer = null;
        self.available_version = null;
        cfg.saveUpdateCache(cfg.path, null);
        switch (result) {
            .failure => if (manual) {
                text.add(l.get(self.settings.language, .UpdateFailed));
            },
            .current => if (manual) {
                text.add(l.get(self.settings.language, .UpdateCurrent));
            },
            .available => |signed_offer| {
                const available = signed_offer.authenticate(manifest.parseVersion(l.version) catch unreachable) catch {
                    _ = self.update_history.save(cfg.path);
                    self.armUpdateCheck();
                    if (manual) self.notify(.UpdateFailed);
                    return;
                };
                self.available_version = available.version;
                cfg.saveUpdateCache(cfg.path, signed_offer.encode());
                if (manual or self.settings.auto_update) {
                    text.add(l.get(self.settings.language, .UpdateAvailable));
                    appendVersion(&text, available.version);
                    offer = signed_offer;
                }
            },
        }
        _ = self.update_history.save(cfg.path);
        self.armUpdateCheck();
        if (text.len == 0 or self.closing) return;
        var notification_state: i32 = 0;
        const query_result = if (manual) 0 else SHQueryUserNotificationState(&notification_state);
        switch (updatePresentation(manual, self.modal or self.menu_open, query_result, notification_state)) {
            .silent => return, // The authenticated tray entry remains available.
            .shell => {
                self.notifyUpdateResult(&text);
                return;
            },
            .dialog => {},
        }
        self.modal = true;
        if (offer) |signed_offer| {
            self.reviewUpdate(&text, signed_offer);
            _ = self.finishDialog();
        } else {
            _ = a.MessageBoxW(self.hwnd, text.slice().ptr, w("Everon"), a.MB_ICONINFORMATION);
            _ = self.finishDialog();
        }
    }
    fn notifyUpdateResult(self: *App, text: *const a.Text) void {
        const attempted = self.tray.added;
        self.tray.notify(self.settings.language, text.slice(), false);
        // Shell invocation is not a delivery receipt.
        if (attempted and self.available_version != null) {
            self.update_history.last_notified = versionCode(self.available_version.?);
            _ = self.update_history.save(cfg.path);
        }
    }
    fn reviewUpdate(self: *App, text: *const a.Text, offer: update.Offer) void {
        const current = manifest.parseVersion(l.version) catch unreachable;
        const verified = offer.authenticate(current) catch return;
        const lang = self.settings.language;
        self.installing = true;
        self.cancel(update_timer);
        defer {
            self.installing = false;
            if (!self.closing) {
                // A review left open past its deadline must not reopen immediately.
                const tick = tm.tickNow();
                if (self.update_schedule.deferOverdueReview(tick)) {
                    self.update_history.last_attempt_ms = tm.utcNow() / 10000;
                    _ = self.update_history.save(cfg.path);
                }
                self.armUpdateCheck();
            }
        }
        const buttons = [_]TaskDialogButton{
            .{ .id = 100, .text = l.get(lang, .UpdateDownload).ptr },
            .{ .id = 101, .text = l.get(lang, .UpdateReleasePage).ptr },
            .{ .id = a.IDCANCEL, .text = l.get(lang, .UpdateLater).ptr },
        };
        const platform: manifest.Platform = switch (@import("builtin").cpu.arch) {
            .x86_64 => .windows_x64,
            .aarch64 => .windows_arm64,
            else => unreachable,
        };
        var detail: a.Text = .{};
        appendVersion(&detail, current);
        detail.add(w(" → "));
        appendVersion(&detail, verified.version);
        detail.add(w("\n"));
        detail.number((verified.assets[@backingInt(platform)].size + 1023) / 1024, 1);
        detail.add(w(" KiB"));
        const config: TaskDialog = .{ .parent = self.hwnd, .flags = tdf_allow_dialog_cancellation, .title = w("Everon"), .instruction = text.slice().ptr, .content = detail.slice().ptr, .button_count = buttons.len, .buttons = &buttons, .default_button = a.IDCANCEL };
        var selected: i32 = a.IDCANCEL;
        if (TaskDialogIndirect(&config, &selected, null, null) < 0) {
            if (!self.closing) self.notifyUpdateResult(text);
            return;
        }
        if (self.closing) return;
        if (selected == 101) {
            self.openRelease(verified.version);
            return;
        }
        if (selected != 100) return;
        var work: Work = .{ .offer = offer };
        defer work.dispose();
        if (!work.execute(self.hwnd, lang) or work.stage == null or work.cancelled.load(.acquire)) {
            if (!work.cancelled.load(.acquire) and !self.closing) self.updateFallback(verified.version);
            return;
        }
        if (self.closing or self.exit_pending) return;
        const answer = a.MessageBoxW(self.hwnd, l.get(lang, .UpdateInstallConfirm).ptr, w("Everon"), a.MB_DEFBUTTON2 | a.MB_ICONQUESTION | a.MB_YESNO);
        if (answer != a.IDYES or self.closing or self.exit_pending) return;
        // Persist the live state before handing off, without resetting its timer.
        if (self.expire()) self.refresh();
        self.reconcileDuration();
        if (!self.settings.save(cfg.path)) {
            self.updateFallback(verified.version);
            return;
        }
        work.phase = .authorize;
        if (!work.execute(self.hwnd, lang) or !work.authorized) {
            if (!self.closing) self.updateFallback(verified.version);
            return;
        }
        if (!self.closing) _ = DestroyWindow(self.hwnd);
    }
    fn openRelease(self: *App, version: manifest.Version) void {
        var url: a.Text = .{};
        url.add(w("https://github.com/StanleyLl0yd/everon/releases/tag/v"));
        appendVersion(&url, version);
        _ = a.ShellExecuteW(self.hwnd, w("open"), url.slice().ptr, null, null, a.SW_SHOWNORMAL);
    }
    fn updateFallback(self: *App, version: manifest.Version) void {
        if (a.MessageBoxW(self.hwnd, l.get(self.settings.language, .UpdateInstallFailed).ptr, w("Everon"), a.MB_DEFBUTTON2 | a.MB_ICONWARNING | a.MB_YESNO) == a.IDYES)
            self.openRelease(version);
    }
    fn warn(self: *App, id: l.StringID) void {
        if (self.tray.added) self.tray.notify(self.settings.language, l.get(self.settings.language, id), true) else _ = a.MessageBoxW(self.hwnd, l.get(self.settings.language, id).ptr, l.get(self.settings.language, .ErrorTitle).ptr, a.MB_ICONWARNING);
    }
    fn notify(self: *App, id: l.StringID) void {
        self.tray.notify(self.settings.language, l.get(self.settings.language, id), false);
    }
    fn reconcileDuration(self: *App) void {
        if (self.settings.enabled and self.settings.timer.reconcileUtc(tm.utcNow(), tm.tickNow()))
            self.settings.dirty = true;
    }
    fn save(self: *App) void {
        if (!self.settings.save(cfg.path)) self.warn(.ErrorSaveSettings);
    }
    fn cancel(self: *App, id: usize) void {
        _ = KillTimer(self.hwnd, id);
    }
    fn set(self: *App, id: usize, ms: u32) bool {
        return SetTimer(self.hwnd, id, ms, null) != 0;
    }
    fn keyFailure(self: *App) void {
        if (!self.key_failed) self.tray.notify(self.settings.language, key_errors[@backingInt(self.settings.language)], true);
        self.key_failed = true;
    }
    fn powerUpdate(self: *App) void {
        const s = self.settings;
        const decision = p.evaluate(s.enabled, s.keep_display, s.respect_battery_saver, s.allow_display_on_battery, p.query());
        self.paused = decision.paused;
        if (self.power.apply(decision)) {
            self.power_failed = false;
            self.cancel(retry_timer);
        } else {
            const first_failure = !self.power_failed;
            self.power_failed = true;
            _ = self.set(retry_timer, 30000);
            if (first_failure) self.warn(.ErrorPowerState);
        }
    }
    fn refresh(self: *App) void {
        self.tray.refresh(self.settings, self.paused, self.power.display, self.power_failed);
    }
    fn registerHotkey(self: *App) void {
        if (self.hotkey_registered) _ = UnregisterHotKey(self.hwnd, 1);
        self.hotkey_registered = false;
        const key = self.settings.hotkey;
        if (!key.enabled) return;
        if (key.valid()) self.hotkey_registered = RegisterHotKey(self.hwnd, 1, key.modifiers | a.MOD_NOREPEAT, key.vk) != 0;
        if (!self.hotkey_registered) self.warn(.NotifyHotkeyFailed);
    }
    fn disable(self: *App, expired: bool) void {
        self.settings.enabled = false;
        self.settings.timer.clearDeadline();
        self.settings.dirty = true;
        self.armKey();
        self.cancel(deadline_timer);
        self.cancel(refresh_timer);
        // Release sleep prevention before registry I/O or a modal warning.
        self.powerUpdate();
        self.save();
        if (expired) self.notify(.NotifyTimerExpired);
    }
    fn expire(self: *App) bool {
        if (!self.settings.enabled or self.settings.timer.mode == .indefinite) return false;
        if (!tm.validDeadline(self.settings.timer.end_utc)) {
            self.disable(false);
            self.warn(.ErrorTimerState);
            return true;
        }
        if (!self.settings.timer.expired()) return false;
        self.disable(true);
        return true;
    }
    fn armKey(self: *App) void {
        self.cancel(key_timer);
        self.key_due = 0;
        if (self.power.keyAllowed(self.settings.enabled, self.paused, self.power_failed, self.settings.virtual_key)) {
            const ms = self.settings.period_sec * 1000;
            const due = tm.tickNow() + ms;
            if (self.set(key_timer, ms)) self.key_due = due else self.keyFailure();
        }
    }
    fn apply(self: *App, reset_key: bool) void {
        self.cancel(deadline_timer);
        self.cancel(refresh_timer);
        _ = self.expire();
        if (self.settings.enabled and self.settings.timer.mode != .indefinite) {
            const remaining = self.settings.timer.remainingMs();
            const interval = @max(1, @min(remaining, 600000));
            if (!self.set(deadline_timer, interval)) {
                self.disable(false);
                self.warn(.ErrorTimerState);
            }
        }
        const was_paused = self.paused;
        const was_failed = self.power_failed;
        self.powerUpdate();
        if (reset_key or was_paused != self.paused or was_failed != self.power_failed or !self.settings.enabled) self.armKey();
        if (self.settings.enabled and (self.settings.timer.mode != .indefinite or self.ac == null or self.saver == null or self.power_failed))
            _ = self.set(refresh_timer, 30000);
        self.refresh();
    }
    fn toggle(self: *App) void {
        const was_enabled = self.settings.enabled;
        self.settings.enabled = !was_enabled;
        if (was_enabled) self.settings.timer.clearDeadline() else self.settings.timer.start();
        self.settings.dirty = true;
        self.key_failed = false;
        self.apply(true);
        self.save();
        if (self.settings.notify_toggle) self.notify(if (self.settings.enabled) .NotifyEnabled else .NotifyDisabled);
    }
    fn finishDialog(self: *App) bool {
        self.modal = false;
        if (self.exit_pending and !self.closing) _ = DestroyWindow(self.hwnd);
        return self.exit_pending or self.closing;
    }
    fn quick(self: *App, minutes: ?u32, until: bool) void {
        if (self.modal) return;
        var staged = self.settings;
        if (minutes) |n| {
            staged.timer.mode = .duration;
            staged.timer.duration_minutes = n;
        } else {
            self.modal = true;
            const accepted = dialogs.quick(self.instance, self.hwnd, &staged, until);
            if (self.finishDialog() or !accepted) return;
        }
        const was = self.settings.enabled;
        self.settings.timer = staged.timer;
        self.settings.timer.start();
        self.settings.enabled = true;
        self.settings.dirty = true;
        self.apply(true);
        self.save();
        if (!was and self.settings.enabled and self.settings.notify_toggle) self.notify(.NotifyEnabled);
    }
    fn showSettings(self: *App) void {
        if (self.closing or self.menu_open) return;
        if (self.modal) {
            dialogs.activate();
            return;
        }
        self.settings.refreshAutoStart();
        const original = self.settings;
        var staged = original;
        self.modal = true;
        const accepted = dialogs.showSettings(self.instance, self.hwnd, &staged, self.updateStatus());
        if (self.finishDialog() or !accepted) return;
        // A nested modal message loop can expire or toggle the live timer.
        const changed_timer = original.timer.mode != staged.timer.mode or original.timer.duration_minutes != staged.timer.duration_minutes or original.timer.until_time.hour != staged.timer.until_time.hour or original.timer.until_time.minute != staged.timer.until_time.minute;
        staged.enabled = self.settings.enabled;
        if (!changed_timer) staged.timer = self.settings.timer else if (staged.enabled) staged.timer.start() else staged.timer.clearDeadline();
        const previous = self.settings;
        const autostart_changed = staged.auto_start != original.auto_start;
        if (autostart_changed and cfg.autoStartStatus() != original.auto_start_status) {
            self.warn(.ErrorAutoStartChanged);
            return;
        }
        // Do not replace an existing Run value until the ordinary profile is saved.
        staged.markChanges(previous);
        const saved = staged.save(cfg.path);
        const auto_result: cfg.AutoStartWrite = if (saved and autostart_changed) cfg.setAutoStart(staged.auto_start) else .ok;
        if (!saved or auto_result != .ok) {
            var rollback = previous;
            rollback.dirty = true;
            if (!rollback.save(cfg.path)) {
                self.settings.dirty = true;
                self.warn(.ErrorSettingsRollback);
            } else self.warn(if (!saved) .ErrorSaveSettings else if (auto_result == .path_too_long) .ErrorAutoStartLength else .ErrorAutoStart);
            return;
        }
        staged.refreshAutoStart();
        self.settings = staged;
        self.armUpdateCheck();
        self.key_failed = false;
        self.registerHotkey();
        self.apply(true);
    }
    fn command(self: *App, id: u32) void {
        switch (id) {
            a.IDM_TOGGLE => self.toggle(),
            a.IDM_SETTINGS => self.showSettings(),
            a.IDM_ABOUT => {
                if (self.modal) return;
                self.modal = true;
                dialogs.about(self.instance, self.hwnd, self.settings.language);
                _ = self.finishDialog();
            },
            a.IDM_EXIT => {
                if (self.modal) {
                    if (dialogs.cancelActive()) self.exit_pending = true else dialogs.activate();
                } else _ = DestroyWindow(self.hwnd);
            },
            a.IDM_TIMER_15 => self.quick(15, false),
            a.IDM_TIMER_30 => self.quick(30, false),
            a.IDM_TIMER_60 => self.quick(60, false),
            a.IDM_TIMER_120 => self.quick(120, false),
            a.IDM_TIMER_UNTIL => self.quick(null, true),
            a.IDM_TIMER_CUSTOM => self.quick(null, false),
            a.IDM_CHECK_UPDATES => self.startUpdateCheck(true),
            else => {},
        }
    }
    fn timer(self: *App, id: usize) void {
        if (id == update_timer) {
            self.cancel(id);
            self.startUpdateCheck(false);
            return;
        }
        if (id == update_finish_timer) {
            self.finishUpdateCheck();
            return;
        }
        if (self.expire()) {
            self.apply(true);
            return;
        }
        switch (id) {
            key_timer => {
                if (!self.power.keyAllowed(self.settings.enabled, self.paused, self.power_failed, self.settings.virtual_key) or self.key_due == 0) return;
                const wait = keyWait(self.key_due, tm.tickNow());
                if (wait != 0) {
                    // A queued WM_TIMER may belong to a previous arm.
                    if (!self.set(key_timer, wait)) {
                        self.cancel(key_timer);
                        self.key_due = 0;
                        self.keyFailure();
                    }
                    return;
                }
                if (!p.sendKey(self.settings.virtual_key)) self.keyFailure() else self.key_failed = false;
                // Re-arm from delivery, not the old periodic timer cadence.
                self.armKey();
            },
            deadline_timer, refresh_timer, retry_timer => self.apply(false),
            else => {},
        }
    }
    fn cleanup(self: *App) void {
        self.closing = true;
        self.ready = false;
        for ([_]usize{ key_timer, deadline_timer, refresh_timer, retry_timer, update_timer, update_finish_timer }) |id| self.cancel(id);
        if (self.update_thread != null) {
            _ = CloseHandle(self.update_thread);
            self.update_thread = null;
        }
        if (self.hotkey_registered) _ = UnregisterHotKey(self.hwnd, 1);
        if (self.ac != null) _ = UnregisterPowerSettingNotification(self.ac);
        if (self.saver != null) _ = UnregisterPowerSettingNotification(self.saver);
        _ = self.power.apply(.{});
        self.tray.remove();
    }
};
var app: App = .{};
fn proc(hwnd: H, msg: u32, wp: usize, lp: isize) callconv(.c) isize {
    if (msg == a.WM_DESTROY) {
        app.cleanup();
        PostQuitMessage(0);
        return 0;
    }
    if (!app.ready) return DefWindowProcW(hwnd, msg, wp, lp);
    if (app.taskbar != 0 and msg == app.taskbar) {
        if (!app.tray.add(hwnd, app.instance, app.settings.enabled and !app.power_failed)) app.warn(.ErrorTrayIcon);
        app.refresh();
        return 0;
    }
    switch (msg) {
        tr.message => {
            if (app.expire()) app.apply(true) else app.refresh();
            const event = a.low(@bitCast(lp));
            if (event == a.WM_CONTEXTMENU) {
                if (!app.menu_open) {
                    const owner = if (app.modal) dialogs.menuOwner() else null;
                    if (app.modal and owner == null) {
                        dialogs.activate();
                        return 0;
                    }
                    app.menu_open = true;
                    const selected = app.tray.menu(app.settings, app.paused, app.power.display, app.power_failed, owner, app.available_version);
                    app.menu_open = false;
                    if (!app.closing) app.command(selected);
                }
            } else if (event == a.NIN_SELECT or event == a.NIN_KEYSELECT) app.showSettings();
            return 0;
        },
        show_message => {
            app.showSettings();
            return 0;
        },
        update_done => {
            app.finishUpdateCheck();
            return 0;
        },
        a.WM_CLOSE => {
            if (!app.menu_open) app.command(a.IDM_EXIT);
            return 0;
        },
        a.WM_HOTKEY => {
            if (wp == 1 and app.hotkey_registered) app.toggle();
            return 0;
        },
        a.WM_TIMER => {
            app.timer(wp);
            return 0;
        },
        a.WM_POWERBROADCAST => {
            if (powerEventResetsKey(wp)) |reset_key| {
                app.apply(reset_key);
                if (reset_key) app.armUpdateCheck();
            }
            return 1;
        },
        a.WM_TIMECHANGE => {
            app.apply(false);
            app.reconcileDuration();
            app.save();
            app.updateClockChanged();
            return 0;
        },
        a.WM_QUERYENDSESSION => return 1,
        a.WM_ENDSESSION => {
            if (wp != 0) app.cleanup();
            return 0;
        },
        else => return DefWindowProcW(hwnd, msg, wp, lp),
    }
}
pub fn main() u8 {
    const current = manifest.parseVersion(l.version) catch unreachable;
    const startup = install.startup();
    switch (startup) {
        .invalid => return 1,
        .helper => |handles| return if (install.runHelper(handles, current)) 0 else 1,
        .ready => |handles| if (!install.validateReady(handles, current)) return 1,
        .normal => if (!install.waitForUpdateGate()) return 1,
    }
    _ = SetCurrentProcessExplicitAppUserModelID(w("Everon"));
    const mutex = CreateMutexW(null, 1, w("Local\\Everon_SingleInstance_Mutex")) orelse return 1;
    const already = GetLastError() == a.ERROR_ALREADY_EXISTS;
    defer _ = CloseHandle(mutex);
    app.settings = cfg.Settings.load(cfg.path);
    if (already) {
        for (0..50) |_| {
            if (FindWindowW(class, null)) |window| {
                if (PostMessageW(window, show_message, 0, 0) != 0) return 0;
            }
            Sleep(100);
        }
        app.warn(.ErrorAlreadyRunning);
        return 0;
    }
    app.settings.refreshAutoStart();
    app.instance = GetModuleHandleW(null);
    if (InitCommonControlsEx(&.{}) == 0) return 1;
    app.taskbar = RegisterWindowMessageW(w("TaskbarCreated"));
    const app_icon = LoadIconW(app.instance, a.resource(a.IDI_EVERON)) orelse {
        app.warn(.ErrorTrayIcon);
        return 1;
    };
    const wc: WndClass = .{ .proc = proc, .instance = app.instance, .icon = app_icon, .name = class };
    if (RegisterClassW(&wc) == 0) return 1;
    app.hwnd = CreateWindowExW(0, class, w("Everon"), a.WS_OVERLAPPEDWINDOW, 0, 0, 0, 0, null, null, app.instance, null);
    if (app.hwnd == null) return 1;
    defer {
        if (!app.closing) _ = DestroyWindow(app.hwnd);
    }
    // Explorer may not be ready when Windows starts the application.
    for (0..20) |attempt| {
        if (app.tray.add(app.hwnd, app.instance, app.settings.enabled)) break;
        if (attempt < 19) Sleep(500);
    }
    if (!app.tray.added) {
        app.warn(.ErrorTrayIcon);
        return 1;
    }
    const repaired_profile = app.settings.dirty;
    if (app.settings.enabled) {
        const previous_end = app.settings.timer.end_utc;
        app.settings.timer.restoreDeadline();
        if (app.settings.timer.end_utc != previous_end) app.settings.dirty = true;
    }
    app.ac = RegisterPowerSettingNotification(app.hwnd, &source_guid, a.DEVICE_NOTIFY_WINDOW_HANDLE);
    app.saver = RegisterPowerSettingNotification(app.hwnd, &saver_guid, a.DEVICE_NOTIFY_WINDOW_HANDLE);
    app.ready = true;
    app.registerHotkey();
    app.apply(true);
    if (app.settings.dirty) app.save();
    if (repaired_profile) app.warn(.ErrorTimerState);
    app.restoreUpdates();
    if (startup == .ready and !install.acknowledgeReady(startup.ready, current)) return 1;
    var message: Msg = undefined;
    while (true) {
        const result = GetMessageW(&message, null, 0, 0);
        if (result == 0) return 0;
        if (result == -1) return 1;
        _ = TranslateMessage(&message);
        _ = DispatchMessageW(&message);
    }
}

test "key timer rejects stale delivery and handles delayed delivery" {
    try std.testing.expectEqual(@as(u32, 500), keyWait(1500, 1000));
    try std.testing.expectEqual(@as(u32, 0), keyWait(1500, 1500));
    try std.testing.expectEqual(@as(u32, 0), keyWait(1500, 1800));
    const new_due: u64 = 1800 + 1000;
    try std.testing.expectEqual(@as(u32, 800), keyWait(new_due, 2000));
    try std.testing.expectEqual(@as(u32, 0), keyWait(new_due, 2800));
}

test "power status notifications preserve key cadence unless resuming" {
    try std.testing.expectEqual(@as(?bool, false), powerEventResetsKey(a.PBT_APMPOWERSTATUSCHANGE));
    try std.testing.expectEqual(@as(?bool, false), powerEventResetsKey(a.PBT_POWERSETTINGCHANGE));
    try std.testing.expectEqual(@as(?bool, true), powerEventResetsKey(a.PBT_APMRESUMESUSPEND));
    try std.testing.expectEqual(@as(?bool, true), powerEventResetsKey(a.PBT_APMRESUMEAUTOMATIC));
    try std.testing.expectEqual(@as(?bool, null), powerEventResetsKey(0));
}

test "native task dialog ABI is packed exactly as Windows SDK" {
    try std.testing.expectEqual(@as(usize, 12), @sizeOf(TaskDialogButton));
    try std.testing.expectEqual(@as(usize, 160), @sizeOf(TaskDialog));
    try std.testing.expectEqual(@as(usize, 4), @offsetOf(TaskDialog, "parent"));
    try std.testing.expectEqual(@as(usize, 140), @offsetOf(TaskDialog, "callback"));
}

test "automatic update presentation respects desktop and existing UI" {
    try std.testing.expectEqual(UpdatePresentation.dialog, updatePresentation(false, false, 0, 5));
    try std.testing.expectEqual(UpdatePresentation.shell, updatePresentation(false, true, 0, 5));
    for ([_]i32{ 0, 1, 2, 3, 4, 6, 7, 8 }) |state| {
        try std.testing.expectEqual(UpdatePresentation.silent, updatePresentation(false, false, 0, state));
        try std.testing.expectEqual(UpdatePresentation.silent, updatePresentation(false, true, 0, state));
    }
    try std.testing.expectEqual(UpdatePresentation.silent, updatePresentation(false, false, -1, 5));
    try std.testing.expectEqual(UpdatePresentation.dialog, updatePresentation(true, false, -1, 1));
    try std.testing.expectEqual(UpdatePresentation.shell, updatePresentation(true, true, -1, 1));
}
