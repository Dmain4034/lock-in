// MainWindow.cs - the home screen, app picker, "these will close" screen, lock bar, and the lock / unlock flow.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace LockIn {

public class Options { public bool DryRun, AutoLock; public int Minutes = -1; }

class BarItem { public AppEntry App; public Button Button; public Border Dot; public string State = ""; }

public class LockInController {
    readonly Options opt;
    readonly Window home, bar;
    readonly Dictionary<string, FrameworkElement> H = new Dictionary<string, FrameworkElement>();
    readonly Dictionary<string, FrameworkElement> B = new Dictionary<string, FrameworkElement>();
    NowPlaying music;
    List<BarItem> barItems = new List<BarItem>();
    readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
    readonly TranslateTransform barSlide = new TranslateTransform(), homeSlide = new TranslateTransform(0, 14);
    readonly uint myPid = (uint)Process.GetCurrentProcess().Id;

    bool locked, busy, allowBarClose, lastMinute;
    DateTime start; DateTime? end;
    int blocked;
    readonly Dictionary<IntPtr, DateTime> pending = new Dictionary<IntPtr, DateTime>();
    readonly HashSet<IntPtr> seen = new HashSet<IntPtr>();
    IntPtr lastFg = IntPtr.Zero;
    readonly List<Window> backdrops = new List<Window>();
    Settings settings;

    T h<T>(string n) where T : class { return H[n] as T; }
    T b<T>(string n) where T : class { return B[n] as T; }

    public LockInController(Options o) {
        opt = o;
        settings = Core.GetSettings();
        home = Ui.LoadWindow("Home.xaml");
        bar = Ui.LoadWindow("Bar.xaml");
        foreach (var n in new[] { "Root","CloseBtn","Status","D25","D50","D90","DInf","AppsPanel","LockBtn","DryRunTag","EditApps",
                                  "StatTime","StatSessions","StatBlocked","StatStreak","UpdateBar","UpdateText","UpdateNotes","UpdateNow","UpdateLater","UpdateSkip" })
            H[n] = (FrameworkElement)home.FindName(n);
        foreach (var n in new[] { "BarRoot","TimerText","ModeText","AppsBar","UnlockPanel","PhraseBox","Hint","ConfirmUnlock","CancelUnlock",
                                  "BlockedCount","LastBlocked","UnlockBtn","MusicBtn","RightPanel","RightDivider","ProgressTrack","ProgressFill" })
            B[n] = (FrameworkElement)bar.FindName(n);
        if (opt.DryRun) H["DryRunTag"].Visibility = Visibility.Visible;

        // Last session length you picked.
        var chip = settings.minutes == 25 ? "D25" : settings.minutes == 90 ? "D90" : settings.minutes == 0 ? "DInf" : "D50";
        h<RadioButton>(chip).IsChecked = true;
        foreach (var c in new[] { "D25", "D50", "D90", "DInf" }) h<RadioButton>(c).Checked += (s, e) => { settings.minutes = ChosenMinutes(); Core.SaveSettings(settings); };

        b<FrameworkElement>("BarRoot").RenderTransform = barSlide;
        UpdateAppViews();
        UpdateHomeStats();
        Wire();
        timer.Tick += (s, e) => {
            try { Enforce(); } catch (Exception ex) { Core.LogError("enforce", ex.Message); }
            try { UpdateIndicators(); } catch (Exception ex) { Core.LogError("indicators", ex.Message); }
            try { UpdateTimer(); } catch (Exception ex) { Core.LogError("timer", ex.Message); }
        };
    }

