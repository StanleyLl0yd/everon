param(
    [string]$CandidateDir = 'zig-out',
    [string]$Baseline = 'build-baseline/Release/Everon.exe',
    [string]$EvidenceDir = 'zig-evidence',
    [ValidateRange(35,120)][int]$IdleSeconds = 35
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
    [DllImport("user32.dll")] public static extern IntPtr GetLastActivePopup(IntPtr window);
    [DllImport("user32.dll", ExactSpelling=true)] public static extern IntPtr SendMessageTimeoutW(IntPtr window, uint msg, UIntPtr wp, IntPtr lp, uint flags, uint timeout, out UIntPtr result);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll", ExactSpelling=true)] public static extern bool PostMessageW(IntPtr window, uint msg, UIntPtr wp, IntPtr lp);
    [DllImport("shell32.dll")] public static extern int Shell_NotifyIconGetRect(ref Identifier id, out Rect rect);
    public static bool OwnWindow(IntPtr window, int pid) {
        uint actual;
        return window != IntPtr.Zero && GetWindowThreadProcessId(window, out actual) != 0 && actual == pid;
    }
    public static bool Responsive(IntPtr window, int pid) {
        if (!OwnWindow(window,pid) || !IsWindowEnabled(window)) return false;
        var popup = GetLastActivePopup(window);
        if (popup != IntPtr.Zero && popup != window && IsWindowVisible(popup)) return false;
        UIntPtr result;
        return SendMessageTimeoutW(window,0,UIntPtr.Zero,IntPtr.Zero,0x22,100,out result) != IntPtr.Zero;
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
$rows = @()
$failures = @()
try {
    if (-not $hadKey) { New-Item -Path $key | Out-Null }
    foreach ($entry in $files) {
        $dir = Join-Path $env:RUNNER_TEMP ("Everon-bench-" + $entry.mode)
        New-Item -ItemType Directory -Force $dir | Out-Null
        $exe = Join-Path $dir 'Everon.exe'
        Copy-Item $entry.path $exe -Force
        foreach ($enabled in @(0,1)) {
            foreach ($value in @('VkKey','TimerMode','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications')) {
                New-ItemProperty $key -Name $value -Value 0 -PropertyType DWord -Force | Out-Null
            }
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
                    mode=$entry.mode; enabled=[bool]$enabled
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
                if (-not [EveronRuntimeProbe]::OwnWindow($window,$process.Id) -or
                    -not [EveronRuntimeProbe]::PostMessageW($window,0x10,[UIntPtr]::Zero,[IntPtr]::Zero)) {
                    throw 'Could not request graceful exit of owned window'
                }
                if (-not $process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Graceful exit failed' }
                $rows += [pscustomobject]$row
                $row | ConvertTo-Json -Compress | Write-Host
            } catch {
                $failure = [pscustomobject]@{ mode=$entry.mode; enabled=[bool]$enabled; reason=$_.Exception.Message }
                $failures += $failure
                $failure | ConvertTo-Json -Compress | Write-Host
            } finally {
                if ($started -and -not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
                $process.Dispose()
            }
        }
    }
} catch {
    $failures += [pscustomobject]@{ mode='harness'; reason=$_.Exception.Message }
    throw
} finally {
    # Never remove the existing Tests subkey; only the disposable profile values.
    if (Test-Path $key) {
        foreach ($name in @('VkKey','TimerMode','KeepDisplayOn','RespectBatterySaver','ShowToggleNotifications','Enabled','Hotkey')) {
            if ($name -in @((Get-Item $key).GetValueNames())) { Remove-ItemProperty $key -Name $name }
        }
        if (-not $hadKey -and @(Get-ChildItem $key).Count -eq 0) { Remove-Item $key }
    }
    [ordered]@{
        status=$(if ($failures.Count -gt 0) {'FAILED'} else {'COMPLETED'})
        failures=$failures; os=$os; idleSeconds=$IdleSeconds
        note='Single observation per mode/state; responsive hidden main window, not tray-ready startup. Tray rectangle HRESULT separately recorded. Not cold startup, energy, wakeup or Windows 10/11 desktop evidence.'
        measurements=$rows
    } | ConvertTo-Json -Depth 5 | Tee-Object -FilePath $report
}

if ($failures.Count -gt 0) { throw 'One or more runtime measurements failed; see runtime-summary.json' }
