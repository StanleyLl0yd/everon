param(
    [string]$CandidateDir = 'zig-out',
    [string]$Baseline = 'build-baseline/Release/Everon.exe',
    [string]$EvidenceDir = 'zig-evidence'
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
$files = @([pscustomobject]@{ Mode = 'C++'; Path = $Baseline })
foreach ($mode in @('ReleaseSafe','ReleaseSmall','ReleaseFast')) {
    $files += [pscustomobject]@{ Mode = $mode; Path = "$CandidateDir/Everon-$mode.exe" }
}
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
$rows = @()
$failures = @()
$baselineVersion = (Get-Item $Baseline).VersionInfo
foreach ($entry in $files) {
    $file = (Resolve-Path $entry.Path).Path
    $mode = $entry.Mode
    $report = Join-Path $EvidenceDir "$mode-pe.txt"
    & $dumpbin /headers /imports /loadconfig $file 2>&1 | Tee-Object -FilePath $report
    if ($LASTEXITCODE -ne 0) { throw "dumpbin failed: $mode" }
    $bytes = [IO.File]::ReadAllBytes($file)
    $pe = [BitConverter]::ToInt32($bytes, 0x3c)
    if ($pe -lt 64 -or $pe -gt ($bytes.Length - 96) -or [BitConverter]::ToUInt32($bytes,$pe) -ne 0x4550) {
        throw "Invalid PE: $mode"
    }
    $opt = $pe + 24
    $machine = [BitConverter]::ToUInt16($bytes,$pe+4)
    $magic = [BitConverter]::ToUInt16($bytes,$opt)
    $subsystem = [BitConverter]::ToUInt16($bytes,$opt+68)
    $flags = [BitConverter]::ToUInt16($bytes,$opt+70)
    $dlls = @(Select-String -Path $report -Pattern '^\s+([A-Za-z0-9_.-]+\.dll)\s*$' |
        ForEach-Object { $_.Matches[0].Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique)
    $crt = @($dlls | Where-Object { $_ -match '^(msvcrt|msvcp.*|vcruntime.*|ucrtbase.*|api-ms-win-crt-.*|libc.*)\.dll
    $manifestPath = Join-Path $EvidenceDir "$mode.manifest.xml"
    & $mt -nologo "-inputresource:$file;#1" "-out:$manifestPath"
    if ($LASTEXITCODE -ne 0) { throw "Manifest extraction failed: $mode" }
    [xml]$manifest = Get-Content -Raw $manifestPath
    $execution = $manifest.SelectSingleNode("//*[local-name()='requestedExecutionLevel']")
    $dpi = $manifest.SelectSingleNode("//*[local-name()='dpiAwareness']")
    $controls = $manifest.SelectSingleNode("//*[local-name()='assemblyIdentity' and @name='Microsoft.Windows.Common-Controls']")
    $version = (Get-Item $file).VersionInfo
    $module = [EveronResourceProbe]::LoadLibraryExW($file,[IntPtr]::Zero,0x22)
    if ($module -eq [IntPtr]::Zero) { throw "Could not map resources: $mode" }
    try {
        $resources = [ordered]@{}
        foreach ($id in 102..105) { $resources["dialog$id"] = [EveronResourceProbe]::Size($module,5,$id) }
        $resources['icon101'] = [EveronResourceProbe]::Size($module,14,101)
        if (0 -in @($resources.Values)) { $failures += "Missing required icon/dialog resource: $mode" }
    } finally { [void][EveronResourceProbe]::FreeLibrary($module) }
    $row = [ordered]@{
        mode = $mode
        resourceSizes = $resources
        bytes = $bytes.Length
        sha256 = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
        machine = ('0x{0:X4}' -f $machine)
        pe32plus = ($magic -eq 0x20b)
        windowsGui = ($subsystem -eq 2)
        highEntropyVA = [bool]($flags -band 0x20)
        dynamicBase = [bool]($flags -band 0x40)
        nxCompat = [bool]($flags -band 0x100)
        guardCfHeader = [bool]($flags -band 0x4000)
        dllCharacteristics = ('0x{0:X4}' -f $flags)
        imports = $dlls
        crtImports = $crt
        unexpectedImports = $unexpected
        cetCompatible = [bool](Select-String -Path $report -Pattern '^\s+CET compatible\s*
        version = $version.FileVersion
        productVersion = $version.ProductVersion
        asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
        perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
        commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
    }
    $rows += [pscustomobject]$row
    if ($mode -ne 'C++') {
        if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
            -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
            $failures += "${mode}: required PE architecture/subsystem/mitigation flags missing"
        }
        if ($dlls.Count -eq 0 -or $crt.Count -ne 0 -or $unexpected.Count -ne 0) { $failures += "${mode}: imports missing or unexpected dependency present" }
        if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
            -not $version.FileVersion -or $version.FileVersion -ne $baselineVersion.FileVersion -or
            $version.ProductVersion -ne $baselineVersion.ProductVersion) {
            $failures += "${mode}: manifest or version parity failed"
        }
    }
}
$rows | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'CFG instrumentation, CET and stack canary equivalence require independent code/load-config verification; this is not a release gate.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
 })
    $allowed = @('advapi32.dll','comctl32.dll','gdi32.dll','kernel32.dll','ntdll.dll','shell32.dll','user32.dll')
    $unexpected = @($dlls | Where-Object { $_ -notin $allowed })
    $manifestPath = Join-Path $EvidenceDir "$mode.manifest.xml"
    & $mt -nologo "-inputresource:$file;#1" "-out:$manifestPath"
    if ($LASTEXITCODE -ne 0) { throw "Manifest extraction failed: $mode" }
    [xml]$manifest = Get-Content -Raw $manifestPath
    $execution = $manifest.SelectSingleNode("//*[local-name()='requestedExecutionLevel']")
    $dpi = $manifest.SelectSingleNode("//*[local-name()='dpiAwareness']")
    $controls = $manifest.SelectSingleNode("//*[local-name()='assemblyIdentity' and @name='Microsoft.Windows.Common-Controls']")
    $version = (Get-Item $file).VersionInfo
    $row = [ordered]@{
        mode = $mode
        bytes = $bytes.Length
        sha256 = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
        machine = ('0x{0:X4}' -f $machine)
        pe32plus = ($magic -eq 0x20b)
        windowsGui = ($subsystem -eq 2)
        highEntropyVA = [bool]($flags -band 0x20)
        dynamicBase = [bool]($flags -band 0x40)
        nxCompat = [bool]($flags -band 0x100)
        guardCfHeader = [bool]($flags -band 0x4000)
        dllCharacteristics = ('0x{0:X4}' -f $flags)
        imports = $dlls
        crtImports = $crt
        version = $version.FileVersion
        productVersion = $version.ProductVersion
        asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
        perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
        commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
    }
    $rows += [pscustomobject]$row
    if ($mode -ne 'C++') {
        if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
            -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
            $failures += "${mode}: required PE architecture/subsystem/mitigation flags missing"
        }
        if ($dlls.Count -eq 0 -or $crt.Count -ne 0) { $failures += "${mode}: imports missing or CRT dependency present" }
        if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
            -not $version.FileVersion -or $version.FileVersion -ne $baselineVersion.FileVersion -or
            $version.ProductVersion -ne $baselineVersion.ProductVersion) {
            $failures += "${mode}: manifest or version parity failed"
        }
    }
}
$rows | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'CFG instrumentation, CET and stack canary equivalence require independent code/load-config verification; this is not a release gate.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
 -Quiet)
        securityCookieNonzero = [bool](Select-String -Path $report -Pattern '^\s+(?!0+\s)[0-9A-Fa-f]+\s+Security Cookie\s*
        version = $version.FileVersion
        productVersion = $version.ProductVersion
        asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
        perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
        commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
    }
    $rows += [pscustomobject]$row
    if ($mode -ne 'C++') {
        if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
            -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
            $failures += "${mode}: required PE architecture/subsystem/mitigation flags missing"
        }
        if ($dlls.Count -eq 0 -or $crt.Count -ne 0) { $failures += "${mode}: imports missing or CRT dependency present" }
        if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
            -not $version.FileVersion -or $version.FileVersion -ne $baselineVersion.FileVersion -or
            $version.ProductVersion -ne $baselineVersion.ProductVersion) {
            $failures += "${mode}: manifest or version parity failed"
        }
    }
}
$rows | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'CFG instrumentation, CET and stack canary equivalence require independent code/load-config verification; this is not a release gate.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
 })
    $allowed = @('advapi32.dll','comctl32.dll','gdi32.dll','kernel32.dll','ntdll.dll','shell32.dll','user32.dll')
    $unexpected = @($dlls | Where-Object { $_ -notin $allowed })
    $manifestPath = Join-Path $EvidenceDir "$mode.manifest.xml"
    & $mt -nologo "-inputresource:$file;#1" "-out:$manifestPath"
    if ($LASTEXITCODE -ne 0) { throw "Manifest extraction failed: $mode" }
    [xml]$manifest = Get-Content -Raw $manifestPath
    $execution = $manifest.SelectSingleNode("//*[local-name()='requestedExecutionLevel']")
    $dpi = $manifest.SelectSingleNode("//*[local-name()='dpiAwareness']")
    $controls = $manifest.SelectSingleNode("//*[local-name()='assemblyIdentity' and @name='Microsoft.Windows.Common-Controls']")
    $version = (Get-Item $file).VersionInfo
    $row = [ordered]@{
        mode = $mode
        bytes = $bytes.Length
        sha256 = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
        machine = ('0x{0:X4}' -f $machine)
        pe32plus = ($magic -eq 0x20b)
        windowsGui = ($subsystem -eq 2)
        highEntropyVA = [bool]($flags -band 0x20)
        dynamicBase = [bool]($flags -band 0x40)
        nxCompat = [bool]($flags -band 0x100)
        guardCfHeader = [bool]($flags -band 0x4000)
        dllCharacteristics = ('0x{0:X4}' -f $flags)
        imports = $dlls
        crtImports = $crt
        version = $version.FileVersion
        productVersion = $version.ProductVersion
        asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
        perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
        commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
    }
    $rows += [pscustomobject]$row
    if ($mode -ne 'C++') {
        if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
            -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
            $failures += "${mode}: required PE architecture/subsystem/mitigation flags missing"
        }
        if ($dlls.Count -eq 0 -or $crt.Count -ne 0) { $failures += "${mode}: imports missing or CRT dependency present" }
        if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
            -not $version.FileVersion -or $version.FileVersion -ne $baselineVersion.FileVersion -or
            $version.ProductVersion -ne $baselineVersion.ProductVersion) {
            $failures += "${mode}: manifest or version parity failed"
        }
    }
}
$rows | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'CFG instrumentation, CET and stack canary equivalence require independent code/load-config verification; this is not a release gate.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
 -Quiet)
        guardCfFunctionTableNonzero = [bool](Select-String -Path $report -Pattern '^\s+(?!0+\s)[0-9A-Fa-f]+\s+Guard CF function table\s*
        version = $version.FileVersion
        productVersion = $version.ProductVersion
        asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
        perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
        commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
    }
    $rows += [pscustomobject]$row
    if ($mode -ne 'C++') {
        if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
            -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
            $failures += "${mode}: required PE architecture/subsystem/mitigation flags missing"
        }
        if ($dlls.Count -eq 0 -or $crt.Count -ne 0) { $failures += "${mode}: imports missing or CRT dependency present" }
        if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
            -not $version.FileVersion -or $version.FileVersion -ne $baselineVersion.FileVersion -or
            $version.ProductVersion -ne $baselineVersion.ProductVersion) {
            $failures += "${mode}: manifest or version parity failed"
        }
    }
}
$rows | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'CFG instrumentation, CET and stack canary equivalence require independent code/load-config verification; this is not a release gate.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
 })
    $allowed = @('advapi32.dll','comctl32.dll','gdi32.dll','kernel32.dll','ntdll.dll','shell32.dll','user32.dll')
    $unexpected = @($dlls | Where-Object { $_ -notin $allowed })
    $manifestPath = Join-Path $EvidenceDir "$mode.manifest.xml"
    & $mt -nologo "-inputresource:$file;#1" "-out:$manifestPath"
    if ($LASTEXITCODE -ne 0) { throw "Manifest extraction failed: $mode" }
    [xml]$manifest = Get-Content -Raw $manifestPath
    $execution = $manifest.SelectSingleNode("//*[local-name()='requestedExecutionLevel']")
    $dpi = $manifest.SelectSingleNode("//*[local-name()='dpiAwareness']")
    $controls = $manifest.SelectSingleNode("//*[local-name()='assemblyIdentity' and @name='Microsoft.Windows.Common-Controls']")
    $version = (Get-Item $file).VersionInfo
    $row = [ordered]@{
        mode = $mode
        bytes = $bytes.Length
        sha256 = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
        machine = ('0x{0:X4}' -f $machine)
        pe32plus = ($magic -eq 0x20b)
        windowsGui = ($subsystem -eq 2)
        highEntropyVA = [bool]($flags -band 0x20)
        dynamicBase = [bool]($flags -band 0x40)
        nxCompat = [bool]($flags -band 0x100)
        guardCfHeader = [bool]($flags -band 0x4000)
        dllCharacteristics = ('0x{0:X4}' -f $flags)
        imports = $dlls
        crtImports = $crt
        version = $version.FileVersion
        productVersion = $version.ProductVersion
        asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
        perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
        commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
    }
    $rows += [pscustomobject]$row
    if ($mode -ne 'C++') {
        if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
            -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
            $failures += "${mode}: required PE architecture/subsystem/mitigation flags missing"
        }
        if ($dlls.Count -eq 0 -or $crt.Count -ne 0) { $failures += "${mode}: imports missing or CRT dependency present" }
        if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
            -not $version.FileVersion -or $version.FileVersion -ne $baselineVersion.FileVersion -or
            $version.ProductVersion -ne $baselineVersion.ProductVersion) {
            $failures += "${mode}: manifest or version parity failed"
        }
    }
}
$rows | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'CFG instrumentation, CET and stack canary equivalence require independent code/load-config verification; this is not a release gate.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
 -Quiet)
        version = $version.FileVersion
        productVersion = $version.ProductVersion
        asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
        perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
        commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
    }
    $rows += [pscustomobject]$row
    if ($mode -ne 'C++') {
        if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
            -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
            $failures += "${mode}: required PE architecture/subsystem/mitigation flags missing"
        }
        if ($dlls.Count -eq 0 -or $crt.Count -ne 0) { $failures += "${mode}: imports missing or CRT dependency present" }
        if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
            -not $version.FileVersion -or $version.FileVersion -ne $baselineVersion.FileVersion -or
            $version.ProductVersion -ne $baselineVersion.ProductVersion) {
            $failures += "${mode}: manifest or version parity failed"
        }
    }
}
$rows | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'CFG instrumentation, CET and stack canary equivalence require independent code/load-config verification; this is not a release gate.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
 })
    $allowed = @('advapi32.dll','comctl32.dll','gdi32.dll','kernel32.dll','ntdll.dll','shell32.dll','user32.dll')
    $unexpected = @($dlls | Where-Object { $_ -notin $allowed })
    $manifestPath = Join-Path $EvidenceDir "$mode.manifest.xml"
    & $mt -nologo "-inputresource:$file;#1" "-out:$manifestPath"
    if ($LASTEXITCODE -ne 0) { throw "Manifest extraction failed: $mode" }
    [xml]$manifest = Get-Content -Raw $manifestPath
    $execution = $manifest.SelectSingleNode("//*[local-name()='requestedExecutionLevel']")
    $dpi = $manifest.SelectSingleNode("//*[local-name()='dpiAwareness']")
    $controls = $manifest.SelectSingleNode("//*[local-name()='assemblyIdentity' and @name='Microsoft.Windows.Common-Controls']")
    $version = (Get-Item $file).VersionInfo
    $row = [ordered]@{
        mode = $mode
        bytes = $bytes.Length
        sha256 = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
        machine = ('0x{0:X4}' -f $machine)
        pe32plus = ($magic -eq 0x20b)
        windowsGui = ($subsystem -eq 2)
        highEntropyVA = [bool]($flags -band 0x20)
        dynamicBase = [bool]($flags -band 0x40)
        nxCompat = [bool]($flags -band 0x100)
        guardCfHeader = [bool]($flags -band 0x4000)
        dllCharacteristics = ('0x{0:X4}' -f $flags)
        imports = $dlls
        crtImports = $crt
        version = $version.FileVersion
        productVersion = $version.ProductVersion
        asInvoker = ($execution -and $execution.level -eq 'asInvoker' -and $execution.uiAccess -eq 'false')
        perMonitorV2 = ($dpi -and $dpi.InnerText -eq 'PerMonitorV2')
        commonControlsV6 = ($controls -and $controls.version -eq '6.0.0.0')
    }
    $rows += [pscustomobject]$row
    if ($mode -ne 'C++') {
        if ($machine -ne 0x8664 -or -not $row.pe32plus -or -not $row.windowsGui -or
            -not $row.highEntropyVA -or -not $row.dynamicBase -or -not $row.nxCompat) {
            $failures += "${mode}: required PE architecture/subsystem/mitigation flags missing"
        }
        if ($dlls.Count -eq 0 -or $crt.Count -ne 0) { $failures += "${mode}: imports missing or CRT dependency present" }
        if (-not $row.asInvoker -or -not $row.perMonitorV2 -or -not $row.commonControlsV6 -or
            -not $version.FileVersion -or $version.FileVersion -ne $baselineVersion.FileVersion -or
            $version.ProductVersion -ne $baselineVersion.ProductVersion) {
            $failures += "${mode}: manifest or version parity failed"
        }
    }
}
$rows | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $EvidenceDir 'pe-summary.json')
Write-Host 'CFG instrumentation, CET and stack canary equivalence require independent code/load-config verification; this is not a release gate.'
if ($failures.Count -ne 0) { throw ($failures -join '; ') }
