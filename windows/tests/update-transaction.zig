// Independent native transaction fixture; never built into release binaries.
const a = @import("win32.zig");
const l = @import("localization.zig");
const cfg = @import("settings.zig");
const p = @import("power.zig");
const manifest = @import("update_manifest.zig");
const install = @import("update_stage.zig");
const fixture = @import("update-fixture.zig");
const H = a.Handle;
const w = a.w;
const class = w("EveronTransactionFixtureWindow");
const WndClass = extern struct {
    style: u32 = 0, proc: a.Proc, cls_extra: i32 = 0, wnd_extra: i32 = 0,
    instance: H, icon: H = null, cursor: H = null, background: H = null,
    menu: ?a.Wide = null, name: a.Wide,
};
const Msg = extern struct { hwnd: H, message: u32, wp: usize, lp: isize, time: u32, point: a.Point, private: u32 };
extern "kernel32" fn GetModuleHandleW(?a.Wide) callconv(.c) H;
extern "user32" fn RegisterClassW(*const WndClass) callconv(.c) u16;
extern "user32" fn CreateWindowExW(u32,a.Wide,a.Wide,u32,i32,i32,i32,i32,H,H,H,?*anyopaque) callconv(.c) H;
extern "user32" fn DestroyWindow(H) callconv(.c) i32;
extern "user32" fn PostQuitMessage(i32) callconv(.c) void;
extern "user32" fn DefWindowProcW(H,u32,usize,isize) callconv(.c) isize;
extern "user32" fn GetMessageW(*Msg,H,u32,u32) callconv(.c) i32;
extern "user32" fn TranslateMessage(*const Msg) callconv(.c) i32;
extern "user32" fn DispatchMessageW(*const Msg) callconv(.c) isize;
fn proc(hwnd:H,msg:u32,wp:usize,lp:isize) callconv(.c) isize {
    if (msg==0x10) { PostQuitMessage(0); return 0; }
    return DefWindowProcW(hwnd,msg,wp,lp);
}
pub fn main() u8 {
    const current=manifest.parseVersion(l.version) catch unreachable;
    const startup=install.startup();
    switch (startup) {
        .invalid => return 1,
        .helper => |handles| return if (install.runHelper(handles,current)) 0 else 1,
        .ready => |handles| if (!install.validateReady(handles,current)) return 1,
        .normal => if (!install.waitForUpdateGate()) return 1,
    }
    var settings=cfg.Settings.load(cfg.path);
    const expected_autostart = fixture.expectedAutoStart() catch return 2;
    if (!settings.enabled or settings.timer.expired() or settings.auto_update or cfg.autoStartEnabled() != expected_autostart) return 2;
    settings.timer.restoreDeadline();
    var power:p.Power=.{};
    if (!power.apply(p.evaluate(settings.enabled,settings.keep_display,settings.respect_battery_saver,settings.allow_display_on_battery,p.query()))) return 3;
    defer { _=power.apply(.{}); }
    const instance=GetModuleHandleW(null);
    const wc:WndClass=.{.proc=proc,.instance=instance,.name=class};
    if (RegisterClassW(&wc)==0) return 4;
    const hwnd=CreateWindowExW(0,class,w("Everon transaction fixture"),0xcf0000,0,0,0,0,null,null,instance,null) orelse return 5;
    defer { _=DestroyWindow(hwnd); }
    if (startup == .ready and !install.acknowledgeReady(startup.ready,current)) return 1;
    if (fixture.run(current,&settings) catch |err| { fixture.recordError(err); return 78; }) return 0;
    var message:Msg=undefined;
    while (true) {
        const result=GetMessageW(&message,null,0,0);
        if (result==0) return 0;
        if (result==-1) return 1;
        _=TranslateMessage(&message);
        _=DispatchMessageW(&message);
    }
}