    public void Run() {
        // Opening animation: the home window fades in and drifts up a few pixels.
        home.Opacity = 0;
        h<Border>("Root").RenderTransform = homeSlide;
        home.ContentRendered += (s, e) => {
            home.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(1, 320));
            homeSlide.BeginAnimation(TranslateTransform.YProperty, Ui.Slide(14, 0, 420));
            if (opt.AutoLock) StartLockIn();
            else {
                StartUpdateCheck();
                if (Core.FirstRun) { h<TextBlock>("Status").Text = "Welcome! Pick the apps you want to keep while locked in."; ShowPicker(); }
            }
        };
        home.Show();
    }

    public void Cleanup() {
        if (locked && !opt.DryRun) { try { LockInGuard.Stop(); HideBackdrops(); Core.RestoreLook(false); } catch { } }
    }

    int ChosenMinutes() {
        if (opt.Minutes >= 0) return opt.Minutes;
        if (h<RadioButton>("D25").IsChecked == true) return 25;
        if (h<RadioButton>("D90").IsChecked == true) return 90;
        if (h<RadioButton>("DInf").IsChecked == true) return 0;
        return 50;
    }

    void Quit() { allowBarClose = true; bar.Close(); home.Close(); Application.Current.Shutdown(); }

    void Wire() {
        h<Border>("Root").MouseLeftButtonDown += (s, e) => { try { home.DragMove(); } catch { } };
        h<Button>("LockBtn").Click += (s, e) => StartLockIn();
        h<Button>("EditApps").Click += (s, e) => ShowPicker();
        h<Button>("CloseBtn").Click += (s, e) => Quit();
        // Enter = Lock In, Esc = close.
        home.KeyDown += (s, e) => {
            if (e.Key == Key.Enter) { e.Handled = true; StartLockIn(); }
            else if (e.Key == Key.Escape && !locked) Quit();
        };
        h<Button>("UpdateNow").Click += (s, e) => InstallUpdate();
        h<Button>("UpdateLater").Click += (s, e) => H["UpdateBar"].Visibility = Visibility.Collapsed;
        h<Button>("UpdateSkip").Click += (s, e) => {
            if (update != null) { try { Core.Save(Path.Combine(Core.DataDir, "update.json"), new { skipped = update.Tag }); } catch { } }
            H["UpdateBar"].Visibility = Visibility.Collapsed;
        };

        b<Button>("UnlockBtn").Click += (s, e) => ShowUnlockPrompt();
        // Keep the bar centered whenever its width changes.
        bar.SizeChanged += (s, e) => bar.Left = (SystemParameters.PrimaryScreenWidth - bar.ActualWidth) / 2;
        try {
            music = new NowPlaying();
            music.CloseButton.Click += (s, e) => music.Hide();
            b<Button>("MusicBtn").Click += (s, e) => { if (music.IsVisible) music.Hide(); else music.Show(); };
        } catch (Exception ex) { music = null; B["MusicBtn"].Visibility = Visibility.Collapsed; Core.LogError("music", ex.Message); }
        b<Button>("CancelUnlock").Click += (s, e) => HideUnlockPrompt();
        b<Button>("ConfirmUnlock").Click += (s, e) => CheckPhrase();
        var phrase = b<TextBox>("PhraseBox");
        phrase.TextChanged += (s, e) => B["Hint"].Visibility = phrase.Text.Length > 0 ? Visibility.Hidden : Visibility.Visible;
        phrase.KeyDown += (s, e) => { if (e.Key == Key.Enter) CheckPhrase(); else if (e.Key == Key.Escape) HideUnlockPrompt(); };
        // Alt+F4 does nothing while locked.
        bar.Closing += (s, e) => { if (!allowBarClose) e.Cancel = true; };
        home.Closing += (s, e) => { if (locked) e.Cancel = true; };
    }

    // ------------------------------------------------------------------ apps on the home screen and bar
    void UpdateHomeTiles() {
        var panel = h<WrapPanel>("AppsPanel");
        panel.Children.Clear();
        var apps = Core.AllowedApps;
        if (apps.Count == 0)
            panel.Children.Add(new TextBlock { Text = "Nothing. Total lockdown.", Foreground = Ui.Brush("#8C8C8C"), FontSize = 13, Margin = new Thickness(4, 4, 0, 0) });
        foreach (var a in apps) {
            panel.Children.Add(new Border {
                CornerRadius = new CornerRadius(12), Padding = new Thickness(11, 8, 11, 8), Margin = new Thickness(0, 0, 8, 8),
                Background = Ui.Brush("#0FFFFFFF"), BorderBrush = Ui.Brush("#1AFFFFFF"), BorderThickness = new Thickness(1),
                Child = Ui.AppLabel(Ui.Icon(a.Icon, a.Label, 18), a.Label, 13)
            });
        }
        h<TextBlock>("Status").Text = apps.Count == 0 ? "Everything goes dark. No apps at all."
            : apps.Count == 1 ? "Everything goes dark except the app below."
            : "Everything goes dark except the " + apps.Count + " apps below.";
    }

    void UpdateAppViews() {
        UpdateHomeTiles();
        var appsBar = b<StackPanel>("AppsBar");
        appsBar.Children.Clear();
        barItems = new List<BarItem>();
        bool compact = Core.AllowedApps.Count > 4;   // lots of apps: icons only on the bar
        foreach (var a in Core.AllowedApps) {
            var grid = new Grid();
            grid.Children.Add(Ui.AppLabel(Ui.Icon(a.Icon, a.Label, 24), compact ? null : a.Label, 13));
            var dot = new Border { Height = 3, Width = 0, CornerRadius = new CornerRadius(1.5), Background = Brushes.White,
                                   VerticalAlignment = VerticalAlignment.Bottom, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, -9) };
            grid.Children.Add(dot);
            var btn = new Button { Style = (Style)bar.FindResource("AppBtn"), ToolTip = a.Label, Tag = a, Content = grid,
                                   Background = new SolidColorBrush(Color.FromArgb(0, 255, 255, 255)), RenderTransform = new TranslateTransform() };
            btn.Click += (s, e) => { if (justDragged) { justDragged = false; return; } SwitchApp((AppEntry)((Button)s).Tag); };
            btn.PreviewMouseLeftButtonDown += (s, e) => drag = new DragState { Btn = (Button)s, StartX = e.GetPosition(appsBar).X, Grab = e.GetPosition((Button)s).X };
            btn.PreviewMouseMove += (s, e) => DragMove((Button)s, e);
            btn.PreviewMouseLeftButtonUp += (s, e) => DragStop((Button)s);
            appsBar.Children.Add(btn);
            barItems.Add(new BarItem { App = a, Button = btn, Dot = dot });
        }
        bar.MaxWidth = SystemParameters.PrimaryScreenWidth - 20;
    }

    // ------------------------------------------------------------------ drag to reorder (lock bar)
    class DragState { public Button Btn; public double StartX, Grab; public bool Active; }
    DragState drag;
    bool justDragged;

    static double SlotX(UIElement el) { return LayoutInformation.GetLayoutSlot((FrameworkElement)el).X; }

    void MoveNeighbour(UIElement n, int newIndex) {
        var kids = b<StackPanel>("AppsBar").Children;
        var tt = (TranslateTransform)n.RenderTransform;
        double old = SlotX(n) + tt.X;
        kids.Remove(n); kids.Insert(newIndex, n);
        B["AppsBar"].UpdateLayout();
        tt.BeginAnimation(TranslateTransform.XProperty, Ui.Slide(old - SlotX(n), 0, 220));
    }

    void DragMove(Button s, MouseEventArgs e) {
        var d = drag;
        if (d == null || d.Btn != s || e.LeftButton != MouseButtonState.Pressed) return;
        var appsBar = b<StackPanel>("AppsBar");
        double x = e.GetPosition(appsBar).X;
        var tt = (TranslateTransform)s.RenderTransform;
        if (!d.Active) {
            if (Math.Abs(x - d.StartX) < 6) return;   // a small wiggle is still a click
            d.Active = true;
            Panel.SetZIndex(s, 10);
            s.Opacity = 0.85;
            tt.BeginAnimation(TranslateTransform.XProperty, null);
            s.CaptureMouse();
        }
        var kids = appsBar.Children;
        // Keep swapping with neighbours while the dragged icon's middle has passed theirs.
        for (int guard = 0; guard < 20; guard++) {
            int i = kids.IndexOf(s);
            double center = x - d.Grab + s.ActualWidth / 2;
            if (i < kids.Count - 1) { var n = (FrameworkElement)kids[i + 1]; if (center > SlotX(n) + n.ActualWidth / 2) { MoveNeighbour(n, i); continue; } }
            if (i > 0) { var n = (FrameworkElement)kids[i - 1]; if (center < SlotX(n) + n.ActualWidth / 2) { MoveNeighbour(n, i); continue; } }
            break;
        }
        tt.X = x - d.Grab - SlotX(s);   // the dragged icon follows the mouse
    }

    void DragStop(Button s) {
        var d = drag; drag = null;
        if (d == null || !d.Active) return;
        justDragged = true;
        // A drag that ends off the button never produces a Click, so clear the flag once this input is done.
        bar.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(() => justDragged = false));
        s.ReleaseMouseCapture();
        Panel.SetZIndex(s, 0);
        s.Opacity = 1;
        var tt = (TranslateTransform)s.RenderTransform;
        tt.BeginAnimation(TranslateTransform.XProperty, Ui.Slide(tt.X, 0, 200));
        // Save the new order.
        var order = b<StackPanel>("AppsBar").Children.Cast<Button>().ToList();
        Core.AllowedApps = order.Select(x => (AppEntry)x.Tag).ToList();
        barItems = order.Select(c => barItems.First(it => it.Button == c)).ToList();
        Core.SaveAllowed();
        UpdateHomeTiles();
    }

    // ------------------------------------------------------------------ taskbar-style switching
    List<LockInNative.Win> WindowsFor(AppEntry app, List<LockInNative.Win> wins, Dictionary<uint, Tuple<string, string>> cache) {
        return wins.Where(w => { var i = Core.ProcInfo(w.Pid, cache); return i != null && app.Matches(i.Item1, i.Item2); }).ToList();
    }

    // Click on a bar icon: open it, bring it up, or (if it's the one you're using) minimize it.
    void SwitchApp(AppEntry app) {
        var mine = WindowsFor(app, LockInNative.AppWindows(), new Dictionary<uint, Tuple<string, string>>());
        if (mine.Count == 0) { Core.OpenApp(app); return; }
        var active = mine.FirstOrDefault(w => w.Handle == lastFg);
        if (active != null && !LockInNative.IsIconic(active.Handle)) {
            LockInNative.ShowWindow(active.Handle, 6);
            lastFg = IntPtr.Zero;
        } else {
            var w = active ?? mine[0];
            if (LockInNative.IsIconic(w.Handle)) LockInNative.ShowWindow(w.Handle, 9);
            LockInNative.SetForegroundWindow(w.Handle);
            lastFg = w.Handle;
        }
        UpdateIndicators();
    }

    // Lines under the bar icons: short = open, long = the one you're using.
    void UpdateIndicators() {
        var fg = LockInNative.GetForegroundWindow();
        if (fg != IntPtr.Zero && LockInNative.PidOf(fg) != myPid) lastFg = fg;
        var wins = LockInNative.AppWindows();
        var cache = new Dictionary<uint, Tuple<string, string>>();
        foreach (var it in barItems) {
            var mine = WindowsFor(it.App, wins, cache);
            bool active = mine.Any(w => w.Handle == lastFg && !LockInNative.IsIconic(w.Handle));
            SetIndicator(it, active ? "active" : mine.Count > 0 ? "open" : "closed");
        }
    }

    void SetIndicator(BarItem it, string state) {
        if (it.State == state) return;
        it.State = state;
        double width = state == "active" ? 18 : state == "open" ? 6 : 0;
        double opacity = state == "active" ? 1 : state == "open" ? 0.55 : 0;
        byte glow = (byte)(state == "active" ? 20 : 0);
        var dur = new Duration(TimeSpan.FromMilliseconds(320));
        it.Dot.BeginAnimation(FrameworkElement.WidthProperty, new DoubleAnimation(width, dur) { EasingFunction = Ui.Ease });
        it.Dot.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(opacity, dur) { EasingFunction = Ui.Ease });
        it.Button.Background.BeginAnimation(SolidColorBrush.ColorProperty, new ColorAnimation(Color.FromArgb(glow, 255, 255, 255), dur) { EasingFunction = Ui.Ease });
    }

    // ------------------------------------------------------------------ app picker
    void ShowPicker() {
        var win = Ui.LoadWindow("Picker.xaml");
        win.Owner = home;
        Func<string, object> f = win.FindName;
        var search = (TextBox)f("Search"); var hint = (TextBlock)f("SearchHint"); var list = (StackPanel)f("List");
        var loading = (TextBlock)f("Loading"); var count = (TextBlock)f("Count");
        Action updateCount = () => {
            int n = list.Children.Cast<ToggleButton>().Count(r => r.IsChecked == true);
            count.Text = n == 0 ? "no apps · total lockdown" : n == 1 ? "1 app allowed" : n + " apps allowed";
        };
        ((Border)f("Root")).MouseLeftButtonDown += (s, e) => { try { win.DragMove(); } catch { } };
        ((Button)f("CancelBtn")).Click += (s, e) => win.Close();
        win.KeyDown += (s, e) => { if (e.Key == Key.Escape) win.Close(); };
        search.TextChanged += (s, e) => {
            string q = search.Text.Trim();
            hint.Visibility = q.Length > 0 ? Visibility.Hidden : Visibility.Visible;
            foreach (ToggleButton r in list.Children)
                r.Visibility = q.Length == 0 || ((AppEntry)r.Tag).Label.IndexOf(q, StringComparison.OrdinalIgnoreCase) >= 0 ? Visibility.Visible : Visibility.Collapsed;
        };
        // Enter in the search box ticks the first app that matches.
        search.KeyDown += (s, e) => {
            if (e.Key != Key.Enter) return;
            var first = list.Children.Cast<ToggleButton>().FirstOrDefault(r => r.Visibility == Visibility.Visible);
            if (first != null) { first.IsChecked = first.IsChecked != true; search.SelectAll(); }
        };
        ((Button)f("SaveBtn")).Click += (s, e) => {
            Core.AllowedApps = list.Children.Cast<ToggleButton>().Where(r => r.IsChecked == true).Select(r => (AppEntry)r.Tag).ToList();
            Core.SaveAllowed();
            UpdateAppViews();
            win.Close();
        };
        // Show the window first ("Finding your apps…"), then fill the list.
        win.ContentRendered += (s, e) => {
            try {
                var catalog = Core.GetCatalog();
                var selected = new HashSet<string>(Core.AllowedApps.Select(a => a.Key));
                var all = new List<AppEntry>(catalog);
                var seenKeys = new HashSet<string>(catalog.Select(c => c.Key));
                all.AddRange(Core.AllowedApps.Where(a => !seenKeys.Contains(a.Key)));
                // Checked first, then apps open right now, then A to Z.
                foreach (var c in all.OrderBy(a => selected.Contains(a.Key) ? 0 : 1).ThenBy(a => a.Running ? 0 : 1).ThenBy(a => a.Label, StringComparer.OrdinalIgnoreCase)) {
                    var content = Ui.AppLabel(Ui.Icon(c.Icon, c.Label, 24), c.Label, 14);
                    ((TextBlock)content.Children[1]).MaxWidth = 280;
                    if (c.Running) content.Children.Add(new Border {
                        CornerRadius = new CornerRadius(6), Padding = new Thickness(6, 1, 6, 1), Margin = new Thickness(8, 0, 0, 0),
                        VerticalAlignment = VerticalAlignment.Center, Background = Ui.Brush("#1FFFFFFF"),
                        Child = new TextBlock { Text = "open now", FontSize = 10, FontWeight = FontWeights.SemiBold, Foreground = Ui.Brush("#CFCFCF") }
                    });
                    var row = new ToggleButton { Style = (Style)win.FindResource("Row"), Tag = c, IsChecked = selected.Contains(c.Key), Content = content };
                    row.Checked += (x, y) => updateCount();
                    row.Unchecked += (x, y) => updateCount();
                    list.Children.Add(row);
                }
                loading.Visibility = Visibility.Collapsed;
                updateCount();
            } catch (Exception ex) { loading.Text = "Couldn't list apps: " + ex.Message; Core.LogError("picker", ex); }
            search.Focus();
        };
        win.ShowDialog();
    }

    // ------------------------------------------------------------------ "these will close" screen
    bool ConfirmClose(List<BlockedWindow> toClose) {
        bool ok = false;
        var win = Ui.LoadWindow("Confirm.xaml");
        win.Owner = home;
        var list = (StackPanel)win.FindName("List");
        var groups = toClose.GroupBy(w => w.Name, StringComparer.OrdinalIgnoreCase).ToList();
        foreach (var g in groups) {
            var w = g.First();
            string label = w.Name;
            if (w.Path != null) { try { var d = FileVersionInfo.GetVersionInfo(w.Path).FileDescription; if (!string.IsNullOrWhiteSpace(d)) label = d.Trim(); } catch { } }
            if (w.Name.Equals("explorer", StringComparison.OrdinalIgnoreCase)) label = "File Explorer";
            var content = Ui.AppLabel(Ui.Icon(w.Path, label, 22), label, 14);
            ((TextBlock)content.Children[1]).MaxWidth = 300;
            if (g.Count() > 1) content.Children.Add(new TextBlock { Text = g.Count() + " windows", FontSize = 11, Foreground = Ui.Brush("#8C8C8C"),
                                                                    VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(10, 0, 0, 0) });
            list.Children.Add(new Border { Padding = new Thickness(10, 8, 10, 8), CornerRadius = new CornerRadius(10), Child = content });
        }
        ((TextBlock)win.FindName("Sub")).Text = groups.Count == 1 ? "This app will close. Save anything you need first."
                                                                   : "These " + groups.Count + " apps will close. Save anything you need first.";
        ((Border)win.FindName("Root")).MouseLeftButtonDown += (s, e) => { try { win.DragMove(); } catch { } };
        ((Button)win.FindName("NoBtn")).Click += (s, e) => win.Close();
        ((Button)win.FindName("YesBtn")).Click += (s, e) => { ok = true; win.Close(); };
        win.KeyDown += (s, e) => { if (e.Key == Key.Escape) win.Close(); else if (e.Key == Key.Enter) { ok = true; win.Close(); } };
        win.ShowDialog();
        return ok;
    }

    // ------------------------------------------------------------------ backdrop (covers Wallpaper Engine; stays through Windows+D)
    void ShowBackdrops() {
        HideBackdrops();
        var src = new BitmapImage();
        src.BeginInit(); src.CacheOption = BitmapCacheOption.OnLoad; src.UriSource = new Uri(Core.WallpaperPng); src.EndInit(); src.Freeze();
        var handles = new List<IntPtr>();
        foreach (var scr in System.Windows.Forms.Screen.AllScreens) {
            var w = Ui.LoadWindow("Backdrop.xaml");
            ((Image)w.FindName("Img")).Source = src;
            w.Opacity = 0;   // faded in once setup is done
            w.Show();
            var hw = Ui.Handle(w);
            // Tool window (not in Alt+Tab) that never takes focus.
            LockInNative.SetStyle(hw, -20, LockInNative.GetStyle(hw, -20) | 0x80 | 0x08000000);
            var r = scr.Bounds;
            LockInNative.SetWindowPos(hw, new IntPtr(1), r.X, r.Y, r.Width, r.Height, 0x0010);
            backdrops.Add(w); handles.Add(hw);
        }
        LockInDesktopGuard.Start(handles.ToArray());
    }

    void HideBackdrops() {
        LockInDesktopGuard.Stop();
        foreach (var w in backdrops) { try { w.Close(); } catch { } }
        backdrops.Clear();
    }

    // ------------------------------------------------------------------ stats
    void UpdateHomeStats() {
        var s = Core.GetStats();
        h<TextBlock>("StatTime").Text = s.seconds > 0 ? Core.FormatDuration(s.seconds) : "0m";
        h<TextBlock>("StatSessions").Text = s.sessions.ToString();
        h<TextBlock>("StatBlocked").Text = s.blocked.ToString();
        h<TextBlock>("StatStreak").Text = s.streak > 0 ? s.streak + "🔥" : "0";
    }

    // ------------------------------------------------------------------ enforcing
    void Log(string line) { try { File.AppendAllText(Core.BlockLog, DateTime.Now.ToString("HH:mm:ss") + " " + line + Environment.NewLine); } catch { } }

    void GuardFollowUp(DateTime now) {
        foreach (var hit in LockInGuard.Snapshot()) {
            if (!hit.Counted) {
                hit.Counted = true;
                blocked++;
                b<TextBlock>("LastBlocked").Text = "closed " + hit.Name;
                Log("closed (instant): " + hit.Name + " - " + hit.Title);
            }
            if (!LockInNative.IsWindow(hit.Handle)) { LockInGuard.Forget(hit.Handle); continue; }
            if ((now - hit.When).TotalSeconds > 2 && !Core.CloseOnly.Contains(hit.Name, StringComparer.OrdinalIgnoreCase)) Core.Kill(hit.Pid);
        }
    }

    void Enforce() {
        var now = DateTime.Now;
        if (!opt.DryRun) GuardFollowUp(now);
        foreach (var w in Core.GetBlockedWindows()) {
            if (opt.DryRun) {
                if (seen.Add(w.Handle)) { blocked++; b<TextBlock>("LastBlocked").Text = "would close " + w.Name; Log("[test] would close: " + w.Name + " - " + w.Title); }
                continue;
            }
            DateTime asked;
            if (!pending.TryGetValue(w.Handle, out asked)) {
                LockInNative.PostMessage(w.Handle, 0x10, IntPtr.Zero, IntPtr.Zero);   // WM_CLOSE
                pending[w.Handle] = now;
                blocked++;
                b<TextBlock>("LastBlocked").Text = "closed " + w.Name;
                Log("closed: " + w.Name + " - " + w.Title);
            } else if ((now - asked).TotalSeconds > 2 && !Core.CloseOnly.Contains(w.Name, StringComparer.OrdinalIgnoreCase)) {
                Core.Kill(w.Pid);   // didn't listen: force it
            }
        }
        foreach (var k in pending.Keys.ToList()) if (!LockInNative.IsWindow(k)) pending.Remove(k);
        if (!opt.DryRun) {
            Core.SetShellHidden(true);   // Windows likes to bring the taskbar back; keep it gone
            if (backdrops.Count > 0) LockInDesktopGuard.Apply();
        }
    }

    void UpdateTimer() {
        var timerText = b<TextBlock>("TimerText");
        if (end.HasValue) {
            var left = end.Value - DateTime.Now;
            if (left.TotalSeconds <= 0) { StopLockIn(true); return; }
            timerText.Text = Core.FormatClock(left);
            double total = (end.Value - start).TotalSeconds;
            b<Border>("ProgressFill").Width = B["ProgressTrack"].ActualWidth * Math.Min(1, Math.Max(0, 1 - left.TotalSeconds / total));
            // Last minute: the timer gently pulses.
            if (left.TotalSeconds <= 60 && !lastMinute) {
                lastMinute = true;
                timerText.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(1, 0.45, new Duration(TimeSpan.FromMilliseconds(700))) { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
            }
        } else timerText.Text = Core.FormatClock(DateTime.Now - start);
        b<TextBlock>("BlockedCount").Text = blocked + " blocked";
    }

    // ------------------------------------------------------------------ lock / unlock
    void StartGuard() {
        var names = Core.ExtraAllowed.Concat(Core.AllowedApps.SelectMany(a => a.Processes)).Where(x => !string.IsNullOrEmpty(x)).ToArray();
        var dirs = Core.AllowedApps.SelectMany(a => a.Dirs).Where(x => !string.IsNullOrEmpty(x)).ToArray();
        try { LockInGuard.Start(names, dirs, Core.Protected, myPid, true); } catch (Exception ex) { Core.LogError("guard", ex.Message); }
    }

    void StartLockIn() {
        if (locked || busy) return;
        int minutes = ChosenMinutes();
        var toClose = Core.GetBlockedWindows();
        if (toClose.Count > 0 && !opt.AutoLock && !ConfirmClose(toClose)) return;

        start = DateTime.Now;
        end = minutes > 0 ? start.AddMinutes(minutes) : (DateTime?)null;
        blocked = 0; pending.Clear(); seen.Clear(); lastMinute = false;
        var timerText = b<TextBlock>("TimerText");
        timerText.BeginAnimation(UIElement.OpacityProperty, null); timerText.Opacity = 1;
        b<TextBlock>("LastBlocked").Text = "";
        b<TextBlock>("ModeText").Text = opt.DryRun ? "LOCKED IN · TEST" : minutes > 0 ? "LOCKED IN" : "LOCKED IN · NO LIMIT";
        ((FrameworkElement)B["ProgressTrack"].Parent).Visibility = end.HasValue ? Visibility.Visible : Visibility.Collapsed;
        b<Border>("ProgressFill").Width = 0;

        // 1) Home screen fades away.
        home.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(0, 180));
        // 2) Lock the PC; the LOCK IN. screen goes in place, still invisible.
        if (!opt.DryRun) {
            Core.EnableLook();
            try { ShowBackdrops(); } catch (Exception ex) { Core.LogError("backdrop", ex.Message); }
            StartGuard();
        }
        locked = true;
        home.Hide();
        home.BeginAnimation(UIElement.OpacityProperty, null); home.Opacity = 1;

        // 3) Bar slides up, music widget fades in.
        HideUnlockPrompt();
        UpdateTimer();
        bar.Opacity = 0;
        barSlide.Y = 40;
        bar.Show();
        bar.Top = SystemParameters.PrimaryScreenHeight - bar.ActualHeight;
        bar.Left = (SystemParameters.PrimaryScreenWidth - bar.ActualWidth) / 2;
        if (music != null) { try { music.Show(); music.Win.Opacity = 0; } catch { } }
        Enforce();
        UpdateIndicators();

        // 4) The slow setup is done, so the fades play without skipping.
        Ui.Later(30, () => {
            foreach (var w in backdrops) w.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(1, 450));
            barSlide.BeginAnimation(TranslateTransform.YProperty, Ui.Slide(40, 0, 450));
            bar.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(1, 350));
            if (music != null) music.Win.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(1, 450));
            timer.Start();
        });
    }

    void StopLockIn(bool finished) {
        if (!locked || busy) return;
        busy = true;
        timer.Stop();
        int secs = (int)(DateTime.Now - start).TotalSeconds;
        Stats stats = null;
        if (!opt.DryRun) {
            LockInGuard.Stop();
            // 1) Put your wallpaper back *behind* the LOCK IN. screen, where you can't see it switch.
            try { Core.RestoreLook(true); } catch (Exception ex) { Core.LogError("restore", ex.Message); }
            stats = Core.AddStats(secs, blocked);
        }
        locked = false;
        if (finished) { try { System.Media.SystemSounds.Asterisk.Play(); } catch { } }

        // 2) Fade the LOCK IN. screen, bar and widget out together.
        Ui.Later(250, () => {
            foreach (var w in backdrops) w.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(0, 550));
            bar.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(0, 380));
            barSlide.BeginAnimation(TranslateTransform.YProperty, Ui.Slide(0, 40, 380));
            if (music != null && music.IsVisible) music.Win.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(0, 380));

            // 3) Everything gone: taskbar and icons come back, home screen fades in.
            Ui.Later(600, () => {
                HideBackdrops();
                bar.Hide();
                bar.BeginAnimation(UIElement.OpacityProperty, null); bar.Opacity = 1;
                barSlide.BeginAnimation(TranslateTransform.YProperty, null);
                if (music != null) { try { music.Hide(); music.Win.BeginAnimation(UIElement.OpacityProperty, null); music.Win.Opacity = 1; } catch { } }
                if (!opt.DryRun) Core.SetShellHidden(false);

                string streak = stats != null && stats.streak > 1 ? " " + stats.streak + "-day streak!" : "";
                h<TextBlock>("Status").Text = finished
                    ? "Session done. " + Core.FormatDuration(secs) + " locked in, " + blocked + " distractions blocked." + streak
                    : "Unlocked after " + Core.FormatDuration(secs) + ". " + blocked + " distractions blocked.";
                UpdateHomeStats();
                home.Opacity = 0;
                home.Show(); home.Activate();
                home.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(1, 300));
                busy = false;
            });
        });
    }

    void ShowUnlockPrompt() {
        B["AppsBar"].Visibility = Visibility.Collapsed;
        B["UnlockPanel"].Visibility = Visibility.Visible;
        B["RightPanel"].Visibility = Visibility.Collapsed;
        B["RightDivider"].Visibility = Visibility.Collapsed;
        b<TextBox>("PhraseBox").Text = "";
        b<TextBlock>("Hint").Text = "type: " + Core.UnlockPhrase;
        bar.Activate();
        B["PhraseBox"].Focus();
    }

    void HideUnlockPrompt() {
        B["UnlockPanel"].Visibility = Visibility.Collapsed;
        B["AppsBar"].Visibility = Visibility.Visible;
        B["RightPanel"].Visibility = Visibility.Visible;
        B["RightDivider"].Visibility = Visibility.Visible;
    }

    void CheckPhrase() {
        var box = b<TextBox>("PhraseBox");
        if (box.Text.Trim().ToLowerInvariant() == Core.UnlockPhrase) StopLockIn(false);
        else {
            box.Text = "";
            b<TextBlock>("Hint").Text = "not quite. type: " + Core.UnlockPhrase;
            // A little shake so you notice.
            var shake = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromMilliseconds(360) };
            foreach (var k in new[] { 0, -8, 8, -6, 6, -3, 0 }) shake.KeyFrames.Add(new LinearDoubleKeyFrame(k));
            var panel = B["UnlockPanel"];
            var tt = new TranslateTransform(); panel.RenderTransform = tt;
            tt.BeginAnimation(TranslateTransform.XProperty, shake);
        }
    }

    // ------------------------------------------------------------------ updates
    // On open: ask GitHub (in the background) for the newest release. Nothing updates without a click.
    class Release { public string Tag, Url, Notes; }
    Release update;

    void StartUpdateCheck() {
        System.Threading.Tasks.Task.Factory.StartNew(() => {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            using (var wc = new WebClient()) {
                wc.Headers.Add("User-Agent", "LockIn-updater");
                wc.Encoding = System.Text.Encoding.UTF8;
                var r = (Dictionary<string, object>)new System.Web.Script.Serialization.JavaScriptSerializer()
                    .DeserializeObject(wc.DownloadString("https://api.github.com/repos/" + Core.UpdateRepo + "/releases/latest"));
                var assets = (r["assets"] as object[]) ?? new object[0];
                var asset = assets.OfType<Dictionary<string, object>>().FirstOrDefault(a => Regex.IsMatch(a["name"].ToString(), "Setup.*\\.exe$", RegexOptions.IgnoreCase));
                if (asset == null) return null;
                // "What's new": the first line of the release notes, without Markdown symbols.
                string body = r.ContainsKey("body") && r["body"] != null ? r["body"].ToString() : "";
                string note = body.Split('\n').Select(l => l.Trim().Trim('\uFEFF').Trim()).FirstOrDefault(l => l.Length > 0);
                if (note != null) note = Regex.Replace(Regex.Replace(note, "\\[([^\\]]*)\\]\\([^)]*\\)", "$1"), "[*_`#>]", "").Trim();
                return new Release { Tag = r["tag_name"].ToString(), Url = asset["browser_download_url"].ToString(), Notes = note };
            }
        }).ContinueWith(t => {
            if (t.IsFaulted || t.Result == null) return;   // offline etc.: no bar
            ShowUpdateBar(t.Result);
        }, System.Threading.Tasks.TaskScheduler.FromCurrentSynchronizationContext());
    }

    void ShowUpdateBar(Release rel) {
        Version latest, mine;
        if (!Version.TryParse(rel.Tag.TrimStart('v'), out latest) || !Version.TryParse(Core.Version, out mine) || latest <= mine) return;
        var st = Core.LoadDict(Path.Combine(Core.DataDir, "update.json"));
        object skipped;
        if (st != null && st.TryGetValue("skipped", out skipped) && (skipped ?? "").ToString() == rel.Tag) return;
        update = rel;
        h<TextBlock>("UpdateText").Text = "Lock In " + rel.Tag.TrimStart('v') + " is out";
        if (!string.IsNullOrEmpty(rel.Notes)) { h<TextBlock>("UpdateNotes").Text = rel.Notes; H["UpdateNotes"].Visibility = Visibility.Visible; }
        var barEl = H["UpdateBar"];
        barEl.Opacity = 0;
        barEl.Visibility = Visibility.Visible;
        barEl.BeginAnimation(UIElement.OpacityProperty, Ui.Fade(1, 300));
    }

    // Download the new installer, run it quietly, and close (the installer reopens Lock In).
    void InstallUpdate() {
        if (update == null || locked) return;
        foreach (var n in new[] { "UpdateNow", "UpdateLater", "UpdateSkip" }) H[n].IsEnabled = false;
        var text = h<TextBlock>("UpdateText");
        text.Text = "Downloading update...";
        string setup = Path.Combine(Path.GetTempPath(), "LockIn-Setup.exe");
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
        var wc = new WebClient();
        wc.Headers.Add("User-Agent", "LockIn-updater");
        wc.DownloadProgressChanged += (s, e) => text.Text = "Downloading update... " + e.ProgressPercentage + "%";
        wc.DownloadFileCompleted += (s, e) => {
            if (e.Error != null) {
                text.Text = "Couldn't download the update. Try again later.";
                foreach (var n in new[] { "UpdateNow", "UpdateLater", "UpdateSkip" }) H[n].IsEnabled = true;
                return;
            }
            text.Text = "Installing...";
            if (Environment.GetEnvironmentVariable("LOCKIN_TEST_NOINSTALL") == "1") { File.WriteAllText(setup + ".ok", "downloaded " + new FileInfo(setup).Length); return; }
            Process.Start(setup, "/SILENT /SUPPRESSMSGBOXES /NORESTART");
            Quit();
        };
        wc.DownloadFileAsync(new Uri(update.Url), setup);
    }
}
}
