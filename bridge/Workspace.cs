using System;
using System.Collections;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Threading;
using System.Windows.Forms;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Bridge-driven camera pans move many steps per second. Recomputing the hover path for a
    // stationary cursor would repaint the whole map on every step; refresh it when the keys stop.
    [HarmonyPatch]
    internal static class HoverPathPatch
    {
        [ThreadStatic] internal static bool Suppress;
        static bool Prepare() { return GameLoopPatch.CompatibleBuild(); }
        static MethodBase TargetMethod() { return AccessTools.Method(typeof(MapWindowClass2), "CheckMovePath"); }
        static bool Prefix() { return !Suppress; }
    }

    // Profiling the original map scroll: the Shift* methods dominate camera panning.
    [HarmonyPatch]
    internal static class ShiftTimingPatch
    {
        [ThreadStatic] private static long started;
        internal static double LastShiftMs;
        static bool Prepare() { return GameLoopPatch.CompatibleBuild(); }
        static IEnumerable<MethodBase> TargetMethods()
        {
            foreach (string name in new[] { "ShiftLeft", "ShiftRight", "ShiftUp", "ShiftDown" })
            {
                var method = AccessTools.Method(typeof(MapPartClass), name);
                if (method != null) yield return method;
            }
        }
        static void Prefix() { started = System.Diagnostics.Stopwatch.GetTimestamp(); }
        static void Postfix()
        {
            if (started == 0) return;
            LastShiftMs = (System.Diagnostics.Stopwatch.GetTimestamp() - started) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
            started = 0;
        }
    }

    // Original UI controllers remain responsible for all legality checks and costs.
    internal static class Workspace
    {
        internal static bool AllowWrite;
        internal static string IconPng = "";
        private static bool virtualPointer;
        internal static string StartupSave = "";
        internal static string Epoch = Guid.NewGuid().ToString("N");
        internal static long Revision;
        internal static long CanvasRevision;
        internal static double LastQueueMs, LastDispatchMs, LastZoomMoveMs, LastZoomWheelMs;
        internal static double LastPanKeyMs, LastPanPaintMs;
        internal static object LastInputTimestamp = 0;
        private static long capturedCanvas = -1;
        internal static bool Loading;
        private static bool startupAttempted;
        private static object lastData;
        private static int lastCampaign = -1;
        private static string frameId = "";
        private static string frameContext;
        internal static Dictionary<string, object> LastFrame;
        private sealed class FrameTicket
        {
            internal string Context, Layout;
            internal long Revision;
            internal object Screen;
            internal int CornerX, CornerY, Zoom, X, Y, Unit;
        }
        private static readonly Dictionary<string, FrameTicket> frames = new Dictionary<string, FrameTicket>();
        private static readonly Queue<string> frameOrder = new Queue<string>();
        private static string lastLayout = "";

        private static void RememberFrame(GameClass game, Form1 form, string id = null)
        {
            string key = id ?? frameId;
            if (!frames.ContainsKey(key)) frameOrder.Enqueue(key);
            frames[key] = new FrameTicket { Context = Context(game), Revision = Revision, Screen = form.Screeny,
                Layout = lastLayout, CornerX = game.CornerX, CornerY = game.CornerY, Zoom = game.EditObj.Zoom,
                X = game.SelectX, Y = game.SelectY, Unit = game.EditObj.UnitSelected };
            while (frameOrder.Count > 128) frames.Remove(frameOrder.Dequeue());
        }

        private static bool CurrentFrame(GameClass game, Form1 form, string id)
        {
            FrameTicket ticket;
            return frames.TryGetValue(id, out ticket) && ticket.Context == Context(game) && ticket.Revision == Revision
                && ReferenceEquals(ticket.Screen, form.Screeny) && ticket.Layout == lastLayout
                && ticket.CornerX == game.CornerX && ticket.CornerY == game.CornerY && ticket.Zoom == game.EditObj.Zoom
                && ticket.X == game.SelectX && ticket.Y == game.SelectY && ticket.Unit == game.EditObj.UnitSelected;
        }
        private static readonly Dictionary<string, object> operations = new Dictionary<string, object>();
        private static readonly Dictionary<string, string> operationArgs = new Dictionary<string, string>();
        private static readonly Queue<string> operationOrder = new Queue<string>();
        private static Dictionary<string, object> O(params object[] pairs) { return GameAdapter.Obj(pairs); }
        private static int I(Dictionary<string, object> r, string k, int fallback = -1) { return GameAdapter.Argument(r, k, fallback); }
        internal static string Context(GameClass g) { return Epoch + ":" + g.Data.Round + ":" + g.Data.Turn; }
        internal static string GraphicsRevision { get { return Epoch + ":" + Revision; } }

        internal static void Configure(Dictionary<string, object> config)
        {
            object value;
            AllowWrite = config.TryGetValue("allow_write", out value) && value is bool && (bool)value;
            virtualPointer = config.TryGetValue("virtual_pointer", out value) && value is bool && (bool)value;
            StartupSave = config.TryGetValue("startup_save", out value) ? Convert.ToString(value) : "";
            SharedFrames.Configure(config);
            SaveStorage.Configure(config);
            string iconPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "se1.ico");
            if (File.Exists(iconPath))
                try
                {
                    using (var icon = new Icon(iconPath, 96, 96))
                    using (var bitmap = icon.ToBitmap())
                    using (var stream = new MemoryStream())
                    { bitmap.Save(stream, ImageFormat.Png); IconPng = Convert.ToBase64String(stream.ToArray()); }
                }
                catch (Exception error) { Transport.Log("Could not load installed game icon: " + error.Message); }
        }

        // Called on the UI thread, even while the original load worker is active.
        internal static void Tick(GameClass game, Form1 form)
        {
            if (Loading)
            {
                if (!(form.Screeny is PlayScreenClass2) && !(form.Screeny is GameLoopScreenClass2)) return;
                Loading = false;
                Epoch = Guid.NewGuid().ToString("N");
                Revision++;
                lastData = game.Data;
                lastCampaign = game.Data.GameID;
                Transport.Log("Loaded copied save; screen=" + form.Screeny.GetType().Name + ", round=" + game.Data.Round);
            }
            if (lastData != null && (!ReferenceEquals(lastData, game.Data) || lastCampaign != game.Data.GameID))
            {
                Epoch = Guid.NewGuid().ToString("N");
                Revision++;
            }
            lastData = game.Data;
            lastCampaign = game.Data.GameID;
            SaveStorage.Apply(game);
            FrontendState.Observe(game);
            ReportFeed.Observe(game);
            if (!startupAttempted && !String.IsNullOrEmpty(StartupSave) && !GameAdapter.Busy(game, form))
            {
                startupAttempted = true;
                StartLoad(game, form, Path.Combine(AppDomain.CurrentDomain.BaseDirectory, StartupSave));
            }
        }

        internal static object Dispatch(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            string command = (string)request["command"];
            if (command == "get_native_history") return NativeHistory.Get(game,form,request);
            if (NativeUi.Enabled && (command == "get_ui_frame" || command == "get_map_tiles"))
                throw new BridgeError("native_rendering", "Bitmap presentation is disabled. Use get_native_ui and source assets, or launch --compatibility-ui.");
            if (command == "get_ui_frame")
            {
                if (SharedFrames.Enabled) return DescribeShared(game, form);
                var result = (Dictionary<string, object>)Frame(game, form);
                object previous;
                if (request.TryGetValue("last_frame_id", out previous) && Convert.ToString(previous) == frameId) result.Remove("png");
                return result;
            }
            if (command == "get_systems") return O("systems", Systems(game, form));
            if (command == "hover_hex") return NativeHover(game, form, request);
            if (command == "get_cinematic_frame") return CinematicFrame(game, form, request.ContainsKey("last_frame_id") ? Text(request, "last_frame_id") : "", request.ContainsKey("raw_rgba") && Convert.ToBoolean(request["raw_rgba"]));
            if (command == "get_map_tiles") return Tiles(game, form, request);
            if (command == "get_map_counters") return Counters(game, form, request);
            if (command == "get_operation")
            {
                object result;
                return operations.TryGetValue(Text(request, "operation_id"), out result)
                    ? O("result", result is BridgeError ? null : result, "error", result is BridgeError ? ((BridgeError)result).Message : null)
                    : O("status", "unknown");
            }
            if (command != "native_action" && command != "ui_input" && command != "open_system" && command != "select_unit"
                && command != "move_unit" && command != "load_save" && command != "resize_canvas"
                && command != "set_audio" && command != "planned_move_step" && command != "set_frontend_state")
                throw new BridgeError("unknown_command", "Unsupported bridge command.");
            string kind = request.ContainsKey("kind") ? Convert.ToString(request["kind"]) : "";
            bool presentationOnly = command == "ui_input"
                && (kind == "move" || kind == "pan" || kind == "zoom" || kind == "wheel" || kind == "center");
            if (!AllowWrite && command != "load_save" && command != "resize_canvas" && command != "set_frontend_state" && !presentationOnly)
                throw new BridgeError("read_only", "This session was launched with writes disabled.");
            string operation = Text(request, "operation_id");
            if (operation.Length < 16 || operation.Length > 128)
                throw new BridgeError("invalid_argument", "A unique operation_id (16–128 characters) is required.");
            var fingerprint = new Dictionary<string, object>(request);
            fingerprint.Remove("id");
            string arguments = Transport.Json().Serialize(fingerprint);
            object cached;
            if (operations.TryGetValue(operation, out cached))
            {
                if (operationArgs[operation] != arguments) throw new BridgeError("operation_conflict", "This operation_id was already used with different arguments.");
                if (cached is BridgeError) throw (BridgeError)cached;
                return cached;
            }
            bool historyAction = command == "native_action" && NativeHistory.Active(form) && NativeUi.HistoryAction(request);
            if (command != "load_save" && Text(request, "context") != Context(game)
                && !(historyAction && Text(request,"context").StartsWith(Epoch+":",StringComparison.Ordinal)))
                throw new BridgeError("stale_context", "The save, round or active player changed. Refresh before acting.");
            object response;
            try
            {
                if (command == "native_action")
                {
                    if ((GameAdapter.PresentationBusy(game) || form.Buisy || NativeDialogs.HasActive) && !historyAction)
                        throw new BridgeError("busy", "The engine is busy.");
                    // These original controllers only change selection/navigation. Keeping
                    // the world revision avoids rebuilding every terrain chunk and counter
                    // atlas on a key release, map selection, or entry into move mode.
                    bool selection = kind == "hex" && game.EditObj.OrderType == 0 && I(request, "button", 1) == 1;
                    bool navigationControl = historyAction || NativeUi.PresentationAction(request);
                    int key = kind == "key" ? I(request, "key", -1) : -1;
                    bool navigation = kind == "key" && ((request.ContainsKey("pressed") && !Convert.ToBoolean(request["pressed"]))
                        || key == 27 || key == 77 || key == 86 || key == 78 || key == 72 || key == 115);
                    bool ordinaryMove = kind == "hex" && game.EditObj.OrderType == 1 && game.EditObj.tempGroupMoveCounter < 0;
                    NativeUi.Apply(game, form, request);
                    if (!selection && !navigation && !navigationControl && kind != "system") Revision++;
                    if (ordinaryMove && GameAdapter.Ready(game, form) && (game.EditObj.OrderType == 0 || game.EditObj.OrderType == 1) && game.EditObj.DoCardSlot < 0)
                        CounterSprites.MovementRevision(Revision);
                    presentationOnly = true; // Native revision was handled before producing the response.
                    response = O("status", "applied", "context", Context(game), "graphics_revision", GraphicsRevision,
                        "ui", NativeUi.Get(game, form));
                    if (ordinaryMove && request.ContainsKey("include_move_presentation") && Convert.ToBoolean(request["include_move_presentation"])
                        && GameAdapter.Ready(game,form))
                    {
                        // Deliver the authoritative destination and matching artwork in one
                        // reply, rather than three frontend frame/round-trip boundaries.
                        var output = (Dictionary<string,object>)response;
                        try
                        {
                            var snapshot=(Dictionary<string,object>)GameAdapter.Execute(game,form,O("command","get_snapshot"));
                            output["snapshot"] = NativeWorldDelta.Describe(request,snapshot);
                            var counterRequest = O("context",Context(game),"graphics_revision",GraphicsRevision,"raw_rgba",true);
                            if(request.ContainsKey("known_counter_assets")) counterRequest["known_counter_assets"]=request["known_counter_assets"];
                            output["counters"] = Counters(game,form,counterRequest);
                        }
                        catch(Exception error) { Transport.Log("Movement presentation deferred: " + error.Message); }
                    }
                    if (request.ContainsKey("audio_after"))
                        ((Dictionary<string, object>)response)["audio_events"] = AudioFeed.Query(O("after", request["audio_after"],
                            "epoch", request.ContainsKey("audio_epoch") ? request["audio_epoch"] : ""));
                }
                else if (command == "set_frontend_state")
                {
                    response = FrontendState.Set(game, request);
                    presentationOnly = true;
                }
                else if (command == "planned_move_step")
                {
                    response = MovementOrders.Run(game, form, request, true);
                    var result = (Dictionary<string,object>)response;
                    if (Convert.ToString(result["status"]) == "moved" || Convert.ToString(result["status"]) == "arrived")
                    { Revision++; CounterSprites.MovementRevision(Revision); }
                    result["graphics_revision"] = GraphicsRevision;
                    result["ui"] = NativeUi.Get(game, form);
                    presentationOnly = true;
                }
                else if (command == "resize_canvas")
                {
                    int width = I(request, "width"), height = I(request, "height");
                    if (width < 1280 || height < 768 || width > 3840 || height > 2160)
                        throw new BridgeError("invalid_argument", "Canvas must be between 1280x768 and 3840x2160.");
                    bool menu = form.Screeny is FirstScreenClass2;
                    if ((!menu && !GameAdapter.Ready(game, form)) || game.EditObj.OrderType != 0)
                        throw new BridgeError("not_ready", "Canvas reflow requires the menu or idle map with no active order.");
                    bool busy = form.Buisy; form.Buisy = true;
                    try { NativeCanvas.Resize(game, form, width, height); }
                    finally { form.Buisy = busy; }
                    Revision++;
                    CounterSprites.PresentationRevision(Revision);
                    presentationOnly = true;
                    response = O("status", "resized", "width", width, "height", height);
                }
                else if (command == "load_save")
                {
                    StartLoad(game, form, Text(request, "save_path"));
                    response = O("status", "loading");
                }
                else if (command == "set_audio")
                {
                    object value;
                    bool changed = false;
                    if (request.TryGetValue("music", out value) && value is bool)
                    { game.EditObj.IntroSoundOn = (bool)value; changed = true; }
                    if (request.TryGetValue("sound", out value) && value is bool)
                    { game.EditObj.SoundOn = (bool)value; changed = true; }
                    // Persist through the original preference writer; a failure here must not
                    // discard the live setting.
                    if (changed)
                        try { game.EditObj.Save(game.AppPath + "editobj.txt"); }
                        catch (Exception error) { Transport.Log("Audio preference save failed: " + error.Message); }
                    response = O("status", "applied", "audio", AudioState(game),
                        "context", Context(game), "graphics_revision", GraphicsRevision);
                }
                else if (command == "ui_input" || command == "open_system")
                {
                    // Camera and hover input are relative to the live view, not a snapshot.
                    // Clicks, drags and keys still need the exact frame they were aimed at.
                    if (!presentationOnly && !CurrentFrame(game, form, Text(request, "frame_id")))
                        throw new BridgeError("stale_frame", "The original interface changed. Refresh the interface and try again.");
                    object timestamp;
                    if (request.TryGetValue("client_timestamp", out timestamp)) LastInputTimestamp = timestamp;
                    if (command == "ui_input") Input(game, form, request);
                    else OpenSystem(game, form, Text(request, "system"));
                    response = O("status", "applied", "context", Context(game), "graphics_revision", GraphicsRevision);
                }
                else
                {
                    if (!GameAdapter.Ready(game, form)) throw new BridgeError("not_ready", "Return to the active human player's map before issuing orders.");
                    int index = I(request, "unit");
                    if (index < 0 || index > game.Data.UnitCounter || index >= game.Data.UnitObj.Length)
                        throw new BridgeError("invalid_argument", "Invalid formation index.");
                    var unit = game.Data.UnitObj[index];
                    if (unit == null || unit.Regime != game.Data.Turn || unit.PreDef != -1 || unit.X < 0 || unit.Y < 0)
                        throw new BridgeError("invalid_argument", "Select a current player's on-map formation.");
                    if (I(request, "origin_x") != unit.X || I(request, "origin_y") != unit.Y || I(request, "map") != unit.Map)
                        throw new BridgeError("stale_context", "The formation moved or the index changed. Refresh before acting.");
                    Select(game, form, index);
                    if (command == "move_unit")
                    {
                        int x = I(request, "x"), y = I(request, "y");
                        var map = game.Data.MapObj[unit.Map];
                        if (x < 0 || y < 0 || x >= map.HexObj.GetLength(0) || y >= map.HexObj.GetLength(1))
                            throw new BridgeError("invalid_argument", "Destination is outside the map.");
                        // Activate the actual move order, then feed the target through the actual map controller.
                        Key(form, 77);
                        if (game.EditObj.OrderType != 1 && game.EditObj.OrderType != 48)
                            throw new BridgeError("order_unavailable", "The original game did not enable a movement order for this formation.");
                        ClickHex(game, form, x, y, unit.Map, game.EditObj.useLeftRightClickMode && game.Data.RuleVar[701] > 0 ? 2 : 1);
                    }
                    Revision++;
                    if(command=="select_unit") CounterSprites.PresentationRevision(Revision);
                    presentationOnly = true; // This branch already advanced the revision.
                    string status = command != "move_unit" ? "applied" : (unit.X != I(request, "origin_x") || unit.Y != I(request, "origin_y")) ? "moved" : game.EditObj.OrderType > 0 ? "pending" : "rejected";
                    response = O("status", status, "unit", index, "x", unit.X, "y", unit.Y,
                        "order_type", game.EditObj.OrderType, "context", Context(game), "graphics_revision", GraphicsRevision);
                }
            }
            catch (Exception exception)
            {
                if (!presentationOnly) Revision++; // A failed action may still change selection or open a dialog.
                var error = exception as BridgeError ?? new BridgeError("operation_failed", Describe(exception));
                Remember(operation, arguments, error);
                if (!(exception is BridgeError)) Transport.Log("Action failed: " + exception);
                throw error;
            }
            if (!presentationOnly) Revision++;
            Remember(operation, arguments, response);
            return response;
        }

        // The original cinematic/event/history screens contain video-style artwork that is not
        // expressible as UI draw commands. Compose that one screen with the original renderer and
        // return a frame image; ordinary map/UI presentation stays native.
        private static string cinematicId = "", cinematicPng = "", cinematicFile = "", cinematicKey = "";
        private static byte[] cinematicPixels;
        private static int cinematicWidth, cinematicHeight, cinematicSlot;
        internal static object CinematicFrame(GameClass game, Form1 form, string lastId = "", bool raw = false)
        {
            if (form == null || form.Screeny == null) throw new BridgeError("not_ready", "No screen.");
            var screen = form.Screeny;
            bool supported = screen is DynamicCinematicsScreenClass || screen is CinematicsScreenClass
                || screen is HistoryScreenClass2 || screen is GameLoopScreenClass2;
            if (!supported) throw new BridgeError("not_ready", "The current screen has no cinematic frame.");
            bool wasEnabled = NativeUi.Enabled;
            // Native host repaint requests increment CanvasRevision even when composition is
            // suppressed. History/progress animation continues to paint on every request.
            string key = Context(game) + ":" + screen.GetHashCode() + ":" + CanvasRevision + ":" + GraphicsRevision
                + ":" + game.ScreenWidth + ":" + game.ScreenHeight;
            bool reusable = wasEnabled && (screen is DynamicCinematicsScreenClass || screen is CinematicsScreenClass);
            if (!reusable || key != cinematicKey)
            {
                NativeUi.Enabled = false;
                try
                {
                    // Paint returns controller-owned memory; only the clone is ours.
                    var bitmap = screen.Paint();
                    if (bitmap == null) throw new BridgeError("not_ready", "The cinematic screen has not painted.");
                    using (var copy = bitmap.Clone(new Rectangle(0, 0, bitmap.Width, bitmap.Height), PixelFormat.Format32bppArgb))
                    {
                        var pixels = RgbaPixels(copy, true);
                        string hash;
                        using (var sha = SHA256.Create()) hash = Convert.ToBase64String(sha.ComputeHash(pixels));
                        string id = Context(game) + ":" + screen.GetHashCode() + ":" + copy.Width + ":" + copy.Height + ":" + hash;
                        if (id != cinematicId)
                        {
                            cinematicId = id; cinematicPixels = pixels; cinematicPng = ""; cinematicFile = "";
                            cinematicWidth = copy.Width; cinematicHeight = copy.Height;
                        }
                        cinematicKey = key;
                    }
                }
                finally { NativeUi.Enabled = wasEnabled; }
            }
            var result = O("screen", screen.GetType().Name, "width", cinematicWidth, "height", cinematicHeight,
                "context", Context(game), "frame_id", cinematicId, "unchanged", cinematicId == lastId);
            if (cinematicId == lastId) return result;
            if (raw && wasEnabled)
            {
                if (cinematicFile.Length == 0)
                {
                    // Two alternating, atomically replaced local files bound disk usage and
                    // avoid compression/base64/JSON work on the simulation thread.
                    cinematicSlot = 1 - cinematicSlot;
                    cinematicFile = "segodot-cache/cinematic-" + cinematicSlot + ".rgba";
                    PublishPixels(cinematicFile, cinematicPixels);
                }
                result["rgba_path"] = cinematicFile;
            }
            else
            {
                if (cinematicPng.Length == 0)
                {
                    using (var copy = new Bitmap(cinematicWidth, cinematicHeight, PixelFormat.Format32bppArgb))
                    {
                        var bgra = (byte[])cinematicPixels.Clone();
                        for (int i = 0; i < bgra.Length; i += 4)
                        { byte red = bgra[i]; bgra[i] = bgra[i + 2]; bgra[i + 2] = red; }
                        var bits = copy.LockBits(new Rectangle(0, 0, copy.Width, copy.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                        try
                        {
                            for (int y = 0; y < copy.Height; y++)
                                Marshal.Copy(bgra, y * copy.Width * 4, IntPtr.Add(bits.Scan0, y * bits.Stride), copy.Width * 4);
                        }
                        finally { copy.UnlockBits(bits); }
                        using (var stream = new MemoryStream())
                        { copy.Save(stream, ImageFormat.Png); cinematicPng = Convert.ToBase64String(stream.ToArray()); }
                    }
                }
                result["png"] = cinematicPng;
            }
            return result;
        }

        internal static byte[] RgbaPixels(Bitmap bitmap, bool opaque)
        {
            var bits = bitmap.LockBits(new Rectangle(0, 0, bitmap.Width, bitmap.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            var pixels = new byte[bitmap.Width * bitmap.Height * 4];
            try
            {
                for (int y = 0; y < bitmap.Height; y++)
                    Marshal.Copy(IntPtr.Add(bits.Scan0, y * bits.Stride), pixels, y * bitmap.Width * 4, bitmap.Width * 4);
            }
            finally { bitmap.UnlockBits(bits); }
            for (int i = 0; i < pixels.Length; i += 4)
            {
                byte blue = pixels[i]; pixels[i] = pixels[i + 2]; pixels[i + 2] = blue;
                if (opaque) pixels[i + 3] = 255;
            }
            return pixels;
        }
        internal static void PublishPixels(string relative, byte[] pixels)
        {
            string file = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "graphics", relative);
            Directory.CreateDirectory(Path.GetDirectoryName(file));
            File.WriteAllBytes(file + ".tmp", pixels);
            if (File.Exists(file)) File.Replace(file + ".tmp", file, null);
            else File.Move(file + ".tmp", file);
        }

        private static string Describe(Exception error)
        {
            string where = "";
            if (!String.IsNullOrEmpty(error.StackTrace))
            {
                string first = error.StackTrace.Split('\n')[0].Trim();
                int at = first.IndexOf(" at ", StringComparison.Ordinal);
                where = at >= 0 ? first.Substring(at + 4) : first;
                int args = where.IndexOf('(');
                if (args > 0) where = where.Substring(0, args);
            }
            return "Original action failed: " + error.GetType().Name
                + (where.Length == 0 ? "" : " at " + where) + ": " + error.Message;
        }

        private static void Remember(string operation, string arguments, object result)
        {
            operations[operation] = result;
            operationArgs[operation] = arguments;
            operationOrder.Enqueue(operation);
            while (operationOrder.Count > 256)
            {
                string old = operationOrder.Dequeue();
                operations.Remove(old);
                operationArgs.Remove(old);
            }
        }

        internal static string Text(Dictionary<string, object> r, string key)
        {
            object value;
            if (!r.TryGetValue(key, out value) || !(value is string))
                throw new BridgeError("invalid_argument", key + " must be a string.");
            return (string)value;
        }

        private static void StartLoad(GameClass game, Form1 form, string path)
        {
            if (Loading) throw new BridgeError("busy", "A save is already loading.");
            if (LibraryRuntime.Enabled) { LibraryRuntime.Load(path); return; }
            path = LibraryRuntime.NativePath(path);
            if (!path.EndsWith(".se1", StringComparison.OrdinalIgnoreCase) || !File.Exists(path))
                throw new BridgeError("invalid_argument", "Choose an existing .se1 save.");
            ReportFeed.Reset();
            string destination = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "savedgames", "segodot-active.se1");
            Directory.CreateDirectory(Path.GetDirectoryName(destination));
            if (Path.GetFullPath(path) != Path.GetFullPath(destination)) File.Copy(path, destination, true);
            FrontendState.PrepareLoad(path);
            game.EditObj.LoadFileName = destination;
            game.EditObj.LoadingResult = LoadType.None;
            game.EditObj.LoadNoNewEdit = false;
            game.EditObj.ButtonLoadMode = false;
            game.EditObj.TutMode = false;
            // Use exactly the original menu -> loading popup -> normal play-screen transition.
            // LoadWindow owns/joins its worker; the original timers must see that popup while Data changes.
            bool wasBusy = form.Buisy;
            form.Buisy = true; // Constructors pump Windows messages; hide the disposed screen from reentrant timers.
            try
            {
                form.Screeny.Dispose();
                form.StoredScreeny = null;
                game.EditObj.ShownWelcome = false;
                form.Screeny = new FirstScreenClass2(ref game, form, true);
                foreach (var window in Windows(form))
                    if (window is WelcomeWindowClass2)
                    { game.EditObj.MyDelegate = ((WelcomeWindowClass2)window).PopUpRefresh; break; }
                form.StoredScreeny = form.Screeny;
                game.EditObj.PopupValue = 17;
                form.Screeny = new MessagePopUpScreenClass2(ref game, form);
                Loading = true;
                form.PaintScreeny();
            }
            finally { form.Buisy = wasBusy; }
        }

        private static FieldInfo Field(Type type, string name) { return AccessTools.Field(type, name); }
        private static readonly WindowClass[] noWindows = new WindowClass[0];
        internal static WindowClass[] Windows(Form1 form) { return (WindowClass[])Field(typeof(ScreenClass), "WindowList").GetValue(form.Screeny) ?? noWindows; }
        private static int[] ScreenArray(Form1 form, string name) { return (int[])Field(typeof(ScreenClass), name).GetValue(form.Screeny); }
        private static int WindowCount(Form1 form) { return (int)Field(typeof(ScreenClass), "WindowCounter").GetValue(form.Screeny); }

        private static bool capturedBusy;
        private static long streamRevision = -1;
        private static bool streamBusy;
        private static object streamScreen;
        private static List<object> streamControls;
        internal static Dictionary<string, object> StreamFrame(GameClass game, Form1 form, int width, int height, string id)
        {
            bool busy = GameAdapter.PresentationBusy(game);
            if (streamRevision != Revision || streamBusy != busy || !ReferenceEquals(streamScreen, form.Screeny) || streamControls == null)
            {
                streamControls = busy ? new List<object>() : Controls(form);
                lastLayout = Transport.Json().Serialize(streamControls);
                streamRevision = Revision; streamScreen = form.Screeny; streamBusy = busy;
            }
            RememberFrame(game, form, id);
            var result = O("frame_id", id, "context", Context(game), "graphics_revision", GraphicsRevision,
                "width", width, "height", height, "screen", form.Screeny.GetType().Name,
                "busy", busy, "writable", AllowWrite && !busy, "order_type", game.EditObj.OrderType,
                "camera", new[] { game.CornerX, game.CornerY, game.EditObj.Zoom }, "map_rect", MapRect(form),
                "audio", AudioState(game),
                "pixel_format", "bgra8", "last_input_timestamp", LastInputTimestamp,
                "queue_ms", LastQueueMs, "dispatch_ms", LastDispatchMs,
                "zoom_move_ms", LastZoomMoveMs, "zoom_wheel_ms", LastZoomWheelMs,
                "pan_key_ms", LastPanKeyMs, "pan_paint_ms", LastPanPaintMs,
                "shift_ms", ShiftTimingPatch.LastShiftMs);
            return result;
        }

        // Input handlers paint while dispatching, so their frame already exists. Retag it with the
        // post-action revision instead of copying the 8 MiB canvas a second time.
        internal static void RevalidateFrame(GameClass game, Form1 form)
        {
            if (!SharedFrames.Enabled || SharedFrames.Count == 0 || form.Screeny == null) return;
            RememberFrame(game, form, SharedFrames.CurrentId);
        }

        // Socket frame requests carry metadata only when the native client reads the shared
        // mailbox. The PNG fallback remains for builds without a frame_path.
        internal static Dictionary<string, object> DescribeShared(GameClass game, Form1 form)
        {
            if (SharedFrames.LastMetadata == null) SharedFrames.Publish(form, true);
            if (SharedFrames.LastMetadata == null)
                throw new BridgeError("not_ready", "The original interface has not been painted yet.");
            var result = new Dictionary<string, object>(SharedFrames.LastMetadata);
            bool busy = GameAdapter.PresentationBusy(game);
            result["frame_id"] = SharedFrames.CurrentId;
            result["context"] = Context(game);
            result["graphics_revision"] = GraphicsRevision;
            result["width"] = game.ScreenWidth;
            result["height"] = game.ScreenHeight;
            result["screen"] = form.Screeny.GetType().Name;
            result["busy"] = busy;
            result["writable"] = AllowWrite && !busy;
            result["order_type"] = game.EditObj.OrderType;
            result["camera"] = new[] { game.CornerX, game.CornerY, game.EditObj.Zoom };
            result["map_rect"] = MapRect(form);
            result["pixel_format"] = "bgra8";
            result["shared"] = true;
            result["controls"] = busy ? new List<object>() : Controls(form);
            result["systems"] = Systems(game, form);
            result["audio"] = AudioState(game);
            result["last_input_timestamp"] = LastInputTimestamp;
            RememberFrame(game, form, SharedFrames.CurrentId);
            return result;
        }

        private static int[] MapRect(Form1 form)
        {
            var windows = Windows(form); var wx = ScreenArray(form, "WindowX"); var wy = ScreenArray(form, "WindowY");
            for (int w = 0; w <= WindowCount(form) && w < windows.Length; w++)
                if (windows[w] is MapWindowClass2)
                {
                    var window = windows[w];
                    var sx = (int[])Field(typeof(WindowClass), "SubPartX").GetValue(window);
                    var sy = (int[])Field(typeof(WindowClass), "SubPartY").GetValue(window);
                    var sw = (int[])Field(typeof(WindowClass), "SubPartW").GetValue(window);
                    var sh = (int[])Field(typeof(WindowClass), "SubPartH").GetValue(window);
                    return new[] { wx[w] + sx[0], wy[w] + sy[0], sw[0], sh[0] };
                }
            return new int[0];
        }
        internal static object Frame(GameClass game, Form1 form, bool completedPaint = false)
        {
            bool busy = GameAdapter.PresentationBusy(game);
            if (LastFrame != null && capturedCanvas == CanvasRevision && frameContext == Context(game) && capturedBusy == busy)
            {
                LastFrame["graphics_revision"] = GraphicsRevision;
                RememberFrame(game, form);
                return new Dictionary<string, object>(LastFrame);
            }
            // During simulation, use only the bitmap just composited by the original paint routine.
            // Never ask it to compose while its worker is updating simulation/window data.
            Bitmap bitmap = completedPaint ? (Bitmap)Field(typeof(ScreenClass), "OwnBitmap").GetValue(form.Screeny) : form.Screeny.Paint();
            if (bitmap == null) throw new BridgeError("not_ready", "This screen has no bitmap yet.");
            byte[] png;
            using (var stream = new MemoryStream()) { bitmap.Save(stream, ImageFormat.Png); png = stream.ToArray(); }
            using (var sha = SHA256.Create()) frameId = Convert.ToBase64String(sha.ComputeHash(png));
            frameContext = Context(game);
            capturedCanvas = CanvasRevision;
            capturedBusy = busy;
            var controls = busy ? new List<object>() : Controls(form);
            lastLayout = Transport.Json().Serialize(controls);
            LastFrame = O("png", Convert.ToBase64String(png), "width", bitmap.Width, "height", bitmap.Height,
                "frame_id", frameId, "context", frameContext, "graphics_revision", GraphicsRevision,
                "screen", form.Screeny.GetType().Name, "controls", controls, "systems", Systems(game, form),
                "audio", AudioState(game),
                "camera", new[] { game.CornerX, game.CornerY, game.EditObj.Zoom }, "map_rect", MapRect(form),
                "writable", AllowWrite && !busy, "busy", busy, "order_type", game.EditObj.OrderType);
            RememberFrame(game, form);
            return new Dictionary<string, object>(LastFrame);
        }

        private static List<object> Controls(Form1 form)
        {
            var result = new List<object>();
            var windows = Windows(form);
            var wx = ScreenArray(form, "WindowX"); var wy = ScreenArray(form, "WindowY");
            for (int w = 0; w <= WindowCount(form) && w < windows.Length; w++)
            {
                var window = windows[w];
                if (window == null) continue;
                int count = (int)Field(typeof(WindowClass), "SubPartCounter").GetValue(window);
                var sx = (int[])Field(typeof(WindowClass), "SubPartX").GetValue(window);
                var sy = (int[])Field(typeof(WindowClass), "SubPartY").GetValue(window);
                var sw = (int[])Field(typeof(WindowClass), "SubPartW").GetValue(window);
                var sh = (int[])Field(typeof(WindowClass), "SubPartH").GetValue(window);
                for (int p = 0; p <= count && p < window.SubPartList.Length; p++)
                {
                    var part = window.SubPartList[p];
                    if (part == null || String.IsNullOrWhiteSpace(part.Descript)) continue;
                    result.Add(O("window", window.GetType().Name, "kind", part.GetType().Name,
                        "label", part.Descript, "x", wx[w] + sx[p], "y", wy[w] + sy[p], "width", sw[p], "height", sh[p]));
                }
                for (int p = 0; p <= window.MouseCounter && p < window.MouseRect.Length; p++)
                {
                    var rect = window.MouseRect[p];
                    string text = window.MouseTitle[p] ?? "";
                    if (String.IsNullOrWhiteSpace(text) && window.MouseText != null && p < window.MouseText.Length) text = window.MouseText[p] ?? "";
                    if (String.IsNullOrWhiteSpace(text) || rect.Width <= 0 || rect.Height <= 0) continue;
                    result.Add(O("window", window.GetType().Name, "kind", "tooltip", "label", text,
                        "x", wx[w] + rect.X, "y", wy[w] + rect.Y, "width", rect.Width, "height", rect.Height));
                }
            }
            var screen = form.Screeny;
            for (int p = 0; screen.MouseRect != null && p <= screen.MouseCounter && p < screen.MouseRect.Length; p++)
            {
                var rect = screen.MouseRect[p];
                string text = screen.MouseTitle != null && p < screen.MouseTitle.Length ? screen.MouseTitle[p] ?? "" : "";
                if (String.IsNullOrWhiteSpace(text) && screen.MouseText != null && p < screen.MouseText.Length) text = screen.MouseText[p] ?? "";
                if (String.IsNullOrWhiteSpace(text) || rect.Width <= 0 || rect.Height <= 0) continue;
                result.Add(O("window", screen.GetType().Name, "kind", "screen_control", "label", text,
                    "x", rect.X, "y", rect.Y, "width", rect.Width, "height", rect.Height));
            }
            return result;
        }

        internal static object AudioState(GameClass game)
        {
            var edit = game.EditObj;
            if (edit == null) return O("music", false, "sound", false, "volume", 0, "volume2", 0);
            return O("music", edit.IntroSoundOn, "sound", edit.SoundOn,
                "volume", Math.Max(0, Math.Min(100, edit.Volume)),
                "volume2", Math.Max(0, Math.Min(100, edit.Volume2)),
                "alternate_music", edit.AlternateMusic);
        }

        private static object Systems(GameClass game, Form1 form)
        {
            return new[] {
                O("id", "movement", "name", "Army movement", "mode", "native_order"),
                O("id", "battles", "name", "Battles", "mode", "original_controller"),
                O("id", "recruitment", "name", "Raise formations / Recruitment", "mode", "original_controller"),
                O("id", "construction", "name", "Construction / Assets", "mode", "original_controller"),
                O("id", "research", "name", "Research", "mode", "original_controller"),
                O("id", "councils", "name", "Councils / Management", "mode", "original_controller"),
                O("id", "decisions", "name", "Decisions", "mode", "original_controller"),
                O("id", "leaders", "name", "Leaders / Assignments", "mode", "original_controller"),
                O("id", "diplomacy", "name", "Diplomacy", "mode", "original_controller"),
                O("id", "espionage", "name", "Espionage / Stratagems", "mode", "original_controller") };
        }

        private static void OpenSystem(GameClass game, Form1 form, string system)
        {
            if (system == "movement") { Key(form, 77); return; }
            if (system == "battles") { Key(form, 65); return; }
            if (system == "councils") { Key(form, 86); return; } // Original VIDCOM screen.
            if (system == "leaders" || system == "research") Key(form, 78); // Original management screen.
            string[] terms;
            switch (system)
            {
                case "recruitment": terms = new[] { "new formation", "raise formation", "recruitment" }; break;
                case "construction": terms = new[] { "construct", "build asset" }; break;
                case "decisions": terms = new[] { "dec.", "decisions", "decision" }; break;
                case "research": terms = new[] { "tech tree info", "research" }; break;
                case "councils": terms = new[] { "management", "council" }; break;
                case "leaders": terms = new[] { "leader management window", "leader", "officer" }; break;
                case "diplomacy": terms = new[] { "strategic map", "stratagem" }; break;
                case "espionage": terms = new[] { "stratagem", "stratagems", "stratagems", "stratag", "strategic map" }; break;
                default: throw new BridgeError("invalid_argument", "Unknown game system.");
            }
            if (ClickControl(form, terms)) return;
            if ((system == "recruitment" || system == "construction") && ClickControl(form, new[] { "orders bar" }))
                if (ClickControl(form, terms)) return;
            throw new BridgeError("order_unavailable", "Open this system using its original controls in the Game menu; no matching enabled shortcut is currently visible.");
        }

        private static bool ClickControl(Form1 form, string[] terms)
        {
            var controls = Controls(form);
            foreach (string term in terms)
                foreach (Dictionary<string, object> control in controls)
                    if (((string)control["label"]).ToLowerInvariant().Contains(term))
                    {
                        Click(form, (int)control["x"] + Math.Max(1, (int)control["width"] / 2),
                            (int)control["y"] + Math.Max(1, (int)control["height"] / 2), 1);
                        return true;
                    }
            return false;
        }

        private static void Input(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            string kind = Text(request, "kind");
            if (kind == "center")
            {
                if (!GameAdapter.Ready(game, form) || MapRect(form).Length != 4)
                    throw new BridgeError("not_ready", "Camera centering requires the active player's map.");
                int targetX = I(request, "x"), targetY = I(request, "y");
                var map = game.Data.MapObj[game.EditObj.MapSelected];
                if (targetX < 0 || targetY < 0 || targetX > map.MapWidth || targetY > map.MapHeight)
                    throw new BridgeError("invalid_argument", "Camera target is outside the map.");
                int previousX = game.SelectX, previousY = game.SelectY;
                try
                {
                    game.SelectX = targetX; game.SelectY = targetY;
                    game.HandyFunctionsObj.SetcornerXY2();
                }
                finally { game.SelectX = previousX; game.SelectY = previousY; }
                // Only the map's cached terrain changes. Refreshing every sidebar, unit pane
                // and toolbar here adds hundreds of milliseconds to each minimap click.
                foreach (var window in Windows(form))
                    if (window is MapWindowClass2) window.DoRefresh();
                form.Screeny.FlagAll();
                form.PaintScreeny();
                return;
            }
            if (kind == "pan") { Pan(game, form, request); return; }
            if (kind == "zoom" || kind == "wheel") { Zoom(game, form, request); return; }
            if (kind == "key")
            {
                int key = I(request, "key");
                if (key < 8 || key > 255) throw new BridgeError("invalid_argument", "Invalid Windows virtual key.");
                object pressed;
                bool keyDown = !request.TryGetValue("pressed", out pressed) || !(pressed is bool) || (bool)pressed;
                if (pressed is bool) Invoke(form, keyDown ? "Form1_Keydown" : "Form1_Keyup", new KeyEventArgs((Keys)key));
                else Key(form, key);
                object text;
                if (keyDown && request.TryGetValue("text", out text) && text is string && ((string)text).Length == 1)
                    Invoke(form, "Form1_KeyPress", new KeyPressEventArgs(((string)text)[0]));
                return;
            }
            if (kind == "text")
            {
                string text = Text(request, "text");
                if (text.Length > 256) throw new BridgeError("invalid_argument", "Text input too long.");
                foreach (char c in text) Invoke(form, "Form1_KeyPress", new KeyPressEventArgs(c));
                return;
            }
            int x = I(request, "x"), y = I(request, "y");
            // Never compose a frame just to validate a pointer coordinate. The logical canvas
            // dimensions are authoritative and are already supplied with the displayed frame.
            if (x < 0 || y < 0 || x >= game.ScreenWidth || y >= game.ScreenHeight)
                throw new BridgeError("invalid_argument", "Pointer is outside the captured interface.");
            if (kind == "click" || kind == "drag")
            {
                int button = I(request, "button", 1);
                if (button != 1 && button != 2) throw new BridgeError("invalid_argument", "Use left or right click.");
                if (kind == "click") Click(form, x, y, button);
                else
                {
                    int endX = I(request, "to_x"), endY = I(request, "to_y");
                    if (endX < 0 || endY < 0 || endX >= game.ScreenWidth || endY >= game.ScreenHeight)
                        throw new BridgeError("invalid_argument", "Drag target is outside the canvas.");
                    MouseButtons buttons = button == 2 ? MouseButtons.Right : MouseButtons.Left;
                    Invoke(form, "Form1_Mousedown", Mouse(form, x, y, buttons, 0));
                    try
                    {
                        for (int step = 1; step <= 16; step++)
                            Invoke(form, "Form1_MouseMove", Mouse(form, x + (endX - x) * step / 16, y + (endY - y) * step / 16, buttons, 0));
                    }
                    finally { Invoke(form, "Form1_Mouseup", Mouse(form, endX, endY, buttons, 0)); }
                }
            }
            else if (kind == "move") Invoke(form, "Form1_MouseMove", Mouse(form, x, y, MouseButtons.None, 0));
            else throw new BridgeError("invalid_argument", "Unsupported input kind.");
        }

        // Camera movement is view-only: drive the original map controller directly, and compose
        // once per request instead of once per key event.
        private static void Pan(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            if (!GameAdapter.Ready(game, form) || MapRect(form).Length != 4)
                throw new BridgeError("not_ready", "Map navigation requires the active player's map.");
            int dx = I(request, "dx", 0), dy = I(request, "dy", 0);
            if (Math.Abs(dx) > 1 || Math.Abs(dy) > 1)
                throw new BridgeError("invalid_argument", "Pan direction must be -1, 0 or 1.");
            int cornerX = game.CornerX, cornerY = game.CornerY;
            bool wasBusy = form.Buisy;
            long started = System.Diagnostics.Stopwatch.GetTimestamp();
            form.Buisy = true;
            HoverPathPatch.Suppress = true;
            try
            {
                var screen = form.Screeny;
                if (dx != 0) screen.HandleKeyPress(dx > 0 ? 39 : 37);
                if (dy != 0) screen.HandleKeyPress(dy > 0 ? 40 : 38);
            }
            finally { HoverPathPatch.Suppress = false; form.Buisy = wasBusy; }
            LastPanKeyMs = (System.Diagnostics.Stopwatch.GetTimestamp() - started) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
            started = System.Diagnostics.Stopwatch.GetTimestamp();
            if (cornerX != game.CornerX || cornerY != game.CornerY) form.PaintScreeny();
            LastPanPaintMs = (System.Diagnostics.Stopwatch.GetTimestamp() - started) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
        }

        // The wheel is the original map zoom control. Handle it on the spot instead of waiting
        // for Timer1_Tick, and keep the original controllers for centering and zoom clamps.
        private static void Zoom(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            if (!GameAdapter.Ready(game, form) || MapRect(form).Length != 4)
                throw new BridgeError("not_ready", "Map zoom requires the active player's map.");
            int delta = I(request, "delta", 0);
            if (delta != 1 && delta != -1)
                throw new BridgeError("invalid_argument", "Zoom delta must be -1 or 1.");
            int x = I(request, "x", game.ScreenWidth / 2), y = I(request, "y", game.ScreenHeight / 2);
            if (x < 0 || y < 0 || x >= game.ScreenWidth || y >= game.ScreenHeight)
                throw new BridgeError("invalid_argument", "Zoom anchor is outside the captured interface.");
            bool wasBusy = form.Buisy;
            form.Buisy = true;
            try
            {
                var screen = form.Screeny;
                long started = System.Diagnostics.Stopwatch.GetTimestamp();
                screen.HandleMouseMove(x, y); // Original cursor-centered zoom anchor.
                LastZoomMoveMs = (System.Diagnostics.Stopwatch.GetTimestamp() - started) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
                started = System.Diagnostics.Stopwatch.GetTimestamp();
                game.EditObj.MouseWheel = delta;
                var result = screen.HandleTimerWheel(x, y);
                LastZoomWheelMs = (System.Diagnostics.Stopwatch.GetTimestamp() - started) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
                if (result.flag) form.PaintScreeny();
            }
            finally { form.Buisy = wasBusy; }
        }

        private static MouseEventArgs Mouse(Form1 form, int x, int y, MouseButtons button, int delta)
        {
            // Input is in the logical Screeny bitmap coordinates; undo Form1's DPI transform.
            if (form.doubleSize) { x = (int)Math.Round(x / form.doubleModX); y = (int)Math.Round(y / form.doubleModY); }
            // Only the isolated backend display gets a synthesized cursor; never warp the desktop cursor.
            if (virtualPointer) Cursor.Position = form.PointToScreen(new Point(x, y));
            if (!form.windowsTxtFormPlease) { var origin = Screen.FromControl(form).Bounds; x += origin.X; y += origin.Y; }
            return new MouseEventArgs(button, 1, x, y, delta);
        }
        private static void Invoke(Form1 form, string method, EventArgs args)
        {
            if (LibraryRuntime.Enabled) { LibraryRuntime.Input(form, method, args); return; }
            try { AccessTools.Method(typeof(Form1), method).Invoke(form, new object[] { form, args }); }
            catch (TargetInvocationException e) { throw e.InnerException ?? e; }
        }
        internal static void Click(Form1 form, int x, int y, int button)
        {
            var args = Mouse(form, x, y, button == 2 ? MouseButtons.Right : MouseButtons.Left, 0);
            Invoke(form, "Form1_Mousedown", args);
            Invoke(form, "Form1_Mouseup", args);
        }
        private static void Key(Form1 form, int code)
        {
            Invoke(form, "Form1_Keydown", new KeyEventArgs((Keys)code));
            Invoke(form, "Form1_Keyup", new KeyEventArgs((Keys)code));
        }

        private static void Select(GameClass game, Form1 form, int index)
        {
            var unit = game.Data.UnitObj[index];
            // This is UI selection context, not a simulation mutation. Refresh via original controllers.
            game.SelectX = unit.X; game.SelectY = unit.Y; game.EditObj.MapSelected = unit.Map;
            game.EditObj.UnitSelected = index;
            game.EditObj.OrderType = 0;
            // FlagAllIncludingRefresh rebuilds the map window (hundreds of milliseconds).
            // Selection only changes the order bar and the highlight overlay.
            form.Screeny.FlagAll();
            form.PaintScreeny();
        }

        internal static void BeginPlannedMove(GameClass game, Form1 form, int index, bool strategic)
        {
            Key(form, 27);
            Select(game, form, index);
            Key(form, strategic ? 83 : 77);
        }

        internal static void ClickPlannedHex(GameClass game, Form1 form, int x, int y, int map)
        {
            ClickHex(game, form, x, y, map, game.EditObj.useLeftRightClickMode && game.Data.RuleVar[701] > 0 ? 2 : 1);
        }

        internal static void RestorePlannedSelection(GameClass game, Form1 form, int index, int x, int y, int map)
        {
            Key(form, 27);
            if (index >= 0 && index <= game.Data.UnitCounter && game.Data.UnitObj[index] != null && game.Data.UnitObj[index].Regime == game.Data.Turn)
                Select(game, form, index);
            else
            {
                game.EditObj.UnitSelected = -1;
                game.SelectX = x; game.SelectY = y; game.EditObj.MapSelected = map;
                form.Screeny.FlagAll(); form.PaintScreeny();
            }
        }

        internal static void NativeDrag(GameClass game, Form1 form, int x, int y, int endX, int endY)
        {
            var input = O("kind", "drag", "x", x, "y", y, "to_x", endX, "to_y", endY, "button", 1);
            Input(game, form, input);
        }
        // Map hover is presentation-only: it runs the original hover/pathfinding controller so the
        // original movement preview is generated, but it never mutates the simulation. A negative
        // coordinate clears the preview when the pointer leaves the map.
        internal static object NativeHover(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            if (!GameAdapter.Ready(game, form))
                return O("path", new object[0], "active", false, "cost", -1);
            int x = I(request, "x", -1), y = I(request, "y", -1);
            if (x < 0 || y < 0)
            {
                game.EditObj.MouseOverX = -1;
                game.EditObj.MouseOverY = -1;
                game.EditObj.mouseOverActive = false;
                game.EditObj.TempCoordList = new CoordList();
                game.EditObj.TempMovePathList = new CoordList();
                return NativeUi.MapPath(game);
            }
            var map = game.Data.MapObj[game.EditObj.MapSelected];
            if (x > map.MapWidth || y > map.MapHeight)
                throw new BridgeError("invalid_argument", "Hover is outside the map.");
            NativeUi.PointerHex = new Coordinate { x = x, y = y, map = game.EditObj.MapSelected, onmap = true };
            try { Invoke(form, "Form1_MouseMove", Mouse(form, game.ScreenWidth / 2, game.ScreenHeight / 2, MouseButtons.None, 0)); }
            finally { NativeUi.PointerHex = null; }
            return NativeUi.MapPath(game);
        }

        internal static void NativeSystem(GameClass game, Form1 form, string system) { OpenSystem(game, form, system); }
        internal static void NativeKey(GameClass game, Form1 form, Dictionary<string, object> request) { Input(game, form, request); }
        internal static void NativeHex(GameClass game, Form1 form, int x, int y, int button)
        {
            if (button != 1 && button != 2) throw new BridgeError("invalid_argument", "Use left or right click.");
            NativeUi.PointerHex = new Coordinate { x = x, y = y, map = game.EditObj.MapSelected, onmap = true };
            try
            {
                int px = game.ScreenWidth / 2, py = game.ScreenHeight / 2;
                Invoke(form, "Form1_MouseMove", Mouse(form, px, py, MouseButtons.None, 0));
                Click(form, px, py, button);
            }
            finally { NativeUi.PointerHex = null; }
        }

        private static void ClickHex(GameClass game, Form1 form, int x, int y, int map, int button)
        {
            if (NativeUi.Enabled) { NativeHex(game, form, x, y, button); return; }
            // Recenter through the game's own context, then derive an exact screen point using ClickMap.
            game.CornerX = Math.Max(0, x - 3); game.CornerY = Math.Max(0, y - 3);
            game.EditObj.MapSelected = map;
            form.Screeny.FlagAllIncludingRefresh(); form.PaintScreeny();
            var windows = Windows(form); var wx = ScreenArray(form, "WindowX"); var wy = ScreenArray(form, "WindowY");
            for (int w = 0; w <= WindowCount(form); w++)
            {
                if (!(windows[w] is MapWindowClass2)) continue;
                foreach (var part in windows[w].SubPartList)
                {
                    if (!(part is MapPartClass)) continue;
                    var mapPart = (MapPartClass)part;
                    // Search pixel centers on a fine grid; the game's ClickMap handles its nonregular hex geometry.
                    for (int py = 4; py < game.ScreenHeight - 222; py += 8)
                        for (int px = 4; px < game.ScreenWidth; px += 8)
                        {
                            var coord = mapPart.ClickMap(px, py);
                            if (coord.x == x && coord.y == y && coord.onmap)
                            { Click(form, wx[w] + px, wy[w] + py, button); return; }
                        }
                }
            }
            throw new BridgeError("order_unavailable", "Destination is obscured by the original interface; use its map to complete the order.");
        }

        private static int counterSlot;
        private static string counterAssetKey = "";
        private static Dictionary<string,object> counterRaw;
        private static object Counters(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            if (!GameAdapter.Ready(game, form)) throw new BridgeError("not_ready", "Counters require an idle human player's map.");
            if (Text(request, "context") != Context(game) || Text(request, "graphics_revision") != GraphicsRevision)
                throw new BridgeError("stale_context", "Refresh formation graphics after changing the game state.");
            var units = new List<int>();
            int mapIndex = game.EditObj.MapSelected;
            for (int i = 0; i <= game.Data.UnitCounter; i++)
            {
                var unit = game.Data.UnitObj[i];
                if (unit == null || unit.Map != mapIndex || unit.PreDef != -1 || unit.X < 0 || unit.Y < 0) continue;
                if (unit.Regime == game.Data.Turn)
                    units.Add(i);
                // The original renderer also supplies fog-limited '?' counters for visible,
                // unidentified contacts. Let it apply its own recon/identification rules.
                else if (unit.Regime >= 0 && unit.OnBoard < 0 && game.HandyFunctionsObj.CanWeSeeUnit(i, game.Data.Turn) > 0)
                    units.Add(i);
            }
            CounterSprites.Prepare(game);
            CounterSprites.Retain(units);
            var entries = new List<object>();
            var sprites = new List<Bitmap>();
            bool nativeCapture=NativeUi.Enabled;
            NativeUi.Enabled=false;
            try
            {
                for(int i=0;i<units.Count;i++)
                {
                    int x=i%16*80,y=i/16*120;
                    sprites.Add(CounterSprites.Get(game,units[i]));
                    entries.Add(O("unit",units[i],"asset_id",CounterSprites.AssetId(units[i]),"generation",CounterSprites.Generation(units[i]),"rect",new[]{x,y,80,80},"small_rect",new[]{x,y+80,40,40}));
                }
            }
            finally { NativeUi.Enabled=nativeCapture; }
            // CounterSprites only advances Built when a presentation asset changes. This
            // identity avoids hashing/repacking 16 MiB of unchanged pixels on every poll.
            string key=Epoch+":counters:"+CounterSprites.Built+":"+String.Join(",",units);
            bool raw=NativeUi.Enabled && request.ContainsKey("raw_rgba") && Convert.ToBoolean(request["raw_rgba"]);
            object knownValue;
            if(raw && request.TryGetValue("known_counter_assets",out knownValue) && knownValue is Dictionary<string,object>)
                return CounterChanges(game,units,sprites,(Dictionary<string,object>)knownValue);
            if(raw && counterRaw!=null && key==counterAssetKey && File.Exists(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"graphics",(string)counterRaw["rgba_path"])))
            {
                var cached=new Dictionary<string,object>(counterRaw);
                cached["context"]=Context(game);cached["graphics_revision"]=GraphicsRevision;cached["selected_unit"]=game.EditObj.UnitSelected;
                return cached;
            }
            using(var atlas=new Bitmap(80*16,120*Math.Max(1,(units.Count+15)/16),PixelFormat.Format32bppArgb))
            {
                NativeUi.Enabled=false;
                try
                {
                    using(var graphics=Graphics.FromImage(atlas))
                        for(int i=0;i<sprites.Count;i++)
                        {
                            int x=i%16*80,y=i/16*120;
                            graphics.SetClip(new Rectangle(x,y,80,120));
                            graphics.DrawImageUnscaled(sprites[i],x,y);
                        }
                }
                finally { NativeUi.Enabled=nativeCapture; }
                if(raw)
                {
                    var pixels=RgbaPixels(atlas,false);
                    counterSlot=1-counterSlot;
                    string relative="segodot-cache/counters-"+counterSlot+".rgba";
                    PublishPixels(relative,pixels);
                    counterAssetKey=key;
                    counterRaw=O("context",Context(game),"graphics_revision",GraphicsRevision,"selected_unit",game.EditObj.UnitSelected,
                        "rgba_path",relative,"asset_id",key,"width",atlas.Width,"height",atlas.Height,"counters",entries);
                    return counterRaw;
                }
                using(var stream=new MemoryStream())
                {
                    atlas.Save(stream,ImageFormat.Png);
                    return O("context",Context(game),"graphics_revision",GraphicsRevision,"selected_unit",game.EditObj.UnitSelected,
                        "png",Convert.ToBase64String(stream.ToArray()),"counters",entries);
                }
            }
        }

        private static int counterChangeSlot;
        private static object CounterChanges(GameClass game,List<int> units,List<Bitmap> sprites,Dictionary<string,object> known)
        {
            var changed=new List<int>();
            for(int index=0;index<units.Count;index++)
            {
                object previous;
                if(known.TryGetValue(units[index].ToString(),out previous))
                {
                    // Godot serializes numeric generations as floating point JSON.
                    string supplied=Convert.ToString(previous,System.Globalization.CultureInfo.InvariantCulture);
                    decimal generation;
                    bool matches=Decimal.TryParse(supplied,System.Globalization.NumberStyles.Float,
                        System.Globalization.CultureInfo.InvariantCulture,out generation)
                        ? generation==CounterSprites.Generation(units[index])
                        : supplied==CounterSprites.AssetId(units[index]);
                    if(matches) continue;
                }
                changed.Add(index);
            }
            var entries=new List<object>();
            var result=O("context",Context(game),"graphics_revision",GraphicsRevision,"selected_unit",game.EditObj.UnitSelected,
                "partial",true,"members",units,"counters",entries);
            if(changed.Count==0) return result;
            int columns=Math.Min(16,changed.Count);
            using(var atlas=new Bitmap(columns*80,120*((changed.Count+columns-1)/columns),PixelFormat.Format32bppArgb))
            {
                bool enabled=NativeUi.Enabled;NativeUi.Enabled=false;
                try
                {
                    using(var graphics=Graphics.FromImage(atlas))
                        for(int slot=0;slot<changed.Count;slot++)
                        {
                            int index=changed[slot],x=slot%columns*80,y=slot/columns*120;
                            graphics.SetClip(new Rectangle(x,y,80,120));graphics.DrawImageUnscaled(sprites[index],x,y);
                            entries.Add(O("unit",units[index],"asset_id",CounterSprites.AssetId(units[index]),"generation",CounterSprites.Generation(units[index]),"rect",new[]{x,y,80,80},"small_rect",new[]{x,y+80,40,40}));
                        }
                }
                finally {NativeUi.Enabled=enabled;}
                counterChangeSlot=1-counterChangeSlot;
                string path="segodot-cache/counters-changes-"+counterChangeSlot+".rgba";
                PublishPixels(path,RgbaPixels(atlas,false));
                var output=(Dictionary<string,object>)result;
                output["rgba_path"]=path;output["width"]=atlas.Width;output["height"]=atlas.Height;
                output["asset_id"]=Epoch+":counter-changes:"+CounterSprites.Built+":"+String.Join(",",changed.ConvertAll(index=>units[index]));
            }
            return result;
        }

        private static object Tiles(GameClass game, Form1 form, Dictionary<string, object> request)
        {
            if (!GameAdapter.Ready(game, form)) throw new BridgeError("not_ready", "Map graphics require an idle human player's map.");
            if (Text(request, "context") != Context(game)) throw new BridgeError("stale_context", "Refresh map after loading or changing player.");
            int mapIndex = I(request, "map", 0);
            if (mapIndex < 0 || mapIndex > game.Data.MapCounter) throw new BridgeError("invalid_argument", "Invalid map.");
            object raw;
            if (!request.TryGetValue("hexes", out raw) || !(raw is ArrayList) || ((ArrayList)raw).Count > 32 || ((ArrayList)raw).Count == 0)
                throw new BridgeError("invalid_argument", "Request 1–32 hex coordinates.");
            var list = (ArrayList)raw; var map = game.Data.MapObj[mapIndex];
            var coords = new List<int[]>();
            foreach (Dictionary<string, object> item in list)
            {
                int x = I(item, "x"), y = I(item, "y");
                if (x < 0 || y < 0 || x >= map.HexObj.GetLength(0) || y >= map.HexObj.GetLength(1))
                    throw new BridgeError("invalid_argument", "Hex is outside map.");
                coords.Add(new[] { x, y });
            }
            var slots = new List<object>();
            using (var atlas = new Bitmap(128 * 8, 96 * ((list.Count + 7) / 8), PixelFormat.Format32bppArgb))
            {
                using (var g = Graphics.FromImage(atlas))
                {
                    g.Clear(Color.Transparent);
                    for (int n = 0; n < coords.Count; n++)
                    {
                        int px = n % 8 * 128, py = n / 8 * 96;
                        g.SetClip(new Rectangle(px, py, 128, 96));
                        Bitmap target = atlas; bool popup = false;
                        game.CustomBitmapObj.DrawHex(coords[n][0], coords[n][1], mapIndex, false, false, false,
                            g, px, py, 255, 1, game.EditObj.RegimeColoring, false, false, ref target, ref popup);
                        slots.Add(O("x", coords[n][0], "y", coords[n][1], "rect", new[] { px, py, 128, 96 }));
                    }
                }
                using (var stream = new MemoryStream())
                {
                    atlas.Save(stream, ImageFormat.Png);
                    return O("png", Convert.ToBase64String(stream.ToArray()), "tiles", slots,
                        "context", Context(game), "graphics_revision", GraphicsRevision, "source", "original_DrawHex_zoom_1");
                }
            }
        }
    }
}
