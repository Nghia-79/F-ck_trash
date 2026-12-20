# Helper: increase Windows Console (conhost/cmd) font size for readability
function Set-ConsoleFontSize {
    param(
        [int]$SizeY = 22,
        [string]$FaceName = "Consolas"
    )
    try {
        if (-not ("ConsoleFontHelper" -as [type])) {
            $cs = @"
using System;
using System.Runtime.InteropServices;

public static class ConsoleFontHelper {
    private const int STD_OUTPUT_HANDLE = -11;
    private const int TMPF_TRUETYPE = 4;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct CONSOLE_FONT_INFO_EX {
        public uint cbSize;
        public uint nFont;
        public COORD dwFontSize;
        public int FontFamily;
        public int FontWeight;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string FaceName;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct COORD {
        public short X;
        public short Y;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GetStdHandle(int nStdHandle);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool SetCurrentConsoleFontEx(IntPtr hConsoleOutput, bool bMaximumWindow, ref CONSOLE_FONT_INFO_EX lpConsoleCurrentFontEx);

    public static bool SetFont(short sizeY, string faceName) {
        IntPtr hnd = GetStdHandle(STD_OUTPUT_HANDLE);
        if (hnd == IntPtr.Zero || hnd == new IntPtr(-1)) return false;

        CONSOLE_FONT_INFO_EX info = new CONSOLE_FONT_INFO_EX();
        info.cbSize = (uint)Marshal.SizeOf(info);
        info.nFont = 0;
        info.dwFontSize = new COORD { X = 0, Y = sizeY };
        info.FontFamily = 54; // FF_MODERN | TMPF_TRUETYPE
        info.FontWeight = 400;
        info.FaceName = faceName;
        return SetCurrentConsoleFontEx(hnd, false, ref info);
    }
}
"@
            Add-Type -TypeDefinition $cs -ErrorAction Stop
        }
        [void][ConsoleFontHelper]::SetFont([short]$SizeY, $FaceName)
    } catch {
        # Safe no-op in Windows Terminal / redirected streams
    }
}
