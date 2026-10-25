using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;
using HarmonyLib;
using WindowsApplication1;
using Segodot.Bridge;

// Windowless equivalent of Form1's input/timer shell. Screens and order controllers remain
// authoritative; no Control handle, Windows timer, Application.Run or desktop cursor is used.
internal static class HostShell
{
    private static GameClass game;
    private static Form1 form;
    private static System.Windows.Forms.Timer cadence;
    private static readonly AutoResetEvent wake = new AutoResetEvent(false);
    private static long lastTimerError;
    internal static bool Active;

    internal static void Initialize(GameClass instance, Form1 owner)
    {
        game = instance; form = owner;
        game.FormRef = form;
        LibraryRuntime.Enabled = true;
        string configPath = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "segodot-bridge.json");
        if (File.Exists(configPath))
        {
            var config = new System.Web.Script.Serialization.JavaScriptSerializer().Deserialize<Dictionary<string, object>>(File.ReadAllText(configPath));
            object saveDirectory;
            if (config.TryGetValue("save_dir", out saveDirectory) && !String.IsNullOrEmpty(Convert.ToString(saveDirectory)))
            {
                game.AppPath_SAVEGAMES = Path.GetFullPath(Convert.ToString(saveDirectory)).TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
                Directory.CreateDirectory(game.AppPath_SAVEGAMES);
            }
        }
        LibraryRuntime.Wake = () => wake.Set();
        LibraryRuntime.Input = Input;
        LibraryRuntime.Load = Load;
        AccessTools.Field(typeof(Form1), "Game").SetValue(form, game);
        AccessTools.Field(typeof(Form1), "StartupPhase").SetValue(form, 2);
        cadence = new System.Windows.Forms.Timer { Interval = 50 }; // Stores cadence; never enabled.
        AccessTools.Field(typeof(Form1), "_Timer1").SetValue(form, cadence);
        form.windowsTxtFormPlease = true;
        form.windowsFormWidth = game.ScreenWidth;
        form.windowsFormHeight = game.ScreenHeight;
        form.doubleModX = form.doubleModY = 1;
        // IrrKlang has no native Linux library and the host never calls InitSound. Keep every
        // original audio path disabled; AudioFeed publishes the same calls for Godot to play.
        SoundMod.NOSOUND = true;
        SoundMod.SYSTEMFAILURE = true;
        game.useD2D = game.useD2D_Cinematic = game.useD2D_ExtraScalingOps = false;
    }

    // The original windows still read Cursor.Position in MouseOverSpecific. Returning the last
    // logical input position keeps that code working without initializing WinForms' X11 backend.
    internal static System.Drawing.Point Pointer
    {
        get
        {
            if (form == null) return new System.Drawing.Point(0, 0);
            return new System.Drawing.Point(form.LastMouseX, form.LastMouseY);
        }
    }

    internal static void Load(string path)
    {
        if (!IsSaveFile(path))
            throw new BridgeError("invalid_argument", "Choose an existing .se1 save.");
        // Unzip uses temp.txt beside the save. Each load needs a private directory, including
        // concurrent hosts and reloads, and the original must never be passed to LoadClass.
        string directory = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "savedgames", "host-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(directory);
        string copy = Path.Combine(directory, "active.se1");
        File.Copy(path, copy);
        ReportFeed.Reset();
        AudioFeed.Reset();
        Workspace.Loading = true;
        try
        {
            game.EditObj.LoadFileName = copy;
            game.EditObj.LoadNoNewEdit = false;
            game.EditObj.ButtonLoadMode = false;
            game.EditObj.TutMode = false;
            game.EditObj.LoadingResult = LoadType.None;
            new LoadClass(ref game).Go();
            string result = game.EditObj.LoadingResult.ToString();
            if (result != "PlayScreen" && result != "GameLoop")
                throw new InvalidOperationException("Save loader returned " + result);
            // DrawUnitSmall normally normalizes this legacy mode while the original map
            // first paints. Native terrain skips that paint, so normalize before the UI
            // builds counters (otherwise some model silhouettes are left blank).
            if (NativeUi.Enabled && game.Data.RuleVar[344] == 1f && game.EditObj.HideUnit == 0)
                game.EditObj.HideUnit = 2;
            form.Screeny?.Dispose();
            form.StoredScreeny = null;
            game.FormRef = form;
            form.Screeny = result == "PlayScreen" ? (ScreenClass)new PlayScreenClass2(ref game, form)
                : new GameLoopScreenClass2(ref game, form, true);
            Workspace.Epoch = Guid.NewGuid().ToString("N");
            Workspace.Revision++;
            ReportFeed.Observe(game);
        }
        finally { Workspace.Loading = false; Directory.Delete(directory, true); }
        form.PaintScreeny();
    }

    internal static bool IsSaveFile(string path)
    {
        if (!File.Exists(path)) return false;
        if (path.EndsWith(".se1",StringComparison.OrdinalIgnoreCase)) return true;
        // Earlier native file pickers accidentally appended the filter description.
        // Accept those existing save archives without renaming the player's file.
        if (!path.EndsWith("Scenario file (*.se1)",StringComparison.OrdinalIgnoreCase)) return false;
        using(var stream=File.OpenRead(path)) return stream.ReadByte()==0x50 && stream.ReadByte()==0x4b;
    }

    internal static void Serve()
    {
        Transport.Start();
        Active = true;
        form.PaintScreeny();
        Transport.Log("Windowless Mono library session ready.");
        long nextTick = 0;
        while (!LibraryRuntime.QuitRequested)
        {
            Pending pending;
            if (Transport.TryTake(out pending))
            {
                try
                {
                    if (DateTime.UtcNow > pending.Deadline) throw new BridgeError("busy", "Request expired before dispatch.");
                    string command = Convert.ToString(pending.Request["command"]);
                    if(Transport.IsInteractive(command)) DeferredCollections.Activity();
                    if ((game.AIThreadRunning || game.se1ThreadRunning || game.delegateRunning)
                        && command != "get_native_ui" && command != "get_world_summary" && command != "get_ui_frame" && command != "get_dialog"
                        && command != "get_audio_events" && command != "get_native_history"
                        && !(command == "native_action" && NativeHistory.Active(form) && NativeUi.HistoryAction(pending.Request)))
                        throw new BridgeError("busy", "Simulation is running.");
                    long started = Stopwatch.GetTimestamp();
                    Workspace.LastQueueMs = (started - pending.QueuedAt) * 1000.0 / Stopwatch.Frequency;
                    object result = GameAdapter.Execute(game, form, pending.Request);
                    Workspace.LastDispatchMs = (Stopwatch.GetTimestamp() - started) * 1000.0 / Stopwatch.Frequency;
                    NativeProfile.Record("bridge." + command, Workspace.LastDispatchMs);
                    string kind = pending.Request.ContainsKey("kind") ? Workspace.Text(pending.Request, "kind") : "";
                    bool presentation = command == "ui_input" && (kind == "pan" || kind == "zoom" || kind == "move" || kind == "wheel" || kind == "center");
                    if ((presentation || command.StartsWith("get_") || command == "hover_hex") && result is Dictionary<string, object>)
                    {
                        var measured = new Dictionary<string, object>((Dictionary<string, object>)result);
                        measured["queue_ms"] = Workspace.LastQueueMs; measured["server_ms"] = Workspace.LastDispatchMs;
                        result = measured;
                    }
                    if (!NativeUi.Enabled && !command.StartsWith("get_")) Workspace.RevalidateFrame(game, form);
                    pending.Result.TrySetResult(result);
                }
                catch (BridgeError error) { pending.Result.TrySetResult(error); }
                catch (Exception error)
                { Transport.Log("Host dispatch: " + error); pending.Result.TrySetResult(new BridgeError("query_failed", error.Message)); }
                finally
                {
                    if (Transport.IsInteractive(Convert.ToString(pending.Request["command"]))) UiFeed.ClearProgress();
                }
            }
            long now = Stopwatch.GetTimestamp();
            if (now >= nextTick)
            {
                try { Tick(); }
                catch (Exception error)
                {
                    // One bad screen tick must not terminate the loaded game. Keep the previous
                    // frame available and let the next action or tick retry; log at most 1/s.
                    long nowError = Stopwatch.GetTimestamp();
                    if (lastTimerError == 0 || (nowError - lastTimerError) * 1000.0 / Stopwatch.Frequency >= 1000)
                    {
                        lastTimerError = nowError;
                        Transport.Log("Host timer failed on " + form.Screeny?.GetType().Name + " (recovered): " + error);
                    }
                    TryRecoverScreen();
                    nextTick = nowError + Stopwatch.Frequency / 4;
                    continue;
                }
                nextTick = Stopwatch.GetTimestamp() + Stopwatch.Frequency * cadence.Interval / 1000;
            }
            if (pending == null && !game.AIThreadRunning && !game.se1ThreadRunning && !game.delegateRunning
                && Transport.Interactive.IsEmpty && Transport.Queue.IsEmpty && Transport.Dialog.IsEmpty) DeferredCollections.Drain();
            if (pending == null) wake.WaitOne(Math.Min(10, cadence.Interval));
        }
        // Finish the Quit action's TCP reply before exiting. Otherwise a separately
        // connected native frontend sees a disconnect instead of the quit flag.
        for (int attempt = 0; attempt < 200 && !LibraryRuntime.QuitResponseSent; attempt++) wake.WaitOne(10);
    }

    private static void Tick()
    {
        if (form.Buisy || NativeDialogs.HasActive || form.Screeny == null) return;
        bool loadingWindow = false;
        foreach(var window in Workspace.Windows(form)) if(window is LoadWindow) { loadingWindow = true; break; }
        if (!loadingWindow && !game.AIThreadRunning && !game.se1ThreadRunning && !game.delegateRunning)
            Workspace.Tick(game,form); // Includes context invalidation for loads from the original menu.
        form.Buisy = true;
        try
        {
            cadence.Interval = 50;
            if (game.EditObj.MouseWheelWait > 0) game.EditObj.MouseWheelWait--;
            game.EditObj.ScrollDir = 0;
            var result = form.Screeny.HandleTimerWheel(form.LastMouseX, form.LastMouseY);
            if (!result.flag) result = form.Screeny.HandleTimer();
            Apply(result);
        }
        finally { form.Buisy = false; }
    }

    private static void Input(Form1 owner, string method, EventArgs args)
    {
        if (form.Buisy || NativeDialogs.HasActive) throw new BridgeError("busy", "The engine is busy.");
        form.Buisy = true;
        try
        {
            ScreenReturnClass result = null;
            var mouse = args as MouseEventArgs;
            var key = args as KeyEventArgs;
            if (mouse != null) { form.LastMouseX = mouse.X; form.LastMouseY = mouse.Y; }
            switch (method)
            {
                case "Form1_Mousedown":
                    DrawMod.MouseClicked = mouse.Button == MouseButtons.Left;
                    form.MouseClicked = mouse.Button == MouseButtons.Left;
                    form.RightMousePressed = mouse.Button == MouseButtons.Right;
                    result = form.Screeny.HandleMouseClick(mouse.X, mouse.Y, form.RightMousePressed ? 2 : 1); break;
                case "Form1_Mouseup":
                    // Sliders, numeric spinners and check buttons keep their drag state until the
                    // screen receives HandleMouseUp. Without this a slider can never be released.
                    DrawMod.MouseClicked = false;
                    form.MouseClicked = false;
                    form.RightMousePressed = false;
                    result = form.Screeny.HandleMouseUp(mouse.X, mouse.Y, mouse.Button == MouseButtons.Right ? 2 : 1); break;
                case "Form1_MouseMove": result = form.Screeny.HandleMouseMove(mouse.X, mouse.Y); break;
                case "Form1_Keydown": result = form.Screeny.HandleKeyPress(key.KeyValue); break;
                case "Form1_Keyup": result = form.Screeny.HandleKeyup(key.KeyValue); break;
                case "Form1_KeyPress": game.EditObj.TextInputString += ((KeyPressEventArgs)args).KeyChar; break;
                default: throw new InvalidOperationException("Unported input: " + method);
            }
            if (result != null) Apply(result);
        }
        finally { form.Buisy = false; }
    }

    private static ScreenClass CreateScreen(int id)
    {
        switch (id)
        {
            case 1: return new FirstScreenClass(ref game, form);
            case 2: return new MainEditScreenClass(ref game, form);
            case 3: return new PlayScreenClass(ref game, form);
            case 4: return new GameLoopScreenClass(ref game, form);
            case 5: return new CombatScreenClass(ref game);
            case 6: return new HistoryScreenClass(ref game);
            case 7: return new EventScreenClass(ref game, form);
            case 8: return new SFScreenClass(ref game, form);
            case 9: return new StatsScreenClass(ref game);
            case 10: return new MessagePopUpScreenClass(ref game, form);
            case 11: return new PlayScreenClass2(ref game, form);
            case 12: return new FirstScreenClass2(ref game, form, true);
            case 13: return new GameLoopScreenClass2(ref game, form, true);
            case 14: return new MessagePopUpScreenClass2(ref game, form);
            case 15: return new SFScreenClass2(ref game, form, true);
            case 16: return new HistoryScreenClass2(ref game, form);
            case 17: return new SimpleEditScreenClass(ref game, form);
            case 18: return new SimpleTroopTypeScreenClass(ref game, form);
            case 19: return new SimpleHisScreenClass(ref game, form);
            case 20: return new SimpleOfficerScreenClass(ref game, form);
            case 21: return new SimpleMapScreenClass(ref game, form);
            case 22: return new DynamicCinematicsScreenClass(ref game, form);
            case 23: return new RandomScreenClass2(ref game, form);
            case 24: return new ManagementScreenClass(ref game, form);
            case 25: return new SS_ScreenClass(ref game, form);
            default: throw new InvalidOperationException("Unported screen transition " + id);
        }
    }

    private static void Dispose(ScreenClass screen)
    {
        if (screen == null) return;
        try { screen.Dispose(); }
        catch (Exception error) { Transport.Log("Screen dispose failed (ignored): " + error.Message); }
    }

    private static void SafeRefresh(ScreenClass screen)
    {
        if (screen == null) return;
        try { screen.FlagAllIncludingRefresh(); }
        catch (Exception error)
        {
            Transport.Log("Screen refresh failed (recovered): " + error.Message);
            try { screen.FlagAll(); } catch { }
        }
    }

    // A failed transition must never leave the timer pointing at a disposed screen.
    private static void TryRecoverScreen()
    {
        if (form.Screeny == null && form.StoredScreeny != null)
        {
            form.Screeny = form.StoredScreeny;
            form.StoredScreeny = null;
            Transport.Log("Restored the stored screen after a failed transition.");
        }
    }

    private static void Apply(ScreenReturnClass result)
    {
        if (result.NewScreen > 0)
        {
            var previous = form.Screeny;
            int id = result.NewScreen;
            if (id == 1 && game.ModIntroType != 0) id = 12;
            bool popupScreen = id == 10 || id == 14;
            // Popup screens use the previous screen bitmap as their background (-4). The
            // original Form1 Mousedown path is bypassed by the host, so ensure the stored
            // screen exists even when a sidebar returns a bare NewScreen=14.
            var storedBefore = form.StoredScreeny;
            if ((result.OpenPopUp || popupScreen) && form.StoredScreeny == null) form.StoredScreeny = previous;
            ScreenClass next;
            try { next = CreateScreen(id); }
            catch { form.StoredScreeny = storedBefore; throw; }
            form.Screeny = next;
            if (!result.OpenPopUp && !popupScreen) Dispose(previous);
            form.PaintScreeny();
        }
        else if (result.ClosePopUp)
        {
            var popup = form.Screeny;
            var restore = form.StoredScreeny;
            if (restore == null || ReferenceEquals(restore, popup))
            {
                // A close command without a matching stored popup used to assign null and then
                // dereference it in FlagAllIncludingRefresh. Keep the live screen instead.
                Transport.Log("Ignored popup close without a stored screen.");
                if (popup != null) SafeRefresh(popup);
                form.StoredScreeny = null;
                form.PaintScreeny();
                return;
            }
            Dispose(popup);
            form.Screeny = restore;
            form.StoredScreeny = null;
            game.EditObj.MapPopupMode = false;
            game.EditObj.TempCoordList = new CoordList();
            try { game.EditObj.MyDelegate?.Invoke(); } catch (Exception error) { Transport.Log("Popup delegate failed: " + error.Message); }
            if (game.Data.Product >= 7)
                try { game.EditObj.MyDelegateMap?.Invoke(); } catch (Exception error) { Transport.Log("Popup map delegate failed: " + error.Message); }
            SafeRefresh(restore);
            form.PaintScreeny();
        }
        else if (result.flag) form.PaintScreeny();
    }
}
