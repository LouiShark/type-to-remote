# Created by LouiShark (Xiaohongshu: Sassy_as_Tommo)
# v2: typing loop runs in compiled C#, keys are sent in batches, and the script
# waits for you to switch to the target window instead of using a fixed countdown.
#
# -StatusFile writes {state, typed, total, target, message}; state is
#   waiting | typing | done | stopped | error.
# Exit codes: 0 done, 1 nothing to type / bad input, 130 stopped with Esc,
#             131 focus left the target window, 132 SendInput was blocked.

param(
    [string]$File,
    [switch]$Clipboard,
    [ValidateSet("slow", "auto", "fast")]
    [string]$Speed = "auto",
    [ValidateSet("auto", "scan", "unicode")]
    [string]$Mode = "auto",     # auto: Unicode when the target uses a CJK input method, else scan codes
    [int]$Chunk = 0,            # characters per SendInput call (0 = from -Speed)
    [int]$ChunkDelayMs = -1,    # pause after each chunk (-1 = from -Speed)
    [int]$DelayMs = -1,         # legacy: per-character delay, implies -Chunk 1
    [int]$StartDelaySec = -1,   # -1 = wait for focus switch, 0 = start now, N = countdown
    [switch]$NoWait,            # same as -StartDelaySec 0 (for launching from a toolbar)
    [int]$WaitTimeoutSec = 60,
    [long]$FromWindow = 0,      # window handle that launched us; waiting ends only when focus leaves it
    [string]$StatusFile,        # optional: JSON progress is written here for a host UI
    [switch]$DryRun,
    [switch]$NoNormalizeNewlines
)

$ErrorActionPreference = "Stop"

if (-not $Clipboard -and [string]::IsNullOrWhiteSpace($File)) {
    $Clipboard = $true
}

if ($Clipboard) {
    $text = Get-Clipboard -Raw
} else {
    $resolved = Resolve-Path -LiteralPath $File
    # Read as UTF-8 explicitly: Windows PowerShell 5.1 would otherwise decode BOM-less files as ANSI.
    $text = [System.IO.File]::ReadAllText($resolved.ProviderPath, (New-Object System.Text.UTF8Encoding($false)))
}

if ([string]::IsNullOrEmpty($text)) {
    Write-Host "No text to type. Put text on the clipboard or pass -File path." -ForegroundColor Yellow
    exit 1
}

if (-not $NoNormalizeNewlines) {
    $text = $text -replace "`r`n", "`n" -replace "`r", "`n"
}

# Speed presets: characters per SendInput call, pause after each call (ms).
# A chunk never spans a newline, so every line gets at least one pause.
$presets = @{
    slow = @(4, 60)
    auto = @(16, 25)
    fast = @(64, 40)
}
$chunkSize = $presets[$Speed][0]
$chunkDelay = $presets[$Speed][1]
if ($DelayMs -ge 0) { $chunkSize = 1; $chunkDelay = $DelayMs }
if ($Chunk -gt 0) { $chunkSize = $Chunk }
if ($ChunkDelayMs -ge 0) { $chunkDelay = $ChunkDelayMs }
if ($NoWait) { $StartDelaySec = 0 }

$source = if ($Clipboard) { "clipboard" } else { $File }
Write-Host "Typing $($text.Length) characters from $source (${Speed}: $chunkSize chars / $chunkDelay ms)."

