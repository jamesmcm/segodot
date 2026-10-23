using System;
using System.Collections.Concurrent;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using HarmonyLib;
using WindowsApplication1;
using System.Reflection;

// libgdiplus returns the backing raster's origin/stride for partial LockBits, then copies it
// again at the requested origin on UnlockBits. The game's Windows code expects a rectangle
// buffer. Supply that contract, retaining the original full-image lock until the matching unlock.
internal static class HostBitmaps
{
    private sealed class Region
    {
        internal BitmapData Full;
    }
    [ThreadStatic] private static bool lockingFull;
    private static readonly ConcurrentDictionary<BitmapData, Region> regions = new ConcurrentDictionary<BitmapData, Region>();

    internal static void Install(Harmony harmony)
    {
        harmony.Patch(AccessTools.Method(typeof(Bitmap), "LockBits", new[] { typeof(Rectangle), typeof(ImageLockMode), typeof(PixelFormat) }),
            prefix: new HarmonyMethod(typeof(HostBitmaps), "Lock"));
        harmony.Patch(AccessTools.Method(typeof(Bitmap), "UnlockBits"), prefix: new HarmonyMethod(typeof(HostBitmaps), "Unlock"));
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(DrawMod)))
            if (method.Name == "CopyPerLine" || method.Name == "CopyPerLineWithAlpha")
                harmony.Patch(method, prefix: new HarmonyMethod(typeof(HostBitmaps), "CopyPrefix"));
    }

    // The original fast copy loops copy Stride bytes from a partial view. A stride is the
    // backing image row pitch, not the requested row length: this overwrites neighboring UI
    // pixels (flags, counters, portraits). Keep the full-lock workaround, but copy only pixels.
    private static bool CopyPrefix(MethodBase __originalMethod, object[] __args)
    {
        var source = (Bitmap)__args[0];
        var target = (Bitmap)__args[1];
        bool alpha = __originalMethod.Name == "CopyPerLineWithAlpha";
        int sx = 0, sy = 0, width = source.Width, height = source.Height;
        int dx, dy;
        if (__args.Length == 4) { dx = (int)__args[2]; dy = (int)__args[3]; }
        else
        {
            sx = (int)__args[2]; sy = (int)__args[3];
            width = (int)__args[4]; height = (int)__args[5];
            dx = (int)__args[6]; dy = (int)__args[7];
        }
        Copy(source, target, sx, sy, width, height, dx, dy, alpha);
        return false;
    }

    private static void Copy(Bitmap source, Bitmap target, int sx, int sy, int width, int height, int dx, int dy, bool alpha)
    {
        int trimX = Math.Max(0, Math.Max(-sx, -dx)), trimY = Math.Max(0, Math.Max(-sy, -dy));
        sx += trimX; dx += trimX; width -= trimX;
        sy += trimY; dy += trimY; height -= trimY;
        width = Math.Min(width, Math.Min(source.Width - sx, target.Width - dx));
        height = Math.Min(height, Math.Min(source.Height - sy, target.Height - dy));
        if (width <= 0 || height <= 0) return;
        // Snapshot first: overlapping copies must behave like memmove, and GDI cannot lock
        // the same bitmap twice. Straight ARGB avoids premultiplying the source alpha twice.
        var pixels = new byte[width * height * 4];
        var src = source.LockBits(new Rectangle(0, 0, source.Width, source.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            for (int row = 0; row < height; row++)
                Marshal.Copy(IntPtr.Add(src.Scan0, (sy + row) * src.Stride + sx * 4), pixels, row * width * 4, width * 4);
        }
        finally { source.UnlockBits(src); }
        var dst = target.LockBits(new Rectangle(0, 0, target.Width, target.Height), ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
        try
        {
            var line = new byte[width * 4];
            for (int row = 0; row < height; row++)
            {
                var ptr = IntPtr.Add(dst.Scan0, (dy + row) * dst.Stride + dx * 4);
                if (!alpha) Marshal.Copy(pixels, row * width * 4, ptr, width * 4);
                else
                {
                    Marshal.Copy(ptr, line, 0, line.Length);
                    for (int x = 0; x < line.Length; x += 4)
                    {
                        int offset = row * width * 4 + x, a = pixels[offset + 3];
                        int outAlpha = a * 255 + line[x + 3] * (255 - a);
                        for (int channel = 0; channel < 3; channel++)
                            line[x + channel] = outAlpha == 0 ? (byte)0 : (byte)((pixels[offset + channel] * a * 255
                                + line[x + channel] * line[x + 3] * (255 - a) + outAlpha / 2) / outAlpha);
                        line[x + 3] = (byte)((outAlpha + 127) / 255);
                    }
                    Marshal.Copy(line, 0, ptr, line.Length);
                }
            }
        }
        finally { target.UnlockBits(dst); }
    }

    private static bool Lock(Bitmap __instance, Rectangle rect, ImageLockMode flags, PixelFormat format, ref BitmapData __result)
    {
        if (lockingFull || rect == new Rectangle(0, 0, __instance.Width, __instance.Height)) return true;
        if (Image.GetPixelFormatSize(format) != 32) throw new NotSupportedException("Partial bitmap lock requires 32-bit pixels.");
        if ((flags & ImageLockMode.UserInputBuffer) != 0) throw new NotSupportedException("User bitmap buffers are not supported.");
        if (rect.X < 0 || rect.Y < 0 || rect.Width < 1 || rect.Height < 1 || rect.Right > __instance.Width || rect.Bottom > __instance.Height)
            throw new ArgumentOutOfRangeException("rect");
        BitmapData full;
        lockingFull = true;
        try { full = __instance.LockBits(new Rectangle(0, 0, __instance.Width, __instance.Height), ImageLockMode.ReadWrite, format); }
        finally { lockingFull = false; }
        // Preserve the full stride: some original effects intentionally address source pixels
        // beyond the requested view. Only change its origin, and unlock the original full lock.
        __result = new BitmapData { Width = rect.Width, Height = rect.Height, Stride = full.Stride,
            PixelFormat = format, Scan0 = IntPtr.Add(full.Scan0, rect.Y * full.Stride + rect.X * 4) };
        regions[__result] = new Region { Full = full };
        return false;
    }

    private static bool Unlock(Bitmap __instance, BitmapData bitmapdata)
    {
        Region region;
        if (!regions.TryRemove(bitmapdata, out region)) return true;
        __instance.UnlockBits(region.Full);
        return false;
    }

    internal static void Verify()
    {
        foreach (var format in new[] { PixelFormat.Format32bppArgb, PixelFormat.Format32bppPArgb })
        foreach (var mode in new[] { ImageLockMode.WriteOnly, ImageLockMode.ReadWrite })
        using (var bitmap = new Bitmap(10, 10, format))
        {
            using (var graphics = Graphics.FromImage(bitmap)) graphics.Clear(Color.Red);
            var bits = bitmap.LockBits(new Rectangle(2, 3, 4, 4), mode, format);
            if (bits.Stride < 16) throw new Exception("Partial bitmap stride is too short.");
            Marshal.WriteInt32(bits.Scan0, Color.Blue.ToArgb());
            bitmap.UnlockBits(bits);
            for (int y = 0; y < 10; y++) for (int x = 0; x < 10; x++)
                if (bitmap.GetPixel(x, y).ToArgb() != (x == 2 && y == 3 ? Color.Blue : Color.Red).ToArgb())
                    throw new Exception("Partial bitmap write corrupted " + x + "," + y);
            bits = bitmap.LockBits(new Rectangle(2, 3, 4, 4), ImageLockMode.ReadOnly, format);
            if (Marshal.ReadInt32(bits.Scan0) != Color.Blue.ToArgb()) throw new Exception("Partial bitmap read has the wrong origin.");
            bitmap.UnlockBits(bits);
        }
        // Different image widths, clipping and semi-transparent pixels used by UI sprites.
        using (var source = new Bitmap(7, 5, PixelFormat.Format32bppArgb))
        using (var target = new Bitmap(19, 11, PixelFormat.Format32bppArgb))
        {
            using (var graphics = Graphics.FromImage(source)) graphics.Clear(Color.FromArgb(128, 240, 80, 40));
            foreach (bool alpha in new[] { false, true })
            foreach (int dx in new[] { -2, 3, 17 })
            foreach (int dy in new[] { -1, 4, 9 })
            {
                using (var graphics = Graphics.FromImage(target)) graphics.Clear(Color.FromArgb(255, 20, 40, 80));
                var a = source; var b = target;
                if (alpha) DrawMod.CopyPerLineWithAlpha(ref a, ref b, dx, dy);
                else DrawMod.CopyPerLine(ref a, ref b, dx, dy);
                for (int y = 0; y < target.Height; y++) for (int x = 0; x < target.Width; x++)
                {
                    bool inside = x >= dx && x < dx + 7 && y >= dy && y < dy + 5;
                    var expected = !inside ? Color.FromArgb(255, 20, 40, 80)
                        : alpha ? Color.FromArgb(255, 130, 60, 60) : Color.FromArgb(128, 240, 80, 40);
                    var actual = target.GetPixel(x, y);
                    if (Math.Abs(actual.R - expected.R) > 1 || Math.Abs(actual.G - expected.G) > 1
                        || Math.Abs(actual.B - expected.B) > 1 || actual.A != expected.A)
                        throw new Exception("Sprite copy corrupted " + x + "," + y + " alpha=" + alpha + " actual=" + actual);
                }
            }
        }
        Console.WriteLine("Bitmap compatibility checks passed.");
    }
}
