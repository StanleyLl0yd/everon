param(
    [string]$CandidateDir = 'zig-out',
    [string]$Baseline = 'build-baseline/Release/Everon.exe',
    [string]$EvidenceDir = 'zig-evidence',
    [ValidateRange(35,120)][int]$IdleSeconds = 35,
    [ValidateSet(1,3)][int]$ComparisonRepetitions = 1
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $EvidenceDir | Out-Null
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows') {
    throw 'Runtime measurements are restricted to disposable GitHub-hosted Windows runners.'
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
    [DllImport("kernel32.dll", SetLastError=true)] private static extern IntPtr OpenThread(uint access, bool inherit, uint id);
    [DllImport("kernel32.dll", SetLastError=true)] private static extern uint GetProcessIdOfThread(IntPtr thread);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern IntPtr GetModuleHandleW(string name);
    [DllImport("kernel32.dll", CharSet=CharSet.Ansi, ExactSpelling=true)]
    private static extern IntPtr GetProcAddress(IntPtr module, string name);
    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate int QueryThread(IntPtr thread, int infoClass, out IntPtr address, uint length, IntPtr returnedLength);
    public static long ThreadStartAddress(int pid, int tid) {
        var module = GetModuleHandleW("ntdll.dll");
        var function = module == IntPtr.Zero ? IntPtr.Zero : GetProcAddress(module,"NtQueryInformationThread");
        if (function == IntPtr.Zero) throw new InvalidOperationException("Thread start-address query unavailable");
        var query = Marshal.GetDelegateForFunctionPointer<QueryThread>(function);
        var thread = OpenThread(0x0040,false,(uint)tid);
        if (thread == IntPtr.Zero) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        try {
            if (GetProcessIdOfThread(thread) != (uint)pid) throw new InvalidOperationException("Thread owner changed");
            IntPtr address;
            // ThreadQuerySetWin32StartAddress, diagnostic runner only.
            int status = query(thread,9,out address,(uint)IntPtr.Size,IntPtr.Zero);
            if (status != 0) throw new InvalidOperationException(String.Format("NTSTATUS 0x{0:X8}",status));
            return address.ToInt64();
        } finally {
            if (!CloseHandle(thread)) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        }
    }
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
    public static bool HasMainWindow(int pid) {
        bool found = false;
        EnumWindows((window,param) => {
            if (!OwnWindow(window,pid) || WindowClass(window) != "EveronMainWindow") return true;
            found = true;
            return false;
        },IntPtr.Zero);
        return found;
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
    public static int TrayResult(IntPtr window) {
        var id = new Identifier { Size=(uint)Marshal.SizeOf(typeof(Identifier)), Window=window, Id=1,
            Guid=new Guid("8b5e6f7a-6d8a-4a0c-9d2e-4f7d7a511c10") };
        Rect rect;
        return Shell_NotifyIconGetRect(ref id, out rect);
    }
}
'@
$report = Join-Path $EvidenceDir 'runtime-summary.json'
$os = [Environment]::OSVersion.Version.ToString()
if ([EveronRuntimeProbe]::GetShellWindow() -eq [IntPtr]::Zero) {
    [ordered]@{ status='SKIPPED'; reason='No Explorer shell window in the runner session'; os=$os } |
        ConvertTo-Json | Tee-Object -FilePath $report
    return
}
$key = 'HKCU:\Software\Everon'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$hadKey = Test-Path $key
if ($hadKey -and @((Get-Item $key).GetValueNames()).Count -ne 0) { throw 'Existing Everon configuration; refusing to alter it' }
if ((Test-Path $run) -and 'Everon' -in @((Get-Item $run).GetValueNames())) { throw 'Existing Everon autostart' }
if ([EveronRuntimeProbe]::FindWindowW('EveronMainWindow','Everon') -ne [IntPtr]::Zero) { throw 'Existing Everon window' }
$files = @([pscustomobject]@{ mode='C++'; path=$Baseline })
foreach ($mode in @('ReleaseSafe','ReleaseSmall','ReleaseFast','CompactSafe')) {
    if ($mode -eq 'CompactSafe' -and -not (Test-Path "$CandidateDir/Everon-CompactSafe.exe")) {
        Write-Warning 'CompactSafe unavailable; continuing baseline comparisons'
        continue
    }
    $files += [pscustomobject]@{ mode=$mode; path="$CandidateDir/Everon-$mode.exe" }
}
function Get-ThreadOrigins($process) {
    try {
        $modules = @($process.Modules | ForEach-Object {
            [pscustomobject]@{ name=$_.ModuleName; start=$_.BaseAddress.ToInt64(); size=$_.ModuleMemorySize }
        })
        foreach ($thread in $process.Threads) {
            $tid = $thread.Id
            try {
                $address = [EveronRuntimeProbe]::ThreadStartAddress($process.Id,$tid)
                $module = $modules | Where-Object { $address -ge $_.start -and ($address-$_.start) -lt $_.size } | Select-Object -First 1
                if ($null -eq $module) {
                    [pscustomobject]@{ tid=$tid; status='UNMAPPED' }
                } else {
                    [pscustomobject]@{ tid=$tid; status='MAPPED'; module=$module.name; rva=('0x{0:X}' -f ($address-$module.start)) }
                }
            } catch {
                [pscustomobject]@{ tid=$tid; status='UNAVAILABLE'; reason=$_.Exception.Message }
            }
        }
    } catch {
        [pscustomobject]@{ status='UNAVAILABLE'; reason=$_.Exception.Message }
    }
}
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
function Test-SettingsLifecycle($process, [IntPtr]$window, [string]$exe, [string]$mode) {
    # All messages target verified windows of the disposable test process.
    if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id)) { throw 'Main window owner changed' }
    $original = (Get-ItemProperty $key).PeriodSec
    $mutexExists = [EveronRuntimeProbe]::InstanceMutexExists()
    if ($mode -ne 'C++' -and -not $mutexExists) { throw 'Zig primary does not retain its named mutex' }
    $secondInstance = 'PASS'
    $legacyEvidence = $null
    # Zig must forward to the primary. The immutable C++ baseline has a scoped-guard defect.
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
            if ($mode -eq 'C++' -and -not $mutexExists -and -not $second.HasExited -and
                [EveronRuntimeProbe]::HasMainWindow($second.Id) -and
                [EveronRuntimeProbe]::Responsive($window,$process.Id)) {
                $secondInstance = 'KNOWN_LEGACY_DEFECT'
                $legacyEvidence = "Primary mutex absent; secondary created own main window: $secondaryState"
                Write-Warning $legacyEvidence
            } else {
                throw "$($_.Exception.Message); secondary pid=$($second.Id); $secondaryState"
            }
        }
        if ($secondInstance -eq 'PASS') {
            if (-not $second.WaitForExit(10000)) { throw "Second instance did not exit after opening settings: pid=$($second.Id)" }
            if ($second.ExitCode -ne 0) { throw "Second instance exited with code $($second.ExitCode)" }
        }
    } finally {
        if ($startedSecond -and -not $second.HasExited) { $second.Kill(); $second.WaitForExit() }
        $second.Dispose()
    }
    if ($secondInstance -eq 'KNOWN_LEGACY_DEFECT') {
        if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
            -not [EveronRuntimeProbe]::PostMessageW($window,0x8002,[UIntPtr]::Zero,[IntPtr]::Zero)) {
            throw 'Cannot open baseline settings independently of known single-instance defect'
        }
        $dialog = Wait-OwnedSettings $process $window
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
        secondInstance=$secondInstance; retainedMutex=$mutexExists; legacyEvidence=$legacyEvidence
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
function Assert-Language($process, [IntPtr]$dialog, [int]$index, [string]$label) {
    if (-not [EveronRuntimeProbe]::SelectCombo($dialog,1005,$process.Id,$index)) { throw "Cannot select language index $index" }
    $actual = [EveronRuntimeProbe]::ReadText($dialog,1000,$process.Id)
    if ($actual -cne $label) { throw "Localized language label mismatch: expected='$label', actual='$actual'" }
}
function Test-LanguageAutoStart($process, [IntPtr]$window, [string]$exe) {
    $dialog = Open-OwnedSettings $process $window
    $labels = @('Language:','Язык:','Langue:','Sprache:','Lingua:','Idioma:')
    for ($i=0; $i -lt $labels.Count; $i++) {
        Assert-Language $process $dialog $i $labels[$i]
    }
    if (-not [EveronRuntimeProbe]::SetChecked($dialog,1004,$process.Id,$true)) { throw 'Cannot stage autostart' }
    Close-OwnedSettings $process $window $dialog $false
    if ((Get-ItemPropertyValue $key -Name Language) -ne 'en' -or
        ((Test-Path $run) -and 'Everon' -in @((Get-Item $run).GetValueNames()))) {
        throw 'Cancel persisted staged language or autostart'
    }
    $dialog = Open-OwnedSettings $process $window
    if ([EveronRuntimeProbe]::ReadText($dialog,1000,$process.Id) -cne 'Language:' -or
        [EveronRuntimeProbe]::Checked($dialog,1004,$process.Id)) { throw 'Cancelled language/autostart leaked into live settings' }
    Assert-Language $process $dialog 3 'Sprache:'
    if (-not [EveronRuntimeProbe]::SetChecked($dialog,1004,$process.Id,$true)) { throw 'Cannot enable autostart' }
    Close-OwnedSettings $process $window $dialog $true
    if ((Get-ItemPropertyValue $key -Name Language) -ne 'de') { throw 'Accepted language not persisted' }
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
    return [ordered]@{ allSixNativeLabels='PASS'; cancel='PASS'; accept='PASS'; quotedPath='PASS'; disable='PASS' }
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
    foreach ($scenario in @('expired-duration','expired-until','expiry-in-settings','restart-disabled','corrupt-duration','corrupt-until')) {
        if ([EveronRuntimeProbe]::FindWindowW('EveronMainWindow','Everon') -ne [IntPtr]::Zero) {
            throw 'Unexpected existing main window before timer lifecycle test'
        }
        if ($scenario -ne 'restart-disabled') {
            $timerMode = if ($scenario -in @('expired-until','corrupt-until')) { 2 } else { 1 }
            $deadline = if ($scenario -eq 'expiry-in-settings') {
                [DateTime]::UtcNow.AddSeconds(15).ToFileTimeUtc()
            } else {
                [DateTime]::UtcNow.AddMinutes(-1).ToFileTimeUtc()
            }
            foreach ($value in @('VkKey','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications')) {
                New-ItemProperty $key -Name $value -Value 0 -PropertyType DWord -Force | Out-Null
            }
            New-ItemProperty $key -Name Hotkey -Value '0,0,0' -PropertyType String -Force | Out-Null
            New-ItemProperty $key -Name Enabled -Value 1 -PropertyType DWord -Force | Out-Null
            New-ItemProperty $key -Name TimerMode -Value $timerMode -PropertyType DWord -Force | Out-Null
            New-ItemProperty $key -Name TimerDuration -Value 5 -PropertyType DWord -Force | Out-Null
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
    if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
        -not [EveronRuntimeProbe]::PostMessageW($window,0x8001,[UIntPtr]::Zero,[IntPtr]0x10205)) {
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
        @{name='resumeAutomaticCallback';message=0x218;wparam=0x12},
        @{name='resumeSuspendCallback';message=0x218;wparam=7},
        @{name='timeChangeCallback';message=0x1e;wparam=0}
    )) {
        if (-not [EveronRuntimeProbe]::SendOwnedLifecycle($window,$process.Id,$event.message,$event.wparam)) {
            throw "Lifecycle callback failed: $($event.name)"
        }
        Wait-Responsive $process $window
        if ([EveronRuntimeProbe]::TrayResult($window) -ne 0 -or
            (Get-ItemPropertyValue $key -Name Enabled) -ne 1 -or
            (Get-ItemPropertyValue $key -Name TimerMode) -ne 1 -or
            (Get-ItemPropertyValue $key -Name TimerDuration) -ne 120 -or
            (Get-ItemPropertyValue $key -Name TimerEndUtc) -ne $deadlineBeforeCallbacks) {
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
    Open-OwnedTrayMenu $process $window
    Invoke-OwnedMenuItem $process $window 'Exit'
    if (-not $process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Native Exit menu action failed' }
    $checks.menuExit = 'PASS'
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
        foreach ($value in @('VkKey','TimerMode','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications','Enabled')) {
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
        if ([EveronRuntimeProbe]::TrayResult($window) -ne 0) { throw 'Native tray rectangle unavailable' }
        $result.checks.trayRegistered = 'PASS'
        if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
            -not [EveronRuntimeProbe]::PostMessageW($window,0x8001,[UIntPtr]::Zero,[IntPtr]0x10202)) {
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

$rows = @()
$uiRows = @()
$timerRows = @()
$trayHotkey = $null
$failures = @()
try {
    if (-not $hadKey) { New-Item -Path $key | Out-Null }
    $schedule = @(
        for ($sample = 1; $sample -le $ComparisonRepetitions; $sample++) {
            $entries = if ($sample -eq 1) { $files } else { @($files | Where-Object mode -in @('C++','ReleaseSafe')) }
            if ($sample % 2 -eq 0) { [array]::Reverse($entries) }
            foreach ($entry in $entries) {
                [pscustomobject]@{ entry=$entry; sample=$sample }
            }
        }
    )
    foreach ($trial in $schedule) {
        $entry = $trial.entry
        $sample = $trial.sample
        $dir = Join-Path $env:RUNNER_TEMP ("Everon-bench-" + $entry.mode)
        New-Item -ItemType Directory -Force $dir | Out-Null
        $exe = Join-Path $dir 'Everon.exe'
        Copy-Item $entry.path $exe -Force
        $states = if ($sample % 2 -eq 0) { @(1,0) } else { @(0,1) }
        foreach ($enabled in $states) {
            foreach ($value in @('VkKey','TimerMode','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications')) {
                New-ItemProperty $key -Name $value -Value 0 -PropertyType DWord -Force | Out-Null
            }
            New-ItemProperty $key -Name PeriodSec -Value 59 -PropertyType DWord -Force | Out-Null
            New-ItemProperty $key -Name Language -Value 'en' -PropertyType String -Force | Out-Null
            New-ItemProperty $key -Name Enabled -Value $enabled -PropertyType DWord -Force | Out-Null
            New-ItemProperty $key -Name Hotkey -Value '0,0,0' -PropertyType String -Force | Out-Null
            $process = [Diagnostics.Process]::new()
            $process.StartInfo.FileName = $exe
            $process.StartInfo.WorkingDirectory = $dir
            $process.StartInfo.UseShellExecute = $false
            $started = $false
            $window = [IntPtr]::Zero
            try {
                $clock = [Diagnostics.Stopwatch]::StartNew()
                $started = $process.Start()
                if (-not $started) { throw 'Process start failed' }
                do {
                    if ($process.HasExited) { throw "Everon exited before tray startup: $($entry.mode), enabled=$enabled, exit=$($process.ExitCode)" }
                    $window = [EveronRuntimeProbe]::FindWindowW('EveronMainWindow','Everon')
                    if ([EveronRuntimeProbe]::Responsive($window,$process.Id)) { break }
                    Start-Sleep -Milliseconds 10
                } while ($clock.ElapsedMilliseconds -lt 10000)
                if (-not [EveronRuntimeProbe]::Responsive($window,$process.Id)) {
                    throw "Responsive main window timeout: $($entry.mode), enabled=$enabled, hwnd=$window"
                }
                $startup = $clock.Elapsed.TotalMilliseconds
                Start-Sleep -Seconds 2
                if (-not [EveronRuntimeProbe]::Responsive($window,$process.Id)) { throw 'Main window not responsive after startup' }
                $trayResult = [EveronRuntimeProbe]::TrayResult($window)
                $process.Refresh()
                $cpuStart = $process.TotalProcessorTime.TotalMilliseconds
                $idleClock = [Diagnostics.Stopwatch]::StartNew()
                Start-Sleep -Seconds $IdleSeconds
                $idleClock.Stop()
                $process.Refresh()
                if ($process.HasExited) { throw 'Everon exited during idle measurement' }
                $row = [ordered]@{
                    mode=$entry.mode; enabled=[bool]$enabled; sample=$sample
                    sha256=(Get-FileHash $exe -Algorithm SHA256).Hash.ToLowerInvariant()
                    startupToResponsiveWindowMs=[math]::Round($startup,2)
                    trayRectHresult=('0x{0:X8}' -f $trayResult)
                    trayRectAvailable=($trayResult -eq 0)
                    idleMeasuredMs=[math]::Round($idleClock.Elapsed.TotalMilliseconds,2)
                    idleCpuMs=[math]::Round($process.TotalProcessorTime.TotalMilliseconds-$cpuStart,2)
                    privateBytes=$process.PrivateMemorySize64
                    workingSetBytes=$process.WorkingSet64
                    threadCount=$process.Threads.Count
                    handleCount=$process.HandleCount
                }
                # Sample thread origins only after all timed and memory measurements.
                $row.threadOrigins = @(Get-ThreadOrigins $process)
                if ($sample -eq 1 -and $enabled -eq 0 -and $entry.mode -in @('C++','ReleaseSafe')) {
                    try {
                        $uiResult = Test-SettingsLifecycle $process $window $exe $entry.mode
                        $uiResult.languageAutoStart = Test-LanguageAutoStart $process $window $exe
                        $uiStatus = if ($uiResult.secondInstance -eq 'KNOWN_LEGACY_DEFECT') {'KNOWN_LEGACY_DEFECT'} else {'PASS'}
                        $uiRows += [pscustomobject]@{ mode=$entry.mode; sha256=$row.sha256; status=$uiStatus; checks=$uiResult }
                    } catch {
                        $uiRows += [pscustomobject]@{ mode=$entry.mode; sha256=$row.sha256; status='FAIL'; reason=$_.Exception.Message }
                        $failures += [pscustomobject]@{ mode=$entry.mode; phase='settings'; reason=$_.Exception.Message }
                        $popup = [EveronRuntimeProbe]::SettingsDialog($window,$process.Id)
                        if ($popup -ne [IntPtr]::Zero) {
                            [void][EveronRuntimeProbe]::PostMessageW($popup,0x111,[UIntPtr]2,[IntPtr]::Zero)
                            Wait-Responsive $process $window
                        }
                    } finally {
                        $uiRows[-1] | ConvertTo-Json -Depth 3 -Compress | Write-Host
                    }
                }
                if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
                    -not [EveronRuntimeProbe]::PostMessageW($window,0x10,[UIntPtr]::Zero,[IntPtr]::Zero)) {
                    throw 'Could not request graceful exit of owned window'
                }
                if (-not $process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Graceful exit failed' }
                $rows += [pscustomobject]$row
                $row | ConvertTo-Json -Depth 5 -Compress | Write-Host
            } catch {
                $failure = [pscustomobject]@{ mode=$entry.mode; enabled=[bool]$enabled; sample=$sample; reason=$_.Exception.Message }
                $failures += $failure
                $failure | ConvertTo-Json -Compress | Write-Host
            } finally {
                if ($started -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
                $process.Dispose()
            }
        }
    }
    foreach ($mode in @('C++','ReleaseSafe')) {
        foreach ($state in @($false,$true)) {
            $observations = @($rows | Where-Object { $_.mode -eq $mode -and $_.enabled -eq $state })
            if ($observations.Count -ne $ComparisonRepetitions -or
                @($observations.sha256 | Sort-Object -Unique).Count -ne 1 -or
                @($observations.sample | Sort-Object -Unique).Count -ne $ComparisonRepetitions) {
                $failures += [pscustomobject]@{ mode=$mode; enabled=$state; reason='Incomplete or inconsistent comparison samples' }
            }
        }
    }
    # Reuse the exact same staged ReleaseSafe executable, after timed measurements.
    $timerExe = Join-Path $env:RUNNER_TEMP 'Everon-bench-ReleaseSafe/Everon.exe'
    $timerRows = @(Test-TimerLifecycle $timerExe)
    if ($timerRows.Count -ne 6 -or @($timerRows | Where-Object status -ne 'PASS').Count -ne 0) {
        $failures += [pscustomobject]@{ mode='ReleaseSafe'; reason='Native timer lifecycle failed; see timerLifecycle' }
    }
    $trayHotkey = Test-TrayHotkeyLifecycle $timerExe
    if ($trayHotkey.status -ne 'PASS') {
        $failures += [pscustomobject]@{ mode='ReleaseSafe'; reason='Native tray/hotkey lifecycle failed; see trayHotkeyLifecycle' }
    }
} catch {
    $failures += [pscustomobject]@{ mode='harness'; reason=$_.Exception.Message }
    throw
} finally {
    # The preflight rejects an existing Everon Run value, so remove only our disposable test entry.
    if ((Test-Path $run) -and 'Everon' -in @((Get-Item $run).GetValueNames())) {
        Remove-ItemProperty $run -Name Everon
    }
    # Never remove the existing Tests subkey; only the disposable profile values.
    if (Test-Path $key) {
        foreach ($name in @('VkKey','TimerMode','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications','Enabled','Hotkey','PeriodSec','Language','AllowDisplayOnBattery','TimerDuration','TimerUntilTime','TimerStartTime','TimerEndUtc')) {
            if ($name -in @((Get-Item $key).GetValueNames())) { Remove-ItemProperty $key -Name $name }
        }
        if (-not $hadKey -and @(Get-ChildItem $key).Count -eq 0) { Remove-Item $key }
    }
    [ordered]@{
        status=$(if ($failures.Count -gt 0) {'FAILED'} else {'COMPLETED'})
        failures=$failures; os=$os; idleSeconds=$IdleSeconds; comparisonRepetitions=$ComparisonRepetitions
        note='C++ and ReleaseSafe repeated as requested; other modes measured once. Responsive hidden main window, not tray-ready startup. Tray rectangle HRESULT separately recorded. Mixed cache state; not cold startup, energy, wakeup or Windows 10/11 desktop evidence.'
        measurements=$rows
        settingsLifecycle=$uiRows
        timerLifecycle=$timerRows
        trayHotkeyLifecycle=$trayHotkey
    } | ConvertTo-Json -Depth 5 | Tee-Object -FilePath $report
}

if ($failures.Count -gt 0) { throw 'One or more runtime measurements failed; see runtime-summary.json' }
