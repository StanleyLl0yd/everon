param(
    [string]$Executable = 'build/Release/Everon.exe',
    [string]$EvidenceDir = 'build/evidence'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
New-Item -ItemType Directory -Force $EvidenceDir | Out-Null
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if ($LASTEXITCODE -ne 0 -or -not $vs) { throw 'MSVC tools not found' }
$dumpbin = Get-ChildItem (Join-Path $vs 'VC/Tools/MSVC/*/bin/Hostx64/x64/dumpbin.exe') |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
$mt = Get-ChildItem (Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10/bin/*/x64/mt.exe') |
    Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
if (-not $dumpbin -or -not $mt) { throw 'PE inspection tools not found' }
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class EveronResourceProbe {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern IntPtr LoadLibraryExW(string path, IntPtr file, uint flags);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern IntPtr FindResourceW(IntPtr module, IntPtr name, IntPtr type);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern uint SizeofResource(IntPtr module, IntPtr resource);
    [DllImport("kernel32.dll")] public static extern bool FreeLibrary(IntPtr module);
    public static uint Size(IntPtr module, int type, int name) {
        var resource = FindResourceW(module, new IntPtr(name), new IntPtr(type));
        return resource == IntPtr.Zero ? 0 : SizeofResource(module, resource);
    }
}
'@
function Get-RelocationEvidence([byte[]]$bytes, [int]$pe) {
    $opt = $pe + 24
    $optionalSize = [BitConverter]::ToUInt16($bytes,$pe+20)
    $sectionCount = [BitConverter]::ToUInt16($bytes,$pe+6)
    $sectionTable = $opt + $optionalSize
    if ($optionalSize -lt 160 -or $sectionTable + 40L * $sectionCount -gt $bytes.LongLength -or
        [BitConverter]::ToUInt16($bytes,$opt) -ne 0x20b) {
        throw 'Invalid PE32+ optional header or section table'
    }
    $stripped = [bool]([BitConverter]::ToUInt16($bytes,$pe+22) -band 1)
    $rva = 0L
    $size = 0L
    $dir64 = 0
    $valid = $false
    if ([BitConverter]::ToUInt32($bytes,$opt+108) -ge 6) {
        $rva = [long][BitConverter]::ToUInt32($bytes,$opt+152)
        $size = [long][BitConverter]::ToUInt32($bytes,$opt+156)
    }
    if ($rva -ne 0 -and $size -ge 8) {
        $offset = -1L
        for ($i = 0; $i -lt $sectionCount; $i++) {
            $section = $sectionTable + 40 * $i
            $virtualAddress = [long][BitConverter]::ToUInt32($bytes,$section+12)
            $rawSize = [long][BitConverter]::ToUInt32($bytes,$section+16)
            $rawPointer = [long][BitConverter]::ToUInt32($bytes,$section+20)
            $delta = $rva - $virtualAddress
            if ($delta -ge 0 -and $delta + $size -le $rawSize -and
                $rawPointer + $delta + $size -le $bytes.LongLength) {
                $offset = $rawPointer + $delta
                break
            }
        }
        if ($offset -ge 0) {
            $end = $offset + $size
            $imageSize = [long][BitConverter]::ToUInt32($bytes,$opt+56)
            $valid = $true
            while ($offset -lt $end) {
                if ($end - $offset -lt 8) { $valid = $false; break }
                $page = [long][BitConverter]::ToUInt32($bytes,[int]$offset)
                $block = [long][BitConverter]::ToUInt32($bytes,[int]($offset+4))
                if ($block -lt 8 -or ($block % 4) -ne 0 -or $offset + $block -gt $end -or
                    ($page % 4096) -ne 0 -or $page -ge $imageSize) { $valid = $false; break }
                for ($entry = $offset + 8; $entry -lt $offset + $block; $entry += 2) {
                    $value = [BitConverter]::ToUInt16($bytes,[int]$entry)
                    $type = $value -shr 12
                    if ($type -eq 0) { continue }
                    if ($type -ne 10 -or $page + ($value -band 0xfff) + 8 -gt $imageSize) {
                        $valid = $false
                        break
                    }
                    $dir64++
                }
                if (-not $valid) { break }
                $offset += $block
            }
        }
    }
    [pscustomobject]@{
        stripped = $stripped
        directoryRva = $rva
        directoryBytes = $size
        dir64Count = $dir64
        valid = ($valid -and -not $stripped -and $dir64 -gt 0)
    }
}
$failures = @()
$expected = [regex]::Matches((Get-Content src/Version.h -Raw), '(?m)^#define VER_(?:MAJOR|MINOR|PATCH|BUILD) (\d+)\s*
$report = Join-Path $EvidenceDir "Everon-pe.txt"
& $dumpbin /headers /imports /loadconfig $file 2>&1 | Tee-Object -FilePath $report
if ($LASTEXITCODE -ne 0) { throw "dumpbin failed: Everon" }
$bytes = [IO.File]::ReadAllBytes($file)
$pe = [BitConverter]::ToInt32($bytes, 0x3c)
if ($pe -lt 64 -or $pe -gt ($bytes.Length - 96) -or [BitConverter]::ToUInt32($bytes,$pe) -ne 0x4550) {
    throw "Invalid PE: Everon"
}
$opt = $pe + 24
$machine = [BitConverter]::ToUInt16($bytes,$pe+4)
$magic = [BitConverter]::ToUInt16($bytes,$opt)
$subsystem = [BitConverter]::ToUInt16($bytes,$opt+68)
$flags = [BitConverter]::ToUInt16($bytes,$opt+70)
$relocations = Get-RelocationEvidence $bytes $pe
$dlls = @(Select-String -Path $report -Pattern '^\s+([A-Za-z0-9_.-]+\.dll)\s*$' |
    ForEach-Object { $_.Matches[0].Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique)
$crt = @($dlls | Where-Object { $_ -match '^(msvcrt|msvcp.*|vcruntime.*|ucrtbase.*|api-ms-win-crt-.*|libc.*)\.dll$' })
$allowed = @('advapi32.dll','comctl32.dll','gdi32.dll','kernel32.dll','ntdll.dll','shell32.dll','user32.dll')
$unexpected = @($dlls | Where-Object { $_ -notin $allowed })
$manifestPath = Join-Path $EvidenceDir "Everon.manifest.xml"
& $mt -nologo "-inputresource:$file;#1" "-out:$manifestPath"
if ($LASTEXITCODE -ne 0) { throw "Manifest extraction failed: Everon" }
[xml]$manifest = Get-Content -Raw $manifestPath
$execution = $manifest.SelectSingleNode("//*[local-name()='requestedExecutionLevel']")
$dpi = $manifest.SelectSingleNode("//*[local-name()='dpiAwareness']")
$controls = $manifest.SelectSingleNode("//*[local-name()='assemblyIdentity' and @name='Microsoft.Windows.Common-Controls']")
$version = (Get-Item $file).VersionInfo
$module = [EveronResourceProbe]::LoadLibraryExW($file,[IntPtr]::Zero,0x22)
if ($module -eq [IntPtr]::Zero) { throw "Could not map resources: Everon" }
try {
    $resources = [ordered]@{}
    foreach ($id in 102..105) { $resources["dialog$id"] = [EveronResourceProbe]::Size($module,5,$id) }
    $resources['icon101'] = [EveronResourceProbe]::Size($module,14,101)
    if (0 -in @($resources.Values)) { $failures += "Missing required icon/dialog resource: Everon" }
} finally { [void][EveronResourceProbe]::FreeLibrary($module) }
$row = [ordered]@{
    resourceSizes = $resources
    bytes = $bytes.Length
    sha256 = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
    machine = ('0x{0:X4}' -f $machine)
    pe32plus = ($magic -eq 0x20b)
    windowsGui = ($subsystem -eq 2)
    highEntropyVA = [bool]($flags -band 0x20)
    dynamicBase = [bool]($flags -band 0x40)
    relocations = $relocations
    nxCompat = [bool]($flags -band 0x100)
    guardCfHeader = [bool]($flags -band 0x4000)
    dllCharacteristics = ('0x{0:X4}' -f $flags)
    imports = $dlls
    crtImports = $crt
    unexpectedImports = $unexpected
    cetCompatible = [bool](Select-String -Path $report -Pattern '^\s+CET compatible\s*$' -Quiet)
    securityCookieNonzero = [bool](Select-String -Path $report -Pattern '^\s+(?!0+\s)[0-9A-Fa-f]+\s+Security Cookie\s*$' -Quiet)
    guardCfFunctionTableNonzero = [bool](Select-String -Path $report -Pattern '^\s+(?!0+\s)[0-9A-Fa-f]+\s+Guard CF function table\s*$' -Quiet)
    version = $version.FileVersion
    productVersion = $version.ProductVersion
    asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
    perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
    commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
}
if (-not $relocations.valid) { $failures += "Everon: missing or invalid x64 base relocations" }
    if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
        -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
        $failures += "Everon: required PE architecture/subsystem/mitigation flags missing"
    }
    if ($dlls.Count -eq 0 -or $crt.Count -ne 0 -or $unexpected.Count -ne 0) { $failures += "Everon: imports missing or unexpected dependency present" }
    if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
        -not $version.FileVersion -or $version.FileVersion -ne $expectedVersion -or
        $version.ProductVersion -ne $expectedVersion) {
        $failures += "Everon: manifest or version verification failed"
    }
$row | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'PE verification records available mitigations; release security is assessed for native Zig.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
) | ForEach-Object { $_.Groups[1].Value }
if (@($expected).Count -ne 4) { throw 'Version resource metadata missing' }
$expectedVersion = $expected -join '.'
$file = (Resolve-Path $Executable).Path
    $report = Join-Path $EvidenceDir "Everon-pe.txt"
    & $dumpbin /headers /imports /loadconfig $file 2>&1 | Tee-Object -FilePath $report
    if ($LASTEXITCODE -ne 0) { throw "dumpbin failed: Everon" }
    $bytes = [IO.File]::ReadAllBytes($file)
    $pe = [BitConverter]::ToInt32($bytes, 0x3c)
    if ($pe -lt 64 -or $pe -gt ($bytes.Length - 96) -or [BitConverter]::ToUInt32($bytes,$pe) -ne 0x4550) {
        throw "Invalid PE: Everon"
    }
    $opt = $pe + 24
    $machine = [BitConverter]::ToUInt16($bytes,$pe+4)
    $magic = [BitConverter]::ToUInt16($bytes,$opt)
    $subsystem = [BitConverter]::ToUInt16($bytes,$opt+68)
    $flags = [BitConverter]::ToUInt16($bytes,$opt+70)
    $relocations = Get-RelocationEvidence $bytes $pe
    $dlls = @(Select-String -Path $report -Pattern '^\s+([A-Za-z0-9_.-]+\.dll)\s*$' |
        ForEach-Object { $_.Matches[0].Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique)
    $crt = @($dlls | Where-Object { $_ -match '^(msvcrt|msvcp.*|vcruntime.*|ucrtbase.*|api-ms-win-crt-.*|libc.*)\.dll$' })
    $allowed = @('advapi32.dll','comctl32.dll','gdi32.dll','kernel32.dll','ntdll.dll','shell32.dll','user32.dll')
    $unexpected = @($dlls | Where-Object { $_ -notin $allowed })
    $manifestPath = Join-Path $EvidenceDir "Everon.manifest.xml"
    & $mt -nologo "-inputresource:$file;#1" "-out:$manifestPath"
    if ($LASTEXITCODE -ne 0) { throw "Manifest extraction failed: Everon" }
    [xml]$manifest = Get-Content -Raw $manifestPath
    $execution = $manifest.SelectSingleNode("//*[local-name()='requestedExecutionLevel']")
    $dpi = $manifest.SelectSingleNode("//*[local-name()='dpiAwareness']")
    $controls = $manifest.SelectSingleNode("//*[local-name()='assemblyIdentity' and @name='Microsoft.Windows.Common-Controls']")
    $version = (Get-Item $file).VersionInfo
    $module = [EveronResourceProbe]::LoadLibraryExW($file,[IntPtr]::Zero,0x22)
    if ($module -eq [IntPtr]::Zero) { throw "Could not map resources: Everon" }
    try {
        $resources = [ordered]@{}
        foreach ($id in 102..105) { $resources["dialog$id"] = [EveronResourceProbe]::Size($module,5,$id) }
        $resources['icon101'] = [EveronResourceProbe]::Size($module,14,101)
        if (0 -in @($resources.Values)) { $failures += "Missing required icon/dialog resource: Everon" }
    } finally { [void][EveronResourceProbe]::FreeLibrary($module) }
    $row = [ordered]@{
        mode = Everon
        resourceSizes = $resources
        bytes = $bytes.Length
        sha256 = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
        machine = ('0x{0:X4}' -f $machine)
        pe32plus = ($magic -eq 0x20b)
        windowsGui = ($subsystem -eq 2)
        highEntropyVA = [bool]($flags -band 0x20)
        dynamicBase = [bool]($flags -band 0x40)
        relocations = $relocations
        nxCompat = [bool]($flags -band 0x100)
        guardCfHeader = [bool]($flags -band 0x4000)
        dllCharacteristics = ('0x{0:X4}' -f $flags)
        imports = $dlls
        crtImports = $crt
        unexpectedImports = $unexpected
        cetCompatible = [bool](Select-String -Path $report -Pattern '^\s+CET compatible\s*$' -Quiet)
        securityCookieNonzero = [bool](Select-String -Path $report -Pattern '^\s+(?!0+\s)[0-9A-Fa-f]+\s+Security Cookie\s*$' -Quiet)
        guardCfFunctionTableNonzero = [bool](Select-String -Path $report -Pattern '^\s+(?!0+\s)[0-9A-Fa-f]+\s+Guard CF function table\s*$' -Quiet)
        version = $version.FileVersion
        productVersion = $version.ProductVersion
        asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
        perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
        commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
    }
    $rows += [pscustomobject]$row
    if (-not $relocations.valid) { $failures += "Everon: missing or invalid x64 base relocations" }
    if (Everon -ne 'C++') {
        if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
            -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
            $failures += "Everon: required PE architecture/subsystem/mitigation flags missing"
        }
        if ($dlls.Count -eq 0 -or $crt.Count -ne 0 -or $unexpected.Count -ne 0) { $failures += "Everon: imports missing or unexpected dependency present" }
        if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
            -not $version.FileVersion -or $version.FileVersion -ne $baselineVersion.FileVersion -or
            $version.ProductVersion -ne $baselineVersion.ProductVersion) {
            $failures += "Everon: manifest or version parity failed"
        }
    }
}
$rows | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'CFG instrumentation, CET and stack canary equivalence require independent code/load-config verification; this is not a release gate.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