$csharp = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class TTR {
    [StructLayout(LayoutKind.Sequential)]
    struct INPUT { public UInt32 type; public InputUnion U; }

    [StructLayout(LayoutKind.Explicit)]
    struct InputUnion {
        [FieldOffset(0)] public MOUSEINPUT mi;
        [FieldOffset(0)] public KEYBDINPUT ki;
        [FieldOffset(0)] public HARDWAREINPUT hi;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct MOUSEINPUT {
        public Int32 dx; public Int32 dy; public UInt32 mouseData;
        public UInt32 dwFlags; public UInt32 time; public UIntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct KEYBDINPUT {
        public UInt16 wVk; public UInt16 wScan; public UInt32 dwFlags;
        public UInt32 time; public UIntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct HARDWAREINPUT { public UInt32 uMsg; public UInt16 wParamL; public UInt16 wParamH; }

    [DllImport("user32.dll", SetLastError = true)]
    static extern UInt32 SendInput(UInt32 n, INPUT[] inputs, Int32 size);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(Int32 vk);
    [DllImport("user32.dll")] static extern short GetKeyState(Int32 vk);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern UInt32 GetWindowThreadProcessId(IntPtr h, out UInt32 pid);
    [DllImport("user32.dll")] static extern IntPtr GetKeyboardLayout(UInt32 thread);
    [DllImport("user32.dll")] static extern short VkKeyScanEx(char ch, IntPtr hkl);
    [DllImport("user32.dll")] static extern UInt32 MapVirtualKeyEx(UInt32 code, UInt32 type, IntPtr hkl);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern Int32 GetWindowText(IntPtr h, StringBuilder sb, Int32 max);
    [DllImport("winmm.dll")] static extern UInt32 timeBeginPeriod(UInt32 ms);
    [DllImport("winmm.dll")] static extern UInt32 timeEndPeriod(UInt32 ms);

    const UInt32 KEYUP = 0x0002, UNICODE = 0x0004, SCANCODE = 0x0008;
    const UInt16 SC_SHIFT = 0x2A, SC_CTRL = 0x1D, SC_ALT = 0x38;
    const UInt16 SC_ENTER = 0x1C, SC_TAB = 0x0F, SC_BACK = 0x0E;

    public static int Typed;
    public static string StatusFile;
    public static string Target = "";

    static string Esc(string v) {
        return (v ?? "").Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", " ").Replace("\n", " ");
    }

    public static void WriteStatus(string state, int typed, int total, string message) {
        if (string.IsNullOrEmpty(StatusFile)) return;
        try {
            string json = "{\"state\":\"" + state + "\",\"typed\":" + typed + ",\"total\":" + total +
                ",\"target\":\"" + Esc(Target) + "\",\"message\":\"" + Esc(message) + "\"}";
            System.IO.File.WriteAllText(StatusFile, json, new UTF8Encoding(false));
        } catch (Exception) { }
    }

    static string Title(IntPtr h) {
        StringBuilder sb = new StringBuilder(256);
        GetWindowText(h, sb, 256);
        return sb.ToString();
    }

    static bool EscPressed() {
        return (GetAsyncKeyState(0x1B) & 0x8001) != 0;
    }

    static void Add(List<INPUT> l, UInt16 vk, UInt16 scan, UInt32 flags) {
        INPUT i = new INPUT();
        i.type = 1;
        i.U.ki.wVk = vk;
        i.U.ki.wScan = scan;
        i.U.ki.dwFlags = flags;
        i.U.ki.dwExtraInfo = UIntPtr.Zero;
        l.Add(i);
    }

    static void AddScan(List<INPUT> l, UInt16 scan) {
        Add(l, 0, scan, SCANCODE);
        Add(l, 0, scan, SCANCODE | KEYUP);
    }

    static void AddUnicode(List<INPUT> l, char ch) {
        Add(l, 0, ch, UNICODE);
        Add(l, 0, ch, UNICODE | KEYUP);
    }

    static void AddChar(List<INPUT> l, char ch, bool unicodeOnly, IntPtr hkl, bool caps) {
        if (ch == '\n') { AddScan(l, SC_ENTER); return; }
        if (ch == '\t') { AddScan(l, SC_TAB); return; }
        if (ch == '\b') { AddScan(l, SC_BACK); return; }
        if (!unicodeOnly) {
            short r = VkKeyScanEx(ch, hkl);
            int vk = r & 0xff;
            int ss = (r >> 8) & 0xff;
            if (r != -1 && vk != 0xff) {
                UInt32 sc = MapVirtualKeyEx((UInt32)vk, 0, hkl);
                if (sc != 0) {
                    if (caps && vk >= 0x41 && vk <= 0x5A) ss ^= 1;
                    if ((ss & 1) != 0) Add(l, 0, SC_SHIFT, SCANCODE);
                    if ((ss & 2) != 0) Add(l, 0, SC_CTRL, SCANCODE);
                    if ((ss & 4) != 0) Add(l, 0, SC_ALT, SCANCODE);
                    AddScan(l, (UInt16)sc);
                    if ((ss & 4) != 0) Add(l, 0, SC_ALT, SCANCODE | KEYUP);
                    if ((ss & 2) != 0) Add(l, 0, SC_CTRL, SCANCODE | KEYUP);
                    if ((ss & 1) != 0) Add(l, 0, SC_SHIFT, SCANCODE | KEYUP);
                    return;
                }
            }
        }
        AddUnicode(l, ch);
    }

    // Blocks until the foreground window changes away from the current one and
    // stays put for 400 ms. Returns the new window handle, 0 on timeout, -1 on Esc.
    public static long WaitForTarget(int timeoutSec, long from) {
        IntPtr initial = from != 0 ? (IntPtr)from : GetForegroundWindow();
        Stopwatch total = Stopwatch.StartNew();
        Stopwatch stable = new Stopwatch();
        IntPtr candidate = IntPtr.Zero;
        GetAsyncKeyState(0x1B);
        while (total.ElapsedMilliseconds < (long)timeoutSec * 1000) {
            if (EscPressed()) return -1;
            IntPtr cur = GetForegroundWindow();
            if (cur != IntPtr.Zero && cur != initial) {
                if (cur != candidate) { candidate = cur; stable.Restart(); }
                else if (stable.ElapsedMilliseconds >= 400) return (long)cur;
            } else {
                candidate = IntPtr.Zero;
            }
            Thread.Sleep(25);
        }
        return 0;
    }

    // Hotkey starts fire while Ctrl/Alt/Shift/Win and the letter are still held; wait until they are
    // released or the typed characters would carry those modifiers.
    public static bool WaitKeysReleased(int timeoutMs) {
        Stopwatch sw = Stopwatch.StartNew();
        while (sw.ElapsedMilliseconds < timeoutMs) {
            bool down = false;
            int[] fixedKeys = { 0x10, 0x11, 0x12, 0x5B, 0x5C };
            foreach (int k in fixedKeys) if ((GetAsyncKeyState(k) & 0x8000) != 0) down = true;
            for (int k = 0x30; k <= 0x5A && !down; k++) if ((GetAsyncKeyState(k) & 0x8000) != 0) down = true;
            if (!down) { Thread.Sleep(60); return true; }
            Thread.Sleep(15);
        }
        return false;
    }

    public static string WindowTitle(long h) { return Title((IntPtr)h); }
    public static long Foreground() { return (long)GetForegroundWindow(); }

    // 0 done, 130 Esc, 131 focus lost, 132 SendInput blocked.
    public static string LastMode = "";

    static bool IsCjk(IntPtr hkl) {
        int lang = (int)((long)hkl & 0x3FF);
        return lang == 0x04 || lang == 0x11 || lang == 0x12;
    }

    // modeCode: 0 scan codes, 1 Unicode, 2 auto. Returns 0 done, 130 Esc, 131 focus lost, 132 blocked.
    public static int Run(string text, long target, int chunk, int chunkDelayMs, int modeCode, bool checkFocus) {
        IntPtr hwnd = (IntPtr)target;
        if (hwnd == IntPtr.Zero) hwnd = GetForegroundWindow();
        int size = Marshal.SizeOf(typeof(INPUT));
        List<INPUT> batch = new List<INPUT>(chunk * 6 + 8);
        int inChunk = 0;
        Typed = 0;
        Stopwatch progress = Stopwatch.StartNew();
        GetAsyncKeyState(0x1B);
        WriteStatus("typing", 0, text.Length, "");
        timeBeginPeriod(1);
        try {
            for (int i = 0; i < text.Length; i++) {
                if (inChunk == 0) {
                    if (EscPressed()) return 130;
                    if (checkFocus && GetForegroundWindow() != hwnd) return 131;
                    UInt32 pid;
                    UInt32 tid = GetWindowThreadProcessId(hwnd, out pid);
                    IntPtr hkl = GetKeyboardLayout(tid);
                    bool caps = (GetKeyState(0x14) & 1) != 0;
                    bool unicodeOnly = modeCode == 1 || (modeCode == 2 && IsCjk(hkl));
                    LastMode = unicodeOnly ? "unicode" : "scan";
                    batch.Clear();
                    int j = i;
                    for (; j < text.Length && inChunk < chunk; j++) {
                        AddChar(batch, text[j], unicodeOnly, hkl, caps);
                        inChunk++;
                        if (text[j] == '\n') { j++; break; }
                    }
                    UInt32 n = (UInt32)batch.Count;
                    UInt32 sent = SendInput(n, batch.ToArray(), size);
                    if (sent != n) return 132;
                    Typed += inChunk;
                    i = j - 1;
                    inChunk = 0;
                    if (chunkDelayMs > 0) Thread.Sleep(chunkDelayMs);
                    if (progress.ElapsedMilliseconds >= 250) {
                        WriteStatus("typing", Typed, text.Length, "");
                        Console.Write("\r  " + Typed + "/" + text.Length + " (" + (Typed * 100L / text.Length) + "%)   ");
                        progress.Restart();
                    }
                }
            }
            Console.Write("\r  " + Typed + "/" + text.Length + " (100%)   \n");
            return 0;
        } finally {
            timeEndPeriod(1);
        }
    }
}
'@

# Compile once, cache the assembly. Falls back to in-memory compile if the cache is not writable.
$sha = [System.Security.Cryptography.SHA256]::Create()
$hash = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($csharp))) -replace "-", "").Substring(0, 12)
$cacheDir = Join-Path $env:LOCALAPPDATA "TypeToRemote"
$dll = Join-Path $cacheDir "ttr-$hash.dll"
$loaded = $false
try {
    if (-not (Test-Path -LiteralPath $dll)) {
        New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
        $tmp = "$dll.$PID.tmp"
        Add-Type -TypeDefinition $csharp -OutputAssembly $tmp -OutputType Library
        Move-Item -LiteralPath $tmp -Destination $dll -Force
    }
    Add-Type -Path $dll
    $loaded = $true
} catch {
    Write-Host "Assembly cache unavailable ($($_.Exception.Message)); compiling in memory." -ForegroundColor DarkYellow
}
if (-not $loaded) {
    Add-Type -TypeDefinition $csharp
}

