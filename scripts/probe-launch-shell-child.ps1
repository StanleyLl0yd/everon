param([Parameter(Mandatory)][string]$ExpectedSid,[Parameter(Mandatory)][string]$Result)
$ErrorActionPreference='Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class EveronUpdateFixtureNative {
    [DllImport("user32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] public static extern IntPtr FindWindowW(string name,string title);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
    [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr hwnd,uint message,UIntPtr wp,IntPtr lp);
    [DllImport("advapi32.dll",SetLastError=true)] public static extern bool GetTokenInformation(IntPtr token,int info,out uint value,uint length,out uint returned);
    [DllImport("user32.dll")] public static extern IntPtr GetShellWindow();
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] private static extern IntPtr GetThreadDesktop(uint thread);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)] private static extern bool GetUserObjectInformationW(IntPtr obj,int index,System.Text.StringBuilder info,uint size,out uint needed);
    public static string DesktopName() {
        var name=new System.Text.StringBuilder(256); uint needed;
        return GetUserObjectInformationW(GetThreadDesktop(GetCurrentThreadId()),2,name,512,out needed)?name.ToString():"unknown";
    }
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    private struct NotifyData {
        public uint Size; public IntPtr Window; public uint Id, Flags, Callback; public IntPtr Icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string Tip;
        public uint State, StateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=256)] public string Info;
        public uint Version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=64)] public string Title;
        public uint InfoFlags; public Guid Guid; public IntPtr Balloon;
    }
    [DllImport("shell32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    private static extern bool Shell_NotifyIconW(uint action, ref NotifyData data);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    private static extern IntPtr CreateWindowExW(uint exStyle,string cls,string name,uint style,int x,int y,int width,int height,IntPtr parent,IntPtr menu,IntPtr instance,IntPtr param);
    [DllImport("user32.dll")] private static extern bool DestroyWindow(IntPtr window);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern IntPtr LoadIconW(IntPtr instance,IntPtr name);
    public static string ReferenceTrayDiagnostic() {
        var window=CreateWindowExW(0,"STATIC","Everon disposable Shell diagnostic",0x80000000u,0,0,1,1,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero);
        if(window==IntPtr.Zero) return "Reference HWND failed: "+Marshal.GetLastWin32Error();
        var data=new NotifyData{Size=(uint)Marshal.SizeOf(typeof(NotifyData)),Window=window,Id=1,Flags=7,Callback=0x8002,
            Icon=LoadIconW(IntPtr.Zero,new IntPtr(32512)),Tip="Everon test",Info="",Title=""};
        bool added=false;
        try {
            if(data.Icon==IntPtr.Zero) return "Reference stock icon load failed";
            added=Shell_NotifyIconW(0,ref data);
            int addError=Marshal.GetLastWin32Error();
            if(!added) return "Reference NIM_ADD failed: "+addError+"; cbSize="+data.Size;
            data.Flags=0;data.Version=4;
            bool version=Shell_NotifyIconW(4,ref data);
            int versionError=Marshal.GetLastWin32Error();
            return String.Format("Reference NIM_ADD={0}; NIM_SETVERSION={1} (last error {2}); cbSize={3}",added,version,versionError,data.Size);
        } finally {
            if(added){data.Flags=0;Shell_NotifyIconW(2,ref data);}
            DestroyWindow(window);
        }
    }
}
'@
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$elevated=[uint32]0; $returned=[uint32]0
$validToken=[EveronUpdateFixtureNative]::GetTokenInformation($identity.Token,20,[ref]$elevated,4,[ref]$returned) -and $returned -eq 4
$admin=[Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$shell=[EveronUpdateFixtureNative]::GetShellWindow()
$shellPid=[uint32]0
if ($shell -ne [IntPtr]::Zero) { [void][EveronUpdateFixtureNative]::GetWindowThreadProcessId($shell,[ref]$shellPid) }
$standard=$validToken -and $identity.User.Value -ceq $ExpectedSid -and $elevated -eq 0 -and !$admin
$probe=if ($standard) {[EveronUpdateFixtureNative]::ReferenceTrayDiagnostic()} else {'Refused: unexpected or elevated token'}
[ordered]@{
    tokenVerified=$standard; userSid=$identity.User.Value; elevated=$elevated; administrator=$admin
    session=(Get-Process -Id $PID).SessionId
    desktop=[EveronUpdateFixtureNative]::DesktopName()
    processArchitecture=[Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
    shellPid=$shellPid; shellResult=$probe
} | ConvertTo-Json -Compress | Set-Content -LiteralPath ($Result+'.tmp') -Encoding utf8
Move-Item -LiteralPath ($Result+'.tmp') -Destination $Result
if (!$standard) { exit 2 }
