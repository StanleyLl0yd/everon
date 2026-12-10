param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$ExpectedSid,
    [switch]$AllowDocumentedArm64ShellLimitation,
    [Parameter(Mandatory)][ValidatePattern('^EveronUpdateFixture-[0-9a-f]{32}$')][string]$FixtureKeyName
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $Root).Path
$runtime=Join-Path $root 'runtime'
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if ($identity.User.Value -cne $ExpectedSid -or [Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Runtime acceptance requires the designated standard user'
}
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class EveronUpdateFixtureNative {
    [DllImport("user32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] public static extern IntPtr FindWindowW(string name,string title);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
    [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr hwnd,uint message,UIntPtr wp,IntPtr lp);
    [DllImport("advapi32.dll",SetLastError=true)] public static extern bool GetTokenInformation(IntPtr token,int info,out uint value,uint length,out uint returned);
    [DllImport("user32.dll")] public static extern IntPtr GetShellWindow();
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
            return String.Format("Reference NIM_ADD={0}; NIM_SETVERSION={1} (last error {2}); cbSize={3}",added,version,versionError,data.Size);
        } finally {
            if(added){data.Flags=0;Shell_NotifyIconW(2,ref data);}
            DestroyWindow(window);
        }
    }
}
'@
$elevated=[uint32]0; $returned=[uint32]0
if (![EveronUpdateFixtureNative]::GetTokenInformation($identity.Token,20,[ref]$elevated,4,[ref]$returned) -or $returned -ne 4 -or $elevated -ne 0) {
    throw 'Runtime acceptance token is elevated or cannot be verified'
}
$keyPath='HKCU:\Software\'+$FixtureKeyName
$runPath='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if ((Test-Path $keyPath) -or ((Test-Path $runPath) -and 'Everon' -in @((Get-Item $runPath).GetValueNames()))) {
    throw 'Existing fixture settings or Everon autostart'
}
if ([EveronUpdateFixtureNative]::FindWindowW('EveronMainWindow','Everon') -ne [IntPtr]::Zero) { throw 'Existing Everon window' }
Write-Host 'Standard-user token verified (TokenElevation=0)'
$reference=[EveronUpdateFixtureNative]::ReferenceTrayDiagnostic()
Write-Host "Standard-user Shell preflight: $reference"
if ($reference -notmatch '^Reference NIM_ADD=True; NIM_SETVERSION=True \(last error -?\d+\); cbSize=976
function Get-OwnedProcesses([string]$directory) {
    $prefix=$directory.TrimEnd('\')+'\'
    @(Get-Process -Name 'Renamed Everon','helper' -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -and $_.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)
    })
}
function Stop-OwnedProcesses([string]$directory) {
    foreach ($process in @(Get-OwnedProcesses $directory)) {
        $fresh=Get-Process -Id $process.Id -ErrorAction SilentlyContinue
        if ($fresh -and $fresh.Path -and $fresh.Path.StartsWith($directory.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $fresh.Id -ErrorAction SilentlyContinue
            $fresh.WaitForExit(5000) | Out-Null
        }
    }
    if (@(Get-OwnedProcesses $directory).Count -ne 0) { throw 'Fixture process did not stop' }
}
function Seed-State {
    Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -Path $keyPath -Force | Out-Null
    foreach ($entry in @{Enabled=1; TimerMode=1; TimerDuration=5; AutoUpdateCheck=0; KeepDisplayOn=0; RespectBatterySaver=0; AllowDisplayOnBattery=1; ShowToggleNotifications=0; VkKey=0; PeriodSec=60}.GetEnumerator()) {
        New-ItemProperty $keyPath -Name $entry.Key -Value $entry.Value -PropertyType DWord -Force | Out-Null
    }
    New-ItemProperty $keyPath -Name Language -Value 'en' -PropertyType String -Force | Out-Null
    New-ItemProperty $keyPath -Name Hotkey -Value '0,0,0' -PropertyType String -Force | Out-Null
    $deadline=[DateTime]::UtcNow.AddMinutes(4).ToFileTimeUtc()
    New-ItemProperty $keyPath -Name TimerEndUtc -Value $deadline -PropertyType QWord -Force | Out-Null
    $deadline
}
function Test-Update([string]$name,[string]$old,[string]$next,[bool]$rollback) {
    $directory=Join-Path $runtime $name
    New-Item -ItemType Directory -Path $directory | Out-Null
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetOwner($identity.User)
    $acl.SetAccessRuleProtection($true,$false)
    foreach ($sid in @($identity.User,[Security.Principal.SecurityIdentifier]::new('S-1-5-18'),[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    }
    Set-Acl -LiteralPath $directory -AclObject $acl
    $original=Join-Path $directory 'Renamed Everon.exe'
    $candidate=Join-Path $directory 'candidate-fixture.exe'
    Copy-Item -LiteralPath $old -Destination $original
    Copy-Item -LiteralPath $next -Destination $candidate
    $oldHash=(Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant()
    $nextHash=(Get-FileHash $candidate -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($oldHash -ceq $nextHash) { throw 'Expected distinct fixture versions' }
    $metadata=Join-Path $root "$name-metadata"
    foreach ($file in @('everon-update-v1.txt','everon-update-v1.sig')) {
        Copy-Item -LiteralPath (Join-Path $metadata $file) -Destination (Join-Path $directory $file)
    }
    New-Item -ItemType File -Path (Join-Path $directory 'fixture-request') | Out-Null
    $timerEnd=Seed-State
    try {
        $launched=Start-Process -FilePath $original -WorkingDirectory $directory -PassThru
        $launchedPid=$launched.Id
        Write-Host "Launched standard-user fixture PID $launchedPid"
        $until=[DateTime]::UtcNow.AddSeconds(110)
        $expected=if ($rollback) {$oldHash} else {$nextHash}
        $initialPid=0; $passed=$false
        do {
            $failurePath=Join-Path $directory 'fixture-error'
            if (Test-Path -LiteralPath $failurePath) { throw ('Fixture failed: '+[IO.File]::ReadAllText($failurePath)) }
            $pidPath=Join-Path $directory 'fixture-started'
            if ($initialPid -eq 0 -and (Test-Path $pidPath)) {
                try { $data=[IO.File]::ReadAllBytes($pidPath); if ($data.Length -eq 4) {$initialPid=[BitConverter]::ToUInt32($data,0)} } catch {}
            }
            $active=@(Get-OwnedProcesses $directory)
            $stages=@(Get-ChildItem -LiteralPath $directory -Directory -Force -Filter '.everon-update-*')
            $window=[EveronUpdateFixtureNative]::FindWindowW('EveronMainWindow','Everon')
            $windowPid=[uint32]0
            if ($window -ne [IntPtr]::Zero) { [void][EveronUpdateFixtureNative]::GetWindowThreadProcessId($window,[ref]$windowPid) }
            if ($initialPid -gt 0 -and $active.Count -eq 1 -and $active[0].Id -ne $initialPid -and
                $windowPid -eq $active[0].Id -and (Test-Path $original) -and
                (($stages.Count -eq 1 -and $rollback) -or ($stages.Count -eq 0 -and !$rollback))) {
                try { $passed=(Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $expected } catch {$passed=$false}
                if ($passed) { break }
            }
            Start-Sleep -Milliseconds 250
        } while ([DateTime]::UtcNow -lt $until)
        if (!$passed) {
            Write-Host "Fixture diagnostic: launch PID=$launchedPid; recorded PID=$initialPid; window PID=$windowPid; remaining processes=$($active.Id -join ','); stages=$($stages.Count)"
            Get-ChildItem -LiteralPath $directory -Force -Recurse | Select-Object Name,Length | Format-Table | Out-Host
            if (Test-Path $original) { Write-Host "Current hash: $((Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant()); expected $expected" }
            throw "Real update/rollback did not reach expected initialized state: $name"
        }
        $state=Get-ItemProperty -LiteralPath $keyPath
        if ($state.Enabled -ne 1 -or $state.TimerEndUtc -ne $timerEnd -or $state.AutoUpdateCheck -ne 0 -or $state.Language -cne 'en') { throw 'Settings or active timer changed' }
        if ($rollback) {
            $rejected=Join-Path $stages[0].FullName 'rejected.exe'
            if (!(Test-Path $rejected) -or (Get-FileHash $rejected -Algorithm SHA256).Hash.ToLowerInvariant() -cne $nextHash) { throw 'Rejected image not retained' }
        }
        if ((Test-Path $runPath) -and 'Everon' -in @((Get-Item $runPath).GetValueNames())) { throw 'Unexpected autostart' }
        if (![EveronUpdateFixtureNative]::PostMessageW($window,0x10,[UIntPtr]::Zero,[IntPtr]::Zero)) { throw 'Cannot gracefully close fixture app' }
        if (!$active[0].WaitForExit(10000)) { throw 'Relaunched app did not quit normally' }
        Write-Host "PASS: $name; exact image, native startup, timer/settings and cleanup/recovery"
    } finally {
        Stop-OwnedProcesses $directory
        Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $directory -Recurse -Force
    }
}
try {
    Test-Update 'successful-installation' (Join-Path $root 'old.exe') (Join-Path $root 'new.exe') $false
    Test-Update 'startup-failure-rollback' (Join-Path $root 'old.exe') (Join-Path $root 'failed.exe') $true
    Write-Host 'Native Windows signed update acceptance passed'
} finally {
    Stop-OwnedProcesses $runtime
    Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
}
) {
    if ($AllowDocumentedArm64ShellLimitation -and
        [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString() -ceq 'Arm64' -and
        $reference -ceq 'Reference NIM_ADD failed: -2147467259; cbSize=976') {
        Write-Warning 'Exact approved ARM64 Shell exception reproduced in standard-user session.'
    } else {
        if ([EveronUpdateFixtureNative]::GetShellWindow() -eq [IntPtr]::Zero) {
            Write-Host 'No Shell window; starting Explorer under the same standard user'
            Start-Process -FilePath (Join-Path $env:WINDIR 'explorer.exe') | Out-Null
            $deadline=[DateTime]::UtcNow.AddSeconds(25)
            do {
                Start-Sleep -Seconds 1
                $reference=[EveronUpdateFixtureNative]::ReferenceTrayDiagnostic()
                if ($reference -match '^Reference NIM_ADD=True; NIM_SETVERSION=True \(last error -?\d+\); cbSize=976
function Get-OwnedProcesses([string]$directory) {
    $prefix=$directory.TrimEnd('\')+'\'
    @(Get-Process -Name 'Renamed Everon','helper' -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -and $_.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)
    })
}
function Stop-OwnedProcesses([string]$directory) {
    foreach ($process in @(Get-OwnedProcesses $directory)) {
        $fresh=Get-Process -Id $process.Id -ErrorAction SilentlyContinue
        if ($fresh -and $fresh.Path -and $fresh.Path.StartsWith($directory.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $fresh.Id -ErrorAction SilentlyContinue
            $fresh.WaitForExit(5000) | Out-Null
        }
    }
    if (@(Get-OwnedProcesses $directory).Count -ne 0) { throw 'Fixture process did not stop' }
}
function Seed-State {
    Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -Path $keyPath -Force | Out-Null
    foreach ($entry in @{Enabled=1; TimerMode=1; TimerDuration=5; AutoUpdateCheck=0; KeepDisplayOn=0; RespectBatterySaver=0; AllowDisplayOnBattery=1; ShowToggleNotifications=0; VkKey=0; PeriodSec=60}.GetEnumerator()) {
        New-ItemProperty $keyPath -Name $entry.Key -Value $entry.Value -PropertyType DWord -Force | Out-Null
    }
    New-ItemProperty $keyPath -Name Language -Value 'en' -PropertyType String -Force | Out-Null
    New-ItemProperty $keyPath -Name Hotkey -Value '0,0,0' -PropertyType String -Force | Out-Null
    $deadline=[DateTime]::UtcNow.AddMinutes(4).ToFileTimeUtc()
    New-ItemProperty $keyPath -Name TimerEndUtc -Value $deadline -PropertyType QWord -Force | Out-Null
    $deadline
}
function Test-Update([string]$name,[string]$old,[string]$next,[bool]$rollback) {
    $directory=Join-Path $runtime $name
    New-Item -ItemType Directory -Path $directory | Out-Null
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetOwner($identity.User)
    $acl.SetAccessRuleProtection($true,$false)
    foreach ($sid in @($identity.User,[Security.Principal.SecurityIdentifier]::new('S-1-5-18'),[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    }
    Set-Acl -LiteralPath $directory -AclObject $acl
    $original=Join-Path $directory 'Renamed Everon.exe'
    $candidate=Join-Path $directory 'candidate-fixture.exe'
    Copy-Item -LiteralPath $old -Destination $original
    Copy-Item -LiteralPath $next -Destination $candidate
    $oldHash=(Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant()
    $nextHash=(Get-FileHash $candidate -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($oldHash -ceq $nextHash) { throw 'Expected distinct fixture versions' }
    $metadata=Join-Path $root "$name-metadata"
    foreach ($file in @('everon-update-v1.txt','everon-update-v1.sig')) {
        Copy-Item -LiteralPath (Join-Path $metadata $file) -Destination (Join-Path $directory $file)
    }
    New-Item -ItemType File -Path (Join-Path $directory 'fixture-request') | Out-Null
    $timerEnd=Seed-State
    try {
        $launched=Start-Process -FilePath $original -WorkingDirectory $directory -PassThru
        $launchedPid=$launched.Id
        Write-Host "Launched standard-user fixture PID $launchedPid"
        $until=[DateTime]::UtcNow.AddSeconds(110)
        $expected=if ($rollback) {$oldHash} else {$nextHash}
        $initialPid=0; $passed=$false
        do {
            $failurePath=Join-Path $directory 'fixture-error'
            if (Test-Path -LiteralPath $failurePath) { throw ('Fixture failed: '+[IO.File]::ReadAllText($failurePath)) }
            $pidPath=Join-Path $directory 'fixture-started'
            if ($initialPid -eq 0 -and (Test-Path $pidPath)) {
                try { $data=[IO.File]::ReadAllBytes($pidPath); if ($data.Length -eq 4) {$initialPid=[BitConverter]::ToUInt32($data,0)} } catch {}
            }
            $active=@(Get-OwnedProcesses $directory)
            $stages=@(Get-ChildItem -LiteralPath $directory -Directory -Force -Filter '.everon-update-*')
            $window=[EveronUpdateFixtureNative]::FindWindowW('EveronMainWindow','Everon')
            $windowPid=[uint32]0
            if ($window -ne [IntPtr]::Zero) { [void][EveronUpdateFixtureNative]::GetWindowThreadProcessId($window,[ref]$windowPid) }
            if ($initialPid -gt 0 -and $active.Count -eq 1 -and $active[0].Id -ne $initialPid -and
                $windowPid -eq $active[0].Id -and (Test-Path $original) -and
                (($stages.Count -eq 1 -and $rollback) -or ($stages.Count -eq 0 -and !$rollback))) {
                try { $passed=(Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $expected } catch {$passed=$false}
                if ($passed) { break }
            }
            Start-Sleep -Milliseconds 250
        } while ([DateTime]::UtcNow -lt $until)
        if (!$passed) {
            Write-Host "Fixture diagnostic: launch PID=$launchedPid; recorded PID=$initialPid; window PID=$windowPid; remaining processes=$($active.Id -join ','); stages=$($stages.Count)"
            Get-ChildItem -LiteralPath $directory -Force -Recurse | Select-Object Name,Length | Format-Table | Out-Host
            if (Test-Path $original) { Write-Host "Current hash: $((Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant()); expected $expected" }
            throw "Real update/rollback did not reach expected initialized state: $name"
        }
        $state=Get-ItemProperty -LiteralPath $keyPath
        if ($state.Enabled -ne 1 -or $state.TimerEndUtc -ne $timerEnd -or $state.AutoUpdateCheck -ne 0 -or $state.Language -cne 'en') { throw 'Settings or active timer changed' }
        if ($rollback) {
            $rejected=Join-Path $stages[0].FullName 'rejected.exe'
            if (!(Test-Path $rejected) -or (Get-FileHash $rejected -Algorithm SHA256).Hash.ToLowerInvariant() -cne $nextHash) { throw 'Rejected image not retained' }
        }
        if ((Test-Path $runPath) -and 'Everon' -in @((Get-Item $runPath).GetValueNames())) { throw 'Unexpected autostart' }
        if (![EveronUpdateFixtureNative]::PostMessageW($window,0x10,[UIntPtr]::Zero,[IntPtr]::Zero)) { throw 'Cannot gracefully close fixture app' }
        if (!$active[0].WaitForExit(10000)) { throw 'Relaunched app did not quit normally' }
        Write-Host "PASS: $name; exact image, native startup, timer/settings and cleanup/recovery"
    } finally {
        Stop-OwnedProcesses $directory
        Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $directory -Recurse -Force
    }
}
try {
    Test-Update 'successful-installation' (Join-Path $root 'old.exe') (Join-Path $root 'new.exe') $false
    Test-Update 'startup-failure-rollback' (Join-Path $root 'old.exe') (Join-Path $root 'failed.exe') $true
    Write-Host 'Native Windows signed update acceptance passed'
} finally {
    Stop-OwnedProcesses $runtime
    Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
}
) { break }
            } while ([DateTime]::UtcNow -lt $deadline)
            Write-Host "Standard-user Shell after Explorer startup: $reference"
        }
        if ($reference -notmatch '^Reference NIM_ADD=True; NIM_SETVERSION=True \(last error -?\d+\); cbSize=976
function Get-OwnedProcesses([string]$directory) {
    $prefix=$directory.TrimEnd('\')+'\'
    @(Get-Process -Name 'Renamed Everon','helper' -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -and $_.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)
    })
}
function Stop-OwnedProcesses([string]$directory) {
    foreach ($process in @(Get-OwnedProcesses $directory)) {
        $fresh=Get-Process -Id $process.Id -ErrorAction SilentlyContinue
        if ($fresh -and $fresh.Path -and $fresh.Path.StartsWith($directory.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $fresh.Id -ErrorAction SilentlyContinue
            $fresh.WaitForExit(5000) | Out-Null
        }
    }
    if (@(Get-OwnedProcesses $directory).Count -ne 0) { throw 'Fixture process did not stop' }
}
function Seed-State {
    Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -Path $keyPath -Force | Out-Null
    foreach ($entry in @{Enabled=1; TimerMode=1; TimerDuration=5; AutoUpdateCheck=0; KeepDisplayOn=0; RespectBatterySaver=0; AllowDisplayOnBattery=1; ShowToggleNotifications=0; VkKey=0; PeriodSec=60}.GetEnumerator()) {
        New-ItemProperty $keyPath -Name $entry.Key -Value $entry.Value -PropertyType DWord -Force | Out-Null
    }
    New-ItemProperty $keyPath -Name Language -Value 'en' -PropertyType String -Force | Out-Null
    New-ItemProperty $keyPath -Name Hotkey -Value '0,0,0' -PropertyType String -Force | Out-Null
    $deadline=[DateTime]::UtcNow.AddMinutes(4).ToFileTimeUtc()
    New-ItemProperty $keyPath -Name TimerEndUtc -Value $deadline -PropertyType QWord -Force | Out-Null
    $deadline
}
function Test-Update([string]$name,[string]$old,[string]$next,[bool]$rollback) {
    $directory=Join-Path $runtime $name
    New-Item -ItemType Directory -Path $directory | Out-Null
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetOwner($identity.User)
    $acl.SetAccessRuleProtection($true,$false)
    foreach ($sid in @($identity.User,[Security.Principal.SecurityIdentifier]::new('S-1-5-18'),[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    }
    Set-Acl -LiteralPath $directory -AclObject $acl
    $original=Join-Path $directory 'Renamed Everon.exe'
    $candidate=Join-Path $directory 'candidate-fixture.exe'
    Copy-Item -LiteralPath $old -Destination $original
    Copy-Item -LiteralPath $next -Destination $candidate
    $oldHash=(Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant()
    $nextHash=(Get-FileHash $candidate -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($oldHash -ceq $nextHash) { throw 'Expected distinct fixture versions' }
    $metadata=Join-Path $root "$name-metadata"
    foreach ($file in @('everon-update-v1.txt','everon-update-v1.sig')) {
        Copy-Item -LiteralPath (Join-Path $metadata $file) -Destination (Join-Path $directory $file)
    }
    New-Item -ItemType File -Path (Join-Path $directory 'fixture-request') | Out-Null
    $timerEnd=Seed-State
    try {
        $launched=Start-Process -FilePath $original -WorkingDirectory $directory -PassThru
        $launchedPid=$launched.Id
        Write-Host "Launched standard-user fixture PID $launchedPid"
        $until=[DateTime]::UtcNow.AddSeconds(110)
        $expected=if ($rollback) {$oldHash} else {$nextHash}
        $initialPid=0; $passed=$false
        do {
            $failurePath=Join-Path $directory 'fixture-error'
            if (Test-Path -LiteralPath $failurePath) { throw ('Fixture failed: '+[IO.File]::ReadAllText($failurePath)) }
            $pidPath=Join-Path $directory 'fixture-started'
            if ($initialPid -eq 0 -and (Test-Path $pidPath)) {
                try { $data=[IO.File]::ReadAllBytes($pidPath); if ($data.Length -eq 4) {$initialPid=[BitConverter]::ToUInt32($data,0)} } catch {}
            }
            $active=@(Get-OwnedProcesses $directory)
            $stages=@(Get-ChildItem -LiteralPath $directory -Directory -Force -Filter '.everon-update-*')
            $window=[EveronUpdateFixtureNative]::FindWindowW('EveronMainWindow','Everon')
            $windowPid=[uint32]0
            if ($window -ne [IntPtr]::Zero) { [void][EveronUpdateFixtureNative]::GetWindowThreadProcessId($window,[ref]$windowPid) }
            if ($initialPid -gt 0 -and $active.Count -eq 1 -and $active[0].Id -ne $initialPid -and
                $windowPid -eq $active[0].Id -and (Test-Path $original) -and
                (($stages.Count -eq 1 -and $rollback) -or ($stages.Count -eq 0 -and !$rollback))) {
                try { $passed=(Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $expected } catch {$passed=$false}
                if ($passed) { break }
            }
            Start-Sleep -Milliseconds 250
        } while ([DateTime]::UtcNow -lt $until)
        if (!$passed) {
            Write-Host "Fixture diagnostic: launch PID=$launchedPid; recorded PID=$initialPid; window PID=$windowPid; remaining processes=$($active.Id -join ','); stages=$($stages.Count)"
            Get-ChildItem -LiteralPath $directory -Force -Recurse | Select-Object Name,Length | Format-Table | Out-Host
            if (Test-Path $original) { Write-Host "Current hash: $((Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant()); expected $expected" }
            throw "Real update/rollback did not reach expected initialized state: $name"
        }
        $state=Get-ItemProperty -LiteralPath $keyPath
        if ($state.Enabled -ne 1 -or $state.TimerEndUtc -ne $timerEnd -or $state.AutoUpdateCheck -ne 0 -or $state.Language -cne 'en') { throw 'Settings or active timer changed' }
        if ($rollback) {
            $rejected=Join-Path $stages[0].FullName 'rejected.exe'
            if (!(Test-Path $rejected) -or (Get-FileHash $rejected -Algorithm SHA256).Hash.ToLowerInvariant() -cne $nextHash) { throw 'Rejected image not retained' }
        }
        if ((Test-Path $runPath) -and 'Everon' -in @((Get-Item $runPath).GetValueNames())) { throw 'Unexpected autostart' }
        if (![EveronUpdateFixtureNative]::PostMessageW($window,0x10,[UIntPtr]::Zero,[IntPtr]::Zero)) { throw 'Cannot gracefully close fixture app' }
        if (!$active[0].WaitForExit(10000)) { throw 'Relaunched app did not quit normally' }
        Write-Host "PASS: $name; exact image, native startup, timer/settings and cleanup/recovery"
    } finally {
        Stop-OwnedProcesses $directory
        Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $directory -Recurse -Force
    }
}
try {
    Test-Update 'successful-installation' (Join-Path $root 'old.exe') (Join-Path $root 'new.exe') $false
    Test-Update 'startup-failure-rollback' (Join-Path $root 'old.exe') (Join-Path $root 'failed.exe') $true
    Write-Host 'Native Windows signed update acceptance passed'
} finally {
    Stop-OwnedProcesses $runtime
    Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
}
) {
            throw "Standard-user native Shell registration unavailable: $reference"
        }
    }
}
function Get-OwnedProcesses([string]$directory) {
    $prefix=$directory.TrimEnd('\')+'\'
    @(Get-Process -Name 'Renamed Everon','helper' -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -and $_.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)
    })
}
function Stop-OwnedProcesses([string]$directory) {
    foreach ($process in @(Get-OwnedProcesses $directory)) {
        $fresh=Get-Process -Id $process.Id -ErrorAction SilentlyContinue
        if ($fresh -and $fresh.Path -and $fresh.Path.StartsWith($directory.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) {
            Stop-Process -Id $fresh.Id -ErrorAction SilentlyContinue
            $fresh.WaitForExit(5000) | Out-Null
        }
    }
    if (@(Get-OwnedProcesses $directory).Count -ne 0) { throw 'Fixture process did not stop' }
}
function Seed-State {
    Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -Path $keyPath -Force | Out-Null
    foreach ($entry in @{Enabled=1; TimerMode=1; TimerDuration=5; AutoUpdateCheck=0; KeepDisplayOn=0; RespectBatterySaver=0; AllowDisplayOnBattery=1; ShowToggleNotifications=0; VkKey=0; PeriodSec=60}.GetEnumerator()) {
        New-ItemProperty $keyPath -Name $entry.Key -Value $entry.Value -PropertyType DWord -Force | Out-Null
    }
    New-ItemProperty $keyPath -Name Language -Value 'en' -PropertyType String -Force | Out-Null
    New-ItemProperty $keyPath -Name Hotkey -Value '0,0,0' -PropertyType String -Force | Out-Null
    $deadline=[DateTime]::UtcNow.AddMinutes(4).ToFileTimeUtc()
    New-ItemProperty $keyPath -Name TimerEndUtc -Value $deadline -PropertyType QWord -Force | Out-Null
    $deadline
}
function Test-Update([string]$name,[string]$old,[string]$next,[bool]$rollback) {
    $directory=Join-Path $runtime $name
    New-Item -ItemType Directory -Path $directory | Out-Null
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetOwner($identity.User)
    $acl.SetAccessRuleProtection($true,$false)
    foreach ($sid in @($identity.User,[Security.Principal.SecurityIdentifier]::new('S-1-5-18'),[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    }
    Set-Acl -LiteralPath $directory -AclObject $acl
    $original=Join-Path $directory 'Renamed Everon.exe'
    $candidate=Join-Path $directory 'candidate-fixture.exe'
    Copy-Item -LiteralPath $old -Destination $original
    Copy-Item -LiteralPath $next -Destination $candidate
    $oldHash=(Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant()
    $nextHash=(Get-FileHash $candidate -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($oldHash -ceq $nextHash) { throw 'Expected distinct fixture versions' }
    $metadata=Join-Path $root "$name-metadata"
    foreach ($file in @('everon-update-v1.txt','everon-update-v1.sig')) {
        Copy-Item -LiteralPath (Join-Path $metadata $file) -Destination (Join-Path $directory $file)
    }
    New-Item -ItemType File -Path (Join-Path $directory 'fixture-request') | Out-Null
    $timerEnd=Seed-State
    try {
        $launched=Start-Process -FilePath $original -WorkingDirectory $directory -PassThru
        $launchedPid=$launched.Id
        Write-Host "Launched standard-user fixture PID $launchedPid"
        $until=[DateTime]::UtcNow.AddSeconds(110)
        $expected=if ($rollback) {$oldHash} else {$nextHash}
        $initialPid=0; $passed=$false
        do {
            $failurePath=Join-Path $directory 'fixture-error'
            if (Test-Path -LiteralPath $failurePath) { throw ('Fixture failed: '+[IO.File]::ReadAllText($failurePath)) }
            $pidPath=Join-Path $directory 'fixture-started'
            if ($initialPid -eq 0 -and (Test-Path $pidPath)) {
                try { $data=[IO.File]::ReadAllBytes($pidPath); if ($data.Length -eq 4) {$initialPid=[BitConverter]::ToUInt32($data,0)} } catch {}
            }
            $active=@(Get-OwnedProcesses $directory)
            $stages=@(Get-ChildItem -LiteralPath $directory -Directory -Force -Filter '.everon-update-*')
            $window=[EveronUpdateFixtureNative]::FindWindowW('EveronMainWindow','Everon')
            $windowPid=[uint32]0
            if ($window -ne [IntPtr]::Zero) { [void][EveronUpdateFixtureNative]::GetWindowThreadProcessId($window,[ref]$windowPid) }
            if ($initialPid -gt 0 -and $active.Count -eq 1 -and $active[0].Id -ne $initialPid -and
                $windowPid -eq $active[0].Id -and (Test-Path $original) -and
                (($stages.Count -eq 1 -and $rollback) -or ($stages.Count -eq 0 -and !$rollback))) {
                try { $passed=(Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $expected } catch {$passed=$false}
                if ($passed) { break }
            }
            Start-Sleep -Milliseconds 250
        } while ([DateTime]::UtcNow -lt $until)
        if (!$passed) {
            Write-Host "Fixture diagnostic: launch PID=$launchedPid; recorded PID=$initialPid; window PID=$windowPid; remaining processes=$($active.Id -join ','); stages=$($stages.Count)"
            Get-ChildItem -LiteralPath $directory -Force -Recurse | Select-Object Name,Length | Format-Table | Out-Host
            if (Test-Path $original) { Write-Host "Current hash: $((Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant()); expected $expected" }
            throw "Real update/rollback did not reach expected initialized state: $name"
        }
        $state=Get-ItemProperty -LiteralPath $keyPath
        if ($state.Enabled -ne 1 -or $state.TimerEndUtc -ne $timerEnd -or $state.AutoUpdateCheck -ne 0 -or $state.Language -cne 'en') { throw 'Settings or active timer changed' }
        if ($rollback) {
            $rejected=Join-Path $stages[0].FullName 'rejected.exe'
            if (!(Test-Path $rejected) -or (Get-FileHash $rejected -Algorithm SHA256).Hash.ToLowerInvariant() -cne $nextHash) { throw 'Rejected image not retained' }
        }
        if ((Test-Path $runPath) -and 'Everon' -in @((Get-Item $runPath).GetValueNames())) { throw 'Unexpected autostart' }
        if (![EveronUpdateFixtureNative]::PostMessageW($window,0x10,[UIntPtr]::Zero,[IntPtr]::Zero)) { throw 'Cannot gracefully close fixture app' }
        if (!$active[0].WaitForExit(10000)) { throw 'Relaunched app did not quit normally' }
        Write-Host "PASS: $name; exact image, native startup, timer/settings and cleanup/recovery"
    } finally {
        Stop-OwnedProcesses $directory
        Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $directory -Recurse -Force
    }
}
try {
    Test-Update 'successful-installation' (Join-Path $root 'old.exe') (Join-Path $root 'new.exe') $false
    Test-Update 'startup-failure-rollback' (Join-Path $root 'old.exe') (Join-Path $root 'failed.exe') $true
    Write-Host 'Native Windows signed update acceptance passed'
} finally {
    Stop-OwnedProcesses $runtime
    Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
}
