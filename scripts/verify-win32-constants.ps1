$ErrorActionPreference = 'Stop'
$zig = Get-Content windows/zig/win32.zig -Raw
function Read-Constant([string]$name) {
    $match = [regex]::Match($zig, "(?m)^pub const $name = (-?(?:0x[0-9a-f]+|\d+));$")
    if (!$match.Success) { throw "Missing Zig constant: $name" }
    $value = $match.Groups[1].Value
    if ($value.StartsWith('0x')) { return [Convert]::ToInt64($value.Substring(2),16) }
    return [long]$value
}
$resource = Get-Content src/resource.h -Raw
foreach ($match in [regex]::Matches($resource,'(?m)^#define\s+((?:IDI_|IDD_|IDC_|IDM_)\w+)\s+(-?\d+)\s*$')) {
    if ((Read-Constant $match.Groups[1].Value) -ne [long]$match.Groups[2].Value) { throw "Resource ID mismatch: $($match.Groups[1].Value)" }
}
Write-Host 'Resource IDs verified against src/resource.h'
if ($env:GITHUB_ACTIONS -cne 'true') { return }
$include = Join-Path "${env:ProgramFiles(x86)}" 'Windows Kits\10\Include'
$sdk = Get-ChildItem -LiteralPath $include -Directory | Sort-Object Name -Descending | Where-Object { Test-Path (Join-Path $_.FullName 'um\WinUser.h') } | Select-Object -First 1
if (!$sdk) { throw 'Microsoft Windows SDK headers not found' }
$macros = @{}
foreach ($file in @('um\WinUser.h','um\CommCtrl.h')) {
    $source = Get-Content -LiteralPath (Join-Path $sdk.FullName $file) -Raw
    foreach ($match in [regex]::Matches($source,'(?m)^\s*#define[ \t]+([A-Z][A-Z0-9_]+)[ \t]+([^\r\n]+)')) {
        $macros[$match.Groups[1].Value] = ($match.Groups[2].Value -replace '//.*$','' -replace '/\*.*?\*/','').Trim()
    }
}
function Resolve-Macro([string]$name,[int]$depth=0) {
    if ($depth -gt 8 -or !$macros.ContainsKey($name)) { throw "Cannot resolve SDK macro: $name" }
    $value = $macros[$name].Replace('(','').Replace(')','').Trim()
    if ($value -match '^(-?0x[0-9a-fA-F]+)[uUlL]*$') { return [Convert]::ToInt64($Matches[1].Substring(2),16) }
    if ($value -match '^(-?\d+)[uUlL]*$') { return [long]$Matches[1] }
    if ($value -match '^([A-Z][A-Z0-9_]+)\s*\+\s*(0x[0-9a-fA-F]+|\d+)[uUlL]*$') {
        $base = $Matches[1]; $offset = $Matches[2]
        $number = if ($offset.StartsWith('0x')) {[Convert]::ToInt64($offset.Substring(2),16)} else {[long]$offset}
        return (Resolve-Macro $base ($depth+1)) + $number
    }
    if ($value -match '^[A-Z][A-Z0-9_]+$') { return Resolve-Macro $value ($depth+1) }
    throw "Unsupported SDK macro expression: $name"
}
$names = @('WM_DESTROY','WM_CLOSE','WM_QUERYENDSESSION','WM_ENDSESSION','WM_TIMECHANGE','WM_NOTIFY','WM_CONTEXTMENU','WM_SETICON','WM_INITDIALOG','WM_COMMAND','WM_TIMER','WM_POWERBROADCAST','WM_HOTKEY','WM_APP','MOD_NOREPEAT','TPM_RIGHTBUTTON','TPM_NONOTIFY','TPM_RETURNCMD','MF_STRING','MF_GRAYED','MF_CHECKED','MF_POPUP','MF_SEPARATOR','CB_ADDSTRING','CB_GETCURSEL','CB_RESETCONTENT','CB_SETCURSEL','DTM_GETSYSTEMTIME','DTM_SETSYSTEMTIME','DTM_SETFORMATW','CBN_SELCHANGE','MB_ICONWARNING','MB_ICONINFORMATION','IMAGE_ICON','LR_SHARED','SM_CXICON','SM_CYICON','SM_CXSMICON','SM_CYSMICON','SWP_NOSIZE','SWP_NOZORDER','SWP_NOACTIVATE','MONITOR_DEFAULTTONEAREST','GWL_STYLE','WS_TABSTOP','LM_GETITEM','IDOK','IDCANCEL')
foreach ($name in $names) {
    if ((Read-Constant $name) -ne (Resolve-Macro $name)) { throw "Windows SDK constant mismatch: $name" }
}
Write-Host "Verified $($names.Count) Win32 constants against Microsoft SDK $($sdk.Name)"
