param([Parameter(Mandatory)][string]$User,[Parameter(Mandatory)][string]$Command)
$ErrorActionPreference='Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
public static class RunasConsoleProbe {
    [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
    struct Startup {
        public uint Size; public string Reserved,Desktop,Title;
        public uint X,Y,XSize,YSize,XChars,YChars,Fill,Flags;
        public ushort Show,ReservedSize; public IntPtr ReservedBytes,Input,Output,Error;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Proc { public IntPtr Process,Thread; public uint Pid,Tid; }
    [StructLayout(LayoutKind.Sequential)]
    struct Coord { public short X,Y; }
    [StructLayout(LayoutKind.Sequential)]
    struct Rect { public short Left,Top,Right,Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    struct BufferInfo { public Coord Size,Cursor; public ushort Attributes; public Rect Window; public Coord Max; }
    [StructLayout(LayoutKind.Explicit,Size=20,CharSet=CharSet.Unicode)]
    struct KeyRecord {
        [FieldOffset(0)] public ushort Type;
        [FieldOffset(4)] public int Down;
        [FieldOffset(8)] public ushort Repeat;
        [FieldOffset(10)] public ushort VirtualKey;
        [FieldOffset(12)] public ushort Scan;
        [FieldOffset(14)] public char Character;
        [FieldOffset(16)] public uint State;
    }
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern bool CreateProcessW(string app,StringBuilder cmd,IntPtr p,IntPtr t,bool inherit,uint flags,IntPtr env,string cwd,ref Startup si,out Proc pi);
    [DllImport("kernel32.dll",SetLastError=true)] static extern bool FreeConsole();
    [DllImport("kernel32.dll",SetLastError=true)] static extern bool AttachConsole(uint pid);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern IntPtr CreateFileW(string path,uint access,uint share,IntPtr sec,uint disposition,uint flags,IntPtr template);
    [DllImport("kernel32.dll",SetLastError=true)] static extern bool GetConsoleScreenBufferInfo(IntPtr output,out BufferInfo info);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern bool ReadConsoleOutputCharacterW(IntPtr output,StringBuilder buffer,uint length,Coord where,out uint read);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern bool WriteConsoleInputW(IntPtr input,KeyRecord[] records,uint count,out uint written);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h,uint timeout);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h,out uint code);
    [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr h,uint code);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern short VkKeyScanW(char c);
    static Exception Error(string step) { return new InvalidOperationException(step+" Win32="+Marshal.GetLastWin32Error()); }
    static bool Valid(IntPtr h) { return h!=IntPtr.Zero && h!=new IntPtr(-1); }
    public static uint Run(string exe,string user,string command,string password) {
        Startup si=new Startup{Size=(uint)Marshal.SizeOf(typeof(Startup))}; Proc pi;
        if(!CreateProcessW(exe,new StringBuilder("\""+exe+"\" /profile /user:"+user+" \""+command+"\""),
            IntPtr.Zero,IntPtr.Zero,false,0x10,IntPtr.Zero,null,ref si,out pi)) throw Error("Create runas console");
        CloseHandle(pi.Thread);
        IntPtr input=IntPtr.Zero,output=IntPtr.Zero;
        bool attached=false;
        try {
            FreeConsole();
            for(int n=0;n<100;n++) {
                if(AttachConsole(pi.Pid)) { attached=true; break; }
                if(WaitForSingleObject(pi.Process,0)==0) throw new InvalidOperationException("runas exited before console attach");
                Thread.Sleep(100);
            }
            if(!attached) throw Error("Attach dedicated runas console");
            input=CreateFileW("CONIN$",0xc0000000,3,IntPtr.Zero,3,0,IntPtr.Zero);
            output=CreateFileW("CONOUT$",0x80000000,3,IntPtr.Zero,3,0,IntPtr.Zero);
            if(!Valid(input)||!Valid(output)) throw Error("Open runas console");
            bool prompt=false;
            for(int n=0;n<100;n++) {
                BufferInfo info;
                if(GetConsoleScreenBufferInfo(output,out info)&&info.Size.X>0) {
                    var pos=new Coord{X=0,Y=(short)Math.Max(0,info.Cursor.Y-8)};
                    uint len=(uint)(info.Size.X*(info.Cursor.Y-pos.Y+1)),read;
                    var text=new StringBuilder((int)len+1);
                    if(ReadConsoleOutputCharacterW(output,text,len,pos,out read)&&
                        text.ToString().IndexOf("password",StringComparison.OrdinalIgnoreCase)>=0) { prompt=true; break; }
                }
                if(WaitForSingleObject(pi.Process,0)==0) throw new InvalidOperationException("runas exited before password prompt");
                Thread.Sleep(100);
            }
            if(!prompt) throw new InvalidOperationException("No runas password prompt detected; no input sent");
            string line=password+"\r";
            var records=new KeyRecord[line.Length*2];
            for(int n=0;n<line.Length;n++) {
                char c=line[n]; short vk=VkKeyScanW(c);
                ushort code=c=='\r'?(ushort)13:(ushort)(vk&255);
                records[n*2]=new KeyRecord{Type=1,Down=1,Repeat=1,VirtualKey=code,Character=c};
                records[n*2+1]=new KeyRecord{Type=1,Down=0,Repeat=1,VirtualKey=code,Character=c};
            }
            uint written;
            if(!WriteConsoleInputW(input,records,(uint)records.Length,out written)||written!=records.Length) throw Error("Send temporary test password");
            Array.Clear(records,0,records.Length);
            if(WaitForSingleObject(pi.Process,30000)!=0) throw new InvalidOperationException("runas did not exit within 30 seconds");
            uint result;
            if(!GetExitCodeProcess(pi.Process,out result)) throw Error("Read runas exit");
            return result;
        } finally {
            if(WaitForSingleObject(pi.Process,0)!=0) TerminateProcess(pi.Process,1);
            if(Valid(input)) CloseHandle(input);
            if(Valid(output)) CloseHandle(output);
            if(attached) FreeConsole();
            CloseHandle(pi.Process);
        }
    }
}
'@
$password=$env:EVERON_PROBE_PASSWORD
Remove-Item Env:EVERON_PROBE_PASSWORD
if ([string]::IsNullOrEmpty($password)) { throw 'Temporary test password absent' }
$code=[RunasConsoleProbe]::Run((Join-Path $env:WINDIR 'System32\runas.exe'),$User,$Command,$password)
$password=$null
Write-Output "runas exit=$code"
exit $code
