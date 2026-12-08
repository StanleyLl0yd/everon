$ErrorActionPreference = 'Stop'
$header = Get-Content src/Version.h -Raw
$parts = foreach ($name in @('MAJOR','MINOR','PATCH')) {
    $match = [regex]::Match($header, "(?m)^#define VER_$name (\d+)\s*$")
    if (-not $match.Success) { throw "Missing version component: $name" }
    $match.Groups[1].Value
}
$version = $parts -join '.'
$zig = Get-Content windows/zig/localization.zig -Raw
$match = [regex]::Match($zig, '(?m)^pub const version = "([0-9.]+)";\s*$')
if (-not $match.Success -or $match.Groups[1].Value -cne $version) { throw 'Zig About version mismatch' }
foreach ($path in @('README.md','README.ru.md')) {
    if ((Get-Content $path -Raw) -notmatch [regex]::Escape($version)) { throw "$path version mismatch" }
}
foreach ($path in @('CHANGELOG.md','CHANGELOG.ru.md')) {
    if ((Get-Content $path -Raw) -notmatch "(?m)^## $([regex]::Escape($version))\b") { throw "$path version mismatch" }
}
Write-Host "Version consistency verified: $version"
