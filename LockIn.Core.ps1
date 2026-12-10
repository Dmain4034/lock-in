# LockIn.Core.ps1 - shared engine for Lock In (window blocking, wallpaper, taskbar, state).
# Dot-sourced by LockIn.ps1 and Emergency-Unlock.ps1.

# ------------------------------------------------------------------ settings
# Which apps are allowed is picked in the app ("Choose apps") and saved to data\allowed.json.
# These are only the first-run defaults (matched against Start menu names).
$script:DefaultApps = @('^Claude$', '^Spotify$', '^Opera GX')

# This version, and where new versions are published (GitHub releases). Bump AppVersion for every release.
$script:AppVersion = '1.0.0'
if ($env:LOCKIN_TEST_VERSION) { $script:AppVersion = $env:LOCKIN_TEST_VERSION }   # testing the update bar only
$script:UpdateRepo = 'Dmain4034/lock-in'
$script:AllowedApps = @()

# Extra processes that are always allowed (Task Manager stays as an escape hatch).
$script:ExtraAllowed = @('Taskmgr', 'SnippingTool', 'ScreenClippingHost', 'ScreenSketch')   # Task Manager + Snipping Tool

# Type this to unlock early.
$script:UnlockPhrase = 'i am done locking in'

# ------------------------------------------------------------------ paths
$script:LockInRoot  = $PSScriptRoot
$script:DataDir     = Join-Path $PSScriptRoot 'data'
$script:StateFile   = Join-Path $script:DataDir 'state.json'
$script:StatsFile   = Join-Path $script:DataDir 'stats.json'
$script:WallpaperPng = Join-Path $script:DataDir 'lockin-wallpaper.png'
$script:AllowedFile = Join-Path $script:DataDir 'allowed.json'
if (-not (Test-Path $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir | Out-Null }

# Processes we never touch: Windows shell pieces, security, login screens.
$script:Protected = @(
    'dwm','csrss','winlogon','LogonUI','LockApp','ShellExperienceHost','StartMenuExperienceHost',
    'SearchHost','SearchApp','SearchUI','TextInputHost','ShellHost','sihost','ctfmon','svchost',
    'SecurityHealthSystray','SecHealthUI','smartscreen','consent','fontdrvhost','Widgets','WidgetBoard',
    'PhoneExperienceHost','CredentialUIBroker','UserOOBEBroker'
)
# Processes whose windows we close but never kill (killing them breaks Windows).
$script:CloseOnly = @('explorer','ApplicationFrameHost')

# ------------------------------------------------------------------ native helpers
if (-not ('LockInNative' -as [type])) {
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class LockInNative {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int idx);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int v, int size);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", EntryPoint = "GetWindowLong")] public static extern int GetStyle(IntPtr h, int idx);
    [DllImport("user32.dll", EntryPoint = "SetWindowLong")] public static extern int SetStyle(IntPtr h, int idx, int v);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    public static uint PidOf(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); return p; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr p, IntPtr after, string c, string t);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SystemParametersInfo(uint a, uint b, string c, uint f);

    public class Win { public IntPtr Handle; public uint Pid; public string Title; public string Class; }

    // Visible, titled, un-owned, non-tool, non-cloaked top-level windows = "real app windows".
    public static List<Win> AppWindows() {
        var list = new List<Win>();
        EnumWindows(delegate (IntPtr h, IntPtr l) {
            if (!IsWindowVisible(h)) return true;
            if (GetWindow(h, 4) != IntPtr.Zero) return true;            // owned (dialogs, popups)
            if ((GetWindowLong(h, -20) & 0x80) != 0) return true;       // WS_EX_TOOLWINDOW
            int cloaked;
            if (DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
            int len = GetWindowTextLength(h);
            if (len == 0) return true;
            var sb = new StringBuilder(len + 1); GetWindowText(h, sb, sb.Capacity);
            var cb = new StringBuilder(256); GetClassName(h, cb, 256);
            uint pid; GetWindowThreadProcessId(h, out pid);
            // Store apps (Calculator, Settings...) live inside an ApplicationFrameHost frame: use the real app's process.
            if (cb.ToString() == "ApplicationFrameWindow") {
                IntPtr core = FindWindowEx(h, IntPtr.Zero, "Windows.UI.Core.CoreWindow", null);
                if (core != IntPtr.Zero) { uint cp; GetWindowThreadProcessId(core, out cp); if (cp != 0) pid = cp; }
            }
            list.Add(new Win { Handle = h, Pid = pid, Title = sb.ToString(), Class = cb.ToString() });
            return true;
        }, IntPtr.Zero);
        return list;
    }

    public static List<IntPtr> TaskbarWindows() {
        var list = new List<IntPtr>();
        IntPtr main = FindWindowEx(IntPtr.Zero, IntPtr.Zero, "Shell_TrayWnd", null);
        if (main != IntPtr.Zero) list.Add(main);
        IntPtr prev = IntPtr.Zero;
        while (true) {
            prev = FindWindowEx(IntPtr.Zero, prev, "Shell_SecondaryTrayWnd", null);
            if (prev == IntPtr.Zero) break;
            list.Add(prev);
        }
        return list;
    }

    // The window that draws the desktop icons.
    public static IntPtr DesktopIcons() {
        IntPtr progman = FindWindowEx(IntPtr.Zero, IntPtr.Zero, "Progman", null);
        IntPtr defView = FindWindowEx(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
        IntPtr worker = IntPtr.Zero;
        while (defView == IntPtr.Zero) {
            worker = FindWindowEx(IntPtr.Zero, worker, "WorkerW", null);
            if (worker == IntPtr.Zero) break;
            defView = FindWindowEx(worker, IntPtr.Zero, "SHELLDLL_DefView", null);
        }
        if (defView == IntPtr.Zero) return IntPtr.Zero;
        return FindWindowEx(defView, IntPtr.Zero, "SysListView32", null);
    }
}
'@
}

