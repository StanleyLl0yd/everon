param(
    [string]$Executable = 'build/Release/Everon.exe',
    [string]$EvidenceDir = 'build/evidence',
    [switch]$MeasureRuntime,
    [switch]$AllowArm64ShellLimitation
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $EvidenceDir | Out-Null
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows') {
    throw 'Native UI tests are restricted to disposable GitHub-hosted Windows runners.'
}
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class EveronRuntimeProbe {
    [StructLayout(LayoutKind.Sequential)]
    public struct Identifier {
        public uint Size;
        public IntPtr Window;
        public uint Id;
        public Guid Guid;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern IntPtr GetShellWindow();
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] public static extern IntPtr FindWindowW(string cls, string name);
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
    private delegate bool EnumWindowsProc(IntPtr window, IntPtr param);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr param);
    [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint command);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern int GetClassNameW(IntPtr window, System.Text.StringBuilder name, int capacity);
    private static string WindowClass(IntPtr window) {
        var name = new System.Text.StringBuilder(128);
        GetClassNameW(window,name,name.Capacity);
        return name.ToString();
    }
    public static string DescribeWindows(int pid) {
        var result = new System.Collections.Generic.List<string>();
        EnumWindows((window,param) => {
            if (OwnWindow(window,pid)) result.Add(String.Format("hwnd={0:X}; class={1}; owner={2:X}; visible={3}; enabled={4}; settingsControls={5}",
                window.ToInt64(),WindowClass(window),GetWindow(window,4).ToInt64(),IsWindowVisible(window),IsWindowEnabled(window),HasSettingsControls(window,pid)));
            return true;
        },IntPtr.Zero);
        return result.Count == 0 ? "(no windows)" : String.Join(" | ",result);
    }
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    private static extern IntPtr OpenMutexW(uint access, bool inherit, string name);
    [DllImport("kernel32.dll", SetLastError=true)] private static extern bool CloseHandle(IntPtr handle);
    public static bool InstanceMutexExists() {
        var handle = OpenMutexW(0x00100000,false,@"Local\Everon_SingleInstance_Mutex");
        if (handle == IntPtr.Zero) {
            int error = Marshal.GetLastWin32Error();
            if (error == 2) return false;
            throw new System.ComponentModel.Win32Exception(error);
        }
        if (!CloseHandle(handle)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        return true;
    }
    private static bool HasSettingsControls(IntPtr window, int pid) {
        return OwnWindow(GetDlgItem(window,1005),pid) && OwnWindow(GetDlgItem(window,1001),pid) &&
            OwnWindow(GetDlgItem(window,1017),pid);
    }
    private static IntPtr OwnedDialog(IntPtr owner, int pid, bool settingsOnly) {
        if (!OwnWindow(owner,pid)) return IntPtr.Zero;
        IntPtr found = IntPtr.Zero;
        EnumWindows((window,param) => {
            if (!OwnWindow(window,pid) || !IsWindowVisible(window) || GetWindow(window,4) != owner ||
                WindowClass(window) != "#32770" || (settingsOnly && !HasSettingsControls(window,pid))) return true;
            found = window;
            return false;
        },IntPtr.Zero);
        return found;
    }
    [DllImport("user32.dll", ExactSpelling=true)] public static extern IntPtr SendMessageTimeoutW(IntPtr window, uint msg, UIntPtr wp, IntPtr lp, uint flags, uint timeout, out UIntPtr result);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    public static extern uint RegisterWindowMessageW(string name);
    public static bool SendOwnedLifecycle(IntPtr window, int pid, uint msg, uint wp) {
        UIntPtr result;
        return OwnWindow(window,pid) &&
            SendMessageTimeoutW(window,msg,(UIntPtr)wp,IntPtr.Zero,0x22,5000,out result) != IntPtr.Zero;
    }
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll", ExactSpelling=true)] public static extern bool PostMessageW(IntPtr window, uint msg, UIntPtr wp, IntPtr lp);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern IntPtr ReadMessage(IntPtr window, uint msg, UIntPtr wp, System.Text.StringBuilder text, uint flags, uint timeout, out UIntPtr result);
    [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern IntPtr WriteMessage(IntPtr window, uint msg, UIntPtr wp, string text, uint flags, uint timeout, out UIntPtr result);
    public static bool Ping(IntPtr window, int pid) {
        UIntPtr result;
        return OwnWindow(window,pid) && SendMessageTimeoutW(window,0,UIntPtr.Zero,IntPtr.Zero,0x22,500,out result) != IntPtr.Zero;
    }
    public static string ReadText(IntPtr dialog, int id, int pid) {
        var control = GetDlgItem(dialog,id);
        if (!OwnWindow(dialog,pid) || !OwnWindow(control,pid)) throw new InvalidOperationException("Control owner mismatch: " + id);
        var buffer = new System.Text.StringBuilder(128);
        UIntPtr result;
        if (ReadMessage(control,0x000D,(UIntPtr)128,buffer,0x22,1000,out result) == IntPtr.Zero)
            throw new InvalidOperationException("WM_GETTEXT failed: " + id);
        return buffer.ToString();
    }
    public static bool WriteText(IntPtr dialog, int id, int pid, string text) {
        var control = GetDlgItem(dialog,id);
        UIntPtr result;
        return OwnWindow(dialog,pid) && OwnWindow(control,pid) &&
            WriteMessage(control,0x000C,UIntPtr.Zero,text,0x22,1000,out result) != IntPtr.Zero && result.ToUInt64() != 0;
    }
    public static bool Checked(IntPtr dialog, int id, int pid) {
        var control = GetDlgItem(dialog,id);
        UIntPtr result;
        return OwnWindow(dialog,pid) && OwnWindow(control,pid) &&
            SendMessageTimeoutW(control,0x00F0,UIntPtr.Zero,IntPtr.Zero,0x22,1000,out result) != IntPtr.Zero && result.ToUInt64() == 1;
    }
    public static bool SelectCombo(IntPtr dialog, int id, int pid, uint index) {
        var control = GetDlgItem(dialog,id);
        UIntPtr result;
        if (!OwnWindow(dialog,pid) || !OwnWindow(control,pid)) return false;
        if (SendMessageTimeoutW(control,0x14e,(UIntPtr)index,IntPtr.Zero,0x22,1000,out result) == IntPtr.Zero ||
            result.ToUInt64() != index) return false;
        if (SendMessageTimeoutW(dialog,0x111,(UIntPtr)(uint)(0x10000|id),control,0x22,1000,out result) == IntPtr.Zero) return false;
        return SendMessageTimeoutW(control,0x147,UIntPtr.Zero,IntPtr.Zero,0x22,1000,out result) != IntPtr.Zero && result.ToUInt64() == index;
    }
    public static bool ClickButton(IntPtr dialog, int id, int pid) {
        var control = GetDlgItem(dialog,id);
        UIntPtr result;
        return OwnWindow(dialog,pid) && OwnWindow(control,pid) && IsWindowEnabled(control) &&
            SendMessageTimeoutW(control,0x00F5,UIntPtr.Zero,IntPtr.Zero,0x22,1000,out result) != IntPtr.Zero;
    }
    public static bool SetChecked(IntPtr dialog, int id, int pid, bool value) {
        var control = GetDlgItem(dialog,id);
        UIntPtr result;
        if (!OwnWindow(dialog,pid) || !OwnWindow(control,pid)) return false;
        return SendMessageTimeoutW(control,0x00F1,value ? (UIntPtr)1 : UIntPtr.Zero,IntPtr.Zero,0x22,1000,out result) != IntPtr.Zero &&
            SendMessageTimeoutW(control,0x00F0,UIntPtr.Zero,IntPtr.Zero,0x22,1000,out result) != IntPtr.Zero &&
            result.ToUInt64() == (value ? 1UL : 0UL);
    }
    [DllImport("user32.dll", SetLastError=true)] private static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
    [DllImport("user32.dll", SetLastError=true)] private static extern bool UnregisterHotKey(IntPtr window, int id);
    public static int ProbeHotkey(uint modifiers, uint key) {
        const int id = 0x5E01;
        if (!RegisterHotKey(IntPtr.Zero,id,modifiers|0x4000,key)) return Marshal.GetLastWin32Error();
        if (!UnregisterHotKey(IntPtr.Zero,id)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        return 0;
    }
    [DllImport("shell32.dll")] public static extern int Shell_NotifyIconGetRect(ref Identifier id, out Rect rect);
    public static bool OwnWindow(IntPtr window, int pid) {
        uint actual;
        return window != IntPtr.Zero && GetWindowThreadProcessId(window, out actual) != 0 && actual == pid;
    }
    public static bool Responsive(IntPtr window, int pid) {
        if (!OwnWindow(window,pid) || !IsWindowEnabled(window)) return false;
        uint actual;
        uint thread = GetWindowThreadProcessId(window,out actual);
        if (actual != pid || thread == 0 || OwnMenu(window,pid,thread) || OwnedDialog(window,pid,false) != IntPtr.Zero) return false;
        UIntPtr result;
        return SendMessageTimeoutW(window,0,UIntPtr.Zero,IntPtr.Zero,0x22,100,out result) != IntPtr.Zero;
    }
    public static IntPtr SettingsDialog(IntPtr window, int pid) {
        var popup = OwnedDialog(window,pid,true);
        return Ping(popup,pid) ? popup : IntPtr.Zero;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo {
        public uint Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public Rect CaretRect;
    }
    [DllImport("user32.dll")] private static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);
    [DllImport("user32.dll")] private static extern bool EnumThreadWindows(uint thread, EnumWindowsProc callback, IntPtr param);

    [ComImport, Guid("618736E0-3C3D-11CF-810C-00AA00389B71"), InterfaceType(ComInterfaceType.InterfaceIsDual)]
    private interface Accessible {
        [PreserveSig] int get_accParent([MarshalAs(UnmanagedType.IDispatch)] out object value);
        [PreserveSig] int get_accChildCount(out int count);
        [PreserveSig] int get_accChild([MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.IDispatch)] out object value);
        [PreserveSig] int get_accName([MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.BStr)] out string name);
        [PreserveSig] int get_accValue([MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.BStr)] out string value);
        [PreserveSig] int get_accDescription([MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.BStr)] out string value);
        [PreserveSig] int get_accRole([MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.Struct)] out object value);
        [PreserveSig] int get_accState([MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.Struct)] out object value);
        [PreserveSig] int get_accHelp([MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.BStr)] out string value);
        [PreserveSig] int get_accHelpTopic([MarshalAs(UnmanagedType.BStr)] out string file, [MarshalAs(UnmanagedType.Struct)] object child, out int topic);
        [PreserveSig] int get_accKeyboardShortcut([MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.BStr)] out string value);
        [PreserveSig] int get_accFocus([MarshalAs(UnmanagedType.Struct)] out object value);
        [PreserveSig] int get_accSelection([MarshalAs(UnmanagedType.Struct)] out object value);
        [PreserveSig] int get_accDefaultAction([MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.BStr)] out string value);
        [PreserveSig] int accSelect(int flags, [MarshalAs(UnmanagedType.Struct)] object child);
        [PreserveSig] int accLocation(out int x, out int y, out int width, out int height, [MarshalAs(UnmanagedType.Struct)] object child);
        [PreserveSig] int accNavigate(int direction, [MarshalAs(UnmanagedType.Struct)] object child, [MarshalAs(UnmanagedType.Struct)] out object value);
        [PreserveSig] int accHitTest(int x, int y, [MarshalAs(UnmanagedType.Struct)] out object value);
        [PreserveSig] int accDoDefaultAction([MarshalAs(UnmanagedType.Struct)] object child);
    }
    [DllImport("oleacc.dll")]
    private static extern int AccessibleObjectFromWindow(IntPtr window, uint id, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out Accessible value);

    private static bool OwnMenu(IntPtr owner, int pid, uint thread) {
        uint actual;
        if (GetWindowThreadProcessId(owner,out actual) != thread || actual != pid) return false;
        var info = new GuiThreadInfo { Size=(uint)Marshal.SizeOf(typeof(GuiThreadInfo)) };
        return GetGUIThreadInfo(thread,ref info) && info.MenuOwner == owner && (info.Flags & 0x14) != 0;
    }
    public static string MenuProbeDiagnostic { get; private set; }
    public static bool InvokeMenuItem(IntPtr owner, int pid, string expectedName) {
        MenuProbeDiagnostic = "Owned GUI thread not in menu mode";
        uint actual;
        var thread = GetWindowThreadProcessId(owner,out actual);
        if (thread == 0 || actual != pid || !OwnMenu(owner,pid,thread)) return false;
        var popups = new System.Collections.Generic.List<IntPtr>();
        EnumThreadWindows(thread,(window,param) => {
            if (OwnWindow(window,pid) && IsWindowVisible(window) && WindowClass(window) == "#32768") popups.Add(window);
            return true;
        },IntPtr.Zero);
        var diagnostic = new System.Collections.Generic.List<string>();
        MenuProbeDiagnostic = "Visible owned popup windows: " + popups.Count;
        foreach (var popup in popups) {
            Accessible root;
            var iid = typeof(Accessible).GUID;
            int open = AccessibleObjectFromWindow(popup,0xFFFFFFFC,ref iid,out root);
            if (open != 0 || root == null) {
                diagnostic.Add(String.Format("MSAA popup open: 0x{0:X8}",open));
                continue;
            }
            try {
                object role;
                int count;
                if (root.get_accRole(0,out role) != 0 || !(role is int) || (int)role != 0x0B ||
                    root.get_accChildCount(out count) != 0 || count < 1 || count > 64) continue;
                for (int i=1;i<=count;i++) {
                    object child;
                    int hr = root.get_accChild(i,out child);
                    Accessible item = root;
                    object id = i;
                    try {
                        if (hr == 0 && child is Accessible) { item = (Accessible)child; id = 0; }
                        string name;
                        object state;
                        if (item.get_accName(id,out name) != 0 ||
                            item.get_accRole(id,out role) != 0 || !(role is int) || (int)role != 0x0C ||
                            item.get_accState(id,out state) != 0 || !(state is int)) continue;
                        diagnostic.Add(String.Format("{0}: state=0x{1:X}",name,(int)state));
                        if (!String.Equals(name,expectedName,StringComparison.Ordinal) || ((int)state & 0x18001) != 0) continue;
                        if (!OwnMenu(owner,pid,thread) || !OwnWindow(popup,pid) || !IsWindowVisible(popup))
                            throw new InvalidOperationException("Menu ownership changed before action");
                        hr = item.accDoDefaultAction(id);
                        if (hr != 0) throw new InvalidOperationException(String.Format("MSAA menu action failed: 0x{0:X8}",hr));
                        return true;
                    } finally {
                        if (child != null && Marshal.IsComObject(child)) Marshal.ReleaseComObject(child);
                    }
                }
            } finally { Marshal.ReleaseComObject(root); }
        }
        if (diagnostic.Count != 0) MenuProbeDiagnostic += "; " + String.Join("; ",diagnostic);
        return false;
    }
    public static IntPtr MenuDialog(IntPtr window, int pid, int control) {
        var dialog = OwnedDialog(window,pid,false);
        return Ping(dialog,pid) && OwnWindow(GetDlgItem(dialog,control),pid) ? dialog : IntPtr.Zero;
    }
    [DllImport("user32.dll")] private static extern uint GetGuiResources(IntPtr process, uint flags);
    public static uint GuiObjects(IntPtr process, uint kind) { return GetGuiResources(process,kind); }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    private struct NotifyData {
        public uint Size; public IntPtr Window; public uint Id, Flags, Callback; public IntPtr Icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string Tip;
        public uint State, StateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=256)] public string Info;
        public uint Version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=64)] public string Title;
        public uint InfoFlags; public Guid Guid; public IntPtr Balloon;
    }
    [DllImport("shell32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    private static extern bool Shell_NotifyIconW(uint action, ref NotifyData data);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    private static extern IntPtr CreateWindowExW(uint exStyle,string cls,string name,uint style,int x,int y,int width,int height,IntPtr parent,IntPtr menu,IntPtr instance,IntPtr param);
    [DllImport("user32.dll")] private static extern bool DestroyWindow(IntPtr window);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern IntPtr LoadIconW(IntPtr instance,IntPtr name);
    public static string ReferenceTrayDiagnostic() {
        var window=CreateWindowExW(0,"STATIC","Everon disposable Shell diagnostic",0x80000000u,0,0,1,1,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero);
        if(window==IntPtr.Zero) return "Reference HWND failed: "+Marshal.GetLastWin32Error();
        var data=new NotifyData{Size=(uint)Marshal.SizeOf(typeof(NotifyData)),Window=window,Id=1,Flags=7,Callback=0x8002,
            Icon=LoadIconW(IntPtr.Zero,new IntPtr(32512)),Tip="Everon test",Info="",Title=""};
        bool added=false;
        try {
            if(data.Icon==IntPtr.Zero) return "Reference stock icon load failed";
            added=Shell_NotifyIconW(0,ref data);
            int addError=Marshal.GetLastWin32Error();
            if(!added) return "Reference NIM_ADD failed: "+addError+"; cbSize="+data.Size;
            data.Flags=0;data.Version=4;
            bool version=Shell_NotifyIconW(4,ref data);
            int versionError=Marshal.GetLastWin32Error();
            int rect=TrayResult(window);
            for(int i=0;i<20 && rect!=0;i++){System.Threading.Thread.Sleep(100);rect=TrayResult(window);}
            return String.Format("Reference NIM_ADD={0}; NIM_SETVERSION={1} (last error {2}); rectangle=0x{3:X8}; cbSize={4}",added,version,versionError,rect,data.Size);
        } finally {
            if(added){data.Flags=0;Shell_NotifyIconW(2,ref data);}
            DestroyWindow(window);
        }
    }
    public static int TrayResult(IntPtr window) {
        var id = new Identifier { Size=(uint)Marshal.SizeOf(typeof(Identifier)), Window=window, Id=1,
            Guid=Guid.Empty };
        Rect rect;
        return Shell_NotifyIconGetRect(ref id, out rect);
    }
}
'@
$report = Join-Path $EvidenceDir 'runtime-summary.json'
$os = [Environment]::OSVersion.Version.ToString()
if ([EveronRuntimeProbe]::GetShellWindow() -eq [IntPtr]::Zero) {
    [ordered]@{ status='FAIL'; reason='No Explorer shell window in the runner session'; os=$os } |
        ConvertTo-Json | Tee-Object -FilePath $report
    throw 'Explorer shell required for native UI tests'
}
$key = 'HKCU:\Software\Everon'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$hadKey = Test-Path $key
if ($hadKey -and @((Get-Item $key).GetValueNames()).Count -ne 0) { throw 'Existing Everon configuration; refusing to alter it' }
if ((Test-Path $run) -and 'Everon' -in @((Get-Item $run).GetValueNames())) { throw 'Existing Everon autostart' }
if ([EveronRuntimeProbe]::FindWindowW('EveronMainWindow','Everon') -ne [IntPtr]::Zero) { throw 'Existing Everon window' }
function Wait-OwnedSettings($process, [IntPtr]$window) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($process.HasExited) { throw 'Application exited while opening settings' }
        $dialog = [EveronRuntimeProbe]::SettingsDialog($window,$process.Id)
        if ($dialog -ne [IntPtr]::Zero) { return $dialog }
        Start-Sleep -Milliseconds 20
    } while ($clock.ElapsedMilliseconds -lt 5000)
    $diagnostic = [EveronRuntimeProbe]::DescribeWindows($process.Id)
    throw "Owned settings dialog not found: primary pid=$($process.Id); $diagnostic"
}
function Wait-Responsive($process, [IntPtr]$window) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($process.HasExited) { throw 'Application exited while closing settings' }
        if ([EveronRuntimeProbe]::Responsive($window,$process.Id)) { return }
        Start-Sleep -Milliseconds 20
    } while ($clock.ElapsedMilliseconds -lt 5000)
    throw 'Main window not responsive after closing settings'
}
function Test-SettingsLifecycle($process, [IntPtr]$window, [string]$exe) {
    # All messages target verified windows of the disposable test process.
    if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id)) { throw 'Main window owner changed' }
    $original = (Get-ItemProperty $key).PeriodSec
    $mutexExists = [EveronRuntimeProbe]::InstanceMutexExists()
    if (-not $mutexExists) { throw 'Zig primary does not retain its named mutex' }
    $second = [Diagnostics.Process]::new()
    $second.StartInfo.FileName = $exe
    $second.StartInfo.UseShellExecute = $false
    $second.StartInfo.WorkingDirectory = Split-Path $exe
    $startedSecond = $false
    try {
        $startedSecond = $second.Start()
        if (-not $startedSecond) { throw 'Second instance start failed' }
        try {
            $dialog = Wait-OwnedSettings $process $window
        } catch {
            $second.Refresh()
            $secondaryState = if ($second.HasExited) { "exit=$($second.ExitCode)" } else {
                [EveronRuntimeProbe]::DescribeWindows($second.Id)
            }
            throw "$($_.Exception.Message); secondary pid=$($second.Id); $secondaryState"
        }
        if (-not $second.WaitForExit(10000)) { throw "Second instance did not exit after opening settings: pid=$($second.Id)" }
        if ($second.ExitCode -ne 0) { throw "Second instance exited with code $($second.ExitCode)" }
    } finally {
        if ($startedSecond -and -not $second.HasExited) { $second.Kill(); $second.WaitForExit() }
        $second.Dispose()
    }
    $period = [EveronRuntimeProbe]::ReadText($dialog,1001,$process.Id)
    if ($period -ne [string]$original) { throw "Persisted period mismatch: expected=$original, actual='$period'" }
    if (-not [EveronRuntimeProbe]::Checked($dialog,1015,$process.Id)) { throw 'Indefinite mode not loaded' }
    if (-not [EveronRuntimeProbe]::WriteText($dialog,1001,$process.Id,'71')) { throw 'Cannot stage period' }
    if ([EveronRuntimeProbe]::ReadText($dialog,1001,$process.Id) -ne '71') { throw 'Staged period read-back failed' }
    if (-not [EveronRuntimeProbe]::PostMessageW($dialog,0x111,[UIntPtr]2,[IntPtr]::Zero)) { throw 'Cannot cancel dialog' }
    Wait-Responsive $process $window
    if ((Get-ItemProperty $key).PeriodSec -ne $original) { throw 'Cancel modified persisted configuration' }
    if (-not [EveronRuntimeProbe]::PostMessageW($window,0x8002,[UIntPtr]::Zero,[IntPtr]::Zero)) { throw 'Cannot reopen settings' }
    $dialog = Wait-OwnedSettings $process $window
    if ([EveronRuntimeProbe]::ReadText($dialog,1001,$process.Id) -ne [string]$original) {
        throw 'Cancelled edit leaked into live settings'
    }
    if (-not [EveronRuntimeProbe]::WriteText($dialog,1001,$process.Id,'73')) { throw 'Cannot stage accepted period' }
    if ([EveronRuntimeProbe]::ReadText($dialog,1001,$process.Id) -ne '73') { throw 'Accepted period read-back failed' }
    if (-not [EveronRuntimeProbe]::PostMessageW($dialog,0x111,[UIntPtr]1,[IntPtr]::Zero)) { throw 'Cannot accept dialog' }
    Wait-Responsive $process $window
    if ((Get-ItemProperty $key).PeriodSec -ne 73) { throw 'Accepted edit not persisted' }
    return [ordered]@{
        secondInstance='PASS'; retainedMutex=$mutexExists
        cancel='PASS'; accept='PASS'; registry='PASS'
    }
}

