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
