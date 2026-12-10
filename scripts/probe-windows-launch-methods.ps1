$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows') {
    throw 'Disposable GitHub-hosted Windows runner required'
}
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if (![Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Expected administrative hosted runner' }
$arch=[Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
$pwsh=(Get-Process -Id $PID).Path
$session=(Get-Process -Id $PID).SessionId
$root=Join-Path ($env:SystemDrive+'\') ('Everon-launch-'+[Guid]::NewGuid().ToString('N'))
if ($root.Contains(' ')) { throw 'Unexpected probe root' }
New-Item -ItemType Directory -Path $root | Out-Null
$security=[Security.AccessControl.DirectorySecurity]::new()
$security.SetOwner($identity.User)
$security.SetAccessRuleProtection($true,$false)
foreach ($sid in @($identity.User,[Security.Principal.SecurityIdentifier]::new('S-1-5-18'))) {
    $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
}
Set-Acl -LiteralPath $root -AclObject $security
Write-Host "Runner OS=$arch; process=$([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture); session=$session"
$results=[Collections.Generic.List[object]]::new()
function Invoke-Launcher([string]$method) {
    $user=$null; $launcher=$null
    $dir=Join-Path $root $method
    $name='evn'+[Guid]::NewGuid().ToString('N').Substring(0,16)
    $password=[Guid]::NewGuid().ToString('N')+'aA1!'
    Write-Host "::add-mask::$password"
    $service='EveronProbe'+[Guid]::NewGuid().ToString('N').Substring(0,12)
    $result=[ordered]@{method=$method; osArchitecture=$arch; runnerSession=$session; status='NOT_LAUNCHED'}
    try {
        $user=New-LocalUser -Name $name -Password (ConvertTo-SecureString $password -AsPlainText -Force) -Description 'Disposable Everon launcher diagnostic'
        $users=Get-LocalGroup -SID ([Security.Principal.SecurityIdentifier]::new('S-1-5-32-545'))
        if (!(@(Get-LocalGroupMember -Group $users | Where-Object SID -eq $user.SID).Count)) { Add-LocalGroupMember -Group $users -Member $user }
        New-Item -ItemType Directory -Path $dir | Out-Null
        $acl=Get-Acl -LiteralPath $root
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($user.SID,'ReadAndExecute','None','None','Allow'))
        Set-Acl -LiteralPath $root -AclObject $acl
        $acl=Get-Acl -LiteralPath $dir
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($user.SID,'ReadAndExecute','ContainerInherit,ObjectInherit','None','Allow'))
        Set-Acl -LiteralPath $dir -AclObject $acl
        $out=Join-Path $dir 'output'
        New-Item -ItemType Directory -Path $out | Out-Null
        $acl=Get-Acl -LiteralPath $out
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($user.SID,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
        Set-Acl -LiteralPath $out -AclObject $acl
        $child=Join-Path $dir 'shell-probe.ps1'
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'probe-launch-shell-child.ps1') -Destination $child
        $resultFile=Join-Path $out 'result.json'
        $batch=Join-Path $dir 'probe.cmd'
        @('@echo off',('"' + $pwsh + '" -NoLogo -NoProfile -NonInteractive -File '+$child+' -ExpectedSid '+$user.SID.Value+' -Result '+$resultFile),'exit /b %errorlevel%') | Set-Content -LiteralPath $batch -Encoding ascii
        $account=$env:COMPUTERNAME+'\'+$name
        $cmd=Join-Path $env:WINDIR 'System32\cmd.exe'
        $pi=[Diagnostics.ProcessStartInfo]::new()
        $pi.UseShellExecute=$false
        $pi.WorkingDirectory=$dir
        $pi.RedirectStandardOutput=$true
        $pi.RedirectStandardError=$true
        if ($method -eq 'runas') {
            $pi.FileName=$pwsh
            foreach ($arg in @('-NoLogo','-NoProfile','-NonInteractive','-File',(Join-Path $PSScriptRoot 'probe-runas-console.ps1'),'-User',$account,'-Command',($cmd+' /d /c '+$batch))) { $pi.ArgumentList.Add($arg) }
            $pi.Environment['EVERON_PROBE_PASSWORD']=$password
        } else {
            $zip=Join-Path $root 'PSTools.zip'
            $package=Join-Path $root 'PSTools'
            Invoke-WebRequest -Uri 'https://download.sysinternals.com/files/PSTools.zip' -OutFile $zip -TimeoutSec 60
            Expand-Archive -LiteralPath $zip -DestinationPath $package
            $names=if ($arch -eq 'Arm64') {@('PsExec64a.exe','PsExec64.exe')} else {@('PsExec64.exe')}
            $exe=$null
            foreach ($file in $names) {
                $candidate=Get-ChildItem -LiteralPath $package -Recurse -File -Filter $file | Select-Object -First 1
                if ($candidate) { $exe=$candidate.FullName; break }
            }
            if (!$exe) { throw 'Compatible PsExec not found in official package' }
            $sig=Get-AuthenticodeSignature -LiteralPath $exe
            if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch '(^|,\s*)O=Microsoft Corporation(,|$)') { throw 'PsExec Authenticode verification failed' }
            $result['psExecBinary']=[IO.Path]::GetFileName($exe)
            $result['psExecSha256']=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
            $result['psExecVersion']=(Get-Item -LiteralPath $exe).VersionInfo.FileVersion
            $pi.FileName=$exe
            foreach ($arg in @('-accepteula','-nobanner','-r',$service,'-i',[string]$session,'-u',$account,'-p',$password,'-w',$dir,$cmd,'/d','/c',$batch)) { $pi.ArgumentList.Add($arg) }
        }
        $launcher=[Diagnostics.Process]::Start($pi)
        $pi.Environment.Remove('EVERON_PROBE_PASSWORD') | Out-Null
        $pi.ArgumentList.Clear()
        $stdout=$launcher.StandardOutput.ReadToEndAsync()
        $stderr=$launcher.StandardError.ReadToEndAsync()
        if (!$launcher.WaitForExit(90000)) { throw 'Launcher timed out' }
        $result['launcherExit']=$launcher.ExitCode
        if ($stdout.Wait(5000)) { $result['stdout']=$stdout.Result.Replace($password,'[redacted]').Trim() }
        if ($stderr.Wait(5000)) { $result['stderr']=$stderr.Result.Replace($password,'[redacted]').Trim() }
        $deadline=[DateTime]::UtcNow.AddSeconds(35)
        while (!(Test-Path -LiteralPath $resultFile) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 250 }
        if (!(Test-Path -LiteralPath $resultFile)) { throw 'No standard-user probe result' }
        $probe=Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json
        $result['probe']=$probe
        if ($probe.shellPid -gt 0) {
            try {
                $shellProcess=Get-CimInstance Win32_Process -Filter ('ProcessId='+[string]$probe.shellPid)
                $shellOwner=Invoke-CimMethod -InputObject $shellProcess -MethodName GetOwnerSid
                if ($shellOwner.ReturnValue -eq 0) { $result['shellOwnerSid']=$shellOwner.Sid; $result['shellSameUser']=($shellOwner.Sid -ceq $user.SID.Value) }
            } catch { $result['shellOwnerDiagnostic']='Unable to query shell owner' }
        }
        if (!$probe.tokenVerified -or $probe.session -ne $session -or $probe.desktop -cne 'Default' -or $probe.processArchitecture -cne $arch) {
            $result['status']='UNEXPECTED_CONTEXT'
        } elseif ($probe.shellResult -match '^Reference NIM_ADD=True; NIM_SETVERSION=True \(last error -?\d+\); cbSize=976$') {
            $result['status']='NATIVE_SHELL_PASS'
        } else { $result['status']='NATIVE_SHELL_FAILED' }
    } catch { $result['error']=$_.Exception.Message.Replace($password,'[redacted]') }
    finally {
        if ($launcher -and !$launcher.HasExited) { $launcher.Kill(); [void]$launcher.WaitForExit(5000) }
        if ($method -eq 'psexec' -and (Get-Service -Name $service -ErrorAction SilentlyContinue)) {
            Stop-Service -Name $service -ErrorAction SilentlyContinue
            & sc.exe delete $service | Out-Null
        }
        if ($user) {
            try {
                $processes=Get-CimInstance Win32_Process -Filter "Name='cmd.exe' OR Name='pwsh.exe'"
                foreach ($process in $processes) {
                    if ($process.CommandLine -and $process.CommandLine.Contains($dir)) {
                        $owner=Invoke-CimMethod -InputObject $process -MethodName GetOwnerSid
                        if ($owner.ReturnValue -eq 0 -and $owner.Sid -ceq $user.SID.Value) { Stop-Process -Id $process.ProcessId -ErrorAction SilentlyContinue }
                    }
                }
            } finally { Remove-LocalUser -SID $user.SID }
        }
        $password=$null
    }
    $result | ConvertTo-Json -Depth 6 | Write-Host
    $results.Add($result)
}
try {
    Invoke-Launcher 'runas'
    Invoke-Launcher 'psexec'
    if ($results.Count -ne 2) { throw 'Incomplete launcher diagnostic' }
    $results | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $env:RUNNER_TEMP 'everon-launch-results.json') -Encoding utf8
    if (@($results | Where-Object status -eq 'NATIVE_SHELL_PASS').Count -eq 0) { throw 'Neither launcher demonstrated native Shell registration; inspect individual results' }
} finally {
    Remove-Item -LiteralPath $root -Recurse -Force
}