function Open-OwnedSettings($process, [IntPtr]$window) {
    if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
        -not [EveronRuntimeProbe]::PostMessageW($window,0x8002,[UIntPtr]::Zero,[IntPtr]::Zero)) {
        throw 'Cannot open owned settings'
    }
    return Wait-OwnedSettings $process $window
}
function Close-OwnedSettings($process, [IntPtr]$window, [IntPtr]$dialog, [bool]$accept) {
    $id = if ($accept) { 1 } else { 2 }
    if (-not [EveronRuntimeProbe]::OwnWindow($dialog,$process.Id) -or
        -not [EveronRuntimeProbe]::PostMessageW($dialog,0x111,[UIntPtr]$id,[IntPtr]::Zero)) {
        throw 'Cannot close owned settings'
    }
    Wait-Responsive $process $window
}
function Test-TimerModeTransitions($process, [IntPtr]$window) {
    $ids = @(1015,1016,1019)
    # Start indefinite. Visit all six directed transitions, then restore indefinite.
    $previous = 0
    foreach ($mode in @(1,2,0,2,1,0)) {
        $dialog = Open-OwnedSettings $process $window
        foreach ($index in 0..2) {
            if ([EveronRuntimeProbe]::Checked($dialog,$ids[$index],$process.Id) -ne ($index -eq $previous)) {
                throw "Incorrect loaded radio state for mode $previous"
            }
        }
        if (-not [EveronRuntimeProbe]::ClickButton($dialog,$ids[$mode],$process.Id)) {
            throw "Cannot click timer radio $mode"
        }
        foreach ($index in 0..2) {
            if ([EveronRuntimeProbe]::Checked($dialog,$ids[$index],$process.Id) -ne ($index -eq $mode)) {
                throw "Radio buttons are not mutually exclusive: $previous -> $mode"
            }
        }
        Close-OwnedSettings $process $window $dialog $true
        if ((Get-ItemPropertyValue $key -Name TimerMode) -ne $mode) {
            throw "Timer mode not persisted: $previous -> $mode"
        }
        $previous = $mode
    }
    return 'PASS'
}
function Assert-Language($process, [IntPtr]$dialog, [int]$index, [string]$label) {
    if (-not [EveronRuntimeProbe]::SelectCombo($dialog,1005,$process.Id,$index)) { throw "Cannot select language index $index" }
    $actual = [EveronRuntimeProbe]::ReadText($dialog,1000,$process.Id)
    if ($actual -cne $label) { throw "Localized language label mismatch: expected='$label', actual='$actual'" }
}
function Test-LanguageAutoStart($process, [IntPtr]$window, [string]$exe) {
    $dialog = Open-OwnedSettings $process $window
    $labels = @('Language:','Язык:','Langue:','Sprache:','Lingua:','Idioma:')
    $updateLabels = @('Check for updates daily','Проверять обновления раз в сутки','Rechercher les mises à jour chaque jour','Täglich nach Updates suchen','Cerca aggiornamenti ogni giorno','Buscar actualizaciones a diario')
    $nextLabels = @('Next check while running: Off','Следующая проверка при работе: Выключено','Prochaine vérification si ouvert : Désactivé','Nächste Prüfung bei laufender App: Aus','Prossimo controllo se attivo: Disattivato','Próxima comprobación si está activo: Desactivado')
    for ($i=0; $i -lt $labels.Count; $i++) {
        Assert-Language $process $dialog $i $labels[$i]
        if ([EveronRuntimeProbe]::ReadText($dialog,1036,$process.Id) -cne $updateLabels[$i] -or
            [EveronRuntimeProbe]::Checked($dialog,1036,$process.Id) -or
            [EveronRuntimeProbe]::ReadText($dialog,1038,$process.Id) -cne $nextLabels[$i]) { throw "Incorrect localized update opt-out: $i" }
    }
    if (-not [EveronRuntimeProbe]::SetChecked($dialog,1036,$process.Id,$true) -or
        -not [EveronRuntimeProbe]::Checked($dialog,1036,$process.Id)) { throw 'Cannot stage update opt-in' }
    if (-not [EveronRuntimeProbe]::SetChecked($dialog,1004,$process.Id,$true)) { throw 'Cannot stage autostart' }
    Close-OwnedSettings $process $window $dialog $false
    if ((Get-ItemPropertyValue $key -Name Language) -ne 'en' -or
        (Get-ItemPropertyValue $key -Name AutoUpdateCheck) -ne 0 -or
        ((Test-Path $run) -and 'Everon' -in @((Get-Item $run).GetValueNames()))) {
        throw 'Cancel persisted staged language or autostart'
    }
    $dialog = Open-OwnedSettings $process $window
    if ([EveronRuntimeProbe]::ReadText($dialog,1000,$process.Id) -cne 'Language:' -or
        [EveronRuntimeProbe]::Checked($dialog,1004,$process.Id) -or
        [EveronRuntimeProbe]::Checked($dialog,1036,$process.Id)) { throw 'Cancelled settings leaked into live settings' }
    Assert-Language $process $dialog 3 'Sprache:'
    if (-not [EveronRuntimeProbe]::SetChecked($dialog,1036,$process.Id,$true) -or
        -not [EveronRuntimeProbe]::SetChecked($dialog,1036,$process.Id,$false) -or
        [EveronRuntimeProbe]::Checked($dialog,1036,$process.Id)) { throw 'Cannot disable automatic updates' }
    if (-not [EveronRuntimeProbe]::SetChecked($dialog,1004,$process.Id,$true)) { throw 'Cannot enable autostart' }
    Close-OwnedSettings $process $window $dialog $true
    if ((Get-ItemPropertyValue $key -Name Language) -ne 'de' -or (Get-ItemPropertyValue $key -Name AutoUpdateCheck) -ne 0) { throw 'Accepted language/update opt-out not persisted' }
    $command = Get-ItemPropertyValue $run -Name Everon
    if ($command -ne ('"' + $exe + '"')) { throw 'Autostart command is not the exact quoted executable path' }
    $dialog = Open-OwnedSettings $process $window
    if ([EveronRuntimeProbe]::ReadText($dialog,1000,$process.Id) -cne 'Sprache:' -or
        -not [EveronRuntimeProbe]::Checked($dialog,1004,$process.Id)) { throw 'Accepted language/autostart not restored in dialog' }
    Assert-Language $process $dialog 0 'Language:'
    if (-not [EveronRuntimeProbe]::SetChecked($dialog,1004,$process.Id,$false)) { throw 'Cannot disable autostart' }
    Close-OwnedSettings $process $window $dialog $true
    if ((Get-ItemPropertyValue $key -Name Language) -ne 'en' -or
        'Everon' -in @((Get-Item $run).GetValueNames())) { throw 'Language/autostart restoration failed' }
    # Simulate an external startup manager editing the Run value while Everon stays open.
    New-ItemProperty $run -Name Everon -Value ('"' + $exe + '"') -PropertyType String -Force | Out-Null
    $dialog = Open-OwnedSettings $process $window
    if (-not [EveronRuntimeProbe]::Checked($dialog,1004,$process.Id)) { throw 'Externally enabled autostart not reflected' }
    Close-OwnedSettings $process $window $dialog $false
    Remove-ItemProperty $run -Name Everon
    $dialog = Open-OwnedSettings $process $window
    if ([EveronRuntimeProbe]::Checked($dialog,1004,$process.Id)) { throw 'Externally disabled autostart not reflected' }
    Close-OwnedSettings $process $window $dialog $false
    $other = '"C:\Everon-other.exe"'
    New-ItemProperty $run -Name Everon -Value $other -PropertyType String -Force | Out-Null
    $dialog = Open-OwnedSettings $process $window
    if ([EveronRuntimeProbe]::Checked($dialog,1004,$process.Id) -or
        [EveronRuntimeProbe]::ReadText($dialog,1004,$process.Id) -cne 'Register startup (other path)') { throw 'Mismatched startup path not disclosed' }
    Close-OwnedSettings $process $window $dialog $true
    if ((Get-ItemPropertyValue $run -Name Everon) -cne $other) { throw 'Unchanged settings overwrote foreign startup path' }
    Remove-ItemProperty $run -Name Everon
    New-ItemProperty $run -Name Everon -Value 42 -PropertyType DWord -Force | Out-Null
    $dialog = Open-OwnedSettings $process $window
    if ([EveronRuntimeProbe]::Checked($dialog,1004,$process.Id) -or
        [EveronRuntimeProbe]::ReadText($dialog,1004,$process.Id) -cne 'Startup registration unavailable') { throw 'Unreadable startup registration not disclosed' }
    Close-OwnedSettings $process $window $dialog $true
    if ((Get-ItemPropertyValue $run -Name Everon) -ne 42) { throw 'Unchanged settings overwrote unknown registration' }
    Remove-ItemProperty $run -Name Everon
    return [ordered]@{ allSixNativeLabels='PASS'; allSixUpdateOptOutLabels='PASS'; updateOptOut='PASS'; cancel='PASS'; accept='PASS'; quotedPath='PASS'; disable='PASS'; externalRefresh='PASS'; mismatchAndUnknown='PASS' }
}

