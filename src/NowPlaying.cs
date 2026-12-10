// NowPlaying.cs - the floating music widget: song, artist, cover, seek bar, prev / play-pause / next.
// Works with anything in Windows' media controls (Spotify, browsers, YouTube...). The Windows media API is
// reached through reflection, because the compiler built into Windows can't see it directly.
using System;
using System.Collections;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace LockIn {

static class WinRT {
    const string Ctl = "Windows.Media.Control.{0}, Windows.Media.Control, ContentType=WindowsRuntime";
    public static readonly Type Manager = Type.GetType(string.Format(Ctl, "GlobalSystemMediaTransportControlsSessionManager"));
    public static readonly Type Props = Type.GetType(string.Format(Ctl, "GlobalSystemMediaTransportControlsSessionMediaProperties"));
    public static readonly Type StreamType = Type.GetType("Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType=WindowsRuntime");
    static readonly Type InputStream = Type.GetType("Windows.Storage.Streams.IInputStream, Windows.Storage.Streams, ContentType=WindowsRuntime");

    static readonly MethodInfo asTask = typeof(WindowsRuntimeSystemExtensions).GetMethods()
        .First(m => m.Name == "AsTask" && m.GetParameters().Length == 1 && m.GetParameters()[0].ParameterType.Name == "IAsyncOperation`1");
    static readonly MethodInfo asStream = InputStream == null ? null
        : typeof(System.IO.WindowsRuntimeStreamExtensions).GetMethod("AsStreamForRead", new[] { InputStream });

    public static object Wait(object op, Type t) {
        if (op == null || t == null) return null;
        var task = (Task)asTask.MakeGenericMethod(t).Invoke(null, new[] { op });
        if (!task.Wait(2000)) return null;
        return task.GetType().GetProperty("Result").GetValue(task, null);
    }
    public static object Call(object o, string m, params object[] a) { return o.GetType().GetMethod(m).Invoke(o, a); }
    public static object Get(object o, string p) { return o == null ? null : o.GetType().GetProperty(p).GetValue(o, null); }
    public static Stream ToStream(object winrtStream) { return (Stream)asStream.Invoke(null, new[] { winrtStream }); }
}

public class NowPlaying {
    public Window Win;
    public Button CloseButton;
    readonly Border cover; readonly TextBlock coverGlyph, title, artist, pos, len;
    readonly Button prev, play, next;
    readonly Slider seek;
    readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
    object mgr, session;
    string songKey = "";
    bool seeking;
    int tick;

    public NowPlaying() {
        Win = Ui.LoadWindow("NowPlaying.xaml");
        Func<string, object> f = Win.FindName;
        cover = (Border)f("Cover"); coverGlyph = (TextBlock)f("CoverGlyph");
        title = (TextBlock)f("SongTitle"); artist = (TextBlock)f("Artist");
        pos = (TextBlock)f("PosText"); len = (TextBlock)f("LenText");
        prev = (Button)f("Prev"); play = (Button)f("PlayPause"); next = (Button)f("Next");
        seek = (Slider)f("SeekBar"); CloseButton = (Button)f("NPClose");

        ((Border)f("NPRoot")).MouseLeftButtonDown += (s, e) => { try { Win.DragMove(); } catch { } KeepOnScreen(); SavePosition(); };
        prev.Click += (s, e) => Try("TrySkipPreviousAsync");
        next.Click += (s, e) => Try("TrySkipNextAsync");
        play.Click += (s, e) => Try("TryTogglePlayPauseAsync");
        // Seek: while the mouse is down show the time under it; on release, jump there.
        seek.PreviewMouseLeftButtonDown += (s, e) => seeking = true;
        seek.ValueChanged += (s, e) => { if (seeking) pos.Text = Format(TimeSpan.FromSeconds(seek.Value)); };
        seek.PreviewMouseLeftButtonUp += (s, e) => {
            if (seeking && session != null) { try { WinRT.Call(session, "TryChangePlaybackPositionAsync", TimeSpan.FromSeconds(seek.Value).Ticks); } catch { } }
            seeking = false;
        };
        seek.LostMouseCapture += (s, e) => seeking = false;
        timer.Tick += (s, e) => { try { Update(); } catch { } };

        // Where you last left it, or the bottom-right corner above the lock bar.
        var st = Core.LoadDict(System.IO.Path.Combine(Core.DataDir, "widget.json"));
        object l, t;
        if (st != null && st.TryGetValue("left", out l) && st.TryGetValue("top", out t)) { Win.Left = Convert.ToDouble(l); Win.Top = Convert.ToDouble(t); }
        else {
            Win.Left = SystemParameters.PrimaryScreenWidth - Win.Width - 8;
            Win.Top = SystemParameters.PrimaryScreenHeight - Win.Height - 96;
        }
    }

    public bool IsVisible { get { return Win.IsVisible; } }

    public void Show() {
        try { Update(); } catch { }
        Win.Show();
        KeepOnScreen();
        timer.Start();
    }

    public void Hide() { timer.Stop(); Win.Hide(); }

    void SavePosition() {
        try { Core.Save(System.IO.Path.Combine(Core.DataDir, "widget.json"), new { left = Win.Left, top = Win.Top }); } catch { }
    }

    void Try(string method) { if (session != null) { try { WinRT.Call(session, method); } catch { } } }

    static string Format(TimeSpan t) {
        return t.TotalHours >= 1 ? string.Format("{0}:{1:00}:{2:00}", (int)Math.Floor(t.TotalHours), t.Minutes, t.Seconds)
                                 : string.Format("{0}:{1:00}", (int)Math.Floor(t.TotalMinutes), t.Seconds);
    }

    // Keep the card fully on screen (the window has a 16px see-through shadow margin).
    void KeepOnScreen() {
        const double m = 16;
        double minX = SystemParameters.VirtualScreenLeft - m, minY = SystemParameters.VirtualScreenTop - m;
        double maxX = SystemParameters.VirtualScreenLeft + SystemParameters.VirtualScreenWidth - Win.Width + m;
        double maxY = SystemParameters.VirtualScreenTop + SystemParameters.VirtualScreenHeight - Win.Height + m;
        Win.Left = Math.Min(Math.Max(Win.Left, minX), maxX);
        Win.Top = Math.Min(Math.Max(Win.Top, minY), maxY);
    }

    // Prefer a session that's playing, then one from Spotify / browsers.
    object PickSession() {
        if (WinRT.Manager == null) return null;
        if (mgr == null) {
            mgr = WinRT.Wait(WinRT.Manager.GetMethod("RequestAsync").Invoke(null, null), WinRT.Manager);
            if (mgr == null) return null;
        }
        var all = ((IEnumerable)WinRT.Call(mgr, "GetSessions")).Cast<object>().ToList();
        if (all.Count == 0) return null;
        var known = new System.Text.RegularExpressions.Regex("Opera|Spotify|Chrome|Edge|Firefox", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        return all.OrderBy(s => WinRT.Get(WinRT.Call(s, "GetPlaybackInfo"), "PlaybackStatus").ToString() == "Playing" ? 0 : 1)
                  .ThenBy(s => known.IsMatch((string)WinRT.Get(s, "SourceAppUserModelId") ?? "") ? 0 : 1)
                  .First();
    }

    void SetCover(object props) {
        BitmapImage img = null;
        try {
            var thumb = WinRT.Get(props, "Thumbnail");
            if (thumb != null) {
                var ras = WinRT.Wait(WinRT.Call(thumb, "OpenReadAsync"), WinRT.StreamType);
                if (ras != null) {
                    var ms = new MemoryStream();
                    using (var s = WinRT.ToStream(ras)) s.CopyTo(ms);
                    ms.Position = 0;
                    img = new BitmapImage();
                    img.BeginInit(); img.CacheOption = BitmapCacheOption.OnLoad; img.StreamSource = ms; img.EndInit(); img.Freeze();
                }
            }
        } catch { img = null; }
        if (img != null) {
            cover.Background = new ImageBrush(img) { Stretch = Stretch.UniformToFill };
            coverGlyph.Visibility = Visibility.Collapsed;
        } else {
            cover.Background = Ui.Brush("#1AFFFFFF");
            coverGlyph.Visibility = Visibility.Visible;
        }
    }

    void Update() {
        var s = PickSession();
        session = s;
        if (s == null) {
            title.Text = "Nothing playing"; artist.Text = "play something in Spotify or your browser";
            pos.Text = "0:00"; len.Text = "0:00"; seek.Value = 0;
            prev.IsEnabled = play.IsEnabled = next.IsEnabled = seek.IsEnabled = false;
            if (songKey != "") { songKey = ""; SetCover(null); }
            return;
        }
        var info = WinRT.Call(s, "GetPlaybackInfo");
        var tl = WinRT.Call(s, "GetTimelineProperties");
        bool playing = WinRT.Get(info, "PlaybackStatus").ToString() == "Playing";

        // Title / artist about once a second; the cover only when the song changes.
        tick++;
        if (tick % 2 == 1 || songKey == "") {
            var props = WinRT.Wait(WinRT.Call(s, "TryGetMediaPropertiesAsync"), WinRT.Props);
            if (props != null) {
                string t = (string)WinRT.Get(props, "Title"), a = (string)WinRT.Get(props, "Artist");
                title.Text = string.IsNullOrEmpty(t) ? "Unknown song" : t;
                artist.Text = a ?? "";
                string key = WinRT.Get(s, "SourceAppUserModelId") + "|" + t + "|" + a;
                if (key != songKey) { songKey = key; SetCover(props); }
            }
        }

        var c = WinRT.Get(info, "Controls");
        Func<string, bool> can = p => (bool)WinRT.Get(c, p);
        prev.IsEnabled = can("IsPreviousEnabled");
        next.IsEnabled = can("IsNextEnabled");
        play.IsEnabled = can("IsPlayPauseToggleEnabled") || can("IsPlayEnabled") || can("IsPauseEnabled");
        play.Content = playing ? "" : "";

        var length = (TimeSpan)WinRT.Get(tl, "EndTime") - (TimeSpan)WinRT.Get(tl, "StartTime");
        var position = (TimeSpan)WinRT.Get(tl, "Position");
        var updated = (DateTimeOffset)WinRT.Get(tl, "LastUpdatedTime");
        if (playing && updated.Year > 2000) position += DateTimeOffset.Now - updated;
        if (length.TotalSeconds > 0 && position > length) position = length;
        if (position < TimeSpan.Zero) position = TimeSpan.Zero;
        seek.IsEnabled = can("IsPlaybackPositionEnabled") && length.TotalSeconds > 0;
        if (!seeking) {
            seek.Maximum = Math.Max(1, length.TotalSeconds);
            seek.Value = position.TotalSeconds;
            pos.Text = Format(position);
        }
        len.Text = Format(length);
    }
}
}
