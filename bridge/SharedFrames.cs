using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Collections.Generic;
using System.Reflection;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Two-slot latest-frame mailbox on Linux tmpfs. The writer fills the inactive slot and then
    // publishes its index in the header, so a reader never sees a half-written frame. Pixels stay
    // BGRA: the native GPU swizzles them, avoiding PNG/base64 and CPU conversions.
    internal static class SharedFrames
    {
        internal const int HeaderBytes = 64;
        internal const int SlotOverhead = 8;
        // Fits 5120x2160 BGRA plus the metadata block. The canvas is normally 1920x1080.
        internal const int SlotSize = 48 * 1024 * 1024;

        internal static bool Enabled, Offscreen;
        private static FileStream stream;
        private static byte[] pixels;
        private static readonly byte[] header = new byte[HeaderBytes];
        private static readonly byte[] slotHeader = new byte[SlotOverhead];
        private static readonly FieldInfo bitmapField = AccessTools.Field(typeof(ScreenClass), "OwnBitmap");
        private static long sequence, lastCapture;
        private static int publishedSlot = -1;
        private static bool publishing;
        internal static double LastPublishMs, LastPaintMs;
        internal static long Count;
        internal static Dictionary<string, object> LastMetadata;

        internal static string CurrentId { get { return "shared:" + sequence; } }

        internal static void Configure(Dictionary<string, object> config)
        {
            object path, offscreen;
            if (!config.TryGetValue("frame_path", out path) || String.IsNullOrEmpty(Convert.ToString(path))) return;
            string file = Convert.ToString(path);
            file = LibraryRuntime.NativePath(file);
            stream = new FileStream(file, FileMode.Create, FileAccess.ReadWrite, FileShare.ReadWrite | FileShare.Delete, 4096);
            stream.SetLength(HeaderBytes + 2L * SlotSize);
            stream.Position = 0;
            stream.Write(header, 0, HeaderBytes);
            stream.Flush();
            Enabled = true;
            Offscreen = config.TryGetValue("offscreen_rendering", out offscreen) && offscreen is bool && (bool)offscreen;
        }

        internal static Bitmap ComposedBitmap;
        internal static Dictionary<string, object> Publish(Form1 form, bool force = false)
        {
            if (!Enabled || publishing || Workspace.Loading || form.Screeny == null) return null;
            long now = Stopwatch.GetTimestamp();
            if (!force && (now - lastCapture) * 1000.0 / Stopwatch.Frequency < 4) return null;
            var game = DrawMod.TGame;
            if (game == null || game.Data == null || game.EditObj == null) return null;
            var bitmap = ComposedBitmap ?? bitmapField.GetValue(form.Screeny) as Bitmap;
            if (bitmap == null) return null;
            publishing = true;
            var watch = Stopwatch.StartNew();
            try
            {
                int length = checked(bitmap.Width * bitmap.Height * 4);
                if (length > SlotSize - SlotOverhead - 1024 * 1024)
                {
                    Transport.Log("Shared frame skipped: canvas " + bitmap.Width + "x" + bitmap.Height + " exceeds the mailbox slot.");
                    return null;
                }
                long next = sequence + 1;
                var metadata = Workspace.StreamFrame(game, form, bitmap.Width, bitmap.Height, "shared:" + next);
                metadata["last_publish_ms"] = LastPublishMs;
                metadata["last_paint_ms"] = LastPaintMs;
                byte[] json = System.Text.Encoding.UTF8.GetBytes(Transport.Json().Serialize(metadata));
                if (pixels == null || pixels.Length != length) pixels = new byte[length];
                var bits = bitmap.LockBits(new Rectangle(0, 0, bitmap.Width, bitmap.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                try
                {
                    if (bits.Stride == bitmap.Width * 4) Marshal.Copy(bits.Scan0, pixels, 0, length);
                    else for (int row = 0; row < bitmap.Height; row++)
                        Marshal.Copy(IntPtr.Add(bits.Scan0, row * bits.Stride), pixels, row * bitmap.Width * 4, bitmap.Width * 4);
                }
                finally { bitmap.UnlockBits(bits); }

                int slot = publishedSlot == 0 ? 1 : 0;
                Buffer.BlockCopy(BitConverter.GetBytes(json.Length), 0, slotHeader, 0, 4);
                Buffer.BlockCopy(BitConverter.GetBytes(length), 0, slotHeader, 4, 4);
                stream.Position = HeaderBytes + (long)slot * SlotSize;
                stream.Write(slotHeader, 0, SlotOverhead);
                stream.Write(json, 0, json.Length);
                stream.Write(pixels, 0, length);
                stream.Flush();

                // Publish only after the inactive slot is complete. Readers validate the index and
                // re-read the header after copying, so a concurrent publish cannot tear a frame.
                Buffer.BlockCopy(BitConverter.GetBytes(next), 0, header, 0, 8);
                Buffer.BlockCopy(BitConverter.GetBytes(bitmap.Width), 0, header, 8, 4);
                Buffer.BlockCopy(BitConverter.GetBytes(bitmap.Height), 0, header, 12, 4);
                Buffer.BlockCopy(BitConverter.GetBytes(json.Length), 0, header, 16, 4);
                Buffer.BlockCopy(BitConverter.GetBytes(length), 0, header, 20, 4);
                Buffer.BlockCopy(BitConverter.GetBytes(slot), 0, header, 24, 4);
                Buffer.BlockCopy(BitConverter.GetBytes(SlotSize), 0, header, 28, 4);
                stream.Position = 0;
                stream.Write(header, 0, HeaderBytes);
                stream.Flush();
                sequence = next;
                publishedSlot = slot;
                lastCapture = Stopwatch.GetTimestamp();
                Count++;
                LastPublishMs = watch.Elapsed.TotalMilliseconds;
                LastMetadata = metadata;
                return metadata;
            }
            catch (Exception error) { Transport.Log("Shared frame skipped: " + error.Message); return null; }
            finally { publishing = false; }
        }
    }
}