function Wait-OwnedTray($process, [IntPtr]$window) {
    if ($script:simulatedTray) {
        Wait-Responsive $process $window
        return
    }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $hr = 0
    do {
        if ($process.HasExited) { throw "Application exited before tray became ready: $($process.ExitCode)" }
        if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id)) { throw 'Tray window owner changed' }
        $hr = [EveronRuntimeProbe]::TrayResult($window)
        if ($hr -eq 0 -and [EveronRuntimeProbe]::Responsive($window,$process.Id)) { return }
        Start-Sleep -Milliseconds 100
    } while ($clock.ElapsedMilliseconds -lt 15000)
    $diagnostic = [EveronRuntimeProbe]::DescribeWindows($process.Id)
    $reference = [EveronRuntimeProbe]::ReferenceTrayDiagnostic()
    throw ('Native tray unavailable: HRESULT=0x{0:X8}; process architecture={1}; OS architecture={2}; {3}; {4}' -f $hr,
        [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture,[Runtime.InteropServices.RuntimeInformation]::OSArchitecture,$diagnostic,$reference)
}
function Wait-OwnedMain($process) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($process.HasExited) { throw "Application exited before main window: $($process.ExitCode)" }
        $window = [EveronRuntimeProbe]::FindWindowW('EveronMainWindow','Everon')
        if ([EveronRuntimeProbe]::Responsive($window,$process.Id)) { return $window }
        Start-Sleep -Milliseconds 20
    } while ($clock.ElapsedMilliseconds -lt 10000)
    throw 'Owned main window not responsive'
}
function Wait-PersistedExpiry($process) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($process.HasExited) { throw 'Application exited instead of expiring timer' }
        $enabledValue = Get-ItemPropertyValue $key -Name Enabled
        $deadlineValue = Get-ItemPropertyValue $key -Name TimerEndUtc
        if ($enabledValue -eq 0 -and $deadlineValue -eq 0) { return }
        Start-Sleep -Milliseconds 20
    } while ($clock.ElapsedMilliseconds -lt 25000)
    throw 'Timer expiry did not persist disabled state and clear UTC deadline'
}
function Test-TimerLifecycle([string]$exe) {
    $result = @()
    # Seed only the disposable profile; never change the system clock or send keys.
    foreach ($scenario in @('expired-duration','expired-until','expiry-in-settings','restart-disabled','corrupt-duration','corrupt-until','unknown-mode','missing-mode','missing-duration','invalid-duration','missing-until','invalid-until')) {
        if ([EveronRuntimeProbe]::FindWindowW('EveronMainWindow','Everon') -ne [IntPtr]::Zero) {
            throw 'Unexpected existing main window before timer lifecycle test'
        }
        if ($scenario -ne 'restart-disabled') {
            $timerMode = if ($scenario -in @('expired-until','corrupt-until','missing-until','invalid-until')) { 2 } else { 1 }
            $deadline = if ($scenario -eq 'expiry-in-settings') {
                [DateTime]::UtcNow.AddSeconds(15).ToFileTimeUtc()
            } else {
                [DateTime]::UtcNow.AddMinutes(-1).ToFileTimeUtc()
            }
            foreach ($value in @('VkKey','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications','AutoUpdateCheck')) {
                New-ItemProperty $key -Name $value -Value 0 -PropertyType DWord -Force | Out-Null
            }
            New-ItemProperty $key -Name Hotkey -Value '0,0,0' -PropertyType String -Force | Out-Null
            New-ItemProperty $key -Name Enabled -Value 1 -PropertyType DWord -Force | Out-Null
            New-ItemProperty $key -Name TimerMode -Value $timerMode -PropertyType DWord -Force | Out-Null
            New-ItemProperty $key -Name TimerDuration -Value 5 -PropertyType DWord -Force | Out-Null
            New-ItemProperty $key -Name TimerUntilTime -Value ([byte[]]::new(16)) -PropertyType Binary -Force | Out-Null
            if ($scenario -eq 'unknown-mode') { Set-ItemProperty $key -Name TimerMode -Value 99 }
            if ($scenario -eq 'missing-mode') { Remove-ItemProperty $key -Name TimerMode }
            if ($scenario -eq 'missing-duration') { Remove-ItemProperty $key -Name TimerDuration }
            if ($scenario -eq 'invalid-duration') { Set-ItemProperty $key -Name TimerDuration -Value 4 }
            if ($scenario -eq 'missing-until') { Remove-ItemProperty $key -Name TimerUntilTime }
            if ($scenario -eq 'invalid-until') {
                $invalidTime=[byte[]]::new(16)
                $invalidTime[8]=24
                Set-ItemProperty $key -Name TimerUntilTime -Value $invalidTime
            }
            if ($scenario -match '^(unknown|missing|invalid)-') { $deadline=[DateTime]::UtcNow.AddMinutes(4).ToFileTimeUtc() }
            if ($scenario -like 'corrupt-*') {
                $registry = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Everon',$true)
                if ($null -eq $registry) { throw 'Disposable Everon registry key unavailable' }
                try {
                    $registry.SetValue('TimerEndUtc',[long]::MinValue,[Microsoft.Win32.RegistryValueKind]::QWord)
                    if ($registry.GetValueKind('TimerEndUtc') -ne [Microsoft.Win32.RegistryValueKind]::QWord -or
                        $registry.GetValue('TimerEndUtc') -ne [long]::MinValue) { throw 'Corrupt QWORD fixture was not persisted' }
                } finally {
                    $registry.Dispose()
                }
            } else {
                New-ItemProperty $key -Name TimerEndUtc -Value $deadline -PropertyType QWord -Force | Out-Null
            }
        }
        $process = [Diagnostics.Process]::new()
        $process.StartInfo.FileName = $exe
        $process.StartInfo.WorkingDirectory = Split-Path $exe
        $process.StartInfo.UseShellExecute = $false
        $started = $false
        try {
            $started = $process.Start()
            if (-not $started) { throw 'Timer test process start failed' }
            $window = Wait-OwnedMain $process
            if ($scenario -eq 'expiry-in-settings') {
                if ((Get-ItemPropertyValue $key -Name Enabled) -ne 1 -or
                    (Get-ItemPropertyValue $key -Name TimerEndUtc) -ne $deadline) {
                    throw 'Resumed duration was changed before its deadline'
                }
                if (-not [EveronRuntimeProbe]::PostMessageW($window,0x8002,[UIntPtr]::Zero,[IntPtr]::Zero)) {
                    throw 'Cannot open settings during duration'
                }
                $dialog = Wait-OwnedSettings $process $window
                if ((Get-ItemPropertyValue $key -Name Enabled) -ne 1) { throw 'Timer expired before modal test began' }
                Wait-PersistedExpiry $process
                if ([EveronRuntimeProbe]::SettingsDialog($window,$process.Id) -ne $dialog) {
                    throw 'Settings dialog unexpectedly closed during expiry'
                }
                if (-not [EveronRuntimeProbe]::PostMessageW($dialog,0x111,[UIntPtr]1,[IntPtr]::Zero)) {
                    throw 'Cannot accept settings after expiry'
                }
                Wait-Responsive $process $window
                if ((Get-ItemPropertyValue $key -Name Enabled) -ne 0 -or
                    (Get-ItemPropertyValue $key -Name TimerEndUtc) -ne 0) {
                    throw 'Accepting stale settings resurrected an expired timer'
                }
            } elseif ($scenario -eq 'restart-disabled') {
                Start-Sleep -Milliseconds 500
                if ((Get-ItemPropertyValue $key -Name Enabled) -ne 0 -or
                    (Get-ItemPropertyValue $key -Name TimerEndUtc) -ne 0) {
                    throw 'Disabled timer resurrected on restart'
                }
            } else {
                Wait-PersistedExpiry $process
            }
            if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
                -not [EveronRuntimeProbe]::PostMessageW($window,0x10,[UIntPtr]::Zero,[IntPtr]::Zero)) {
                throw 'Cannot close owned timer test window'
            }
            if (-not $process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Timer test graceful exit failed' }
            $result += [pscustomobject]@{ scenario=$scenario; status='PASS'; sha256=(Get-FileHash $exe -Algorithm SHA256).Hash.ToLowerInvariant() }
            $result[-1] | ConvertTo-Json -Compress | Write-Host
        } catch {
            $result += [pscustomobject]@{ scenario=$scenario; status='FAIL'; reason=$_.Exception.Message }
            $result[-1] | ConvertTo-Json -Compress | Write-Host
            break
        } finally {
            if ($started -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
            $process.Dispose()
        }
    }
    return $result
}

function Wait-EnabledState($process, [int]$expected) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($process.HasExited) { throw 'Application exited during hotkey callback test' }
        if ((Get-ItemPropertyValue $key -Name Enabled) -eq $expected) { return }
        Start-Sleep -Milliseconds 20
    } while ($clock.ElapsedMilliseconds -lt 5000)
    throw "Hotkey callback did not persist Enabled=$expected"
}
function Invoke-OwnedMenuItem($process, [IntPtr]$window, [string]$name) {
    if ($script:simulatedTray) {
        if ($process.HasExited -or -not [EveronRuntimeProbe]::OwnWindow($window,$process.Id)) { throw 'Menu owner changed' }
        $main = [EveronRuntimeProbe]::FindWindowW('EveronMainWindow','Everon')
        if (-not [EveronRuntimeProbe]::OwnWindow($main,$process.Id)) { throw 'Main window owner changed' }
        # The test-only selector walks the actual native HMENU tree, including submenus.
        # Opening a submenu has no independent application command.
        if ($name -eq 'Quick timer') { return }
        $commands = @{
            'Enable'=40001; 'Disable'=40001; 'Settings'=40002; 'About'=40003; 'Exit'=40004
            '15 minutes'=40005; '30 minutes'=40006; '1 hour'=40007; '2 hours'=40008
            'Until time...'=40009; 'Custom...'=40010; 'Check for updates...'=40011
        }
        if (-not $commands.ContainsKey($name) -or
            -not [EveronRuntimeProbe]::PostMessageW($main,0x8001,[UIntPtr]$commands[$name],[IntPtr]0x1007b)) {
            throw "Cannot deliver owned menu selection: $name"
        }
        return
    }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($process.HasExited) { throw "Everon exited before menu action: $name" }
        if ([EveronRuntimeProbe]::InvokeMenuItem($window,$process.Id,$name)) { return }
        Start-Sleep -Milliseconds 50
    } while ($clock.ElapsedMilliseconds -lt 5000)
    throw "Accessible menu item not available: $name; $([EveronRuntimeProbe]::MenuProbeDiagnostic)"
}
function Open-OwnedTrayMenu($process, [IntPtr]$window) {
    Wait-Responsive $process $window
    if ($script:simulatedTray) { return }
    if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
        -not [EveronRuntimeProbe]::PostMessageW($window,0x8001,[UIntPtr]::Zero,[IntPtr]0x1007b)) {
        throw 'Cannot open owned native tray menu'
    }
}
function Wait-OwnedMenuDialog($process, [IntPtr]$window, [int]$control) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($process.HasExited) { throw "Everon exited before menu dialog: $control" }
        $dialog = [EveronRuntimeProbe]::MenuDialog($window,$process.Id,$control)
        if ($dialog -ne [IntPtr]::Zero) { return $dialog }
        Start-Sleep -Milliseconds 50
    } while ($clock.ElapsedMilliseconds -lt 5000)
    throw "Owned menu dialog not available: $control"
}
function Assert-Preset($process, [IntPtr]$window, [int]$minutes, [DateTime]$started) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($process.HasExited) { throw 'Everon exited before timer persistence' }
        $deadline = Get-ItemPropertyValue $key -Name TimerEndUtc
        if ((Get-ItemPropertyValue $key -Name Enabled) -eq 1 -and
            (Get-ItemPropertyValue $key -Name TimerMode) -eq 1 -and
            (Get-ItemPropertyValue $key -Name TimerDuration) -eq $minutes -and
            $deadline -ge $started.AddMinutes($minutes).AddSeconds(-1).ToFileTimeUtc() -and
            $deadline -le [DateTime]::UtcNow.AddMinutes($minutes).AddSeconds(1).ToFileTimeUtc()) {
            Wait-Responsive $process $window
            return
        }
        Start-Sleep -Milliseconds 20
    } while ($clock.ElapsedMilliseconds -lt 5000)
    throw "Menu did not persist a valid $minutes-minute timer"
}
function Test-OwnedTrayMenu($process, [IntPtr]$window, $checks) {
    foreach ($name in @('Enable','Disable')) {
        Open-OwnedTrayMenu $process $window
        Invoke-OwnedMenuItem $process $window $name
        Wait-EnabledState $process ([int]($name -eq 'Enable'))
        Wait-Responsive $process $window
    }
    $checks.menuToggle = 'PASS'
    $presets = [ordered]@{'15 minutes'=15;'30 minutes'=30;'1 hour'=60;'2 hours'=120}
    foreach ($name in $presets.Keys) {
        Open-OwnedTrayMenu $process $window
        Invoke-OwnedMenuItem $process $window 'Quick timer'
        $started = [DateTime]::UtcNow
        Invoke-OwnedMenuItem $process $window $name
        Assert-Preset $process $window $presets[$name] $started
    }
    $checks.menuPresets = 'PASS'
    $deadlineBeforeCallbacks = Get-ItemPropertyValue $key -Name TimerEndUtc
    $taskbarCreated = [EveronRuntimeProbe]::RegisterWindowMessageW('TaskbarCreated')
    if ($taskbarCreated -eq 0) { throw 'TaskbarCreated registration failed' }
    # Exercise owned-window handlers, not actual Explorer restart, sleep or clock changes.
    foreach ($event in @(
        @{name='taskbarCreatedCallback';message=$taskbarCreated;wparam=0},
        @{name='powerStatusCallback';message=0x218;wparam=0xa},
        @{name='resumeAutomaticCallback';message=0x218;wparam=0x12},
        @{name='resumeSuspendCallback';message=0x218;wparam=7},
        @{name='timeChangeCallback';message=0x1e;wparam=0}
    )) {
        if (-not [EveronRuntimeProbe]::SendOwnedLifecycle($window,$process.Id,$event.message,$event.wparam)) {
            throw "Lifecycle callback failed: $($event.name)"
        }
        Wait-Responsive $process $window
        Wait-OwnedTray $process $window
        $deadlineAfterCallback = Get-ItemPropertyValue $key -Name TimerEndUtc
        # A synthetic WM_TIMECHANGE has no wall-clock jump, but the UTC and monotonic samples have different resolution.
        $deadlineChanged = if ($event.name -eq 'timeChangeCallback') {
            [Math]::Abs($deadlineAfterCallback - $deadlineBeforeCallbacks) -gt [TimeSpan]::TicksPerSecond
        } else { $deadlineAfterCallback -ne $deadlineBeforeCallbacks }
        if ((Get-ItemPropertyValue $key -Name Enabled) -ne 1 -or
            (Get-ItemPropertyValue $key -Name TimerMode) -ne 1 -or
            (Get-ItemPropertyValue $key -Name TimerDuration) -ne 120 -or $deadlineChanged) {
            throw "Lifecycle callback changed tray or timer state: $($event.name)"
        }
        $checks[$event.name] = 'PASS'
    }
    Open-OwnedTrayMenu $process $window
    Invoke-OwnedMenuItem $process $window 'Quick timer'
    Invoke-OwnedMenuItem $process $window 'Custom...'
    $dialog = Wait-OwnedMenuDialog $process $window 1031
    if (-not [EveronRuntimeProbe]::WriteText($dialog,1031,$process.Id,'47')) { throw 'Cannot enter custom duration' }
    $started = [DateTime]::UtcNow
    if (-not [EveronRuntimeProbe]::PostMessageW($dialog,0x111,[UIntPtr]1,[IntPtr]::Zero)) { throw 'Cannot accept custom duration' }
    Assert-Preset $process $window 47 $started
    $checks.menuCustom = 'PASS'
    $deadline = Get-ItemPropertyValue $key -Name TimerEndUtc
    Open-OwnedTrayMenu $process $window
    Invoke-OwnedMenuItem $process $window 'Quick timer'
    Invoke-OwnedMenuItem $process $window 'Until time...'
    $dialog = Wait-OwnedMenuDialog $process $window 1033
    if (-not [EveronRuntimeProbe]::PostMessageW($dialog,0x111,[UIntPtr]2,[IntPtr]::Zero)) { throw 'Cannot cancel until-time dialog' }
    Wait-Responsive $process $window
    if ((Get-ItemPropertyValue $key -Name TimerMode) -ne 1 -or
        (Get-ItemPropertyValue $key -Name TimerDuration) -ne 47 -or
        (Get-ItemPropertyValue $key -Name TimerEndUtc) -ne $deadline) { throw 'Cancelled until-time menu action changed the timer' }
    $checks.menuUntilCancel = 'PASS'
    foreach ($item in @(@{name='About';control=1022;command=1},@{name='Settings';control=1005;command=2})) {
        Open-OwnedTrayMenu $process $window
        Invoke-OwnedMenuItem $process $window $item.name
        $dialog = Wait-OwnedMenuDialog $process $window $item.control
        if (-not [EveronRuntimeProbe]::PostMessageW($dialog,0x111,[UIntPtr]$item.command,[IntPtr]::Zero)) { throw "Cannot close $($item.name)" }
        Wait-Responsive $process $window
        $checks["menu$($item.name)"] = 'PASS'
    }
    Open-OwnedTrayMenu $process $window
    Invoke-OwnedMenuItem $process $window 'Disable'
    Wait-PersistedExpiry $process
    Wait-Responsive $process $window
    $checks.menuClearsDeadline = 'PASS'
    # The settings dialog remains open while the tray toggles the live state.
    $dialog = Open-OwnedSettings $process $window
    foreach ($action in @('Enable','Disable')) {
        if (-not [EveronRuntimeProbe]::OwnWindow($dialog,$process.Id) -or
            (-not $script:simulatedTray -and -not [EveronRuntimeProbe]::PostMessageW($window,0x8001,[UIntPtr]::Zero,[IntPtr]0x1007b))) {
            throw 'Cannot open tray menu while settings are open'
        }
        Invoke-OwnedMenuItem $process $dialog $action
        Wait-EnabledState $process ([int]($action -eq 'Enable'))
        if (-not [EveronRuntimeProbe]::OwnWindow($dialog,$process.Id)) { throw 'Tray toggle closed settings' }
    }
    Close-OwnedSettings $process $window $dialog $true
    Wait-PersistedExpiry $process
    $checks.modalMenuToggle = 'PASS'
    $period = Get-ItemPropertyValue $key -Name PeriodSec
    $dialog = Open-OwnedSettings $process $window
    if (-not [EveronRuntimeProbe]::WriteText($dialog,1001,$process.Id,'75')) { throw 'Cannot stage edit before tray exit' }
    if (-not $script:simulatedTray -and -not [EveronRuntimeProbe]::PostMessageW($window,0x8001,[UIntPtr]::Zero,[IntPtr]0x1007b)) {
        throw 'Cannot open tray menu for modal exit'
    }
    Invoke-OwnedMenuItem $process $dialog 'Exit'
    if (-not $process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Native Exit with open settings failed' }
    if ((Get-ItemPropertyValue $key -Name PeriodSec) -ne $period) { throw 'Tray exit committed staged settings' }
    $checks.modalMenuExit = 'PASS'
}
function Test-TrayHotkeyLifecycle([string]$exe) {
    $result = [ordered]@{
        status='FAIL'; sha256=(Get-FileHash $exe -Algorithm SHA256).Hash.ToLowerInvariant()
        checks=[ordered]@{}
    }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo.FileName = $exe
    $process.StartInfo.WorkingDirectory = Split-Path $exe
    $process.StartInfo.UseShellExecute = $false
    $started = $false
    try {
        if ([EveronRuntimeProbe]::FindWindowW('EveronMainWindow','Everon') -ne [IntPtr]::Zero) {
            throw 'Unexpected existing main window before tray/hotkey test'
        }
        $hotkey = $null
        foreach ($candidate in @(@{mod=6; vk=123},@{mod=1; vk=123},@{mod=3; vk=69},@{mod=6; vk=69})) {
            $available = [EveronRuntimeProbe]::ProbeHotkey($candidate.mod,$candidate.vk)
            if ($available -eq 0) { $hotkey = $candidate; break }
            if ($available -ne 1409) { throw "Hotkey availability probe failed: $available" }
        }
        if ($null -eq $hotkey) { throw 'No supported test hotkey available in runner session' }
        $result.hotkey = "$($hotkey.mod),$($hotkey.vk)"
        $result.checks.preflightAvailable = 'PASS'
        foreach ($value in @('VkKey','TimerMode','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications','AutoUpdateCheck','Enabled')) {
            New-ItemProperty $key -Name $value -Value 0 -PropertyType DWord -Force | Out-Null
        }
        New-ItemProperty $key -Name TimerEndUtc -Value 0 -PropertyType QWord -Force | Out-Null
        New-ItemProperty $key -Name Language -Value 'en' -PropertyType String -Force | Out-Null
        New-ItemProperty $key -Name Hotkey -Value "1,$($hotkey.mod),$($hotkey.vk)" -PropertyType String -Force | Out-Null
        $started = $process.Start()
        if (-not $started) { throw 'Tray/hotkey test process start failed' }
        $window = Wait-OwnedMain $process
        if ([EveronRuntimeProbe]::ProbeHotkey($hotkey.mod,$hotkey.vk) -ne 1409) {
            throw 'Expected native global hotkey registration conflict while Everon owns it'
        }
        $result.checks.nativeRegistration = 'PASS'
        Wait-OwnedTray $process $window
        $result.checks.trayRegistered = if ($script:simulatedTray) {'SKIPPED_KNOWN_RUNNER_LIMITATION'} else {'PASS'}
        if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
            -not [EveronRuntimeProbe]::PostMessageW($window,0x8001,[UIntPtr]::Zero,[IntPtr]0x10400)) {
            throw 'Cannot deliver tray callback to owned window'
        }
        $dialog = Wait-OwnedSettings $process $window
        if (-not [EveronRuntimeProbe]::PostMessageW($dialog,0x111,[UIntPtr]2,[IntPtr]::Zero)) {
            throw 'Cannot close settings opened by tray callback'
        }
        Wait-Responsive $process $window
        $result.checks.trayCallback = 'PASS'
        # Deliver the documented WM_HOTKEY callback, not a physical or synthetic keystroke.
        $hotkeyParam = [IntPtr](($hotkey.vk -shl 16) -bor $hotkey.mod)
        foreach ($expected in @(1,0)) {
            if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
                -not [EveronRuntimeProbe]::PostMessageW($window,0x312,[UIntPtr]1,$hotkeyParam)) {
                throw 'Cannot deliver hotkey callback to owned window'
            }
            Wait-EnabledState $process $expected
        }
        $result.checks.hotkeyCallback = 'PASS'
        Test-OwnedTrayMenu $process $window $result.checks
        if ([EveronRuntimeProbe]::InstanceMutexExists()) { throw 'Named mutex survived primary process exit' }
        $result.checks.mutexReleased = 'PASS'
        if ([EveronRuntimeProbe]::ProbeHotkey($hotkey.mod,$hotkey.vk) -ne 0) {
            throw 'Global hotkey unavailable after Everon exited'
        }
        $result.checks.hotkeyReleased = 'PASS'
        $result.status = 'PASS'
    } catch {
        $result.reason = $_.Exception.Message
    } finally {
        if ($started -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
    $result | ConvertTo-Json -Depth 3 -Compress | Write-Host
    return $result
}

# Measure only a dedicated, disposable process with synthetic input disabled.
function Get-RuntimeSample($process) {
    $process.Refresh()
    if ($process.HasExited) { throw 'Everon exited during runtime measurement' }
    [ordered]@{
        cpuMs = $process.TotalProcessorTime.TotalMilliseconds
        workingSetBytes = $process.WorkingSet64
        privateBytes = $process.PrivateMemorySize64
        handles = $process.HandleCount
        threads = $process.Threads.Count
        gdi = [EveronRuntimeProbe]::GuiObjects($process.Handle,0)
        user = [EveronRuntimeProbe]::GuiObjects($process.Handle,1)
    }
}
function Measure-Idle($process, [IntPtr]$window) {
    Wait-Responsive $process $window
    $before = Get-RuntimeSample $process
    $clock = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep -Seconds 30
    $after = Get-RuntimeSample $process
    $clock.Stop()
    Wait-Responsive $process $window
    [ordered]@{
        elapsedMs = $clock.Elapsed.TotalMilliseconds
        oneCoreCpuPercent = [Math]::Round(100 * ($after.cpuMs - $before.cpuMs) / $clock.Elapsed.TotalMilliseconds,4)
        before = $before
        after = $after
    }
}
function Measure-Runtime($exe) {
    $result = [ordered]@{status='FAIL'; cycles=40; idleSecondsPerState=30}
    foreach ($value in @('VkKey','TimerMode','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications','AutoUpdateCheck','Enabled')) {
        New-ItemProperty $key -Name $value -Value 0 -PropertyType DWord -Force | Out-Null
    }
    New-ItemProperty $key -Name TimerEndUtc -Value 0 -PropertyType QWord -Force | Out-Null
    New-ItemProperty $key -Name Hotkey -Value '0,0,0' -PropertyType String -Force | Out-Null
    New-ItemProperty $key -Name Language -Value 'en' -PropertyType String -Force | Out-Null
    $process = [Diagnostics.Process]::new()
    $process.StartInfo.FileName = $exe
    $process.StartInfo.WorkingDirectory = Split-Path $exe
    $process.StartInfo.UseShellExecute = $false
    $started = $false
    try {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $started = $process.Start()
        if (-not $started) { throw 'Runtime measurement process start failed' }
        $window = Wait-OwnedMain $process
        Wait-OwnedTray $process $window
        $clock.Stop()
        $result.startupToTrayMs = if ($script:simulatedTray) {$null} else {$clock.Elapsed.TotalMilliseconds}
        $result.shellRegistration = if ($script:simulatedTray) {'SIMULATED'} else {'NATIVE'}
        $result.menuActivation = if ($script:simulatedTray) {'TEST_NATIVE_MENU_SELECTION'} else {'NATIVE_MSAA'}
        $result.sha256 = (Get-FileHash $exe -Algorithm SHA256).Hash.ToLowerInvariant()
        $result.disabled = Measure-Idle $process $window
        Open-OwnedTrayMenu $process $window
        Invoke-OwnedMenuItem $process $window 'Enable'
        Wait-EnabledState $process 1
        $result.enabled = Measure-Idle $process $window
        $taskbarCreated = [EveronRuntimeProbe]::RegisterWindowMessageW('TaskbarCreated')
        if ($taskbarCreated -eq 0) { throw 'TaskbarCreated registration failed' }
        # Warm the native dialog and shell resources before taking the stability baseline.
        for ($i=0; $i -lt 45; $i++) {
            if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
                -not [EveronRuntimeProbe]::PostMessageW($window,$taskbarCreated,[UIntPtr]::Zero,[IntPtr]::Zero)) {
                throw 'Cannot deliver TaskbarCreated to owned window'
            }
            Wait-Responsive $process $window
            Wait-OwnedTray $process $window
            $dialog = Open-OwnedSettings $process $window
            Close-OwnedSettings $process $window $dialog $false
            if ($i -eq 4) { $result.warm = Get-RuntimeSample $process }
        }
        $result.final = Get-RuntimeSample $process
        $result.delta = [ordered]@{}
        foreach ($name in @('handles','gdi','user','threads','privateBytes','workingSetBytes')) {
            $result.delta[$name] = $result.final[$name] - $result.warm[$name]
        }
        # A persistent accumulation comparable to the number of cycles indicates a real leak.
        if ($result.delta.gdi -ge 20 -or $result.delta.user -ge 20 -or $result.delta.handles -ge 40 -or $result.delta.threads -ge 20) {
            throw 'Sustained native resource growth after tray/dialog cycles'
        }
        if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
            -not [EveronRuntimeProbe]::PostMessageW($window,0x10,[UIntPtr]::Zero,[IntPtr]::Zero)) {
            throw 'Cannot close runtime measurement process'
        }
        if (-not $process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Runtime measurement graceful exit failed' }
        $result.status = 'PASS'
    } finally {
        if ($started -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
        $result | ConvertTo-Json -Depth 6 | Tee-Object -FilePath (Join-Path $EvidenceDir 'runtime-baseline.json') | Write-Host
    }
}

$settingsChecks = $null
$timerRows = @()
$trayHotkey = $null
$completed = $false
$releaseExe = (Resolve-Path $Executable).Path
$releaseHash = (Get-FileHash $releaseExe -Algorithm SHA256).Hash.ToLowerInvariant()
$exe = $releaseExe
$script:simulatedTray = $false
$reference = $null
$testRoot = $null
try {
    if ($AllowArm64ShellLimitation) {
        if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'Arm64' -or
            [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture -ne 'Arm64') {
            throw 'The documented Shell exception is restricted to native ARM64 hosted runners'
        }
        $reference = [EveronRuntimeProbe]::ReferenceTrayDiagnostic()
        Write-Host "ARM64 Shell preflight: $reference"
        if ($reference -eq 'Reference NIM_ADD failed: -2147467259; cbSize=976') {
            # Never change the release executable or its sources. Substitute only the unavailable
            # Shell notification and interactive popup selection boundaries in a disposable test executable.
            $testRoot = Join-Path $env:RUNNER_TEMP ("Everon-shell-test-" + [Guid]::NewGuid().ToString("N"))
            New-Item -ItemType Directory -Path $testRoot | Out-Null
            Copy-Item -LiteralPath 'windows/zig' -Destination (Join-Path $testRoot 'zig') -Recurse
            $traySource = Join-Path $testRoot 'zig/tray.zig'
            $original = [IO.File]::ReadAllText($traySource)
            $declaration = 'extern "shell32" fn Shell_NotifyIconW(u32, *Notify) callconv(.c) i32;'
            if ($original.Split($declaration,[StringSplitOptions]::None).Count -ne 2) { throw 'Unexpected Shell boundary' }
            $replacement = 'fn Shell_NotifyIconW(action: u32, data: *Notify) callconv(.c) i32 { return if (data.size == @sizeOf(Notify) and action <= 4) 1 else 0; }'
            $original = $original.Replace($declaration,$replacement)
            $selection = 'const command = TrackPopupMenu(menu_handle, a.TPM_RIGHTBUTTON | a.TPM_NONOTIFY | a.TPM_RETURNCMD, point.x, point.y, 0, owner, null);'
            if ($original.Split($selection,[StringSplitOptions]::None).Count -ne 2) { throw 'Unexpected popup selection boundary' }
            $original = $original.Replace($selection,'const command = testMenuSelection(menu_handle,test_selection);')
            $original += @'

pub var test_selection: u32 = 0;
fn testMenuSelection(menu_handle: H, selected: u32) i32 {
    if (selected < 40001 or selected > 40011) return 0;
    const count = GetMenuItemCount(menu_handle);
    if (count < 1 or count > 64) return 0;
    var index: i32 = 0;
    while (index < count) : (index += 1) {
        if (GetSubMenu(menu_handle,index)) |sub| {
            const parent = GetMenuState(menu_handle,@intCast(index),0x400);
            if (parent == std.math.maxInt(u32) or parent & 3 != 0) continue;
            const found = testMenuSelection(sub,selected);
            if (found != 0) return found;
        } else if (GetMenuItemID(menu_handle,index) == selected) {
            const state = GetMenuState(menu_handle,selected,0);
            if (state != std.math.maxInt(u32) and state & 3 == 0) return @intCast(selected);
        }
    }
    return 0;
}
'@
            [IO.File]::WriteAllText($traySource,$original)
            $mainSource = Join-Path $testRoot 'zig/main.zig'
            $main = [IO.File]::ReadAllText($mainSource)
            $anchor = 'const selected = app.tray.menu(app.settings, app.paused, app.power.display, app.power_failed, owner, app.available_version);'
            if ($main.Split($anchor,[StringSplitOptions]::None).Count -ne 2) { throw 'Unexpected menu command boundary' }
            $main = $main.Replace($anchor,'tr.test_selection = @truncate(wp); ' + $anchor)
            [IO.File]::WriteAllText($mainSource,$main)
            $exe = Join-Path $testRoot 'Everon.exe'
            $flags = @('-target','aarch64-windows.win10','-O','ReleaseSafe','-lkernel32','-luser32','-ladvapi32','-lshell32','-lgdi32','-lcomctl32','-lbcrypt','-lwinhttp')
            & zig build-exe (Join-Path $testRoot 'zig/main.zig') src/app.rc src/app.manifest @flags -fstrip --subsystem windows "-femit-bin=$exe"
            if ($LASTEXITCODE -ne 0) { throw 'Disposable Shell-boundary test build failed' }
            if ((Get-FileHash $exe -Algorithm SHA256).Hash.ToLowerInvariant() -eq $releaseHash) { throw 'Test executable must differ from release' }
            $script:simulatedTray = $true
            Write-Warning 'ARM64 hosted Shell NIM_ADD failure reproduced independently. Notification API and rectangle checks are simulated/skipped; popup selection is injected only after validating the real native menu tree. Interactive menu activation is not verified; all command outcomes remain mandatory. Test executable is never published.'
        } elseif ($reference -notmatch '^Reference NIM_ADD=True; NIM_SETVERSION=True \(last error -?\d+\); rectangle=0x00000000; cbSize=976$') {
            throw "Unexpected independent ARM64 Shell result: $reference"
        }
    }

    if (-not $hadKey) { New-Item -Path $key | Out-Null }
    foreach ($value in @('VkKey','TimerMode','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications','AutoUpdateCheck','Enabled')) {
        New-ItemProperty $key -Name $value -Value 0 -PropertyType DWord -Force | Out-Null
    }
    New-ItemProperty $key -Name PeriodSec -Value 59 -PropertyType DWord -Force | Out-Null
    New-ItemProperty $key -Name Language -Value 'en' -PropertyType String -Force | Out-Null
    New-ItemProperty $key -Name Hotkey -Value '0,0,0' -PropertyType String -Force | Out-Null
    $process = [Diagnostics.Process]::new()
    $process.StartInfo.FileName = $exe
    $process.StartInfo.WorkingDirectory = Split-Path $exe
    $process.StartInfo.UseShellExecute = $false
    $started = $false
    try {
        $started = $process.Start()
        if (-not $started) { throw 'Application start failed' }
        $window = Wait-OwnedMain $process
        Wait-OwnedTray $process $window
        $settingsChecks = Test-SettingsLifecycle $process $window $exe
        $settingsChecks.languageAutoStart = Test-LanguageAutoStart $process $window $exe
        $settingsChecks.timerModeTransitions = Test-TimerModeTransitions $process $window
        if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
            -not [EveronRuntimeProbe]::PostMessageW($window,0x10,[UIntPtr]::Zero,[IntPtr]::Zero)) {
            throw 'Cannot close owned application window'
        }
        if (-not $process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Graceful exit failed' }
    } finally {
        if ($started -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
    $timerRows = @(Test-TimerLifecycle $exe)
    if ($timerRows.Count -ne 12 -or @($timerRows | Where-Object status -ne 'PASS').Count -ne 0) {
        throw 'Native timer lifecycle failed'
    }
    $portableDir = Join-Path $env:RUNNER_TEMP ("Everon-portable-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $portableDir | Out-Null
    try {
        $portableExe = Join-Path $portableDir "Everon.exe"
        Copy-Item -LiteralPath $exe -Destination $portableExe
        if ((Get-FileHash $portableExe).Hash -ne (Get-FileHash $exe).Hash) { throw "Portable copy hash mismatch" }
        $trayHotkey = Test-TrayHotkeyLifecycle $portableExe
    } finally {
        Remove-Item -LiteralPath $portableDir -Recurse -Force
    }
    if ($trayHotkey.status -ne 'PASS') { throw 'Native tray/hotkey lifecycle failed' }
    if ($MeasureRuntime) { Measure-Runtime $exe }
    $completed = $true
} finally {
    # The preflight rejects an existing Everon Run value, so remove only our disposable test entry.
    if ((Test-Path $run) -and 'Everon' -in @((Get-Item $run).GetValueNames())) {
        Remove-ItemProperty $run -Name Everon
    }
    # Never remove the existing Tests subkey; only the disposable profile values.
    if (Test-Path $key) {
        foreach ($name in @('VkKey','TimerMode','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications','AutoUpdateCheck','Enabled','Hotkey','PeriodSec','Language','AllowDisplayOnBattery','TimerDuration','TimerUntilTime','TimerEndUtc')) {
            if ($name -in @((Get-Item $key).GetValueNames())) { Remove-ItemProperty $key -Name $name }
        }
        if (-not $hadKey -and @(Get-ChildItem $key).Count -eq 0) { Remove-Item $key }
    }
    $testHash = if (Test-Path -LiteralPath $exe -PathType Leaf) {(Get-FileHash $exe -Algorithm SHA256).Hash.ToLowerInvariant()} else {$null}
    if ($testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
    if ((Get-FileHash $releaseExe -Algorithm SHA256).Hash.ToLowerInvariant() -ne $releaseHash) { throw 'Release executable changed during UI tests' }
    [ordered]@{
        status=$(if (!$completed) {'FAIL'} elseif ($script:simulatedTray) {'PASS_WITH_SHELL_LIMITATION'} else {'PASS'}); os=$os
        sha256=$releaseHash
        testedExeSha256=$testHash
        shellRegistration=$(if ($script:simulatedTray) {'SKIPPED_KNOWN_RUNNER_LIMITATION'} else {'NATIVE'})
        shellReference=$reference
        menuActivation=$(if ($script:simulatedTray) {'TEST_NATIVE_MENU_SELECTION'} else {'NATIVE_MSAA'})
        settingsLifecycle=$settingsChecks
        timerLifecycle=$timerRows
        trayHotkeyLifecycle=$trayHotkey
    } | ConvertTo-Json -Depth 5 | Tee-Object -FilePath $report
}
