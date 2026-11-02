using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Text;
using System.IO;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Semantic presentation of the original controllers, with cached composed artwork assets.
    // Controller layout still uses System.Drawing objects internally; those are not a native
    // simulation port. Keep that dependency explicit while moving visible UI to Godot.
    internal static class NativeUi
    {
        [ThreadStatic] internal static Coordinate? PointerHex;
        [ThreadStatic] internal static bool LayoutOnly;
        [ThreadStatic] internal static bool ComposeArt;
        [ThreadStatic] internal static bool CaptureScene;
        [ThreadStatic] internal static bool RawArtwork;
        internal static long LayoutPasses;
        private static ScreenClass preparedScreen;
        private static long preparedRevision = -1;
        internal static bool Enabled;
        internal static bool CaptureAssets;
        internal static long SkippedCompositions, MapPaintsSkipped, HexRastersSkipped, GraphicsDrawsSkipped;
        private sealed class Texts
        {
            internal readonly Commands Values = new Commands();
            internal object Packed, UniquePacked;
            internal long PackedRevision = -1, UniqueRevision = -1;
            internal int Limit = 4000;
            internal bool Unsupported;
        }
        private sealed class Commands : List<object>
        {
            internal long Revision;
            public new void Add(object value) { base.Add(value); Revision++; }
            public new void Clear() { base.Clear(); Revision++; }
            public new void Insert(int index,object value) { base.Insert(index,value); Revision++; }
            public new void RemoveAt(int index) { base.RemoveAt(index); Revision++; }
        }
        private sealed class GraphicOwner { internal Bitmap Bitmap; }
        private sealed class SourceAsset { internal string Path; }
        private sealed class ImageTransform { internal float[] Matrix; }
        private static readonly ConditionalWeakTable<ImageAttributes, ImageTransform> transforms = new ConditionalWeakTable<ImageAttributes, ImageTransform>();
        private static readonly ConditionalWeakTable<Bitmap, SourceAsset> assets = new ConditionalWeakTable<Bitmap, SourceAsset>();
        private static readonly ConditionalWeakTable<SubPartClass, object> preparedParts = new ConditionalWeakTable<SubPartClass, object>();
        private static readonly ConditionalWeakTable<Graphics, GraphicOwner> graphics = new ConditionalWeakTable<Graphics, GraphicOwner>();
        private static readonly ConditionalWeakTable<Bitmap, Texts> text = new ConditionalWeakTable<Bitmap, Texts>();
        private static readonly Dictionary<string, string> dynamicFiles = new Dictionary<string, string>();
        private sealed class Target
        {
            internal WindowClass Window;
            internal SubPartClass Part;
            internal int Slot, X, Y, Width, Height;
            internal ListSubPartClass List;
        }
        private static Dictionary<string, Target> targets = new Dictionary<string, Target>();
        private static string stateId = "", signature = "";
        private static readonly string uiSession = Guid.NewGuid().ToString("N");
        private static long uiSerial;
        private static ScreenClass lastPanelScreen;
        private static object lastPanels = new List<object>();
        private static object lastHud = new Dictionary<string, object>();
        private static readonly Dictionary<string, FieldInfo> fields = new Dictionary<string, FieldInfo>();
        internal static object Field(object instance, string name)
        {
            if (instance == null) return null;
            string key = instance.GetType().FullName + ":" + name;
            FieldInfo field;
            if (!fields.TryGetValue(key, out field)) { field = AccessTools.Field(instance.GetType(), name); fields[key] = field; }
            return field == null ? null : field.GetValue(instance);
        }
        internal static void SetField(object instance, string name, object value)
        { var field = AccessTools.Field(instance.GetType(), name); if (field != null) field.SetValue(instance, value); }
        internal static object DrawingCommands(Bitmap bitmap) { return TextForUnique(bitmap); }
        internal static string ExportImage(Bitmap bitmap) { return DynamicImage(bitmap); }
        internal static void ComposedPortrait(Bitmap bitmap)
        {
            if (!Enabled || !CaptureAssets || RawArtwork || bitmap == null) return;
            string path = DynamicImage(bitmap);
            if (path == null) return;
            assets.Remove(bitmap); assets.Add(bitmap, new SourceAsset { Path = path });
        }
        private static int Number(object instance, string name, int fallback = 0)
        { var value = Field(instance, name); return value == null ? fallback : Convert.ToInt32(value); }
        private static string StringField(object instance, params string[] names)
        {
            foreach (var name in names) { var value = Field(instance, name) as string; if (!String.IsNullOrWhiteSpace(value)) return value; }
            return "";
        }
        internal static void TrackGraphics(Image image, Graphics result)
        {
            var bitmap = image as Bitmap;
            if (!Enabled || !CaptureAssets || RawArtwork || bitmap == null || result == null) return;
            graphics.Remove(result); graphics.Add(result, new GraphicOwner { Bitmap = bitmap });
        }
        internal static void TrackAsset(Bitmap bitmap, string path)
        {
            if (!CaptureAssets || bitmap == null || String.IsNullOrEmpty(path)) return;
            path = Path.GetFullPath(path).Replace('\\', '/');
            int marker = path.IndexOf("/graphics/", StringComparison.OrdinalIgnoreCase);
            if (marker < 0) return;
            assets.Remove(bitmap); assets.Add(bitmap, new SourceAsset { Path = path.Substring(marker + 10) });
        }
        internal static void IgnoreArtwork(Bitmap bitmap)
        {
            assets.Remove(bitmap); assets.Add(bitmap, new SourceAsset { Path = "" });
        }
        internal static void TrackOverview(Bitmap bitmap)
        {
            if (Enabled && bitmap != null) text.GetValue(bitmap, _ => new Texts()).Limit = 50000;
        }
        internal static void OverviewBackground(GameClass game, Bitmap bitmap, int width, int height, bool realHex)
        {
            if (!Enabled || !realHex || bitmap == null) return;
            var commands = text.GetValue(bitmap, _ => new Texts());
            var map = game.Data.MapObj[game.EditObj.MapSelected];
            double sx = (double)width / (map.MapWidth + 1), sy = (double)height / (map.MapHeight + 1);
            if (width > 310) { sx = Math.Floor(sx); sy = Math.Floor(sy); }
            double step = Math.Min(sx, sy);
            if (step <= 0) return;
            // Replace the background/predrawn-hex pass with installed source textures on
            // the GPU. Keep all subsequent original fog, thematic and selection commands.
            while (commands.Values.Count > 0)
            {
                var first = (Dictionary<string, object>)commands.Values[0];
                if (!first.ContainsKey("shape") || (string)first["shape"] != "line"
                    || Convert.ToSingle(first["x"]) != 0 || Convert.ToSingle(first["height"]) != 0
                    || Convert.ToSingle(first["width"]) != game.ScreenWidth) break;
                commands.Values.RemoveAt(0);
            }
            commands.Values.Insert(0, GameAdapter.Obj("native_map", true, "x", 0, "y", 0, "width", width, "height", height,
                "grid", new[] { step, step, Math.Round((width - (map.MapWidth + 1) * step) / 2), Math.Round((height - (map.MapHeight + 1) * step) / 2) },
                "map_offset", game.EditObj.MiniMapOffset));
        }
        internal static void TrackColorTransform(ImageAttributes attributes, ColorMatrix matrix)
        {
            if (!CaptureAssets) return;
            var values = new float[25];
            for (int row = 0; row < 5; row++) for (int column = 0; column < 5; column++) values[row * 5 + column] = matrix[row, column];
            transforms.Remove(attributes); transforms.Add(attributes, new ImageTransform { Matrix = values });
        }
        internal static void ComposedRegion(Graphics graphic, int x, int y, int size)
        {
            if (RawArtwork) return;
            GraphicOwner owner;
            if (!graphics.TryGetValue(graphic, out owner)) return;
            var region = Rectangle.Intersect(new Rectangle(x, y, size, size), new Rectangle(0, 0, owner.Bitmap.Width, owner.Bitmap.Height));
            if (region.Width < 1 || region.Height < 1) return;
            using (var image = owner.Bitmap.Clone(region, PixelFormat.Format32bppArgb))
                CopyText(image, owner.Bitmap, new RectangleF(0, 0, image.Width, image.Height), region);
        }
        internal static void DrawPrimitive(Graphics graphic, string method, object[] args)
        {
            GraphicOwner owner;
            if (!Enabled || !graphics.TryGetValue(graphic, out owner)) return;
            var commands = text.GetValue(owner.Bitmap, _ => new Texts());
            var output = commands.Values;
            if (method == "Clear")
            {
                output.Clear(); commands.Unsupported = false;
                if (CaptureScene && args.Length > 0 && args[0] is Color && ((Color)args[0]).A > 0)
                {
                    var clear = (Color)args[0];
                    output.Add(GameAdapter.Obj("shape", "rect", "x", 0, "y", 0, "width", owner.Bitmap.Width, "height", owner.Bitmap.Height,
                        "fill", true, "color", new[] { clear.R / 255f, clear.G / 255f, clear.B / 255f, clear.A / 255f }));
                }
                return;
            }
            string shape = method.EndsWith("Rectangle") ? "rect" : method.EndsWith("Ellipse") ? "ellipse" : method == "DrawLine" ? "line" : "";
            if (shape.Length == 0 || output.Count >= commands.Limit || args.Length < 2)
            {
                if (method != "DrawImage" && method != "DrawImageUnscaled") UnsupportedSceneDraw(graphic);
                return;
            }
            Color color; float lineWidth = 1;
            if (args[0] is SolidBrush) color = ((SolidBrush)args[0]).Color;
            else if (args[0] is Pen) { color = ((Pen)args[0]).Color; lineWidth = ((Pen)args[0]).Width; }
            else { UnsupportedSceneDraw(graphic); return; }
            RectangleF rect;
            if (args[1] is Rectangle) rect = (Rectangle)args[1];
            else if (args[1] is RectangleF) rect = (RectangleF)args[1];
            else if (args.Length == 5 && args[1] is IConvertible)
            {
                rect = new RectangleF(Convert.ToSingle(args[1]), Convert.ToSingle(args[2]), Convert.ToSingle(args[3]), Convert.ToSingle(args[4]));
                if (shape == "line") { rect.Width -= rect.X; rect.Height -= rect.Y; }
            }
            else return;
            if (shape != "line" && (rect.Width <= 0 || rect.Height <= 0)) return;
            output.Add(GameAdapter.Obj("shape", shape, "x", rect.X, "y", rect.Y, "width", rect.Width, "height", rect.Height,
                "fill", method.StartsWith("Fill"), "line_width", lineWidth,
                "color", new[] { color.R / 255f, color.G / 255f, color.B / 255f, color.A / 255f }));
        }
        internal static bool DrawText(MethodBase method, object[] args, Graphics direct = null)
        {
            if (!Enabled) return true;
            Graphics g = direct; string value = null; int x = 0, y = 0; float fontSize = 14;
            string fontFamily = ""; bool bold = false, italic = false; Color color = Color.FromArgb(255, 229, 220, 200);
            Font fontFace = null;
            RectangleF layout = RectangleF.Empty;
            StringFormat format = null;
            var parameters = method.GetParameters();
            for (int i = 0; i < args.Length; i++)
            {
                if (args[i] is Graphics) g = (Graphics)args[i];
                if (args[i] is Font)
                {
                    var font = (Font)args[i]; fontFace = font; fontSize = font.Size; fontFamily = font.Name; bold = font.Bold; italic = font.Italic;
                }
                if (args[i] is Color) color = (Color)args[i];
                if (args[i] is SolidBrush) color = ((SolidBrush)args[i]).Color;
                if (value == null && args[i] is string) value = (string)args[i];
                if (direct != null && args[i] is RectangleF) { layout = (RectangleF)args[i]; x = (int)Math.Round(layout.X); y = (int)Math.Round(layout.Y); }
                if (direct != null && args[i] is PointF) { var point = (PointF)args[i]; x = (int)Math.Round(point.X); y = (int)Math.Round(point.Y); }
                if (args[i] is StringFormat) format = (StringFormat)args[i];
                string name = parameters[i].Name.ToLowerInvariant();
                if (name == "x" || name == "tx") x = Convert.ToInt32(args[i]);
                if (name == "y" || name == "ty") y = Convert.ToInt32(args[i]);
            }
            GraphicOwner owner;
            if (g != null && value != null && graphics.TryGetValue(g, out owner))
            {
                var commands = text.GetValue(owner.Bitmap, _ => new Texts());
                var list = commands.Values;
                if (list.Count < commands.Limit && !String.IsNullOrWhiteSpace(value))
                {
                    // GDI text brushes in the original sometimes carry a zero alpha while the
                    // glyphs are still visible on Windows. Native text would disappear.
                    if (color.A == 0) color = Color.FromArgb(255, 24, 22, 18);
                    float measured = 0;
                    if (g != null && fontFace != null && method.Name.Contains("Center"))
                        try { measured = g.MeasureString(value, fontFace).Width; }
                        catch { }
                    var command = GameAdapter.Obj("text", value, "x", x, "y", y,
                        "width", measured,
                        "font_size", fontSize, "font_px", fontFace == null ? fontSize * 96f / 72f : fontFace.SizeInPoints * 96f / 72f,
                        "font_family", fontFamily, "bold", bold, "italic", italic,
                        "color", new[] { color.R / 255f, color.G / 255f, color.B / 255f, color.A / 255f }, "centered", method.Name.Contains("Center"));
                    if (layout.Width > 0)
                    {
                        command["layout_width"] = layout.Width; command["layout_height"] = layout.Height;
                        command["text_alignment"] = format == null ? 0 : (int)format.Alignment;
                        command["vertical_alignment"] = format == null ? 0 : (int)format.LineAlignment;
                    }
                    list.Add(command);
                }
            }
            return false;
        }
        internal static void ResetText(object instance)
        {
            if (!Enabled) return;
            var bitmap = Field(instance, "OwnBitmap") as Bitmap;
            Texts values;
            if (bitmap != null && text.TryGetValue(bitmap, out values)) values.Values.Clear();
        }
        internal static void CloneCommands(Bitmap source, Bitmap target, object[] args)
        {
            if (!Enabled || (ComposeArt && !CaptureScene) || source == null || target == null) return;
            RectangleF from = new RectangleF(0, 0, source.Width, source.Height);
            if (args.Length > 0 && args[0] is Rectangle) from = (Rectangle)args[0];
            else if (args.Length > 0 && args[0] is RectangleF) from = (RectangleF)args[0];
            CopyText(source, target, from, new RectangleF(0, 0, target.Width, target.Height));
        }
        internal static void UnsupportedSceneDraw(Graphics graphic)
        {
            GraphicOwner owner;
            if (CaptureScene && graphics.TryGetValue(graphic, out owner)) text.GetValue(owner.Bitmap, _ => new Texts()).Unsupported = true;
        }
        private static bool NativeSceneReady(ScreenClass screen)
        {
            if (!(screen is DynamicCinematicsScreenClass)) return false;
            var bitmap = Field(screen, "fullBmp") as Bitmap;
            var background = Field(screen, "OwnBackground") as Bitmap;
            Texts commands; SourceAsset source;
            if (background != null && text.TryGetValue(background, out commands) && commands.Unsupported) return false;
            return bitmap != null && ((assets.TryGetValue(bitmap, out source) && source.Path.Length > 0)
                || (text.TryGetValue(bitmap, out commands) && commands.Values.Count > 0 && !commands.Unsupported));
        }
        private static object TextFor(Bitmap bitmap)
        {
            Texts values;
            if (bitmap == null || !text.TryGetValue(bitmap, out values)) return new object[0];
            if (values.PackedRevision != values.Values.Revision)
            { values.Packed = PackRectangles(values.Values); values.PackedRevision = values.Values.Revision; }
            return values.Packed;
        }
        // Keep every original overlay primitive, colour and paint order. The strategic
        // map can contain thousands; repeated JSON property names dominated its response.
        private static object PackRectangles(List<object> values)
        {
            // UDS sliders split their individual drawing commands into hit regions.
            // Batch only overview artwork, whose commands are consumed as one canvas.
            if (!values.Exists(value => ((Dictionary<string,object>)value).ContainsKey("native_map"))) return values.ToArray();
            var output = new List<object>();
            List<object> batch = null;
            List<object> palette = null;
            Dictionary<int,int> colors = null;
            foreach (Dictionary<string, object> item in values)
            {
                object shape, fill;
                if (item.TryGetValue("shape", out shape) && ((string)shape == "rect" || (string)shape == "line")
                    && item.TryGetValue("fill", out fill) && item.Count == 8)
                {
                    if (batch == null)
                    {
                        batch = new List<object>(); palette = new List<object>(); colors = new Dictionary<int,int>();
                        output.Add(GameAdapter.Obj("primitives", batch, "palette", palette));
                    }
                    var rgba = (float[])item["color"];
                    int key = 0;
                    for (int i=0;i<4;i++) key = (key << 8) | (int)Math.Round(rgba[i]*255);
                    int color;
                    if (!colors.TryGetValue(key,out color)) { color=palette.Count;colors[key]=color;palette.Add(rgba); }
                    batch.Add(new object[] { (string)shape == "line" ? 2 : (bool)fill ? 0 : 1,
                        item["x"], item["y"], item["width"], item["height"], item["line_width"], color });
                }
                else { batch = null; output.Add(item); }
            }
            return output.ToArray();
        }
        // Some modal windows are repainted in place without clearing their command list, so the
        // same image is appended after the text and paints over it. Exact duplicates are removed,
        // keeping the first command and its original ordering.
        private static object TextForUnique(Bitmap bitmap)
        {
            Texts values;
            if (bitmap == null || !text.TryGetValue(bitmap, out values)) return new object[0];
            if (values.UniqueRevision == values.Values.Revision) return values.UniquePacked;
            var seen = new HashSet<string>();
            var output = new List<object>();
            foreach (Dictionary<string, object> item in values.Values)
            {
                string key = Transport.Json().Serialize(item);
                if (seen.Add(key)) output.Add(item);
            }
            values.UniquePacked = PackRectangles(output); values.UniqueRevision = values.Values.Revision;
            return values.UniquePacked;
        }
        internal static void ReplaceCommands(Bitmap source, Bitmap target)
        {
            if (source == null || target == null || ReferenceEquals(source, target)) return;
            var output = text.GetValue(target, _ => new Texts());
            output.Values.Clear();
            Texts clean;
            output.Unsupported = false;
            if (!text.TryGetValue(source, out clean)) return;
            output.Unsupported = clean.Unsupported;
            output.Limit = clean.Limit;
            foreach (Dictionary<string, object> item in clean.Values) output.Values.Add(new Dictionary<string, object>(item));
        }
        internal static void CopyText(Bitmap source, Bitmap target, RectangleF from, RectangleF to)
        {
            Texts values;
            if (!CaptureAssets || source == null || target == null || ReferenceEquals(source, target)
                || from.Width <= 0 || from.Height <= 0) return;
            if (BattleAnimations.IsBackdropRestore(source, target))
            { ReplaceCommands(source, target); return; }
            var commands = text.GetValue(target, _ => new Texts());
            var output = commands.Values;
            SourceAsset asset;
            if (assets.TryGetValue(source, out asset))
            {
                if (asset.Path.Length == 0) return; // Suppressed terrain placeholder, never artwork.
                if (output.Count < commands.Limit) output.Add(GameAdapter.Obj("image_path", asset.Path, "x", to.X, "y", to.Y,
                    "width", to.Width, "height", to.Height, "source_rect", new[] { from.X, from.Y, from.Width, from.Height }));
                return;
            }
            // Portraits, flags and a few other widgets are painted into a temporary bitmap from
            // several layers. Those layers are captured as semantic image commands. Only a
            // temporary with no captured commands needs its pixels cached; rasterizing a
            // composed bitmap here would save the suppressed (blank) GDI surface.
            bool hasCommands = text.TryGetValue(source, out values) && values.Values.Count > 0;
            if (!hasCommands && source.Width >= 12 && source.Height >= 12 && source.Width <= 200 && source.Height <= 280)
            {
                string generated = DynamicImage(source);
                if (generated != null)
                {
                    if (output.Count < commands.Limit) output.Add(GameAdapter.Obj("image_path", generated, "x", to.X, "y", to.Y,
                        "width", to.Width, "height", to.Height, "source_rect", new[] { from.X, from.Y, from.Width, from.Height }));
                    return;
                }
            }
            if (!hasCommands && CaptureScene) commands.Unsupported = true;
            if (!text.TryGetValue(source, out values)) return;
            if (values.Unsupported) commands.Unsupported = true;
            commands.Limit = Math.Max(commands.Limit, values.Limit);
            foreach (Dictionary<string, object> item in values.Values.ToArray())
            {
                float x = Convert.ToSingle(item["x"]), y = Convert.ToSingle(item["y"]);
                if (output.Count >= commands.Limit) { commands.Unsupported = true; continue; }
                var copy = new Dictionary<string, object>(item);
                if ((item.ContainsKey("image_path") || (item.ContainsKey("shape") && Convert.ToString(item["shape"]) == "rect")) && item.ContainsKey("width") && item.ContainsKey("height"))
                {
                    float width = Convert.ToSingle(item["width"]), height = Convert.ToSingle(item["height"]);
                    var clipped = RectangleF.Intersect(from, new RectangleF(x, y, width, height));
                    if (clipped.Width <= 0 || clipped.Height <= 0) continue;
                    var region = item.ContainsKey("source_rect") ? item["source_rect"] as System.Array : null;
                    if (region != null && width > 0 && height > 0)
                    {
                        float rx = Convert.ToSingle(region.GetValue(0)), ry = Convert.ToSingle(region.GetValue(1));
                        float rw = Convert.ToSingle(region.GetValue(2)), rh = Convert.ToSingle(region.GetValue(3));
                        copy["source_rect"] = new[] { rx + (clipped.X - x) * rw / width,
                            ry + (clipped.Y - y) * rh / height, clipped.Width * rw / width, clipped.Height * rh / height };
                    }
                    x = clipped.X; y = clipped.Y;
                    copy["width"] = clipped.Width; copy["height"] = clipped.Height;
                }
                else if (!from.Contains(x, y)) continue;
                copy["x"] = to.X + (x - from.X) * to.Width / from.Width;
                copy["y"] = to.Y + (y - from.Y) * to.Height / from.Height;
                if (copy.ContainsKey("width"))
                    copy["width"] = Convert.ToSingle(copy["width"]) * to.Width / from.Width;
                if (copy.ContainsKey("height"))
                    copy["height"] = Convert.ToSingle(copy["height"]) * to.Height / from.Height;
                output.Add(copy);
            }
        }
        private static long dynamicBytes, dynamicCount;
        private static bool dynamicLimitLogged, cacheCleaned;
        private const int DynamicLimit = 4096;
        private const long DynamicByteLimit = 64L * 1024 * 1024;
        private static string DynamicImage(Bitmap source)
        {
            if (dynamicCount >= DynamicLimit || dynamicBytes >= DynamicByteLimit)
            {
                if (!dynamicLimitLogged) { dynamicLimitLogged = true; Transport.Log("Composed UI artwork cache limit reached; later temporary bitmaps stay vector."); }
                return null;
            }
            try
            {
                var directory = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "graphics", "segodot-cache");
                using (var stream = new MemoryStream())
                {
                    source.Save(stream, ImageFormat.Png);
                    byte[] bytes = stream.ToArray();
                    if (bytes.Length < 64) return null;
                    string hash;
                    using (var sha = SHA256.Create())
                        hash = BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
                    string known;
                    if (dynamicFiles.TryGetValue(hash, out known)) return known;
                    if (dynamicBytes + bytes.Length > DynamicByteLimit) return null;
                    Directory.CreateDirectory(directory);
                    string file = Path.Combine(directory, hash + ".png");
                    if (!File.Exists(file)) File.WriteAllBytes(file, bytes);
                    dynamicCount++; dynamicBytes += bytes.Length;
                    string relative = "segodot-cache/" + hash + ".png";
                    dynamicFiles[hash] = relative;
                    return relative;
                }
            }
            catch (Exception error)
            {
                Transport.Log("Could not cache composed UI artwork: " + error.Message);
                return null;
            }
        }
        internal static void DrawImage(Graphics graphic, object[] args)
        {
            GraphicOwner owner;
            if (args.Length == 0 || !(args[0] is Bitmap) || !graphics.TryGetValue(graphic, out owner)) return;
            var source = (Bitmap)args[0];
            RectangleF from = new RectangleF(0, 0, source.Width, source.Height), to = from;
            if (args.Length > 1 && args[1] is Rectangle) to = (Rectangle)args[1];
            else if (args.Length > 1 && args[1] is RectangleF) to = (RectangleF)args[1];
            else if (args.Length > 2 && args[1] is IConvertible && args[2] is IConvertible)
            {
                to.X = Convert.ToSingle(args[1]); to.Y = Convert.ToSingle(args[2]);
                if (args.Length == 5) { to.Width = Convert.ToSingle(args[3]); to.Height = Convert.ToSingle(args[4]); }
            }
            else if (args.Length > 1 && args[1] is Point) to.Location = (Point)args[1];
            else if (args.Length > 1 && args[1] is PointF) to.Location = (PointF)args[1];
            else { UnsupportedSceneDraw(graphic); return; }
            if (args.Length > 2 && args[2] is Rectangle) from = (Rectangle)args[2];
            else if (args.Length > 2 && args[2] is RectangleF) from = (RectangleF)args[2];
            else if (args.Length >= 7 && args[1] is Rectangle)
                from = new RectangleF(Convert.ToSingle(args[2]), Convert.ToSingle(args[3]), Convert.ToSingle(args[4]), Convert.ToSingle(args[5]));
            var output = text.GetValue(owner.Bitmap, _ => new Texts()).Values;
            int start = output.Count;
            CopyText(source, owner.Bitmap, from, to);
            foreach (var arg in args)
            {
                var attributes = arg as ImageAttributes; ImageTransform transform;
                if (attributes == null || !transforms.TryGetValue(attributes, out transform)) continue;
                for (int i = start; i < output.Count; i++)
                {
                    var command = (Dictionary<string, object>)output[i];
                    var matrix = transform.Matrix;
                    object previous;
                    if (command.TryGetValue("color_matrix", out previous))
                    {
                        var a = (float[])previous; var combined = new float[25];
                        for (int r = 0; r < 5; r++) for (int c = 0; c < 5; c++) for (int k = 0; k < 5; k++) combined[r * 5 + c] += a[r * 5 + k] * matrix[k * 5 + c];
                        matrix = combined;
                    }
                    command["color_matrix"] = matrix;
                }
                break;
            }
        }
        private static int[] Array(object owner, string field) { return (int[])Field(owner, field); }
        // The original controller builds its hover path into EditObj.TempCoordList/TempMovePathList.
        // Export the result as coordinates so Godot can draw arrows without rasterizing the map.
        internal static void CleanCache()
        {
            if (cacheCleaned) return;
            cacheCleaned = true;
            try
            {
                var directory = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "graphics", "segodot-cache");
                if (Directory.Exists(directory)) Directory.Delete(directory, true);
                dynamicFiles.Clear();
                dynamicBytes = 0;
                dynamicCount = 0;
                dynamicLimitLogged = false;
            }
            catch (Exception error) { Transport.Log("Could not reset composed-UI artwork cache: " + error.Message); }
        }
        internal static object MapPath(GameClass game)
        {
            var edit = game.EditObj;
            // TempCoordList is only the transient list used while painting; the retained
            // preview the map actually draws lives in TempMovePathList.
            var main = new List<object>();
            var groups = new List<object>();
            AddPath(main, edit.TempMovePathList);
            AddPath(groups, edit.TempCoordList);
            var extra = new List<object>();
            var groupPaths = edit.tempGroupMovePath;
            int groupCount = Number(edit, "tempGroupMoveCounter", -1);
            if (groupPaths != null)
                for (int i = 0; i <= groupCount && i < groupPaths.Length; i++)
                {
                    var one = new List<object>();
                    AddPath(one, groupPaths[i]);
                    if (one.Count > 0) extra.Add(one);
                }
            int points = 0;
            try
            {
                int mx = edit.MouseOverX, my = edit.MouseOverY;
                if (mx >= 0 && my >= 0 && edit.TempValue != null && edit.TempValue.Length > 0
                    && edit.TempValue[0] != null && edit.TempValue[0].Value.GetLength(0) > mx
                    && edit.TempValue[0].Value.GetLength(1) > my)
                    points = edit.TempValue[0].Value[mx, my];
            }
            catch { }
            return GameAdapter.Obj("path", main, "move_path", groups, "group_paths", extra,
                "active", edit.mouseOverActive, "order_type", edit.OrderType,
                "mouse_over", new[] { edit.MouseOverX, edit.MouseOverY },
                "cost", points >= 9999 || points < 0 ? -1 : points);
        }
        private static void AddPath(List<object> output, CoordList list)
        {
            if (list == null || list.coord == null) return;
            for (int i = 0; i <= list.counter && i < list.coord.Length; i++)
            {
                var coordinate = list.coord[i];
                if (coordinate.onmap) output.Add(new[] { coordinate.x, coordinate.y });
            }
        }
        private static string movementKey = "";
        private static object movementField;
        private static object MovementField(GameClass game)
        {
            var edit = game.EditObj;
            // Ordinary single-unit movement uses a stable predecessor field computed by
            // MakeMovePrediction. Special/group orders keep the original hover controller.
            if (edit.OrderType != 1 || edit.tempGroupMoveCounter >= 0 || edit.udsUnitOrderMode == 36) return null;
            string key = Workspace.GraphicsRevision + ":" + edit.OrderType + ":" + edit.OrderUnit + ":" + edit.UnitSelected;
            if (movementKey == key) return movementField;
            var map = game.Data.MapObj[edit.MapSelected];
            var cells = new List<object>();
            for (int y = 0; y <= map.MapHeight; y++)
                for (int x = 0; x <= map.MapWidth; x++)
                {
                    int cost = edit.TempValue[0].Value[x, y];
                    if (cost < 0 || cost >= 9999) continue;
                    var from = edit.TempCameFrom[0].Value[x, y];
                    bool restricted = edit.OrderUnit >= 0 && game.Data.RuleVar[983] > 0
                        && !game.HandyFunctionsObj.CheckIfInCorrectFrontzone(edit.OrderUnit, x, y);
                    if (edit.TempValueSpecial != null && edit.TempValueSpecial.Length > 0 && edit.TempValueSpecial[0] != null
                        && edit.TempValueSpecial[0].Value[x, y] == 2) restricted = true;
                    var hex = map.HexObj[x, y];
                    int shade = restricted ? 2 : edit.RegimeColoring && hex.Regime != game.Data.Turn ? 1 : 0;
                    if (game.Data.LandscapeTypeObj[hex.LandscapeType].IsSea) shade = -1;
                    cells.Add(new[] { x, y, cost, from.onmap ? from.x : -1, from.onmap ? from.y : -1, shade });
                }
            movementKey = key;
            return movementField = GameAdapter.Obj("id", key, "cells", cells);
        }
        internal static object Get(GameClass game, Form1 form)
        {
            CleanCache();
            bool busy = GameAdapter.PresentationBusy(game) || form.Buisy || NativeDialogs.HasActive;
            // A screen can change before its worker finishes (notably the new-game
            // story -> first-turn transition). Never reuse the previous screen's UDS
            // buttons or document art during that busy interval.
            if (!ReferenceEquals(lastPanelScreen,form.Screeny))
            {
                lastPanelScreen = form.Screeny;
                lastPanels = new List<object>();
                lastHud = new Dictionary<string,object>();
                targets = new Dictionary<string,Target>();
                signature = "";
                stateId = Guid.NewGuid().ToString("N");
            }
            if ((!busy || NativeHistory.Active(form)) && form.Screeny != null)
            {
                // A few cinematic controllers construct their text/link hit regions inside
                // Paint rather than their constructor. Run that layout logic with every draw
                // and bitmap-copy suppressed; the returned bitmap is never displayed/encoded.
                if ((form.Screeny is DynamicCinematicsScreenClass || form.Screeny is CinematicsScreenClass
                     || form.Screeny is FirstScreenClass2)
                    && (!ReferenceEquals(preparedScreen, form.Screeny) || preparedRevision != Workspace.CanvasRevision))
                {
                    var background = Field(form.Screeny, "OwnBackground") as Bitmap;
                    Texts old;
                    if (background != null && text.TryGetValue(background, out old)) old.Values.Clear();
                    bool captureScene = CaptureScene;
                    CaptureScene = form.Screeny is DynamicCinematicsScreenClass;
                    LayoutOnly = true;
                    try { form.Screeny.Paint(); LayoutPasses++; }
                    finally { LayoutOnly = false; CaptureScene = captureScene; }
                    preparedScreen = form.Screeny; preparedRevision = Workspace.CanvasRevision;
                }
                var panels = new List<object>();
                var nextTargets = new Dictionary<string, Target>();
                var originals = Workspace.Windows(form);
                var originalX = Array(form.Screeny, "WindowX"); var originalY = Array(form.Screeny, "WindowY");
                var windows = new List<WindowClass>(); var wx = new List<int>(); var wy = new List<int>();
                int count = Number(form.Screeny, "WindowCounter", -1);
                for (int i = 0; i <= count && i < originals.Length; i++) { windows.Add(originals[i]); wx.Add(originalX[i]); wy.Add(originalY[i]); }
                var cinematic = Field(form.Screeny, "UdsWindow") as WindowClass;
                if (cinematic != null) { windows.Add(cinematic); wx.Add(Number(form.Screeny, "udsX")); wy.Add(Number(form.Screeny, "udsY")); }
                for (int w = 0; w < windows.Count; w++)
                {
                    var window = windows[w];
                    if (window == null || window is MapWindowClass2) continue;
                    // Native presentation never consumes the original WindowFlag through
                    // Screen.Paint. RandomScreen can consequently skip refreshing its top
                    // bar after the setup tab closes, stranding the user without RANDOM.
                    if (window is RandomTopClass && Number(window,"CurrentView",-1) != game.EditObj.SetViewMode2)
                        window.DoRefresh();
                    var entries = new List<object>();
                    var entryIds = new HashSet<string>();
                    int total = Number(window, "SubPartCounter", -1);
                    var sx = Array(window, "SubPartX"); var sy = Array(window, "SubPartY");
                    var sw = Array(window, "SubPartW"); var sh = Array(window, "SubPartH");
                    for (int p = 0; p <= total && p < window.SubPartList.Length; p++)
                    {
                        var part = window.SubPartList[p]; if (part == null || part is MapPartClass) continue;
                        object prepared;
                        // Refresh/Clear can erase a live list's commands without replacing the
                        // part. Recapture its original paint instead of exporting an empty
                        // art array (which switches Godot to its generic ItemList font).
                        Texts partCommands;
                        bool clearedList = part is ListSubPartClass && (part.OwnBitmap == null
                            || !text.TryGetValue(part.OwnBitmap, out partCommands) || partCommands.Values.Count == 0);
                        if (Enabled && (!preparedParts.TryGetValue(part, out prepared) || clearedList))
                        {
                            preparedParts.GetValue(part, _ => new object());
                            LayoutOnly = true;
                            try { ResetText(part); part.Paint(); }
                            catch (Exception error) { Transport.Log("Native decoration omitted for " + part.GetType().Name + ": " + error.Message); }
                            finally { LayoutOnly = false; }
                        }
                        string id = w + ":part:" + p;
                        var target = new Target { Window = window, Part = part, Slot = p,
                            X = wx[w] + sx[p], Y = wy[w] + sy[p], Width = sw[p], Height = sh[p] };
                        string label = StringField(part, "buttext", "buttontext", "tstring", "text", "txt", "Text", "title", "HeaderString", "Header", "header");
                        if (label.Length == 0) label = part.Descript ?? "";
                        bool inactive = Field(part, "inactive") is bool && (bool)Field(part, "inactive");
                        inactive = inactive || (busy && !(window is HistoryWindowClass2) && !(window is HistoryOrderWindowClass));
                        var entry = GameAdapter.Obj("id", id, "type", "button", "label", label,
                            "description", part.Descript ?? "", "enabled", !inactive,
                            "source", part.GetType().Name, "art", TextFor(part.OwnBitmap), "rect", new[] { sx[p], sy[p], sw[p], sh[p] });
                        var bitmapButton = part as ButtonPartClass;
                        if (bitmapButton != null && (bitmapButton.OwnBitmapNr == game.BUTTONFLAGGED || bitmapButton.OwnBitmapNr == game.BUTTONUNFLAGGED))
                        {
                            entry["type"] = "checkbox";
                            entry["checked"] = bitmapButton.OwnBitmapNr == game.BUTTONFLAGGED;
                        }
                        if (part is MarcRadioPartClass)
                        {
                            entry["type"] = "checkbox";
                            entry["checked"] = Field(part, "selected") is bool && (bool)Field(part, "selected");
                        }
                        var list = part as ListSubPartClass;
                        if (list != null)
                        {
                            target.List = list;
                            entry["type"] = "list";
                            entry["art"] = TextFor(list.OwnBitmap);
                            entry["item_size"] = Number(list, "ItemSize", 24);
                            entry["top_item"] = Number(list, "TopItem", 0);
                            entry["visible_rows"] = Number(list, "ListSize", 1);
                            entry["header"] = Field(list, "DoTopAndBottom") is bool && (bool)Field(list, "DoTopAndBottom") ? 1 : 0;
                            var data = (ListClass)Field(list, "ListObj"); var rows = new List<object>();
                            for (int row = 0; row <= data.ListCount; row++)
                                rows.Add(GameAdapter.Obj("row", row, "value", data.ListData[row], "text", data.ListName[row] ?? "",
                                    "detail", data.ListValue[row] ?? ""));
                            entry["rows"] = rows; entry["selected"] = Number(list, "ListSelect", -1);
                        }
                        else if (part is UDSPartClass)
                        {
                            NativeUds.Describe((UDSPartClass)part, entry);
                        }
                        else if (part.GetType().Name.Contains("Slider"))
                        {
                            entry["type"] = "slider";
                            entry["min"] = Number(part, "minval"); entry["max"] = Number(part, "maxval", 100);
                            entry["value"] = Number(part, "curval"); entry["step"] = Number(part, "smallchange", 1);
                        }
                        else if (part.GetType().Name.Contains("Matrix"))
                        {
                            entry["type"] = "matrix";
                            var data = Field(part, "ListObj") as StringListClass;
                            var rows = new List<object>();
                            if (data != null)
                            {
                                for (int row = 0; row <= data.Length; row++)
                                {
                                    var cells = new List<string>();
                                    for (int col = 0; col <= data.Width; col++) cells.Add(data.Data[row, col] ?? "");
                                    rows.Add(cells);
                                }
                                entry["columns"] = data.ColumnName;
                            }
                            entry["rows"] = rows;
                        }
                        else if (label.Length == 0 && (string)entry["type"] != "checkbox")
                        {
                            string partType = part.GetType().Name;
                            // Icon/arrow buttons often have no caption. They are still real
                            // controller controls, so keep an interactive target instead of
                            // treating them as passive artwork.
                            bool clickable = partType.IndexOf("Button", StringComparison.OrdinalIgnoreCase) >= 0
                                || part is ButtonPartClass;
                            entry["art"] = TextFor(part.OwnBitmap);
                            entry["type"] = clickable ? "button" : "content";
                            // Content consumes art directly, as buttons and other widgets do.
                            // Aliasing the same array as texts doubled the strategic-map payload.
                        }
                        nextTargets[id] = target;
                        if (entryIds.Add(id)) entries.Add(entry);
                        for (int hit = 0; !(part is UDSPartClass) && part.MouseRect != null && hit <= part.MouseCounter && hit < part.MouseRect.Length; hit++)
                        {
                            var rect = part.MouseRect[hit];
                            string title = part.MouseTitle != null ? part.MouseTitle[hit] ?? "" : "";
                            if (String.IsNullOrWhiteSpace(title) && part.MouseText != null) title = part.MouseText[hit] ?? "";
                            if (String.IsNullOrWhiteSpace(title) || rect.Width <= 0 || rect.Height <= 0) continue;
                            string hitId = id + ":hit:" + hit;
                            nextTargets[hitId] = new Target { Window = window, Part = part, Slot = p,
                                X = target.X + rect.X, Y = target.Y + rect.Y, Width = rect.Width, Height = rect.Height };
                            if (entryIds.Add(hitId))
                                entries.Add(GameAdapter.Obj("id", hitId, "type", "button", "label", title, "enabled", true,
                                    "source", "part_hit", "rect", new[] { sx[p] + rect.X, sy[p] + rect.Y, rect.Width, rect.Height }));
                        }
                    }
                    for (int p = 0; p <= window.MouseCounter && window.MouseRect != null && p < window.MouseRect.Length; p++)
                    {
                        var rect = window.MouseRect[p];
                        string label = window.MouseTitle[p] ?? "";
                        if (String.IsNullOrWhiteSpace(label) && window.MouseText != null) label = window.MouseText[p] ?? "";
                        if (String.IsNullOrWhiteSpace(label) || rect.Width < 1 || rect.Height < 1) continue;
                        string id = w + ":hit:" + p;
                        nextTargets[id] = new Target { Window = window, Slot = -1,
                            X = wx[w] + rect.X, Y = wy[w] + rect.Y, Width = rect.Width, Height = rect.Height };
                        int code = window.MouseData != null && p < window.MouseData.Length ? window.MouseData[p] : -1;
                        bool interactive = code > 0 || code == -2 || window.GetType().Name.Contains("SideBar");
                        if (entryIds.Add(id))
                            entries.Add(GameAdapter.Obj("id", id, "type", interactive ? "button" : "hint", "label", label, "description", window.MouseText[p] ?? "",
                                "terrain_details", window is UdsOrderWindowClass && (window.MouseText[p] ?? "").Contains("MX-ENTR"),
                                "enabled", interactive, "source", "hit_region", "mouse_data", code, "rect", new[] { rect.X, rect.Y, rect.Width, rect.Height }));
                    }
                    panels.Add(GameAdapter.Obj("name", window.GetType().Name, "controls", entries, "texts", TextForUnique(window.OwnBitmap),
                        "size", new[] { window.OwnBitmap == null ? game.ScreenWidth : window.OwnBitmap.Width, window.OwnBitmap == null ? game.ScreenHeight : window.OwnBitmap.Height },
                        "position", new[] { wx[w], wy[w] }, "order", w,
                        // The window bitmap has no clickable regions of its own; every hit test is
                        // described by SubPart/MouseRect entries above.
                        "kind", "window", "duplicate", cinematic != null && ReferenceEquals(window, cinematic),
                        "frontend_settings", window is TabPrefsWindowClass2 && PreferencesTab.IsOpen((TabPrefsWindowClass2)window)));
                }
                // Cinematic and inter-turn screens can own clickable regions directly.
                var screen = form.Screeny;
                // A composed fallback already carries the screen artwork. Do not send
                // its duplicate semantic text across the bridge or lay it out in Godot.
                bool screenFallback = (screen is DynamicCinematicsScreenClass || screen is CinematicsScreenClass
                    || screen is GameLoopScreenClass2) && !NativeSceneReady(screen);
                var screenControls = new List<object>();
                var tabs = Field(screen, "TabList") as SimpleStringList;
                if (tabs != null) for (int p = 0; p <= tabs.Counter; p++)
                {
                    if (tabs.Data5[p] < 1) continue;
                    string id = "screen:tab:" + p;
                    nextTargets[id] = new Target { Slot = -1, X = tabs.Data1[p], Y = tabs.Data2[p], Width = tabs.Data3[p], Height = tabs.Data4[p] };
                    screenControls.Add(GameAdapter.Obj("id", id, "type", "button", "label", tabs.Id[p], "enabled", true,
                        "source", "screen_hit",
                        "rect", new[] { tabs.Data1[p], tabs.Data2[p], tabs.Data3[p], tabs.Data4[p] }));
                }
                for (int p = 0; screen.MouseRect != null && p <= screen.MouseCounter && p < screen.MouseRect.Length; p++)
                {
                    var rect = screen.MouseRect[p];
                    string label = screen.MouseTitle == null ? "" : screen.MouseTitle[p] ?? "";
                    if (String.IsNullOrWhiteSpace(label) && screen.MouseText != null) label = screen.MouseText[p] ?? "";
                    if (String.IsNullOrWhiteSpace(label)) continue;
                    string id = "screen:" + p;
                    nextTargets[id] = new Target { Slot = -1, X = rect.X, Y = rect.Y, Width = rect.Width, Height = rect.Height };
                    screenControls.Add(GameAdapter.Obj("id", id, "type", "button", "label", label, "description", label,
                        "enabled", true, "source", "screen_hit", "rect", new[] { rect.X, rect.Y, rect.Width, rect.Height }));
                }
                if (screen is CinematicsScreenClass || (screen is DynamicCinematicsScreenClass && !(Field(screen, "udsContainsButton") is bool && (bool)Field(screen, "udsContainsButton"))))
                {
                    nextTargets["screen:continue"] = new Target { Slot = -1, X = 1, Y = game.ScreenHeight - 40, Width = 100, Height = 30 };
                    screenControls.Add(GameAdapter.Obj("id", "screen:continue", "type", "button", "label", "Continue", "enabled", true,
                        "source", "screen_hit", "native_button", !NativeSceneReady(screen),
                        "rect", new[] { 1, game.ScreenHeight - 40, 100, 30 }));
                }
                if (screenControls.Count > 0 || screen is DynamicCinematicsScreenClass || screen is CinematicsScreenClass)
                    panels.Add(GameAdapter.Obj("name", screen.GetType().Name, "controls", screenControls,
                        "texts", screenFallback ? new object[0] : TextForUnique(Field(screen, "OwnBackground") as Bitmap),
                        "composed_fallback", screenFallback, "size", new[] { game.ScreenWidth, game.ScreenHeight },
                        "position", new[] { 0, 0 }, "order", -1, "kind", "screen"));
                string serialized = Transport.Json().Serialize(panels);
                string key = Workspace.Context(game) + ":" + Workspace.Revision + ":" + RuntimeHelpers.GetHashCode(screen) + ":" + serialized;
                // Only compare the current description with the previous one. The public
                // state token remains a random GUID; hashing these already-retained bytes
                // added CPU/allocations without changing the stale-control check.
                if (key != signature) { signature = key; stateId = Guid.NewGuid().ToString("N"); }
                targets = nextTargets; lastPanels = panels;
                int player = game.Data.Turn;
                var edit = game.EditObj;
                lastHud = GameAdapter.Obj("round", game.Data.Round, "player", player,
                    "regime", player >= 0 && player <= game.Data.RegimeCounter ? game.Data.RegimeObj[player].Name : "",
                    "selected_unit", edit.UnitSelected, "selected_hex", new[] { game.SelectX, game.SelectY },
                    "layers", GameAdapter.Obj("units", edit.layerUnits, "labels", edit.ShowLabel,
                        "hide_ap", edit.HideAS, "grid", edit.HexRasterOn, "regime_colors", edit.RegimeColoring,
                        "logistics", GameAdapter.LogisticsMode(game), "logistics_range", edit.ShowLISRange));
            }
            return GameAdapter.Obj("native", Enabled, "state_id", stateId, "context", Workspace.Context(game),
                "quit_requested", LibraryRuntime.QuitRequested,
                "ui_session", uiSession, "ui_serial", ++uiSerial,
                "cinematic_page", form.Screeny is DynamicCinematicsScreenClass ? GameAdapter.Obj("page",Field(form.Screeny,"pagenr"),"timer_active",Field(form.Screeny,"timerActive"),"timer_ms",Field(form.Screeny,"timerMs")) : null,
                "native_cinematic", Enabled && NativeSceneReady(form.Screeny),
                "graphics_revision", Workspace.GraphicsRevision, "busy", busy, "writable", Workspace.AllowWrite && (!busy || NativeHistory.Active(form)),
                "native_history", NativeHistory.Active(form),
                "battle_animation_active", game.EditObj.BattleTimerActive || BattleAnimations.Active(game, form),
                "setup_view_mode", NativePreview.Active(form) ? game.EditObj.SetViewMode2 : -1,
                "ready", GameAdapter.Ready(game, form), "frontend_storage_error", FrontendState.StorageError,
                "screen", form.Screeny == null ? "" : form.Screeny.GetType().Name,
                "canvas", new[] { game.ScreenWidth, game.ScreenHeight },
                "music", game.EditObj.IntroSoundOn, "audio", Workspace.AudioState(game),
                "order_type", game.EditObj.OrderType, "order_target_button", game.EditObj.useLeftRightClickMode && game.Data.RuleVar[701] > 0 ? 2 : 1,
                "movement_field", !busy && GameAdapter.Ready(game, form) ? MovementField(game) : null,
                "hud", lastHud, "panels", lastPanels,
                "rendering", GameAdapter.Obj("screen_compositions_skipped", SkippedCompositions, "map_paints_skipped", MapPaintsSkipped,
                    "hex_rasters_skipped", HexRastersSkipped, "graphics_draws_skipped", GraphicsDrawsSkipped, "controller_layout_passes", LayoutPasses, "frame_stream", false));
        }
        internal static void Apply(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            string kind = Workspace.Text(request, "kind");
            if (kind == "save")
            {
                if (!GameAdapter.Ready(game, form)) throw new BridgeError("not_ready", "Return to the map before saving.");
                string path = NativeDialogs.ChoosePath("Save game", game.AppPath_SAVEGAMES, "", "Shadow Empire saves|*.se1", true);
                if (!String.IsNullOrEmpty(path))
                {
                    path = LibraryRuntime.NativePath(path);
                    if (!path.EndsWith(".se1", StringComparison.OrdinalIgnoreCase)) path += ".se1";
                    game.Data.serialize(path);
                    game.HandyFunctionsObj.ZipFile(path);
                }
                return;
            }
            if (kind == "key" || kind == "hex" || kind == "system")
            {
                if (kind != "key" && Workspace.Text(request, "state_id") != stateId)
                    throw new BridgeError("stale_ui", "The screen changed; refresh before acting.");
                if (kind == "hex")
                {
                    if (!GameAdapter.Ready(game, form) && !NativeHistory.Active(form)) throw new BridgeError("not_ready", "Return to the map before targeting a hex.");
                    int x = GameAdapter.Argument(request, "x", -1), y = GameAdapter.Argument(request, "y", -1);
                    var map = game.Data.MapObj[game.EditObj.MapSelected];
                    if (x < 0 || y < 0 || x > map.MapWidth || y > map.MapHeight) throw new BridgeError("invalid_argument", "Hex is outside the map.");
                    Workspace.NativeHex(game, form, x, y, GameAdapter.Argument(request, "button", 1));
                }
                else if (kind == "system") Workspace.NativeSystem(game, form, Workspace.Text(request, "system"));
                else Workspace.NativeKey(game, form, request);
                return;
            }
            Target target;
            if (!targets.TryGetValue(Workspace.Text(request, "target"), out target)) throw new BridgeError("invalid_argument", "Unknown native control.");
            // A timer-driven repaint may rotate state_id while the same control remains current.
            // Accept an existing, live target in that case; a control from a replaced screen is
            // absent from the freshly rebuilt target map and still fails with stale_ui.
            if (Workspace.Text(request, "state_id") != stateId)
            {
                bool sameDocument = kind == "uds" && target.Part is UDSPartClass
                    && Workspace.Text(request, "control_token") == RuntimeHelpers.GetHashCode(target.Part).ToString("x");
                if (!sameDocument && kind != "click" && kind != "select" && kind != "cell" && kind != "value" && kind != "scroll")
                    throw new BridgeError("stale_ui", "The screen changed; refresh before acting.");
            }
            if (target.Part != null && !ReferenceEquals(target.Window.SubPartList[target.Slot], target.Part))
                throw new BridgeError("stale_ui", "This control was replaced; refresh before acting.");
            if (LibraryRuntime.Enabled && kind == "click" && target.Window is WelcomeWindowClass2 && target.Slot >= 0)
            {
                // The original button calls VB EndApp after disposing the game. Let the
                // windowless host finish this response and stop its owned session cleanly.
                var options = Array(target.Window, "opti");
                int partId = Array(target.Window, "SubPartID")[target.Slot];
                for (int option = 1; option <= game.ModCounter && option < options.Length; option++)
                    if (options[option] == partId && game.ModButType[option] == 5)
                    { LibraryRuntime.QuitRequested = true; return; }
            }
            int xPoint = target.X + Math.Max(1, target.Width / 2), yPoint = target.Y + Math.Max(1, target.Height / 2);
            if (kind == "scroll")
            {
                if(target.List==null) throw new BridgeError("invalid_argument","This control is not a list.");
                int top=GameAdapter.Argument(request,"top_item",target.List.TopItem+GameAdapter.Argument(request,"delta",0));
                var data=(ListClass)Field(target.List,"ListObj");
                target.List.TopItem=Math.Max(0,Math.Min(top,Math.Max(0,data.ListCount-Number(target.List,"ListSize",1))));
                ResetText(target.List);target.List.Paint();
                return;
            }
            if (kind == "uds")
            {
                var document = target.Part as UDSPartClass;
                if (document == null) throw new BridgeError("invalid_argument", "Not an interactive document.");
                NativeUds.Apply(game, form, document, target.X, target.Y, request);
                return;
            }
            if (kind == "click" && (request.ContainsKey("offset_x") || request.ContainsKey("offset_y")))
            {
                int x = GameAdapter.Argument(request, "offset_x", -1), y = GameAdapter.Argument(request, "offset_y", -1);
                if (x < 0 || y < 0 || x >= target.Width || y >= target.Height)
                    throw new BridgeError("invalid_argument", "Click point is outside the displayed control.");
                xPoint = target.X + x; yPoint = target.Y + y;
            }
            if (kind == "cell")
            {
                var matrix = target.Part as MatrixSubPartClass;
                if (matrix == null) throw new BridgeError("invalid_argument", "This is not a matrix.");
                var data = Field(matrix, "ListObj") as StringListClass;
                int row = GameAdapter.Argument(request, "row", -1), col = GameAdapter.Argument(request, "column", -1);
                if (data == null || row < 0 || row > data.Length || col < 0 || col > data.Width)
                    throw new BridgeError("invalid_argument", "Matrix cell is outside the table.");
                matrix.TopItemY = Math.Max(0, Math.Min(row, data.Length - Number(matrix, "ListSize", 1)));
                matrix.TopItemX = col;
                int cellWidth = Math.Max(Number(matrix, "colWidth", 70), (target.Width - 20) / Math.Max(1, data.Width + 1));
                int itemSize = Number(matrix, "ItemSize", 24);
                xPoint = target.X + Math.Max(2, Math.Min(cellWidth / 2, target.Width - 22));
                yPoint = target.Y + (row - matrix.TopItemY + 1) * itemSize + itemSize / 2;
            }
            else if (kind == "value")
            {
                if (target.Part == null || !target.Part.GetType().Name.Contains("Slider")) throw new BridgeError("invalid_argument", "This control is not a slider.");
                int value = GameAdapter.Argument(request, "value", -1), minimum = Number(target.Part, "minval"), maximum = Number(target.Part, "maxval", 100);
                if (value < minimum || value > maximum) throw new BridgeError("invalid_argument", "Slider value is outside its range.");
                int sliderX=target.X+40+(int)Math.Ceiling((double)(target.Width-91)*value/Math.Max(1,maximum));
                if(target.Part is NumberSliderSubPartClass2) Workspace.Click(form,sliderX,target.Y+29,1);
                else Workspace.NativeDrag(game,form,target.X+41,target.Y+29,sliderX,target.Y+29);
                return;
            }
            if (kind == "select")
            {
                if (target.List == null) throw new BridgeError("invalid_argument", "This control is not a list.");
                int row = GameAdapter.Argument(request, "row", -1);
                var data = (ListClass)Field(target.List, "ListObj");
                if (row < 0 || row > data.ListCount) throw new BridgeError("invalid_argument", "List row is outside the list.");
                int visible = Number(target.List, "ListSize", 1);
                target.List.TopItem = Math.Max(0, Math.Min(row, data.ListCount - visible));
                int header = Field(target.List, "DoTopAndBottom") is bool && (bool)Field(target.List, "DoTopAndBottom") ? 1 : 0;
                int itemSize = Number(target.List, "ItemSize", 24);
                xPoint = target.X + Math.Min(30, Math.Max(2, target.Width / 2));
                yPoint = target.Y + (row - target.List.TopItem + header) * itemSize + itemSize / 2;
            }
            else if (kind != "click" && kind != "cell") throw new BridgeError("invalid_argument", "Unsupported native action.");
            Workspace.Click(form, xPoint, yPoint, GameAdapter.Argument(request, "button", 1));
        }

        internal static bool PresentationAction(Dictionary<string, object> request)
        {
            string kind = Workspace.Text(request, "kind");
            if(kind=="scroll")
            {
                Target listTarget;
                return request.ContainsKey("target") && targets.TryGetValue(Convert.ToString(request["target"]),out listTarget) && listTarget.List!=null;
            }
            if (kind != "click" && kind != "select") return false;
            Target target;
            if (!request.ContainsKey("target") || !targets.TryGetValue(Convert.ToString(request["target"]), out target) || target.Window == null) return false;
            string window = target.Window.GetType().Name;
            // Only the known navigation hit regions; end turn/decision buttons are parts
            // and continue to invalidate the world through the normal mutation path.
            if (target.Part == null && (window == "ResourceWindowClass2" || window == "LeftSideBar"
                || window == "RightSideBar" || window == "UdsOrderWindowClass")) return true;
            if (window == "TabManagementWindowClass2" && target.List != null) return true;
            string description = target.Part == null ? "" : target.Part.Descript ?? "";
            return window == "RightSideBar" && description.StartsWith("Show ", StringComparison.Ordinal)
                && (description.Contains("Logistical Points") || description.Contains("Bottlenecks") || description.Contains("Units Operational Logistics"));
        }
        internal static bool HistoryAction(Dictionary<string, object> request)
        {
            string kind = Workspace.Text(request,"kind");
            if (kind == "hex") return true;
            if (kind == "key") return GameAdapter.Argument(request,"key",-1)==80 || GameAdapter.Argument(request,"key",-1)==27;
            Target target;
            return (kind == "click" || kind == "value") && request.ContainsKey("target") && targets.TryGetValue(Convert.ToString(request["target"]),out target)
                && (target.Window is HistoryWindowClass2 || target.Window is HistoryOrderWindowClass);
        }
    }
}
