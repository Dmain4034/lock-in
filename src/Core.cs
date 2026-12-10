// Core.cs - Lock In's engine: settings, the app list, what gets blocked, the LOCK IN. look, saved state and stats.
// Written for the C# compiler built into Windows (C# 5), so it builds on any PC with no extra tools.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace LockIn {

public class AppEntry {
    public string Label;
    public List<string> Processes = new List<string>();
    public List<string> Dirs = new List<string>();
    public string Launch;
    public string Icon;
    [ScriptIgnore] public bool Running;

    [ScriptIgnore] public string Key { get { return Processes.Count > 0 ? Processes[0].ToLowerInvariant() : (Label ?? "").ToLowerInvariant(); } }

    public bool Matches(string name, string path) {
        foreach (var p in Processes) if (string.Equals(p, name, StringComparison.OrdinalIgnoreCase)) return true;
        if (!string.IsNullOrEmpty(path))
            foreach (var d in Dirs) if (!string.IsNullOrEmpty(d) && path.StartsWith(d + "\\", StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }
}

public class BlockedWindow {
    public IntPtr Handle; public uint Pid; public string Name; public string Title; public string Class; public string Path;
}

public class Stats {
    public string date; public int seconds; public int sessions; public int blocked; public long totalSeconds;
    public int streak; public string lastDay; public int best;
}

public class Settings {
    public int minutes = 50;
}

public static class Core {
    public const string AppVersion = "1.0.0";
    public const string UpdateRepo = "Dmain4034/lock-in";
    public const string UnlockPhrase = "i am done locking in";

    // First-run defaults (matched against app names).
    static readonly string[] DefaultApps = { "^Claude$", "^Spotify$", "^Opera GX" };
    // Always allowed: Task Manager (the way out) and the Snipping Tool.
    public static readonly string[] ExtraAllowed = { "Taskmgr", "SnippingTool", "ScreenClippingHost", "ScreenSketch" };
    // Never touched: Windows shell pieces, security, sign-in screens.
    public static readonly string[] Protected = {
        "dwm","csrss","winlogon","LogonUI","LockApp","ShellExperienceHost","StartMenuExperienceHost",
        "SearchHost","SearchApp","SearchUI","TextInputHost","ShellHost","sihost","ctfmon","svchost",
        "SecurityHealthSystray","SecHealthUI","smartscreen","consent","fontdrvhost","Widgets","WidgetBoard",
        "PhoneExperienceHost","CredentialUIBroker","UserOOBEBroker"
    };
    // Windows closed but never killed (killing them breaks Windows).
    public static readonly string[] CloseOnly = { "explorer", "ApplicationFrameHost" };
    public static readonly string[] ConsoleHosts = { "windowsterminal", "openconsole", "conhost", "cmd", "powershell", "pwsh" };

    public static string Version {
        get { var v = Environment.GetEnvironmentVariable("LOCKIN_TEST_VERSION"); return string.IsNullOrEmpty(v) ? AppVersion : v; }
    }

    // ------------------------------------------------------------------ paths
    public static readonly string ExeDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
    public static readonly string DataDir = InitDataDir();
    public static string StateFile { get { return Path.Combine(DataDir, "state.json"); } }
    public static string StatsFile { get { return Path.Combine(DataDir, "stats.json"); } }
    public static string AllowedFile { get { return Path.Combine(DataDir, "allowed.json"); } }
    public static string SettingsFile { get { return Path.Combine(DataDir, "settings.json"); } }
    public static string WallpaperPng { get { return Path.Combine(DataDir, "lockin-wallpaper.png"); } }
    public static string BlockLog { get { return Path.Combine(DataDir, "blocked.log"); } }

    static string InitDataDir() {
        // LOCKIN_DATA lets tests use a throwaway folder.
        string d = Environment.GetEnvironmentVariable("LOCKIN_DATA");
        if (string.IsNullOrEmpty(d)) d = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "LockIn");
        bool fresh = !Directory.Exists(d);
        Directory.CreateDirectory(d);
        if (fresh) {
            // Coming from the PowerShell version: bring your apps and stats along.
            foreach (var old in new[] { Path.Combine(ExeDir, "app", "data"), Path.Combine(ExeDir, "data") }) {
                if (!Directory.Exists(old)) continue;
                foreach (var f in new[] { "allowed.json", "stats.json" }) {
                    try { if (File.Exists(Path.Combine(old, f))) File.Copy(Path.Combine(old, f), Path.Combine(d, f), true); } catch { }
                }
                break;
            }
        }
        return d;
    }

    public static void LogError(string where, object what) {
        try { File.AppendAllText(Path.Combine(DataDir, "error.log"), DateTime.Now.ToString("s") + " " + where + ": " + what + Environment.NewLine); } catch { }
    }

    // ------------------------------------------------------------------ json
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
    public static T Load<T>(string file) where T : class {
        try { if (File.Exists(file)) return Json.Deserialize<T>(File.ReadAllText(file)); } catch { }
        return null;
    }
    public static void Save(string file, object o) { File.WriteAllText(file, Json.Serialize(o), new UTF8Encoding(false)); }
    public static Dictionary<string, object> LoadDict(string file) { return Load<Dictionary<string, object>>(file); }

    // ------------------------------------------------------------------ processes
    static readonly Dictionary<uint, Tuple<string, string>> procCache = new Dictionary<uint, Tuple<string, string>>();

    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int flags, StringBuilder sb, ref int size);

