// Program.cs - Lock In's entry point.
//   Lock In.exe                    the app
//   Lock In.exe --now-playing      just the music widget
//   Lock In.exe --emergency        stop Lock In and put the taskbar / wallpaper back (also: any copy named "Emergency Unlock.exe")
//   -DryRun                        test mode: shows everything but never closes apps or changes the wallpaper / taskbar
//   -AutoLock [-Minutes N]         lock in right away (0 = no limit)
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Windows;

[assembly: System.Reflection.AssemblyTitle("Lock In")]
[assembly: System.Reflection.AssemblyProduct("Lock In")]
[assembly: System.Reflection.AssemblyDescription("One-button focus mode for Windows")]
[assembly: System.Reflection.AssemblyVersion("1.0.0.0")]
[assembly: System.Reflection.AssemblyFileVersion("1.0.0.0")]

namespace LockIn {

static class Program {
    [STAThread]
    static int Main(string[] args) {
        string me = Path.GetFileNameWithoutExtension(Process.GetCurrentProcess().MainModule.FileName).ToLowerInvariant();
        var opt = new Options();
        string mode = me.Contains("emergency") ? "emergency" : "app";
        for (int i = 0; i < args.Length; i++) {
            string a = args[i].TrimStart('-').ToLowerInvariant();
            if (a == "now-playing") mode = "music";
            else if (a == "emergency") mode = "emergency";
            else if (a == "dryrun") opt.DryRun = true;
            else if (a == "autolock") opt.AutoLock = true;
            else if (a == "minutes" && i + 1 < args.Length) { int m; if (int.TryParse(args[++i], out m)) opt.Minutes = m; }
        }

        AppDomain.CurrentDomain.UnhandledException += (s, e) => Core.LogError("crash", e.ExceptionObject);
        try {
            if (mode == "emergency") return Emergency();
            if (mode == "music") return MusicOnly();
            return RunApp(opt);
        } catch (Exception ex) {
            Core.LogError("app", ex);
            System.Windows.Forms.MessageBox.Show("Lock In ran into a problem and closed.\n\n" + ex.Message, "Lock In");
            return 1;
        }
    }

    static int RunApp(Options opt) {
        bool created;
        using (var mutex = new Mutex(true, "Local\\LockInApp", out created)) {
            if (!created) return 0;   // one copy at a time
            // Last session crashed or the PC was shut down while locked? Put things back first.
            if (!opt.DryRun && File.Exists(Core.StateFile)) { try { Core.RestoreLook(false); } catch { } }
            Core.LoadAllowed();

            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            app.DispatcherUnhandledException += (s, e) => { Core.LogError("ui", e.Exception); e.Handled = true; };
            var c = new LockInController(opt);
            try {
                c.Run();
                app.Run();
            } finally {
                c.Cleanup();
            }
        }
        return 0;
    }

    static int MusicOnly() {
        bool created;
        using (var mutex = new Mutex(true, "Local\\LockInNowPlaying", out created)) {
            if (!created) return 0;
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            var np = new NowPlaying();
            np.CloseButton.ToolTip = "Close";
            np.CloseButton.Click += (s, e) => app.Shutdown();
            np.Show();
            app.Run();
        }
        return 0;
    }

    // Stop every other Lock In and put the taskbar, icons and wallpaper back.
    static int Emergency() {
        int self = Process.GetCurrentProcess().Id;
        foreach (var name in new[] { "Lock In", "powershell", "pwsh" }) {
            foreach (var p in Process.GetProcessesByName(name)) {
                try {
                    if (p.Id == self) continue;
                    // PowerShell: only the old script version of Lock In.
                    if (name != "Lock In" && !CommandLine(p.Id).Contains("LockIn.ps1")) continue;
                    p.Kill();
                } catch { } finally { p.Dispose(); }
            }
        }
        try { Core.RestoreLook(false); } catch (Exception ex) { Core.LogError("emergency", ex.Message); }
        Core.SetShellHidden(false);
        return 0;
    }

    static string CommandLine(int pid) {
        try {
            using (var s = new System.Management.ManagementObjectSearcher("SELECT CommandLine FROM Win32_Process WHERE ProcessId = " + pid))
                foreach (System.Management.ManagementObject o in s.Get()) return (o["CommandLine"] ?? "").ToString();
        } catch { }
        return "";
    }
}
}
