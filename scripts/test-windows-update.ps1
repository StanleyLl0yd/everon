param([ValidateSet('x64','arm64')][string]$Architecture='x64')
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows') {
    throw 'Requires a disposable GitHub-hosted Windows runner'
}
$expectedArch=if ($Architecture -eq 'arm64') {'Arm64'} else {'X64'}
if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString() -cne $expectedArch) { throw 'Native architecture required' }
$repo=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$fixtureKeyName='EveronUpdateFixture-'+[Guid]::NewGuid().ToString('N')
$keyPath='HKCU:\Software\'+$fixtureKeyName
$runPath='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if ((Test-Path $keyPath) -or ((Test-Path $runPath) -and 'Everon' -in @((Get-Item $runPath).GetValueNames()))) { throw 'Existing Everon settings or autostart' }
Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
public static class EveronUpdateFixtureNative {
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindowW(string name, string title);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr hwnd, uint message, UIntPtr wp, IntPtr lp);
    [StructLayout(LayoutKind.Sequential)] struct SidAttributes { public IntPtr Sid; public uint Attributes; }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] struct Startup {
        public uint Size; public string Reserved, Desktop, Title;
        public uint X,Y,XSize,YSize,XCount,YCount,Fill,Flags;
        public ushort Show,ReservedSize; public IntPtr ReservedBytes,Input,Output,Error;
    }
    [StructLayout(LayoutKind.Sequential)] struct ProcessInfo {
        public IntPtr Process,Thread; public uint Pid,Tid;
    }
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("advapi32.dll",SetLastError=true)] static extern bool OpenProcessToken(IntPtr process,uint access,out IntPtr token);
    [DllImport("advapi32.dll",SetLastError=true)] static extern bool GetTokenInformation(IntPtr token,int info,out uint value,uint length,out uint returned);
    [DllImport("advapi32.dll",SetLastError=true,EntryPoint="GetTokenInformation")] static extern bool GetLinkedToken(IntPtr token,int info,out IntPtr linked,uint length,out uint returned);
    [DllImport("advapi32.dll",SetLastError=true)] static extern bool CreateRestrictedToken(IntPtr token,uint flags,uint disabled,ref SidAttributes sids,uint deleted,IntPtr privileges,uint restricted,IntPtr restrictions,out IntPtr result);
    [DllImport("advapi32.dll",SetLastError=true,CharSet=CharSet.Unicode)] static extern bool CreateProcessAsUserW(IntPtr token,string app,StringBuilder cmd,IntPtr pa,IntPtr ta,bool inherit,uint flags,IntPtr environment,string directory,ref Startup startup,out ProcessInfo process);
    [DllImport("advapi32.dll",SetLastError=true,CharSet=CharSet.Unicode)] static extern bool CreateProcessWithTokenW(IntPtr token,uint logon,string app,StringBuilder cmd,uint flags,IntPtr environment,string directory,ref Startup startup,out ProcessInfo process);
    static bool IsLimited(IntPtr token,SecurityIdentifier user) {
        uint elevated,returned;
        if(!GetTokenInformation(token,20,out elevated,4,out returned)||returned!=4||elevated!=0) return false;
        using(var identity=new WindowsIdentity(token)) {
            return identity.User.Equals(user)&&!new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator);
        }
    }
    // This launcher is only compiled by the disposable CI fixture. It never
    // elevates, changes UAC policy, or relaxes the application's own token check.
    public static uint LaunchLimited(string exe,string directory) {
        IntPtr token=IntPtr.Zero,linked=IntPtr.Zero,limited=IntPtr.Zero;
        try {
            if(!OpenProcessToken(GetCurrentProcess(),0x000b,out token)) throw new Win32Exception();
            SecurityIdentifier user;
            using(var identity=new WindowsIdentity(token)) { user=identity.User; }
            if(IsLimited(token,user)) {
                using(var process=System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(exe) {
                    UseShellExecute=false,WorkingDirectory=directory
                })) return (uint)process.Id;
            }
            uint returned;
            if(GetLinkedToken(token,19,out linked,(uint)IntPtr.Size,out returned)&&linked!=IntPtr.Zero&&IsLimited(linked,user)) {
                limited=linked; linked=IntPtr.Zero;
            } else {
                // Use a restricted primary token derived from the same user;
                // the Administrators SID is deny-only and privileges removed.
                var admins=new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid,null);
                byte[] bytes=new byte[admins.BinaryLength]; admins.GetBinaryForm(bytes,0);
                var pin=GCHandle.Alloc(bytes,GCHandleType.Pinned);
                try {
                    var sid=new SidAttributes { Sid=pin.AddrOfPinnedObject() };
                    if(!CreateRestrictedToken(token,1,1,ref sid,0,IntPtr.Zero,0,IntPtr.Zero,out limited)) throw new Win32Exception();
                } finally { pin.Free(); }
            }
            if(limited==IntPtr.Zero||!IsLimited(limited,user)) throw new InvalidOperationException("No non-elevated same-user token; refusing to bypass updater guard");
            var startup=new Startup { Size=(uint)Marshal.SizeOf<Startup>(), Desktop=@"winsta0\default" };
            var command=new StringBuilder("\""+exe+"\"");
            ProcessInfo child;
            if(!CreateProcessAsUserW(limited,exe,command,IntPtr.Zero,IntPtr.Zero,false,0,IntPtr.Zero,directory,ref startup,out child)) {
                var firstError=Marshal.GetLastWin32Error();
                command=new StringBuilder("\""+exe+"\"");
                if(!CreateProcessWithTokenW(limited,0,exe,command,0,IntPtr.Zero,directory,ref startup,out child))
                    throw new Win32Exception(Marshal.GetLastWin32Error(),"Limited launch failed; CreateProcessAsUser error "+firstError);
            }
            CloseHandle(child.Thread); CloseHandle(child.Process);
            return child.Pid;
        } finally {
            if(limited!=IntPtr.Zero) CloseHandle(limited);
            if(linked!=IntPtr.Zero) CloseHandle(linked);
            if(token!=IntPtr.Zero) CloseHandle(token);
        }
    }
}
'@
if ([EveronUpdateFixtureNative]::FindWindowW('EveronMainWindow',$null) -ne [IntPtr]::Zero -or (Get-Process Everon -ErrorAction SilentlyContinue)) { throw 'Existing Everon process' }
$report=Get-Content (Join-Path $repo 'build/evidence/runtime-summary.json') -Raw | ConvertFrom-Json
$releaseHash=(Get-FileHash (Join-Path $repo 'build/Release/Everon.exe') -Algorithm SHA256).Hash.ToLowerInvariant()
if ($report.sha256 -cne $releaseHash) { throw 'Lifecycle evidence mismatch' }
$simulate=$false
if ($report.status -eq 'PASS_WITH_SHELL_LIMITATION') {
    if ($Architecture -ne 'arm64' -or $report.shellReference -cne 'Reference NIM_ADD failed: -2147467259; cbSize=976' -or
        $report.shellRegistration -cne 'SKIPPED_KNOWN_RUNNER_LIMITATION' -or $report.menuActivation -cne 'TEST_NATIVE_MENU_SELECTION' -or
        $report.testedExeSha256 -ceq $releaseHash) { throw 'Unexpected Shell exception evidence' }
    $simulate=$true
} elseif ($report.status -ne 'PASS') { throw 'Lifecycle prerequisite not satisfied' }
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$root=Join-Path $env:RUNNER_TEMP ("Everon-update-"+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $root | Out-Null
$security=[Security.AccessControl.DirectorySecurity]::new()
$security.SetOwner($identity.User)
$security.SetAccessRuleProtection($true,$false)
foreach ($sid in @($identity.User,[Security.Principal.SecurityIdentifier]::new('S-1-5-18'))) {
    $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
}
Set-Acl -LiteralPath $root -AclObject $security
$rsa=[Security.Cryptography.RSA]::Create(3072)
$source=Join-Path $root 'source'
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
function Write-Text([string]$path,[string]$content) { [IO.File]::WriteAllText($path,$content,[Text.UTF8Encoding]::new($false)) }
function Replace-Once([string]$text,[string]$anchor,[string]$replacement) {
    if ($text.Split($anchor,[StringSplitOptions]::None).Count -ne 2) { throw "Unexpected source fixture anchor: $anchor" }
    $text.Replace($anchor,$replacement)
}
function Build-Fixture([string]$name) {
    $exe=Join-Path $root "$name.exe"
    $target=if ($Architecture -eq 'arm64') {'aarch64-windows.win10'} else {'x86_64-windows.win10'}
    Push-Location $source
    try {
        & zig build-exe windows/zig/main.zig src/app.rc src/app.manifest -target $target -O ReleaseSafe -lkernel32 -luser32 -ladvapi32 -lshell32 -lgdi32 -lcomctl32 -lbcrypt -lwinhttp -fstrip --subsystem windows "-femit-bin=$exe" | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "Fixture compilation failed: $name" }
    } finally { Pop-Location }
    if ((Get-FileHash $exe -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $releaseHash) { throw 'Fixture must differ from release' }
    $exe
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
function Launch-Fixture([string]$exe,[string]$directory) {
    $pidStarted=[EveronUpdateFixtureNative]::LaunchLimited($exe,$directory)
    if ($pidStarted -eq 0) { throw 'Limited fixture launch did not return a process' }
    Write-Host "Launched non-elevated fixture PID $pidStarted"
    $pidStarted
}
function Test-Update([string]$name,[string]$old,[string]$next,[string]$tag,[bool]$rollback) {
    $directory=Join-Path $root $name
    New-Item -ItemType Directory -Path $directory | Out-Null
    $original=Join-Path $directory 'Renamed Everon.exe'
    $candidate=Join-Path $directory 'candidate-fixture.exe'
    Copy-Item -LiteralPath $old -Destination $original
    Copy-Item -LiteralPath $next -Destination $candidate
    $oldHash=(Get-FileHash $original -Algorithm SHA256).Hash.ToLowerInvariant()
    $nextHash=(Get-FileHash $candidate -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($oldHash -ceq $nextHash) { throw 'Expected distinct fixture versions' }
    $size=(Get-Item $candidate).Length
    $otherHash='0'*64
    $x64=if ($Architecture -eq 'x64') {"$($size):$nextHash"} else {"1:$otherHash"}
    $arm=if ($Architecture -eq 'arm64') {"$($size):$nextHash"} else {"1:$otherHash"}
    $manifest=@('everon-update-v1',"version=$tag",('commit='+('a'*40)),"windows-x64=$x64","windows-arm64=$arm","macos-universal=1:$otherHash",'') -join [char]10
    $bytes=[Text.Encoding]::ASCII.GetBytes($manifest)
    $signature=$rsa.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    if ($signature.Length -ne 384 -or !$rsa.VerifyData($bytes,$signature,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)) { throw 'Ephemeral signature failed' }
    [IO.File]::WriteAllBytes((Join-Path $directory 'everon-update-v1.txt'),$bytes)
    [IO.File]::WriteAllBytes((Join-Path $directory 'everon-update-v1.sig'),$signature)
    New-Item -ItemType File -Path (Join-Path $directory 'fixture-request') | Out-Null
    $timerEnd=Seed-State
    try {
        $launchedPid=Launch-Fixture $original $directory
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
            $window=[EveronUpdateFixtureNative]::FindWindowW('EveronMainWindow',$null)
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
    }
}
try {
    New-Item -ItemType Directory -Path (Join-Path $source 'windows') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $repo 'windows/zig') -Destination (Join-Path $source 'windows/zig') -Recurse
    Copy-Item -LiteralPath (Join-Path $repo 'src') -Destination (Join-Path $source 'src') -Recurse
    Copy-Item -LiteralPath (Join-Path $repo 'assets') -Destination (Join-Path $source 'assets') -Recurse
    # Only the disposable source copy uses its own settings/history namespace.
    $settingsPath=Join-Path $source 'windows/zig/settings.zig'
    $settings=Replace-Once ([IO.File]::ReadAllText($settingsPath)) 'pub const path = w("Software\\Everon");' ('pub const path = w("Software\\'+$fixtureKeyName+'");')
    Write-Text $settingsPath $settings
    $parameters=$rsa.ExportParameters($false)
    if ($parameters.Modulus.Length -ne 384 -or [Convert]::ToHexString($parameters.Exponent) -cne '010001') { throw 'Wrong ephemeral public key' }
    Write-Text (Join-Path $source 'windows/zig/update_public_key.hex') ([Convert]::ToHexString($parameters.Modulus).ToLowerInvariant()+[char]10)
    $mainPath=Join-Path $source 'windows/zig/main.zig'
    $localPath=Join-Path $source 'windows/zig/localization.zig'
    $versionPath=Join-Path $source 'src/Version.h'
    if ($simulate) {
        $trayPath=Join-Path $source 'windows/zig/tray.zig'
        $tray=Replace-Once ([IO.File]::ReadAllText($trayPath)) 'extern "shell32" fn Shell_NotifyIconW(u32, *Notify) callconv(.c) i32;' 'fn Shell_NotifyIconW(action: u32, data: *Notify) callconv(.c) i32 { return if (data.size == @sizeOf(Notify) and action <= 4) 1 else 0; }'
        Write-Text $trayPath $tray
        Write-Warning 'ARM64 fixture substitutes only the independently reproduced Shell registration failure.'
    }
    $main=[IO.File]::ReadAllText($mainPath)
    $local=[IO.File]::ReadAllText($localPath)
    $version=[IO.File]::ReadAllText($versionPath)
    $match=[regex]::Match($local,'(?m)^pub const version = "(\d+)\.(\d+)\.(\d+)";')
    if (!$match.Success -or [int]$match.Groups[3].Value -ge 65535) { throw 'Invalid fixture version' }
    $patch=[int]$match.Groups[3].Value
    $tag="$($match.Groups[1].Value).$($match.Groups[2].Value).$($patch+1)"
    Copy-Item -LiteralPath (Join-Path $repo 'windows/tests/update-fixture.zig') -Destination (Join-Path $source 'windows/zig/update-fixture.zig')
    $oldMain=Replace-Once $main 'const install = @import("update_stage.zig");' ('const install = @import("update_stage.zig");'+[char]10+'const fixture = @import("update-fixture.zig");')
    $oldMain=Replace-Once $oldMain '    var message: Msg = undefined;' ('    if (fixture.run(current,&app.settings) catch |err| { fixture.recordError(err); return 78; }) return 0;'+[char]10+'    var message: Msg = undefined;')
    Write-Text $mainPath $oldMain
    $old=Build-Fixture 'old'
    Write-Text $localPath (Replace-Once $local $match.Value ('pub const version = "'+$tag+'";'))
    Write-Text $versionPath (Replace-Once $version "#define VER_PATCH $patch" "#define VER_PATCH $($patch+1)")
    Write-Text $mainPath $main
    $next=Build-Fixture 'new'
    $failedMain=Replace-Once $main '    if (startup == .ready and !install.acknowledgeReady(startup.ready,current)) return 1;' ('    if (startup == .ready) return 79;'+[char]10+'    if (startup == .ready and !install.acknowledgeReady(startup.ready,current)) return 1;')
    Write-Text $mainPath $failedMain
    $failed=Build-Fixture 'failed'
    Test-Update 'successful-installation' $old $next $tag $false
    Test-Update 'startup-failure-rollback' $old $failed $tag $true
    if ((Get-FileHash (Join-Path $repo 'build/Release/Everon.exe') -Algorithm SHA256).Hash.ToLowerInvariant() -cne $releaseHash) { throw 'Release binary changed' }
    Write-Host 'Native Windows signed update acceptance passed'
} finally {
    $rsa.Dispose()
    Stop-OwnedProcesses $root
    Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $root -Recurse -Force
}
