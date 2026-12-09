param([ValidateSet('x64','arm64')][string]$Architecture = 'x64')
$ErrorActionPreference = 'Stop'
$target = if ($Architecture -eq 'arm64') {'aarch64'} else {'x86_64'}
$expected = if ($Architecture -eq 'arm64') {
    '4789895bdb1e312a2ea73b2a7c0a0cc8d2ab62ba6976e834a7c54cf443377c15'
} else {
    'b03f477a1943673e02aca0f570e8030dffd536ce1f45cbc4d3326ec31159562e'
}
$archive = Join-Path $env:RUNNER_TEMP "zig-$target-windows-0.17.1.zip"
Invoke-WebRequest "https://ziglang.org/download/0.17.1/zig-$target-windows-0.17.1.zip" -OutFile $archive
$actual = (Get-FileHash $archive -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -ne $expected) { throw 'Zig download SHA-256 mismatch' }
Expand-Archive $archive -DestinationPath $env:RUNNER_TEMP
$zigDir = Join-Path $env:RUNNER_TEMP "zig-$target-windows-0.17.1"
if ((& "$zigDir/zig.exe" version) -ne '0.17.1') { throw 'Incorrect Zig version' }
$zigDir | Out-File -FilePath $env:GITHUB_PATH -Encoding utf8 -Append
