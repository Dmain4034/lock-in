// Lock In.exe: the app. Runs Lock In's scripts (in the "app" folder next to it) inside this
// process with the PowerShell engine that ships with Windows; no powershell.exe, no console.
//   Lock In.exe                    the app
//   Lock In.exe --now-playing      just the music widget
//   Lock In.exe --emergency        unlock and put everything back
//   Lock In.exe -DryRun ...        anything else is passed on to LockIn.ps1
using System;
using System.Collections.Generic;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Threading;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("Lock In")]
[assembly: System.Reflection.AssemblyProduct("Lock In")]
[assembly: System.Reflection.AssemblyDescription("One-button focus mode for Windows")]
[assembly: System.Reflection.AssemblyVersion("2.0.0.0")]
[assembly: System.Reflection.AssemblyFileVersion("2.0.0.0")]

static class LockInApp {
    [STAThread]
    static int Main(string[] argv) {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string app = Path.Combine(dir, "app");
        string script = "LockIn.ps1";
        // A copy named "Emergency Unlock.exe" (easy to find from Task Manager > Run new task).
        string me = Path.GetFileNameWithoutExtension(System.Diagnostics.Process.GetCurrentProcess().MainModule.FileName).ToLowerInvariant();
        if (me.Contains("emergency")) script = "Emergency-Unlock.ps1";
        var rest = new List<string>();
        foreach (var a in argv) {
            if (a == "--now-playing") script = "NowPlaying.ps1";
            else if (a == "--emergency") script = "Emergency-Unlock.ps1";
            else rest.Add(a);
        }
        string path = Path.Combine(app, script);
        if (!File.Exists(path)) {
            MessageBox.Show("Lock In's files are missing (" + script + ").\nTry reinstalling Lock In.", "Lock In", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }

        try {
            var iss = InitialSessionState.CreateDefault();
            iss.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;   // only for this app's own scripts
            iss.ApartmentState = ApartmentState.STA;                             // WPF needs STA
            iss.ThreadOptions = PSThreadOptions.UseCurrentThread;
            using (var rs = RunspaceFactory.CreateRunspace(iss)) {
                rs.Open();
                using (var ps = PowerShell.Create()) {
                    ps.Runspace = rs;
                    ps.AddCommand(path);
                    // "-Name value" / "-Switch" arguments for LockIn.ps1.
                    for (int i = 0; i < rest.Count; i++) {
                        string a = rest[i];
                        if (!a.StartsWith("-")) continue;
                        string name = a.TrimStart('-');
                        if (i + 1 < rest.Count && !rest[i + 1].StartsWith("-")) { ps.AddParameter(name, rest[i + 1]); i++; }
                        else ps.AddParameter(name, true);
                    }
                    ps.Invoke();
                    if (ps.HadErrors) {
                        foreach (var e in ps.Streams.Error) Log(app, e.ToString());
                    }
                }
            }
        }
        catch (Exception ex) {
            if (ex is ExitException || ex.InnerException is ExitException) return 0;   // the script called exit
            Log(app, ex.ToString());
            MessageBox.Show("Lock In ran into a problem and closed.\n\n" + ex.Message, "Lock In", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return 1;
        }
        return 0;
    }

    static void Log(string app, string text) {
        try {
            string d = Path.Combine(app, "data");
            Directory.CreateDirectory(d);
            File.AppendAllText(Path.Combine(d, "error.log"), DateTime.Now.ToString("s") + " app: " + text + Environment.NewLine);
        } catch { }
    }
}