    public static string ProcessPath(uint pid) {
        IntPtr h = OpenProcess(0x1000, false, pid);
        if (h == IntPtr.Zero) return null;
        try { var sb = new StringBuilder(1024); int n = sb.Capacity; return QueryFullProcessImageName(h, 0, sb, ref n) ? sb.ToString() : null; }
        finally { CloseHandle(h); }
    }

    // (name, path) of a process; name without .exe like PowerShell's ProcessName. Null if it's gone.
    public static Tuple<string, string> ProcInfo(uint pid, Dictionary<uint, Tuple<string, string>> cache) {
        Tuple<string, string> r;
        if (cache != null && cache.TryGetValue(pid, out r)) return r;
        r = null;
        string path = ProcessPath(pid);
        if (!string.IsNullOrEmpty(path)) r = Tuple.Create(Path.GetFileNameWithoutExtension(path), path);
        else { try { using (var p = Process.GetProcessById((int)pid)) r = Tuple.Create(p.ProcessName, (string)null); } catch { } }
        if (cache != null) cache[pid] = r;
        return r;
    }

    public static void Kill(uint pid) { try { using (var p = Process.GetProcessById((int)pid)) p.Kill(); } catch { } }

    // ------------------------------------------------------------------ apps
    public static List<AppEntry> AllowedApps = new List<AppEntry>();
    public static bool FirstRun;

    static bool UsableDir(string d) {
        if (string.IsNullOrEmpty(d)) return false;
        d = d.TrimEnd('\\');
        string sys = Environment.GetEnvironmentVariable("SystemRoot") ?? @"C:\Windows";
        if (d.StartsWith(sys, StringComparison.OrdinalIgnoreCase)) return false;
        string la = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string pf = Environment.GetEnvironmentVariable("ProgramFiles") ?? "";
        var broad = new[] {
            pf, Environment.GetEnvironmentVariable("ProgramFiles(x86)"), la,
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            Path.Combine(la, "Programs"), Environment.GetEnvironmentVariable("SystemDrive"), Path.Combine(pf, "WindowsApps")
        };
        foreach (var b in broad) if (!string.IsNullOrEmpty(b) && string.Equals(b.TrimEnd('\\'), d, StringComparison.OrdinalIgnoreCase)) return false;
        return true;
    }

    static AppEntry NewEntry(string label, string proc, string dir, string launch, string icon) {
        var e = new AppEntry { Label = label, Launch = launch, Icon = icon };
        e.Processes.Add(proc);
        if (UsableDir(dir)) e.Dirs.Add(dir.TrimEnd('\\'));
        return e;
    }

