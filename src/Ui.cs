// Ui.cs - shared UI helpers: loading the XAML layouts, brushes, icons, animations.
using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace LockIn {

public static class Ui {
    static string shared;
    static ImageSource appIcon;
    static readonly BrushConverter brushes = new BrushConverter();
    public static readonly CubicEase Ease = MakeEase();

    static CubicEase MakeEase() { var e = new CubicEase { EasingMode = EasingMode.EaseOut }; e.Freeze(); return e; }

    public static string Resource(string name) {
        using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (var r = new StreamReader(s)) return r.ReadToEnd();
    }

    public static ImageSource AppIcon {
        get {
            if (appIcon == null) {
                try {
                    var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("lockin.ico");
                    if (s != null) appIcon = BitmapFrame.Create(s, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
                } catch { }
            }
            return appIcon;
        }
    }

    // A window from one of the XAML layouts, with the shared black & white styles and the app icon.
    public static Window LoadWindow(string xamlName) {
        if (shared == null) shared = Resource("Shared.xaml");
        var w = (Window)XamlReader.Parse(Resource(xamlName).Replace("<!--SHARED-->", shared));
        if (AppIcon != null) w.Icon = AppIcon;
        return w;
    }

    public static Brush Brush(string c) { return (Brush)brushes.ConvertFromString(c); }

    public static DoubleAnimation Fade(double to, int ms) {
        return new DoubleAnimation(to, new Duration(TimeSpan.FromMilliseconds(ms))) { EasingFunction = Ease };
    }
    public static DoubleAnimation Slide(double from, double to, int ms) {
        return new DoubleAnimation(from, to, new Duration(TimeSpan.FromMilliseconds(ms))) { EasingFunction = Ease };
    }

    // Run something a little later without freezing the UI.
    public static void Later(int ms, Action a) {
        var t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(ms) };
        t.Tick += (s, e) => { t.Stop(); try { a(); } catch (Exception ex) { Core.LogError("later", ex); } };
        t.Start();
    }

    // ------------------------------------------------------------------ app icons
    static readonly Dictionary<string, ImageSource> iconCache = new Dictionary<string, ImageSource>(StringComparer.OrdinalIgnoreCase);

    // The app's icon, or a letter badge when Windows won't give us one.
    public static FrameworkElement Icon(string exe, string label, double size) {
        ImageSource src = null;
        if (!string.IsNullOrEmpty(exe) && !iconCache.TryGetValue(exe, out src)) {
            try {
                using (var ico = System.Drawing.Icon.ExtractAssociatedIcon(exe)) {
                    src = Imaging.CreateBitmapSourceFromHIcon(ico.Handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
                    src.Freeze();
                }
            } catch { src = null; }
            iconCache[exe] = src;
        }
        if (src != null) {
            var img = new Image { Width = size, Height = size, Source = src };
            RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.HighQuality);
            return img;
        }
        return new Border {
            Width = size, Height = size, CornerRadius = new CornerRadius(6), Background = Brush("#26FFFFFF"),
            Child = new TextBlock {
                Text = string.IsNullOrEmpty(label) ? "?" : label.Substring(0, 1).ToUpper(),
                FontWeight = FontWeights.Bold, FontSize = Math.Round(size * 0.55), Foreground = Brushes.White,
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center
            }
        };
    }

    public static StackPanel AppLabel(FrameworkElement icon, string text, double size) {
        var sp = new StackPanel { Orientation = Orientation.Horizontal };
        sp.Children.Add(icon);
        if (!string.IsNullOrEmpty(text)) {
            sp.Children.Add(new TextBlock {
                Text = text, Margin = new Thickness(9, 0, 0, 0), FontSize = size, FontWeight = FontWeights.SemiBold,
                VerticalAlignment = VerticalAlignment.Center, Foreground = Brushes.White, MaxWidth = 150, TextTrimming = TextTrimming.CharacterEllipsis
            });
        }
        return sp;
    }

    public static IntPtr Handle(Window w) { return new WindowInteropHelper(w).Handle; }
}
}
