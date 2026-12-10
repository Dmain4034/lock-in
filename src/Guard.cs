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