    // Every app you could pick: Start menu shortcuts, Store apps, and whatever is open right now.
    public static List<AppEntry> GetCatalog() {
        var byProc = new Dictionary<string, AppEntry>(StringComparer.OrdinalIgnoreCase);
        var order = new List<AppEntry>();
        Action<AppEntry> add = e => {
            string k = e.Key;
            if (Protected.Contains(e.Processes[0], StringComparer.OrdinalIgnoreCase) || k == "explorer" || k == "applicationframehost") return;
            if (!byProc.ContainsKey(k)) { byProc[k] = e; order.Add(e); }
        };
        string sys = Environment.GetEnvironmentVariable("SystemRoot") ?? @"C:\Windows";

        // 1) Start menu shortcuts.
        try {
            var junk = new Regex("uninstall|help|readme|read me|documentation|website|release notes|license|manual|support|changelog|safe mode|crash|repair|report", RegexOptions.IgnoreCase);
            dynamic ws = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
            var roots = new[] {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonStartMenu), "Programs"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.StartMenu), "Programs")
            };
            foreach (var root in roots) {
                if (!Directory.Exists(root)) continue;
                string[] links;
                try { links = Directory.GetFiles(root, "*.lnk", SearchOption.AllDirectories); } catch { continue; }
                foreach (var lnk in links) {
                    string baseName = Path.GetFileNameWithoutExtension(lnk);
                    if (junk.IsMatch(baseName)) continue;
                    string target, args;
                    try { dynamic sc = ws.CreateShortcut(lnk); target = sc.TargetPath; args = sc.Arguments; } catch { continue; }
                    if (string.IsNullOrEmpty(target) || !target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)
                        || target.StartsWith(sys, StringComparison.OrdinalIgnoreCase) || !File.Exists(target)) continue;
                    string dir = Path.GetDirectoryName(target), procExe = Path.GetFileName(target), icon = target;
                    // Discord-style apps: the shortcut runs Update.exe, which starts the real app.
                    var m = Regex.Match(args ?? "", "--processStart\\s+\"?([^\"\\s]+)");
                    if (procExe.Equals("Update.exe", StringComparison.OrdinalIgnoreCase) && m.Success) {
                        procExe = m.Groups[1].Value;
                        try {
                            var real = Directory.GetFiles(dir, procExe, SearchOption.AllDirectories).OrderByDescending(File.GetLastWriteTime).FirstOrDefault();
                            if (real != null) icon = real;
                        } catch { }
                    }
                    add(NewEntry(baseName, Path.GetFileNameWithoutExtension(procExe), dir, lnk, icon));
                }
            }
        } catch (Exception ex) { LogError("catalog shortcuts", ex.Message); }

        // 2) Store / MSIX apps (Claude, Calculator...): everything in the Start menu's app list with an app ID.
        try {
            foreach (var s in StartApps()) {
                string aumid = s.Item2;
                int bang = aumid.IndexOf('!');
                if (bang < 0) continue;
                string pfn = aumid.Substring(0, bang), appId = aumid.Substring(bang + 1);
                string loc = PackageFolder(pfn);
                if (loc == null) continue;
                string exe = ManifestExe(loc, appId);
                if (exe == null) continue;
                add(NewEntry(s.Item1, Path.GetFileNameWithoutExtension(exe), loc, "shell:AppsFolder\\" + aumid, Path.Combine(loc, exe)));
            }
        } catch (Exception ex) { LogError("catalog store apps", ex.Message); }

        // 3) Whatever has a window open right now.
        uint me = (uint)Process.GetCurrentProcess().Id;
        var cache = new Dictionary<uint, Tuple<string, string>>();
        foreach (var w in LockInNative.AppWindows()) {
            if (w.Pid == me) continue;
            var info = ProcInfo(w.Pid, cache);
            if (info == null) continue;
            AppEntry known;
            if (byProc.TryGetValue(info.Item1, out known)) { known.Running = true; continue; }
            if (info.Item2 == null) continue;
            string label = null;
            try { label = FileVersionInfo.GetVersionInfo(info.Item2).FileDescription; } catch { }
            if (string.IsNullOrWhiteSpace(label)) label = info.Item1;
            var e = NewEntry(label.Trim(), info.Item1, Path.GetDirectoryName(info.Item2), info.Item2, info.Item2);
            e.Running = true;
            add(e);
        }
        return order;
    }

    // (name, app user model ID) of everything in the Start menu's "All apps" list.
    static List<Tuple<string, string>> StartApps() {
        var list = new List<Tuple<string, string>>();
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application"));
        dynamic folder = shell.NameSpace("shell:AppsFolder");
        if (folder == null) return list;
        foreach (dynamic item in folder.Items()) {
            try { list.Add(Tuple.Create((string)item.Name, (string)item.Path)); } catch { }
        }
        return list;
    }

    // Install folder of a Store app, from its package family name (Name_PublisherId).
    static Dictionary<string, string> pkgFolders;
    static string PackageFolder(string pfn) {
        if (pkgFolders == null) {
            pkgFolders = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages")) {
                if (k != null) foreach (var full in k.GetSubKeyNames()) {
                    // Full name: Name_Version_Arch_ResourceId_PublisherId
                    var parts = full.Split('_');
                    if (parts.Length < 5) continue;
                    string fam = parts[0] + "_" + parts[parts.Length - 1];
                    using (var sk = k.OpenSubKey(full)) {
                        var root = sk == null ? null : sk.GetValue("PackageRootFolder") as string;
                        if (root == null || !Directory.Exists(root)) continue;
                        string prev;
                        // Several versions installed: keep the newest folder.
                        if (!pkgFolders.TryGetValue(fam, out prev) || Directory.GetLastWriteTime(root) > Directory.GetLastWriteTime(prev)) pkgFolders[fam] = root;
                    }
                }
            }
        }
        string f;
        return pkgFolders.TryGetValue(pfn, out f) ? f : null;
    }

    static string ManifestExe(string folder, string appId) {
        try {
            string xml = File.ReadAllText(Path.Combine(folder, "AppxManifest.xml"));
            var m = Regex.Match(xml, "<Application\\b[^>]*\\bId=\"" + Regex.Escape(appId) + "\"[^>]*>", RegexOptions.IgnoreCase);
            if (!m.Success) return null;
            var e = Regex.Match(m.Value, "\\bExecutable=\"([^\"]+)\"", RegexOptions.IgnoreCase);
            if (!e.Success || e.Groups[1].Value.Contains("$")) return null;
            return e.Groups[1].Value;
        } catch { return null; }
    }

    public static void SaveAllowed() { Save(AllowedFile, AllowedApps); }

    public static void LoadAllowed() {
        try {
            if (File.Exists(AllowedFile)) {
                var raw = Json.DeserializeObject(File.ReadAllText(AllowedFile));
                var list = new List<AppEntry>();
                // PowerShell saved one app as a single object instead of a list.
                var items = raw as object[];
                if (items == null && raw is Dictionary<string, object>) items = new object[] { raw };
                if (items != null) {
                    foreach (Dictionary<string, object> d in items.OfType<Dictionary<string, object>>()) {
                        var a = new AppEntry { Label = Str(d, "Label"), Launch = Str(d, "Launch"), Icon = Str(d, "Icon") };
                        a.Processes = StrList(d, "Processes");
                        a.Dirs = StrList(d, "Dirs");
                        if (a.Processes.Count > 0) list.Add(a);
                    }
                    AllowedApps = list;
                    return;
                }
            }
        } catch (Exception ex) { LogError("allowed apps", ex.Message); }
        // First run: start with Claude, Spotify and Opera GX if they're installed; the home screen opens the picker.
        FirstRun = true;
        var cat = GetCatalog();
        AllowedApps = new List<AppEntry>();
        foreach (var pat in DefaultApps) {
            var hit = cat.FirstOrDefault(c => Regex.IsMatch(c.Label ?? "", pat, RegexOptions.IgnoreCase));
            if (hit != null) AllowedApps.Add(hit);
        }
        SaveAllowed();
    }

    static string Str(Dictionary<string, object> d, string k) { object v; return d.TryGetValue(k, out v) && v != null ? v.ToString() : null; }
    static List<string> StrList(Dictionary<string, object> d, string k) {
        object v; var r = new List<string>();
        if (!d.TryGetValue(k, out v) || v == null) return r;
        var arr = v as System.Collections.IEnumerable;
        if (v is string || arr == null) { r.Add(v.ToString()); return r; }
        foreach (var x in arr) if (x != null && x.ToString() != "") r.Add(x.ToString());
        return r;
    }

    // Bring an allowed app to the front, or start it.
    public static void OpenApp(AppEntry app) {
        var cache = new Dictionary<uint, Tuple<string, string>>();
        foreach (var w in LockInNative.AppWindows()) {
            var i = ProcInfo(w.Pid, cache);
            if (i != null && app.Matches(i.Item1, i.Item2)) {
                if (LockInNative.IsIconic(w.Handle)) LockInNative.ShowWindow(w.Handle, 9);
                LockInNative.SetForegroundWindow(w.Handle);
                return;
            }
        }
        if (string.IsNullOrEmpty(app.Launch)) return;
        // Through Explorer, exactly like clicking it in the Start menu.
        try { Process.Start("explorer.exe", app.Launch.StartsWith("shell:") ? app.Launch : "\"" + app.Launch + "\""); }
        catch (Exception ex) { LogError("open app", ex.Message); }
    }

    // ------------------------------------------------------------------ blocking
    public static bool EmergencyRunning() {
        try { return Process.GetProcessesByName("Emergency Unlock").Length > 0; } catch { return false; }
    }

    // Windows that would get closed right now.
    public static List<BlockedWindow> GetBlockedWindows() {
        var list = new List<BlockedWindow>();
        uint me = (uint)Process.GetCurrentProcess().Id;
        var cache = new Dictionary<uint, Tuple<string, string>>();
        bool? emergency = null;
        foreach (var w in LockInNative.AppWindows()) {
            if (w.Pid == me) continue;
            var i = ProcInfo(w.Pid, cache);
            if (i == null) continue;
            string name = i.Item1;
            if (ExtraAllowed.Contains(name, StringComparer.OrdinalIgnoreCase) || Protected.Contains(name, StringComparer.OrdinalIgnoreCase)) continue;
            // A console window while Emergency Unlock runs could be the way out: leave it alone.
            if (ConsoleHosts.Contains(name.ToLowerInvariant())) {
                if (!emergency.HasValue) emergency = EmergencyRunning();
                if (emergency.Value) continue;
            }
            if (AllowedApps.Any(a => a.Matches(name, i.Item2))) continue;
            // Explorer: only File Explorer folder windows, never the desktop / Run box / shell.
            if (name.Equals("explorer", StringComparison.OrdinalIgnoreCase) && w.Class != "CabinetWClass") continue;
            list.Add(new BlockedWindow { Handle = w.Handle, Pid = w.Pid, Name = name, Title = w.Title, Class = w.Class, Path = i.Item2 });
        }
        return list;
    }

    // ------------------------------------------------------------------ look
    public static string MakeWallpaper() {
        // Black, "LOCK IN." in big crisp white letters with a soft white glow.
        const int W = 3840, H = 2160;
        using (var family = new FontFamily("Segoe UI Black"))
        using (var sf = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
        using (var path = new GraphicsPath())
        using (var bmp = new Bitmap(W, H)) {
            path.AddString("LOCK IN.", family, 0, 300, new RectangleF(0, -60, W, H), sf);
            using (var g = Graphics.FromImage(bmp)) {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Black);
                using (var glow = LockInGlow.Make(path, W, H, 4, new[] { 4, 14, 40 }, new[] { 0.55f, 0.6f, 0.45f })) {
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.DrawImage(glow, new Rectangle(0, 0, W, H));
                }
                g.FillPath(Brushes.White, path);
            }
            bmp.Save(WallpaperPng, ImageFormat.Png);
        }
        return WallpaperPng;
    }

    public static void SetWallpaper(string path) { LockInNative.SystemParametersInfo(0x14, 0, path ?? "", 3); }

    public static void SetShellHidden(bool hidden) {
        int cmd = hidden ? 0 : 5;
        foreach (var t in LockInNative.TaskbarWindows()) LockInNative.ShowWindow(t, cmd);
        var icons = LockInNative.DesktopIcons();
        if (icons != IntPtr.Zero) LockInNative.ShowWindow(icons, cmd);
    }

    static string WallpaperEnginePath() {
        foreach (var n in new[] { "wallpaper64", "wallpaper32" }) {
            foreach (var p in Process.GetProcessesByName(n)) {
                try { string path = ProcessPath((uint)p.Id); if (!string.IsNullOrEmpty(path)) return path; } catch { } finally { p.Dispose(); }
            }
        }
        return null;
    }
    static void WallpaperEngine(string exe, string command) {
        if (string.IsNullOrEmpty(exe) || !File.Exists(exe)) return;
        try { Process.Start(new ProcessStartInfo(exe, "-control " + command) { WindowStyle = ProcessWindowStyle.Hidden, UseShellExecute = false }); } catch { }
    }

    const string DesktopKey = @"Control Panel\Desktop";

    public static void EnableLook() {
        string backup = Path.Combine(DataDir, "original-wallpaper.bin");
        string transcoded = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Windows\Themes\TranscodedWallpaper");
        try { if (File.Exists(transcoded)) File.Copy(transcoded, backup, true); } catch { }
        var state = new Dictionary<string, object>();
        using (var k = Registry.CurrentUser.OpenSubKey(DesktopKey)) {
            state["locked"] = true;
            state["since"] = DateTime.Now.ToString("o");
            state["wallpaper"] = k.GetValue("Wallpaper") as string;
            state["wallpaperStyle"] = k.GetValue("WallpaperStyle") as string;
            state["tileWallpaper"] = k.GetValue("TileWallpaper") as string;
        }
        state["backup"] = File.Exists(backup) ? backup : null;
        state["wallpaperEngine"] = WallpaperEnginePath();
        // Saved BEFORE changing anything, so a crash can always be undone.
        Save(StateFile, state);

        string wp = MakeWallpaper();
        using (var k = Registry.CurrentUser.OpenSubKey(DesktopKey, true)) { k.SetValue("WallpaperStyle", "10"); k.SetValue("TileWallpaper", "0"); }
        SetWallpaper(wp);
        SetShellHidden(true);
        WallpaperEngine(state["wallpaperEngine"] as string, "pause");
    }

    // keepShellHidden: put the wallpaper back but leave the taskbar/icons hidden for now (for a smooth fade out).
    public static void RestoreLook(bool keepShellHidden) {
        if (!keepShellHidden) SetShellHidden(false);
        var state = LoadDict(StateFile);
        if (state == null) { if (File.Exists(StateFile)) File.Delete(StateFile); return; }
        Func<string, string> s = key => { object v; return state.TryGetValue(key, out v) && v != null ? v.ToString() : null; };
        using (var k = Registry.CurrentUser.OpenSubKey(DesktopKey, true)) {
            if (s("wallpaperStyle") != null) k.SetValue("WallpaperStyle", s("wallpaperStyle"));
            if (s("tileWallpaper") != null) k.SetValue("TileWallpaper", s("tileWallpaper"));
        }
        string wp = s("wallpaper"), backup = s("backup"), target = null;
        // Windows' own copy (TranscodedWallpaper) was overwritten by the LOCK IN. image, so use our backup for that one.
        bool windowsCopy = wp != null && wp.IndexOf(@"\Themes\TranscodedWallpaper", StringComparison.OrdinalIgnoreCase) >= 0;
        if (!string.IsNullOrEmpty(wp) && !windowsCopy && File.Exists(wp)) target = wp;
        else if (!string.IsNullOrEmpty(backup) && File.Exists(backup)) {
            target = Path.Combine(DataDir, "original-wallpaper.jpg");
            File.Copy(backup, target, true);
        }
        SetWallpaper(target ?? "");
        WallpaperEngine(s("wallpaperEngine"), "play");
        File.Delete(StateFile);
    }

    // ------------------------------------------------------------------ stats & settings
    public static Stats GetStats() {
        string today = DateTime.Today.ToString("yyyy-MM-dd");
        var s = Load<Stats>(StatsFile) ?? new Stats();
        if (s.date != today) { s.date = today; s.seconds = 0; s.sessions = 0; s.blocked = 0; }
        // A streak survives until a whole day goes by with no session.
        string yesterday = DateTime.Today.AddDays(-1).ToString("yyyy-MM-dd");
        if (s.lastDay != today && s.lastDay != yesterday) s.streak = 0;
        return s;
    }

    public static Stats AddStats(int seconds, int blocked) {
        var s = GetStats();
        string today = DateTime.Today.ToString("yyyy-MM-dd");
        s.seconds += seconds; s.sessions += 1; s.blocked += blocked; s.totalSeconds += seconds;
        if (s.lastDay != today) { s.streak = s.streak + 1; s.lastDay = today; }
        s.best = Math.Max(s.best, s.streak);
        Save(StatsFile, s);
        return s;
    }

    public static Settings GetSettings() { return Load<Settings>(SettingsFile) ?? new Settings(); }
    public static void SaveSettings(Settings s) { try { Save(SettingsFile, s); } catch { } }

    public static string FormatDuration(double sec) {
        var t = TimeSpan.FromSeconds(Math.Max(0, sec));
        return t.TotalHours >= 1 ? string.Format("{0}h {1:00}m", (int)Math.Floor(t.TotalHours), t.Minutes) : string.Format("{0}m", t.Minutes);
    }

    public static string FormatClock(TimeSpan t) {
        if (t.TotalSeconds < 0) t = TimeSpan.Zero;
        return t.TotalHours >= 1 ? string.Format("{0}:{1:00}:{2:00}", (int)Math.Floor(t.TotalHours), t.Minutes, t.Seconds)
                                 : string.Format("{0:00}:{1:00}", (int)Math.Floor(t.TotalMinutes), t.Seconds);
    }
}
}
