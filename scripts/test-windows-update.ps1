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
if (Get-Process Everon -ErrorAction SilentlyContinue) { throw 'Existing Everon process' }
$report=Get-Content (Join-Path $repo 'build/evidence/runtime-summary.json') -Raw | ConvertFrom-Json
$releaseHash=(Get-FileHash (Join-Path $repo 'build/Release/Everon.exe') -Algorithm SHA256).Hash.ToLowerInvariant()
if ($report.sha256 -cne $releaseHash) { throw 'Lifecycle evidence mismatch' }
$simulate=$false
if ($report.status -eq 'PASS_WITH_SHELL_LIMITATION') {
    if ($Architecture -ne 'arm64' -or $report.shellReference -cne 'Reference NIM_ADD failed: -2147467259; cbSize=976' -or
        $report.shellRegistration -cne 'SKIPPED_KNOWN_RUNNER_LIMITATION' -or $report.menuActivation -cne 'TEST_NATIVE_MENU_SELECTION' -or
        $report.testedExeSha256 -cnotmatch '^[0-9a-f]{64}$' -or
        $report.testedExeSha256 -ceq $releaseHash) { throw 'Unexpected Shell exception evidence' }
    $simulate=$true
} elseif ($report.status -eq 'PASS') {
    if ($report.shellRegistration -cne 'NATIVE' -or $report.menuActivation -cne 'NATIVE_MSAA' -or
        $report.testedExeSha256 -cne $releaseHash) { throw 'Native lifecycle evidence mismatch' }
} else { throw 'Lifecycle prerequisite not satisfied' }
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
$testUser=$null
$workerProcess=$null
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
function Build-Fixture([string]$name,[string]$entry='windows/zig/main.zig') {
    $exe=Join-Path $root "$name.exe"
    $target=if ($Architecture -eq 'arm64') {'aarch64-windows.win10'} else {'x86_64-windows.win10'}
    Push-Location $source
    try {
        & zig build-exe $entry src/app.rc src/app.manifest -target $target -O ReleaseSafe -lkernel32 -luser32 -ladvapi32 -lshell32 -lgdi32 -lcomctl32 -lbcrypt -lwinhttp -fstrip --subsystem windows "-femit-bin=$exe" | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "Fixture compilation failed: $name" }
    } finally { Pop-Location }
    if ((Get-FileHash $exe -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $releaseHash) { throw 'Fixture must differ from release' }
    $exe
}
function Write-SignedMetadata([string]$name,[string]$candidate,[string]$tag) {
    $directory=Join-Path $root "$name-metadata"
    New-Item -ItemType Directory -Path $directory | Out-Null
    $nextHash=(Get-FileHash $candidate -Algorithm SHA256).Hash.ToLowerInvariant()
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
    $transactionPath=Join-Path $source 'windows/zig/update-transaction.zig'
    Copy-Item -LiteralPath (Join-Path $repo 'windows/tests/update-transaction.zig') -Destination $transactionPath
    $transactionSource=[IO.File]::ReadAllText($transactionPath)
    $transactionOld=Build-Fixture 'transaction-old' 'windows/zig/update-transaction.zig'
    Write-Text $localPath (Replace-Once $local $match.Value ('pub const version = "'+$tag+'";'))
    Write-Text $versionPath (Replace-Once $version "#define VER_PATCH $patch" "#define VER_PATCH $($patch+1)")
    Write-Text $mainPath $main
    $next=Build-Fixture 'new'
    $transactionNext=Build-Fixture 'transaction-new' 'windows/zig/update-transaction.zig'
    $failedMain=Replace-Once $main '    if (startup == .ready and !install.acknowledgeReady(startup.ready, current)) return 1;' ('    if (startup == .ready) return 79;'+[char]10+'    if (startup == .ready and !install.acknowledgeReady(startup.ready, current)) return 1;')
    Write-Text $mainPath $failedMain
    $failed=Build-Fixture 'failed'
    $failedTransaction=Replace-Once $transactionSource '    if (startup == .ready and !install.acknowledgeReady(startup.ready,current)) return 1;' ('    if (startup == .ready) return 79;'+[char]10+'    if (startup == .ready and !install.acknowledgeReady(startup.ready,current)) return 1;')
    Write-Text $transactionPath $failedTransaction
    $transactionFailed=Build-Fixture 'transaction-failed' 'windows/zig/update-transaction.zig'
    Write-SignedMetadata 'transaction-success' $transactionNext $tag
    Write-SignedMetadata 'transaction-rollback' $transactionFailed $tag
    Write-SignedMetadata 'unwritable-parent' $transactionNext $tag
    Write-SignedMetadata 'successful-installation' $next $tag
    Write-SignedMetadata 'startup-failure-rollback' $failed $tag
    if ($simulate) {
        $trayPath=Join-Path $source 'windows/zig/tray.zig'
        $tray=Replace-Once ([IO.File]::ReadAllText($trayPath)) 'extern "shell32" fn Shell_NotifyIconW(u32, *Notify) callconv(.c) i32;' 'fn Shell_NotifyIconW(action: u32, data: *Notify) callconv(.c) i32 { return if (data.size == @sizeOf(Notify) and action <= 4) 1 else 0; }'
        Write-Text $trayPath $tray
        Write-Warning 'ARM64 fixture substitutes only the independently reproduced Shell registration failure.'
        Write-Text $localPath $local
        Write-Text $versionPath $version
        Write-Text $mainPath $oldMain
        $shimOld=Build-Fixture 'shim-old'
        Write-Text $localPath (Replace-Once $local $match.Value ('pub const version = "'+$tag+'";'))
        Write-Text $versionPath (Replace-Once $version "#define VER_PATCH $patch" "#define VER_PATCH $($patch+1)")
        Write-Text $mainPath $main
        $shimNext=Build-Fixture 'shim-new'
        Write-Text $mainPath $failedMain
        $shimFailed=Build-Fixture 'shim-failed'
        Write-SignedMetadata 'shim-success' $shimNext $tag
        Write-SignedMetadata 'shim-rollback' $shimFailed $tag
    }
    $workerPath=Join-Path $root 'test-windows-update-runtime.ps1'
    Copy-Item -LiteralPath (Join-Path $repo 'scripts/test-windows-update-runtime.ps1') -Destination $workerPath
    $runtime=Join-Path $root 'runtime'
    New-Item -ItemType Directory -Path $runtime | Out-Null
    $principal=[Security.Principal.WindowsPrincipal]::new($identity)
    $pwsh=(Get-Process -Id $PID).Path
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        # Hosted runners with UAC disabled may lack a limited token for the
        # administrator. Use a disposable genuine local standard account.
        $name='evn'+[Guid]::NewGuid().ToString('N').Substring(0,16)
        $password=ConvertTo-SecureString ([Guid]::NewGuid().ToString('N')+'aA1!') -AsPlainText -Force
        $testUser=New-LocalUser -Name $name -Password $password -Description 'Disposable Everon update CI acceptance'
        $users=Get-LocalGroup -SID ([Security.Principal.SecurityIdentifier]::new('S-1-5-32-545'))
        if (!(@(Get-LocalGroupMember -Group $users | Where-Object SID -eq $testUser.SID).Count)) {
            Add-LocalGroupMember -Group $users -Member $testUser
        }
        $testSid=$testUser.SID
        # Give only the disposable account access to this fixture tree. The
        # worker creates each actual installation directory with a private ACL.
        $acl=Get-Acl -LiteralPath $root
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($testSid,'ReadAndExecute','ContainerInherit,ObjectInherit','None','Allow'))
        Set-Acl -LiteralPath $root -AclObject $acl
        $acl=Get-Acl -LiteralPath $runtime
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($testSid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
        Set-Acl -LiteralPath $runtime -AclObject $acl
        $credential=[Management.Automation.PSCredential]::new(($env:COMPUTERNAME+'\'+$name),$password)
        $args=@('-NoLogo','-NoProfile','-NonInteractive','-File',('"'+$workerPath+'"'),'-Root',('"'+$root+'"'),'-ExpectedSid',$testSid.Value,'-FixtureKeyName',$fixtureKeyName)
        if ($simulate) { $args+='-AllowDocumentedArm64ShellLimitation' }
        $args+='-AllowCrossUserHostedShell'
        $stdout=Join-Path $root 'worker.stdout.txt'
        $stderr=Join-Path $root 'worker.stderr.txt'
        $workerProcess=Start-Process -FilePath $pwsh -ArgumentList $args -Credential $credential -LoadUserProfile -WorkingDirectory $runtime -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
        if (!$workerProcess.WaitForExit(600000)) { throw 'Standard-user runtime acceptance timed out' }
        Get-Content -LiteralPath $stdout | Out-Host
        Get-Content -LiteralPath $stderr | Out-Host
        if ($workerProcess.ExitCode -ne 0) { throw "Standard-user runtime acceptance failed: $($workerProcess.ExitCode)" }
    } else {
        $extra=@()
        if ($simulate) { $extra+='-AllowDocumentedArm64ShellLimitation' }
        & $pwsh -NoLogo -NoProfile -NonInteractive -File $workerPath -Root $root -ExpectedSid $identity.User.Value -FixtureKeyName $fixtureKeyName @extra
        if ($LASTEXITCODE -ne 0) { throw 'Standard-user runtime acceptance failed' }
    }
    $accepted=Get-Content -LiteralPath (Join-Path $runtime 'update-acceptance.json') -Raw | ConvertFrom-Json
    $expectedSid=if ($testUser) {$testUser.SID.Value} else {$identity.User.Value}
    if ($accepted.userSid -cne $expectedSid -or $accepted.tokenElevation -ne 0 -or
        $accepted.architecture -cne $expectedArch -or $accepted.session -ne (Get-Process -Id $PID).SessionId -or
        $accepted.transactionSuccess -cne 'PASS' -or $accepted.transactionRollback -cne 'PASS' -or
        $accepted.transactionAutostart -cne 'PASS' -or $accepted.unwritableParent -cne 'PASS') {
        throw 'Independent native transaction evidence mismatch'
    }
    if ($accepted.status -ceq 'COMBINED_PENDING_PARENT_VERIFICATION') {
        if (!$testUser -or $accepted.shellReference -cne 'Reference NIM_ADD failed: 5; cbSize=976' -or
            $accepted.shellPid -le 0 -or $accepted.fullInstallation -cne 'SKIPPED_CROSS_USER_HOSTED_SHELL' -or
            $accepted.fullRollback -cne 'SKIPPED_CROSS_USER_HOSTED_SHELL') { throw 'Invalid combined acceptance claim' }
        $shell=Get-CimInstance Win32_Process -Filter ('ProcessId='+[string][uint32]$accepted.shellPid)
        if (!$shell -or $shell.Name -ine 'explorer.exe' -or $shell.SessionId -ne $accepted.session) {
            throw 'Cannot independently bind the reference Shell to Explorer in the worker session'
        }
        $owner=Invoke-CimMethod -InputObject $shell -MethodName GetOwnerSid
        if ($owner.ReturnValue -ne 0 -or [string]::IsNullOrWhiteSpace($owner.Sid) -or $owner.Sid -ceq $expectedSid) {
            throw 'Cross-user Shell owner not independently established'
        }
        $accepted | Add-Member -NotePropertyName shellOwnerSid -NotePropertyValue $owner.Sid
        $accepted.status='PASS_COMBINED_NATIVE_ACCEPTANCE'
        Write-Warning 'Full application update scenarios NOT RUN: independently reproduced cross-user hosted Shell access denied (5); both native transaction scenarios passed.'
    } elseif ($accepted.status -ceq 'PASS_FULL_APPLICATION') {
        if ($accepted.fullInstallation -cne 'PASS' -or $accepted.fullRollback -cne 'PASS' -or
            $accepted.shellReference -cnotmatch '^Reference NIM_ADD=True; NIM_SETVERSION=True \(last error -?\d+\); cbSize=976$') { throw 'Full native acceptance evidence mismatch' }
    } elseif ($accepted.status -ceq 'PASS_WITH_ARM64_SHELL_LIMITATION') {
        if (!$simulate -or $Architecture -cne 'arm64' -or $accepted.shellReference -cne 'Reference NIM_ADD failed: -2147467259; cbSize=976' -or
            $accepted.fullInstallation -cne 'PASS_WITH_ARM64_SHELL_LIMITATION' -or
            $accepted.fullRollback -cne 'PASS_WITH_ARM64_SHELL_LIMITATION') { throw 'Unexpected ARM64 update fixture exception' }
    } else { throw 'Missing successful update acceptance' }
    if ((Get-FileHash (Join-Path $repo 'build/Release/Everon.exe') -Algorithm SHA256).Hash.ToLowerInvariant() -cne $releaseHash) { throw 'Release binary changed' }
    $accepted | Add-Member -NotePropertyName releaseSha256 -NotePropertyValue $releaseHash
    $accepted | Add-Member -NotePropertyName lifecycleStatus -NotePropertyValue $report.status
    $accepted | Add-Member -NotePropertyName lifecycleTestedSha256 -NotePropertyValue $report.testedExeSha256
    $accepted | ConvertTo-Json -Depth 4 | Tee-Object -FilePath (Join-Path $repo 'build/evidence/update-acceptance.json') | Out-Host
    Write-Host "Windows signed update acceptance: $($accepted.status)"
} finally {
    $rsa.Dispose()
    try {
        if ($workerProcess -and !$workerProcess.HasExited) { $workerProcess.Kill(); $workerProcess.WaitForExit() }
        Stop-OwnedProcesses $root
    } finally {
        if ($testUser) { Remove-LocalUser -SID $testUser.SID }
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