# Keeps the LOCK IN. backdrop visible when the desktop is shown (Windows+D / "show desktop").
# Windows+D raises the desktop above every normal window; when that happens we lift the backdrop
# above it, and when you switch to an app again it goes back to the very bottom.
if (-not ('LockInDesktopGuard' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class LockInDesktopGuard {
    delegate void WinEventProc(IntPtr hook, uint evt, IntPtr hwnd, int idObj, int idChild, uint thread, uint time);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr mod, WinEventProc proc, uint pid, uint tid, uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);

    static readonly List<IntPtr> backdrops = new List<IntPtr>();
    static WinEventProc proc;      // kept alive so it isn't garbage collected
    static IntPtr hook = IntPtr.Zero;
    public static bool DesktopShown;

    public static bool IsDesktop(IntPtr h) {
        if (h == IntPtr.Zero) return false;
        var sb = new StringBuilder(64); GetClassName(h, sb, 64);
        string c = sb.ToString();
        return c == "WorkerW" || c == "Progman";
    }

    // Put the backdrops where they belong for the current foreground window.
    public static void Apply() { Apply(GetForegroundWindow()); }
    public static void Apply(IntPtr fg) {
        DesktopShown = IsDesktop(fg);
        IntPtr after = DesktopShown ? IntPtr.Zero : new IntPtr(1);   // HWND_TOP : HWND_BOTTOM
        foreach (var b in backdrops) SetWindowPos(b, after, 0, 0, 0, 0, 0x0013);   // no move / size / activate
    }

    public static void Start(IntPtr[] windows) {
        Stop();
        backdrops.AddRange(windows);
        proc = (h, e, hwnd, o, c, t, tm) => Apply(hwnd);
        // EVENT_SYSTEM_FOREGROUND, out of context (runs on our UI thread's message loop)
        hook = SetWinEventHook(0x0003, 0x0003, IntPtr.Zero, proc, 0, 0, 0);
        Apply();
    }

    public static void Stop() {
        if (hook != IntPtr.Zero) { UnhookWinEvent(hook); hook = IntPtr.Zero; }
        backdrops.Clear();
        DesktopShown = false;
    }
}
"@
}
# While locked in: hide a blocked app's window the instant it appears (no flash), and swallow the
# Windows key (and Ctrl+Esc) so the Start menu can't open. Lock In's 2x-a-second check still runs too.
if (-not ('LockInGuard' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

public static class LockInGuard {
    delegate void WinEventProc(IntPtr hook, uint evt, IntPtr hwnd, int idObj, int idChild, uint thread, uint time);
    delegate IntPtr KeyProc(int code, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr mod, WinEventProc proc, uint pid, uint tid, uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int id, KeyProc proc, IntPtr mod, uint tid);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hook);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int idx);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int flags, StringBuilder sb, ref int size);

    public class Hit { public IntPtr Handle; public uint Pid; public string Name; public string Title; public DateTime When; public bool Counted; }

    static readonly object gate = new object();
    static readonly List<Hit> hits = new List<Hit>();
    static HashSet<string> allowed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    static HashSet<string> protectedNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    static List<string> dirs = new List<string>();
    static uint ownPid;
    static WinEventProc winProc; static KeyProc keyProc;     // kept alive
    static IntPtr showHook, nameHook, keyHook;

    public static void Start(string[] allowedNames, string[] allowedDirs, string[] protectedList, uint myPid, bool blockWinKey) {
        Stop();
        allowed = new HashSet<string>(allowedNames, StringComparer.OrdinalIgnoreCase);
        protectedNames = new HashSet<string>(protectedList, StringComparer.OrdinalIgnoreCase);
        dirs = new List<string>(allowedDirs);
        ownPid = myPid;
        winProc = OnWinEvent;
        // EVENT_OBJECT_SHOW and EVENT_OBJECT_NAMECHANGE; out of context, skip our own process
        showHook = SetWinEventHook(0x8002, 0x8002, IntPtr.Zero, winProc, 0, 0, 0x0002);
        nameHook = SetWinEventHook(0x800C, 0x800C, IntPtr.Zero, winProc, 0, 0, 0x0002);
        if (blockWinKey) {
            keyProc = OnKey;
            keyHook = SetWindowsHookEx(13, keyProc, GetModuleHandle(null), 0);   // WH_KEYBOARD_LL
        }
    }

    public static void Stop() {
        if (showHook != IntPtr.Zero) { UnhookWinEvent(showHook); showHook = IntPtr.Zero; }
        if (nameHook != IntPtr.Zero) { UnhookWinEvent(nameHook); nameHook = IntPtr.Zero; }
        if (keyHook != IntPtr.Zero) { UnhookWindowsHookEx(keyHook); keyHook = IntPtr.Zero; }
        lock (gate) hits.Clear();
    }

    public static bool KeyBlockActive { get { return keyHook != IntPtr.Zero; } }
    public static bool WatchActive { get { return showHook != IntPtr.Zero; } }

    static bool winDown, shiftDown;
    public static int SnipRequests;          // how many times Windows+Shift+S was caught
    public static bool TestNoLaunch;         // tests: count the shortcut without opening the overlay

    static IntPtr OnKey(int code, IntPtr wParam, IntPtr lParam) {
        if (code >= 0) {
            int vk = Marshal.ReadInt32(lParam);
            int msg = wParam.ToInt32();
            bool down = msg == 0x100 || msg == 0x104;                                              // WM_KEYDOWN / WM_SYSKEYDOWN
            if (vk == 0x5B || vk == 0x5C) { winDown = down; return new IntPtr(1); }                 // Windows keys: swallowed
            // Shift / Ctrl / Alt always pass through (Windows needs to see them, and so do we).
            bool modifier = (vk >= 0xA0 && vk <= 0xA5) || vk == 0x10 || vk == 0x11 || vk == 0x12;
            if (vk == 0x10 || vk == 0xA0 || vk == 0xA1) shiftDown = down;
            if (winDown && !modifier) {
                if (vk == 0x44 && down) ToggleDesktop();                                             // Windows+D: our own version
                if (vk == 0x53 && down && shiftDown) StartSnip();                                    // Windows+Shift+S: Snipping Tool
                return new IntPtr(1);                                                                // other Windows+ combos: nothing
            }
            if (vk == 0x1B && (GetAsyncKeyState(0x11) & 0x8000) != 0) return new IntPtr(1);       // Ctrl+Esc
        }
        return CallNextHookEx(keyHook, code, wParam, lParam);
    }

    // Windows+D while locked in: minimize your apps (the LOCK IN. screen, bar and widget stay);
    // press again to bring them back.
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    static readonly List<IntPtr> tucked = new List<IntPtr>();
    public static uint TestOnlyPid = 0;

    static List<IntPtr> OpenAppWindows() {
        var list = new List<IntPtr>();
        EnumWindows((h, l) => {
            if (!IsWindowVisible(h) || IsIconic(h)) return true;
            if (GetWindow(h, 4) != IntPtr.Zero) return true;                     // owned popups follow their owner
            if ((GetWindowLong(h, -20) & 0x80) != 0) return true;                // tool windows
            if ((GetWindowLong(h, -16) & 0x00020000) == 0) return true;          // can't be minimized
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid == ownPid) return true;                                       // Lock In's own windows stay
            if (TestOnlyPid != 0 && pid != TestOnlyPid) return true;             // tests: touch only the test window
            var cb = new StringBuilder(64); GetClassName(h, cb, 64); string c = cb.ToString();
            if (c == "Shell_TrayWnd" || c == "Progman" || c == "WorkerW") return true;
            list.Add(h);
            return true;
        }, IntPtr.Zero);
        return list;
    }

    // Windows+Shift+S while locked in (Windows never sees the Windows key, so we start the snip ourselves).
    public static void StartSnip() {
        SnipRequests++;
        if (TestNoLaunch) return;
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-screenclip:") { UseShellExecute = true }); } catch { }
    }

    public static int ToggleDesktop() {
        var open = OpenAppWindows();
        if (open.Count > 0) {
            tucked.Clear();
            tucked.AddRange(open);                                                // top-most first
            foreach (var h in open) ShowWindow(h, 7);                            // SW_SHOWMINNOACTIVE
            return -open.Count;
        }
        int n = 0;
        for (int i = tucked.Count - 1; i >= 0; i--) {                             // bottom first, so the order comes back
            var h = tucked[i];
            if (IsWindow(h) && IsIconic(h)) { ShowWindow(h, 4); n++; }           // SW_SHOWNOACTIVATE
        }
        if (tucked.Count > 0 && IsWindow(tucked[0])) SetForegroundWindow(tucked[0]);
        tucked.Clear();
        return n;
    }

    static void OnWinEvent(IntPtr hook, uint evt, IntPtr hwnd, int idObj, int idChild, uint thread, uint time) {
        if (idObj != 0 || idChild != 0 || hwnd == IntPtr.Zero) return;   // whole windows only
        try { Check(hwnd); } catch { }
    }

    static string ProcessPath(uint pid) {
        IntPtr h = OpenProcess(0x1000, false, pid);   // PROCESS_QUERY_LIMITED_INFORMATION
        if (h == IntPtr.Zero) return null;
        try { var sb = new StringBuilder(1024); int n = sb.Capacity; return QueryFullProcessImageName(h, 0, sb, ref n) ? sb.ToString() : null; }
        finally { CloseHandle(h); }
    }

    // Same rules as Lock In's normal check: real top-level app window from a process you didn't allow.
    public static void Check(IntPtr h) {
        if (!IsWindowVisible(h)) return;
        if (GetAncestor(h, 2) != h) return;                       // not top-level
        if (GetWindow(h, 4) != IntPtr.Zero) return;               // owned popup / dialog
        if ((GetWindowLong(h, -20) & 0x80) != 0) return;           // tool window
        bool caption = (GetWindowLong(h, -16) & 0x00C00000) == 0x00C00000;
        int len = GetWindowTextLength(h);
        if (len == 0 && !caption) return;                          // untitled helper windows: leave them
        var cb = new StringBuilder(256); GetClassName(h, cb, 256);
        string cls = cb.ToString();
        if (cls == "ApplicationFrameWindow") return;               // Store apps: the normal check handles them
        uint pid; GetWindowThreadProcessId(h, out pid);
        if (pid == 0 || pid == ownPid) return;
        string path = ProcessPath(pid);
        if (string.IsNullOrEmpty(path)) return;                     // can't see it (admin app): leave it
        string name = Path.GetFileNameWithoutExtension(path);
        if (protectedNames.Contains(name)) return;
        // Console windows (Terminal, cmd, ...) are left to the regular check, which spares Emergency Unlock.
        if (Array.IndexOf(ConsoleHosts, name.ToLowerInvariant()) >= 0) return;
        if (string.Equals(name, "explorer", StringComparison.OrdinalIgnoreCase) && cls != "CabinetWClass") return;
        if (allowed.Contains(name)) return;
        foreach (var d in dirs) if (path.StartsWith(d + "\\", StringComparison.OrdinalIgnoreCase)) return;

        ShowWindow(h, 0);                                          // SW_HIDE: gone before it's drawn
        PostMessage(h, 0x10, IntPtr.Zero, IntPtr.Zero);            // WM_CLOSE
        var t = new StringBuilder(len + 1); GetWindowText(h, t, t.Capacity);
        lock (gate) {
            foreach (var x in hits) if (x.Handle == h) return;
            hits.Add(new Hit { Handle = h, Pid = pid, Name = name, Title = t.ToString(), When = DateTime.Now });
        }
    }

    public static readonly string[] ConsoleHosts = { "windowsterminal", "openconsole", "conhost", "cmd", "powershell", "pwsh" };

    public static Hit[] Snapshot() { lock (gate) return hits.ToArray(); }
    public static void Forget(IntPtr h) { lock (gate) hits.RemoveAll(x => x.Handle == h); }
}
"@
}
# ------------------------------------------------------------------ apps
# An app entry: Label, Processes (names allowed), Dirs (install folders: anything running from
# there is allowed too, which covers helper processes), Launch (shortcut / shell:AppsFolder / exe), Icon (exe).

