param([ValidateSet('x64','arm64')][string]$Architecture = 'x64')
$ErrorActionPreference = 'Stop'
if ((& zig version) -ne '0.17.1') { throw 'Zig 0.17.1 is required' }
./scripts/verify-version.ps1
./scripts/verify-win32-constants.ps1
New-Item -ItemType Directory -Force build/Release | Out-Null
$target = if ($Architecture -eq 'arm64') {'aarch64-windows.win10'} else {'x86_64-windows.win10'}
if ($Architecture -eq 'arm64' -and [Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'Arm64') { throw 'Native ARM64 tests require an ARM64 Windows runner' }
$flags = @('-target',$target,'-O','ReleaseSafe','-lkernel32','-luser32','-ladvapi32','-lshell32','-lgdi32','-lcomctl32','-lbcrypt','-lwinhttp')
zig test windows/zig/tests.zig @flags
if ($LASTEXITCODE -ne 0) { throw 'Native tests failed' }
zig build-exe windows/zig/main.zig src/app.rc src/app.manifest @flags -fstrip --subsystem windows "-femit-bin=build/Release/Everon.exe"
if ($LASTEXITCODE -ne 0) { throw 'Everon build failed' }
zig build-exe windows/zig/dialogs_probe.zig src/app.rc src/app.manifest @flags "-femit-bin=build/dialogs-probe.exe"
if ($LASTEXITCODE -ne 0) { throw 'Native dialog probe build failed' }
& ./build/dialogs-probe.exe
if ($LASTEXITCODE -ne 0) { throw 'Native dialog probe failed' }
$zigDir = Split-Path (Get-Command zig -CommandType Application).Source
$zigLicense = Join-Path $zigDir 'LICENSE'
if (-not (Test-Path -LiteralPath $zigLicense)) { throw 'Pinned Zig license missing' }
@((Get-Content LICENSE -Raw), 'Zig toolchain and bundled runtime notices:', (Get-Content -LiteralPath $zigLicense -Raw)) |
    Set-Content build/Release/LICENSES.txt -Encoding utf8
