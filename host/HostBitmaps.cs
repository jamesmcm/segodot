using System;
using System.Collections.Concurrent;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using HarmonyLib;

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
        Console.WriteLine("Bitmap compatibility checks passed.");
    }
}