if ($DryRun) {
    Write-Host "Dry run only. Keyboard API loaded, no input was sent."
    exit 0
}

if ($StatusFile) { [TTR]::StatusFile = $StatusFile }
$total = $text.Length

$target = 0
if ($StartDelaySec -lt 0) {
    [TTR]::WriteStatus("waiting", 0, $total, "Switch to the target window")
    Write-Host "Switch to the target window now (waiting up to $WaitTimeoutSec s, Esc cancels)..."
    $target = [TTR]::WaitForTarget($WaitTimeoutSec, $FromWindow)
    if ($target -eq -1) { [TTR]::WriteStatus("stopped", 0, $total, "Cancelled with Esc"); Write-Host "Cancelled with Esc." -ForegroundColor Yellow; exit 130 }
    if ($target -eq 0) { [TTR]::WriteStatus("error", 0, $total, "Timed out waiting for a window switch"); Write-Host "Timed out waiting for a window switch." -ForegroundColor Yellow; exit 1 }
    [TTR]::Target = [TTR]::WindowTitle($target)
    Write-Host "Target: $([TTR]::Target)"
} elseif ($StartDelaySec -gt 0) {
    Write-Host "Focus the target window now. Starting in $StartDelaySec seconds..."
    for ($i = $StartDelaySec; $i -gt 0; $i--) {
        Write-Host "$i..."
        Start-Sleep -Seconds 1
    }
    $target = [TTR]::Foreground()
    [TTR]::Target = [TTR]::WindowTitle($target)
} else {
    if (-not [TTR]::WaitKeysReleased(3000)) { Write-Host "Modifier keys still held; typing anyway." -ForegroundColor DarkYellow }
    $target = [TTR]::Foreground()
    [TTR]::Target = [TTR]::WindowTitle($target)
}

$modeCode = @{ scan = 0; unicode = 1; auto = 2 }[$Mode]
$rc = [TTR]::Run($text, $target, $chunkSize, $chunkDelay, $modeCode, $true)

switch ($rc) {
    0   { [TTR]::WriteStatus("done", [TTR]::Typed, $total, "Typed $([TTR]::Typed) characters ($([TTR]::LastMode))"); Write-Host "Done." }
    130 { [TTR]::WriteStatus("stopped", [TTR]::Typed, $total, "Stopped with Esc"); Write-Host "Stopped because Esc is pressed ($([TTR]::Typed) of $($text.Length) typed)." -ForegroundColor Yellow }
    131 { [TTR]::WriteStatus("error", [TTR]::Typed, $total, "Focus left the target window"); Write-Host "`nStopped: focus left the target window ($([TTR]::Typed) of $($text.Length) typed)." -ForegroundColor Yellow }
    132 { [TTR]::WriteStatus("error", [TTR]::Typed, $total, "SendInput blocked"); Write-Host "`nSendInput was blocked (target window may run as administrator). $([TTR]::Typed) of $($text.Length) typed." -ForegroundColor Red }
}
exit $rc
