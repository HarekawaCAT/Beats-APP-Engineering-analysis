$ErrorActionPreference = 'Stop'

$cs = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class BthRfcomm
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    struct WSADATA { public ushort wVersion, wHighVersion; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 257)] public string szDescription; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 129)] public string szSystemStatus; public ushort iMaxSockets, iMaxUdpDg; public IntPtr lpVendorInfo; }
    [StructLayout(LayoutKind.Sequential)] struct TIMEVAL { public int tv_sec, tv_usec; }
    [StructLayout(LayoutKind.Sequential)] struct FD_SET { public uint fd_count; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 64)] public IntPtr[] fd_array; }

    [DllImport("ws2_32.dll")] static extern int WSAStartup(ushort v, out WSADATA d);
    [DllImport("ws2_32.dll")] static extern IntPtr socket(int af, int type, int proto);
    [DllImport("ws2_32.dll")] static extern int connect(IntPtr s, byte[] name, int len);
    [DllImport("ws2_32.dll")] static extern int closesocket(IntPtr s);
    [DllImport("ws2_32.dll")] static extern int ioctlsocket(IntPtr s, int cmd, ref uint arg);
    [DllImport("ws2_32.dll")] static extern int select(int n, IntPtr r, IntPtr w, IntPtr e, ref TIMEVAL t);
    [DllImport("ws2_32.dll")] static extern int setsockopt(IntPtr s, int lvl, int opt, ref int val, int len);
    [DllImport("ws2_32.dll")] static extern int send(IntPtr s, byte[] buf, int len, int flags);
    [DllImport("ws2_32.dll")] static extern int recv(IntPtr s, byte[] buf, int len, int flags);

    const int AF_BTH = 32, SOCK_STREAM = 1, BTHPROTO_RFCOMM = 3;
    const int SOL_SOCKET = 0xFFFF, SO_RCVTIMEO = 0x1006, SO_SNDTIMEO = 0x1005;
    const int FIONBIO = unchecked((int)0x8004667E);

    static bool up = false;
    public static void Init() { if (!up) { WSADATA d; WSAStartup(0x202, out d); up = true; } }

    // mac: "F40E01C91967" -> BTH_ADDR (reversed bytes)
    public static ulong MacToBtAddr(string mac)
    {
        string h = mac.Replace(":", "").Replace("-", "");
        ulong v = 0; int shift = 40;
        for (int i = 0; i < 6; i++) { ulong b = Convert.ToUInt64(h.Substring(i * 2, 2), 16); v |= b << shift; shift -= 8; }
        return v;
    }

    static byte[] SockAddr(ulong addr, uint port, bool netOrder)
    {
        byte[] sa = new byte[40];
        BitConverter.GetBytes((ushort)AF_BTH).CopyTo(sa, 0);
        BitConverter.GetBytes(addr).CopyTo(sa, 8);
        // guid zeros at 16..31
        uint p = netOrder ? (uint)(((port & 0xFF) << 8) | ((port >> 8) & 0xFF)) : port;
        BitConverter.GetBytes(p).CopyTo(sa, 32);
        return sa;
    }

    // returns socket handle or IntPtr.Zero
    public static IntPtr TryConnect(string mac, int channel, int timeoutMs, bool netOrder)
    {
        Init();
        IntPtr s = socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
        if (s == (IntPtr)(-1)) return IntPtr.Zero;
        uint nb = 1; ioctlsocket(s, FIONBIO, ref nb);
        byte[] sa = SockAddr(MacToBtAddr(mac), (uint)channel, netOrder);
        int r = connect(s, sa, sa.Length);
        if (r != 0)
        {
            // wait writable
            IntPtr ws = Marshal.AllocHGlobal(IntPtr.Size * 2 + 8);
            try
            {
                Marshal.WriteIntPtr(ws, IntPtr.Zero);
                Marshal.WriteIntPtr(ws, IntPtr.Size, s);
                TIMEVAL tv = new TIMEVAL();
                tv.tv_sec = timeoutMs / 1000; tv.tv_usec = (timeoutMs % 1000) * 1000;
                int n = select(0, IntPtr.Zero, ws, IntPtr.Zero, ref tv);
                if (n <= 0) { closesocket(s); return IntPtr.Zero; }
            }
            finally { Marshal.FreeHGlobal(ws); }
        }
        uint blk = 0; ioctlsocket(s, FIONBIO, ref blk);
        int to = 3000;
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, ref to, 4);
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, ref to, 4);
        return s;
    }

    public static string ReadHex(IntPtr s, int maxBytes, int timeoutMs)
    {
        byte[] buf = new byte[maxBytes];
        int n = recv(s, buf, maxBytes, 0);
        if (n <= 0) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < n; i++) sb.Append(buf[i].ToString("X2")).Append(' ');
        return sb.ToString().Trim();
    }

    public static int SendHex(IntPtr s, string hex)
    {
        hex = hex.Replace(" ", "").Replace("-", "");
        byte[] b = new byte[hex.Length / 2];
        for (int i = 0; i < b.Length; i++) b[i] = Convert.ToByte(hex.Substring(i * 2, 2), 16);
        return send(s, b, b.Length, 0);
    }

    public static void Close(IntPtr s) { if (s != IntPtr.Zero) closesocket(s); }
}
'@

Add-Type -TypeDefinition $cs -Language CSharp

$mac = "F40E01C91967"
Write-Host "=== RFCOMM channel scan for $mac (AF_BTH) ==="
$hit = [IntPtr]::Zero
$hitCh = -1
$hitOrder = ""
foreach ($order in @('be', 'le')) {
    foreach ($ch in 1..20) {
        $s = [BthRfcomm]::TryConnect($mac, $ch, 900, ($order -eq 'be'))
        if ($s -ne [IntPtr]::Zero) {
            Write-Host ("  CONNECTED channel=$ch portOrder=$order")
            $hit = $s; $hitCh = $ch; $hitOrder = $order
            break
        }
    }
    if ($hit -ne [IntPtr]::Zero) { break }
}

if ($hit -eq [IntPtr]::Zero) {
    Write-Host "  no channel accepted (1-20, both port orders)"
    Write-Host "  -> device likely not exposing SPP while classic audio is connected,"
    Write-Host "     or requires SDP/encryption."
    return
}

Write-Host "`n=== passive read 3s ==="
$data = [BthRfcomm]::ReadHex($hit, 256, 3000)
if ($data) { Write-Host ("  RX: " + $data) } else { Write-Host "  (no data pushed)" }

Write-Host "`n=== probing: send 1-byte 0x01 (harmless ping) ==="
$n = [BthRfcomm]::SendHex($hit, "01")
Write-Host ("  send returned: " + $n)
$rx = [BthRfcomm]::ReadHex($hit, 256, 2000)
if ($rx) { Write-Host ("  RX: " + $rx) } else { Write-Host "  (no response)" }

[BthRfcomm]::Close($hit)
Write-Host "`ndone"