# Install folders that are too broad to allow everything inside.
function Test-UsableDir([string]$d) {
    if (-not $d) { return $false }
    $d = $d.TrimEnd('\')
    if ($d -like "$env:SystemRoot*") { return $false }
    $broad = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA, $env:APPDATA, $env:USERPROFILE,
               (Join-Path $env:LOCALAPPDATA 'Programs'), "$env:SystemDrive", (Join-Path $env:ProgramFiles 'WindowsApps')) |
             Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') }
    -not ($broad -contains $d)
}

function New-AppEntry($label, $proc, $dir, $launch, $icon) {
    [pscustomobject]@{
        Label = $label; Processes = @($proc)
        Dirs = @(if (Test-UsableDir $dir) { $dir.TrimEnd('\') })
        Launch = $launch; Icon = $icon; Running = $false
    }
}

# Every app you could pick: Start menu shortcuts, Store/MSIX apps, and anything open right now.
function Get-AppCatalog {
    $byProc = [ordered]@{}
    function Add-Entry($e) {
        $k = $e.Processes[0].ToLowerInvariant()
        if ($script:Protected -contains $e.Processes[0] -or $k -in @('explorer', 'applicationframehost')) { return }
        if (-not $byProc.Contains($k)) { $byProc[$k] = $e }
    }

    # 1) Start menu shortcuts (normal desktop apps)
    $ws = New-Object -ComObject WScript.Shell
    $junk = 'uninstall|help|readme|read me|documentation|website|release notes|license|manual|support|changelog|safe mode|crash|repair|report'
    $roots = @("$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs")
    foreach ($lnk in Get-ChildItem $roots -Recurse -Filter *.lnk -ErrorAction SilentlyContinue) {
        if ($lnk.BaseName -match $junk) { continue }
        try { $sc = $ws.CreateShortcut($lnk.FullName) } catch { continue }
        $target = $sc.TargetPath
        if (-not $target -or $target -notlike '*.exe' -or $target -like "$env:SystemRoot*" -or -not (Test-Path $target)) { continue }
        $root = Split-Path $target; $procExe = Split-Path $target -Leaf; $icon = $target
        # Discord-style apps: the shortcut runs Update.exe, which starts the real app.
        if ($procExe -ieq 'Update.exe' -and $sc.Arguments -match '--processStart\s+"?([^"\s]+)') {
            $procExe = $Matches[1]
            $real = Get-ChildItem $root -Filter $procExe -Recurse -Depth 2 -ErrorAction SilentlyContinue |
                    Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($real) { $icon = $real.FullName }
        }
        Add-Entry (New-AppEntry $lnk.BaseName ([IO.Path]::GetFileNameWithoutExtension($procExe)) $root $lnk.FullName $icon)
    }

    # 2) Store / MSIX apps (Claude, Calculator, ...)
    $pkgs = @{}
    foreach ($p in Get-AppxPackage -ErrorAction SilentlyContinue) { if (-not $p.IsFramework) { $pkgs[$p.PackageFamilyName] = $p } }
    foreach ($s in Get-StartApps) {
        if ($s.AppID -notlike '*!*') { continue }
        $pfn, $aid = $s.AppID.Split('!', 2)
        $pkg = $pkgs[$pfn]
        if (-not $pkg -or -not $pkg.InstallLocation) { continue }
        try { [xml]$m = Get-Content (Join-Path $pkg.InstallLocation 'AppxManifest.xml') -Raw -ErrorAction Stop } catch { continue }
        $app = @($m.Package.Applications.Application) | Where-Object { $_.Id -eq $aid } | Select-Object -First 1
        if (-not $app -or -not $app.Executable -or $app.Executable -match '\$') { continue }
        $exe = Join-Path $pkg.InstallLocation $app.Executable
        Add-Entry (New-AppEntry $s.Name ([IO.Path]::GetFileNameWithoutExtension($exe)) $pkg.InstallLocation "shell:AppsFolder\$($s.AppID)" $exe)
    }

    # 3) Whatever has a window open right now
    foreach ($w in [LockInNative]::AppWindows()) {
        if ($w.Pid -eq $PID) { continue }
        $p = Get-Process -Id $w.Pid -ErrorAction SilentlyContinue
        if (-not $p) { continue }
        $k = $p.ProcessName.ToLowerInvariant()
        if ($byProc.Contains($k)) { $byProc[$k].Running = $true; continue }
        if (-not $p.Path) { continue }
        $label = try { $p.MainModule.FileVersionInfo.FileDescription } catch { $null }
        if (-not $label) { $label = $p.ProcessName }
        $e = New-AppEntry $label $p.ProcessName (Split-Path $p.Path) $p.Path $p.Path
        $e.Running = $true
        Add-Entry $e
    }
    @($byProc.Values)
}

function Save-AllowedApps {
    $list = @($script:AllowedApps | Select-Object Label, Processes, Dirs, Launch, Icon)
    ConvertTo-Json -InputObject $list -Depth 4 | Set-Content -Path $script:AllowedFile -Encoding UTF8
}

function Import-AllowedApps {
    if (Test-Path $script:AllowedFile) {
        try {
            $script:AllowedApps = @(Get-Content $script:AllowedFile -Raw | ConvertFrom-Json | ForEach-Object { $_ })
            foreach ($a in $script:AllowedApps) { $a.Processes = @($a.Processes); $a.Dirs = @($a.Dirs | Where-Object { $_ }) }
            return
        } catch { }
    }
    # First run: start with Claude, Spotify and Opera GX if they're installed, and let the UI open the picker.
    $script:FirstRun = $true
    $cat = Get-AppCatalog
    $script:AllowedApps = @(foreach ($pat in $script:DefaultApps) { $cat | Where-Object { $_.Label -match $pat } | Select-Object -First 1 })
    Save-AllowedApps
}

function Test-AppMatch($app, [string]$name, [string]$path) {
    if (@($app.Processes) -contains $name) { return $true }
    if ($path) { foreach ($d in @($app.Dirs)) { if ($d -and $path.StartsWith("$d\", [StringComparison]::OrdinalIgnoreCase)) { return $true } } }
    $false
}

# Bring an allowed app to the front, or start it if it isn't open.
function Open-LockInApp($app) {
    foreach ($w in [LockInNative]::AppWindows()) {
        $p = Get-Process -Id $w.Pid -ErrorAction SilentlyContinue
        if ($p -and (Test-AppMatch $app $p.ProcessName $p.Path)) {
            if ([LockInNative]::IsIconic($w.Handle)) { [LockInNative]::ShowWindow($w.Handle, 9) | Out-Null }
            [LockInNative]::SetForegroundWindow($w.Handle) | Out-Null
            return
        }
    }
    # Launch through Explorer so the app starts exactly like clicking it in the Start menu.
    $l = $app.Launch
    if (-not $l) { return }
    if ($l -like 'shell:*') { Start-Process explorer.exe -ArgumentList $l }
    else { Start-Process explorer.exe -ArgumentList "`"$l`"" }
}

# ------------------------------------------------------------------ blocking
# Windows that would get closed right now. Returns objects with Handle, Pid, Name, Title, Class.
$script:ConsoleHosts = @('windowsterminal', 'openconsole', 'conhost', 'cmd', 'powershell', 'pwsh')

# Is Emergency Unlock running right now? (Its console window must not be closed.)
function Test-EmergencyRunning {
    [bool](Get-CimInstance Win32_Process -Filter "Name = 'cmd.exe' OR Name = 'powershell.exe' OR Name = 'pwsh.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match 'Emergency[ -]Unlock' })
}

function Get-BlockedWindows {
    $emergency = $null
    $info = @{}
    # The console Lock In was started from (on Windows versions where it can't be hidden):
    # closing it would close Lock In itself.
    if ($null -eq $script:ParentPid) {
        $script:ParentPid = 0
        try {
            $pp = [int](Get-CimInstance Win32_Process -Filter "ProcessId = $PID").ParentProcessId
            $pn = (Get-Process -Id $pp -ErrorAction Stop).ProcessName
            if ($script:ConsoleHosts -contains $pn.ToLowerInvariant()) { $script:ParentPid = $pp }   # not Explorer (Lock In.exe)
        } catch { }
    }
    foreach ($w in [LockInNative]::AppWindows()) {
        if ($w.Pid -eq $PID -or $w.Pid -eq $script:ParentPid) { continue }
        if (-not $info.ContainsKey($w.Pid)) {
            $p = Get-Process -Id $w.Pid -ErrorAction SilentlyContinue
            $info[$w.Pid] = if ($p) { @{ Name = $p.ProcessName; Path = $p.Path } } else { $null }
        }
        $i = $info[$w.Pid]
        if (-not $i) { continue }
        $name = $i.Name
        if ($script:ExtraAllowed -contains $name) { continue }
        if ($script:Protected -contains $name) { continue }
        # A console window while Emergency Unlock runs is the way out: leave it alone.
        if ($script:ConsoleHosts -contains $name.ToLowerInvariant()) {
            if ($null -eq $emergency) { $emergency = Test-EmergencyRunning }
            if ($emergency) { continue }
        }
        $ok = $false
        foreach ($a in $script:AllowedApps) { if (Test-AppMatch $a $name $i.Path) { $ok = $true; break } }
        if ($ok) { continue }
        # Explorer: only close File Explorer folder windows, never the desktop / Run box / shell.
        if ($name -eq 'explorer' -and $w.Class -ne 'CabinetWClass') { continue }
        [pscustomobject]@{ Handle = $w.Handle; Pid = $w.Pid; Name = $name; Title = $w.Title; Class = $w.Class; Path = $i.Path }
    }
}

# ------------------------------------------------------------------ look
if (-not ('LockInGlow' -as [type])) {
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class LockInGlow {
    static void BoxPass(float[] a, float[] tmp, int w, int h, int r) {
        float n = 2 * r + 1;
        for (int y = 0; y < h; y++) {               // horizontal
            float sum = 0; int row = y * w;
            for (int x = -r; x <= r; x++) sum += a[row + Math.Min(w - 1, Math.Max(0, x))];
            for (int x = 0; x < w; x++) {
                tmp[row + x] = sum / n;
                sum += a[row + Math.Min(w - 1, x + r + 1)] - a[row + Math.Max(0, x - r)];
            }
        }
        for (int x = 0; x < w; x++) {               // vertical
            float sum = 0;
            for (int y = -r; y <= r; y++) sum += tmp[Math.Min(h - 1, Math.Max(0, y)) * w + x];
            for (int y = 0; y < h; y++) {
                a[y * w + x] = sum / n;
                sum += tmp[Math.Min(h - 1, y + r + 1) * w + x] - tmp[Math.Max(0, y - r) * w + x];
            }
        }
    }

    // Soft white glow for a text path, at 1/down resolution (stretch it back up when drawing).
    public static Bitmap Make(GraphicsPath path, int W, int H, int down, int[] radii, float[] strengths) {
        int w = W / down, h = H / down;
        var mask = new float[w * h];
        using (var bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb))
        using (var g = Graphics.FromImage(bmp)) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.Black);
            g.ScaleTransform(1f / down, 1f / down);
            g.FillPath(Brushes.White, path);
            var d = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            var px = new byte[d.Stride * h];
            Marshal.Copy(d.Scan0, px, 0, px.Length);
            bmp.UnlockBits(d);
            for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) mask[y * w + x] = px[y * d.Stride + x * 4 + 2] / 255f;
        }
        var acc = new float[w * h]; var tmp = new float[w * h]; var b = new float[w * h];
        for (int i = 0; i < radii.Length; i++) {
            Array.Copy(mask, b, mask.Length);
            for (int k = 0; k < 3; k++) BoxPass(b, tmp, w, h, radii[i]);   // 3 box blurs ~ gaussian
            for (int j = 0; j < acc.Length; j++) acc[j] += b[j] * strengths[i];
        }
        var outBmp = new Bitmap(w, h, PixelFormat.Format32bppArgb);
        var od = outBmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        var op = new byte[od.Stride * h];
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            int a = (int)(Math.Min(1f, acc[y * w + x]) * 255);
            int o = y * od.Stride + x * 4;
            op[o] = 255; op[o + 1] = 255; op[o + 2] = 255; op[o + 3] = (byte)a;
        }
        Marshal.Copy(op, 0, od.Scan0, op.Length);
        outBmp.UnlockBits(od);
        return outBmp;
    }
}
"@
}

function New-LockInWallpaper {
    # Black background, "LOCK IN." in big crisp white letters with a soft white glow.
    Add-Type -AssemblyName System.Drawing
    $W = 3840; $H = 2160
    $family = New-Object System.Drawing.FontFamily 'Segoe UI Black'
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddString('LOCK IN.', $family, 0, 300, (New-Object System.Drawing.RectangleF 0, -60, $W, $H), $sf)

    $bmp = New-Object System.Drawing.Bitmap $W, $H
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Black)

    # Glow strength lives here: radii (at 1/4 size) and how bright each layer is.
    $glow = [LockInGlow]::Make($path, $W, $H, 4, [int[]]@(4, 14, 40), [single[]]@(0.55, 0.6, 0.45))
    $g.InterpolationMode = 'HighQualityBicubic'
    $g.DrawImage($glow, (New-Object System.Drawing.Rectangle 0, 0, $W, $H))
    $glow.Dispose()

    $g.FillPath([System.Drawing.Brushes]::White, $path)
    $g.Dispose()
    $bmp.Save($script:WallpaperPng, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $script:WallpaperPng
}

function Set-Wallpaper($path) {
    # SPI_SETDESKWALLPAPER, update ini + broadcast
    [LockInNative]::SystemParametersInfo(0x14, 0, $path, 3) | Out-Null
}

function Set-ShellHidden([bool]$hidden) {
    $cmd = if ($hidden) { 0 } else { 5 }   # SW_HIDE / SW_SHOW
    foreach ($t in [LockInNative]::TaskbarWindows()) { [LockInNative]::ShowWindow($t, $cmd) | Out-Null }
    $icons = [LockInNative]::DesktopIcons()
    if ($icons -ne [IntPtr]::Zero) { [LockInNative]::ShowWindow($icons, $cmd) | Out-Null }
}

# ------------------------------------------------------------------ state
function Enable-LockInLook {
    $desk = Get-ItemProperty 'HKCU:\Control Panel\Desktop'
    $backup = Join-Path $script:DataDir 'original-wallpaper.bin'
    $transcoded = Join-Path $env:APPDATA 'Microsoft\Windows\Themes\TranscodedWallpaper'
    if (Test-Path $transcoded) { Copy-Item $transcoded $backup -Force }
    $state = [ordered]@{
        locked          = $true
        since           = (Get-Date).ToString('o')
        wallpaper       = $desk.Wallpaper
        wallpaperStyle  = $desk.WallpaperStyle
        tileWallpaper   = $desk.TileWallpaper
        backup          = if (Test-Path $backup) { $backup } else { $null }
        wallpaperEngine = $(if ($we = Get-WallpaperEngine) { $we.Path } else { $null })
    }
    # Save BEFORE changing anything, so a crash can always be undone.
    $state | ConvertTo-Json | Set-Content -Path $script:StateFile -Encoding UTF8

    $wp = New-LockInWallpaper
    Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value '10'   # Fill
    Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value '0'
    Set-Wallpaper $wp
    Set-ShellHidden $true
    if ($we = Get-WallpaperEngine) { Invoke-WallpaperEngine $we.Path 'pause' }
}

function Get-WallpaperEngine {
    Get-Process -Name 'wallpaper64', 'wallpaper32' -ErrorAction SilentlyContinue | Where-Object Path | Select-Object -First 1
}
function Invoke-WallpaperEngine([string]$exe, [string]$command) {
    if ($exe -and (Test-Path $exe)) { try { Start-Process $exe -ArgumentList '-control', $command -WindowStyle Hidden } catch { } }
}

# -KeepShellHidden: put the wallpaper back but leave the taskbar/icons hidden for now (used to fade out smoothly).
function Restore-LockInLook([switch]$KeepShellHidden) {
    if (-not $KeepShellHidden) { Set-ShellHidden $false }
    if (-not (Test-Path $script:StateFile)) { return }
    $state = Get-Content $script:StateFile -Raw | ConvertFrom-Json
    if ($null -ne $state.wallpaperStyle) { Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value "$($state.wallpaperStyle)" }
    if ($null -ne $state.tileWallpaper)  { Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value "$($state.tileWallpaper)" }
    $target = $null
    # Windows' own copy (TranscodedWallpaper) gets overwritten by the LOCK IN. image, so use our backup for that one.
    $isWindowsCopy = $state.wallpaper -like '*\Themes\TranscodedWallpaper*'
    if ($state.wallpaper -and -not $isWindowsCopy -and (Test-Path $state.wallpaper)) { $target = $state.wallpaper }
    elseif ($state.backup -and (Test-Path $state.backup)) {
        $target = Join-Path $script:DataDir 'original-wallpaper.jpg'
        Copy-Item $state.backup $target -Force
    }
    if ($target) { Set-Wallpaper $target } else { Set-Wallpaper '' }
    if ($state.wallpaperEngine) { Invoke-WallpaperEngine $state.wallpaperEngine 'play' }
    Remove-Item $script:StateFile -Force
}

function Get-LockInStats {
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $s = $null
    if (Test-Path $script:StatsFile) { try { $s = Get-Content $script:StatsFile -Raw | ConvertFrom-Json } catch {} }
    if (-not $s -or $s.date -ne $today) { $s = [pscustomobject]@{ date = $today; seconds = 0; sessions = 0; blocked = 0; totalSeconds = 0 } }
    if ($null -eq $s.totalSeconds) { $s | Add-Member totalSeconds 0 -Force }
    $s
}

function Add-LockInStats([int]$seconds, [int]$blocked) {
    $s = Get-LockInStats
    $s.seconds += $seconds; $s.sessions += 1; $s.blocked += $blocked; $s.totalSeconds += $seconds
    $s | ConvertTo-Json | Set-Content -Path $script:StatsFile -Encoding UTF8
}

function Format-Duration([double]$sec) {
    $t = [TimeSpan]::FromSeconds([math]::Max(0, $sec))
    if ($t.TotalHours -ge 1) { '{0}h {1:00}m' -f [int][math]::Floor($t.TotalHours), $t.Minutes } else { '{0}m' -f $t.Minutes }
}
