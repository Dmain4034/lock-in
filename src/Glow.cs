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
