$ErrorActionPreference = 'Stop'
$archive = Join-Path $env:RUNNER_TEMP 'zig-0.17.1.zip'
Invoke-WebRequest 'https://ziglang.org/download/0.17.1/zig-x86_64-windows-0.17.1.zip' -OutFile $archive
$actual = (Get-FileHash $archive -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -ne 'b03f477a1943673e02aca0f570e8030dffd536ce1f45cbc4d3326ec31159562e') { throw 'Zig download SHA-256 mismatch' }
Expand-Archive $archive -DestinationPath $env:RUNNER_TEMP
$zigDir = Join-Path $env:RUNNER_TEMP 'zig-x86_64-windows-0.17.1'
if ((& "$zigDir/zig.exe" version) -ne '0.17.1') { throw 'Incorrect Zig version' }
$zigDir | Out-File -FilePath $env:GITHUB_PATH -Encoding utf8 -Append
