using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    [HarmonyPatch]
    public static class GameLoopPatch
    {
        [ThreadStatic] private static int depth;
        private static FieldInfo gameField;
        private static FieldInfo startupField;
        private static FieldInfo windowsField;
        private static FieldInfo windowCounterField;
        private static bool prepared;
        private static bool? compatible;
        private static Form1 activeForm;
        [ThreadStatic] private static bool dispatching;

        internal static void Wake()
        {
            if (LibraryRuntime.Enabled) { LibraryRuntime.Wake?.Invoke(); return; }
            var form = activeForm;
            if (form == null || !form.IsHandleCreated || form.IsDisposed) return;
            try
            {
                form.BeginInvoke(new Action(() =>
                {
                    if (NativeDialogs.HasActive) PumpDialog();
                    else if (depth == 0 && !dispatching) PumpIdle(form);
                }));
            }
            catch (InvalidOperationException) { } // Closing the owned engine.
        }

        internal static bool CompatibleBuild()
        {
            if (compatible.HasValue) return compatible.Value;
            using (var sha = SHA256.Create())
            using (var stream = File.OpenRead(typeof(GameClass).Assembly.Location))
                compatible = typeof(GameClass).Assembly.GetName().Version.ToString() == GameAdapter.SupportedVersion
                    && BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant() == GameAdapter.SupportedHash;
            return compatible.Value;
        }

        static bool Prepare()
        {
            if (prepared) return true; // Harmony can call Prepare more than once per patch.
            try
            {
                string file = typeof(GameClass).Assembly.Location;
                string hash;
                using (var sha = SHA256.Create())
                using (var stream = File.OpenRead(file))
                    hash = BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
                if (typeof(GameClass).Assembly.GetName().Version.ToString() != GameAdapter.SupportedVersion
                    || hash != GameAdapter.SupportedHash)
                    throw new InvalidOperationException("Unsupported Shadow Empire build: inspect and update the adapter before enabling it.");
                gameField = AccessTools.Field(typeof(Form1), "Game");
                startupField = AccessTools.Field(typeof(Form1), "StartupPhase");
                windowsField = AccessTools.Field(typeof(ScreenClass), "WindowList");
                windowCounterField = AccessTools.Field(typeof(ScreenClass), "WindowCounter");
                if (gameField == null || startupField == null || windowsField == null
                    || windowCounterField == null || TargetMethod() == null)
                    throw new MissingMemberException("Expected Form1 lifecycle members are missing.");
                Transport.Start();
                Transport.Log("Validated game " + GameAdapter.SupportedVersion + "; patching Form1.Timer1_Tick.");
                prepared = true;
                return true;
            }
            catch (Exception exception)
            {
                Transport.Log("Bridge disabled: " + exception.Message);
                return false;
            }
        }

        static MethodBase TargetMethod()
        {
            return AccessTools.Method(typeof(Form1), "Timer1_Tick", new[] { typeof(object), typeof(EventArgs) });
        }

        static void Prefix(Form1 __instance) { activeForm = __instance; depth++; }

        static void Postfix(Form1 __instance)
        {
            if (NativeDialogs.HasActive)
            {
                PumpDialog();
                return;
            }
            PumpIdle(__instance);
        }

        internal static void PumpDialog()
        {
                Pending dialogRequest;
                if (!Transport.TryTakeDialog(out dialogRequest)) return;
                object result;
                try
                {
                    if (DateTime.UtcNow > dialogRequest.Deadline)
                        throw new BridgeError("busy", "Dialog request expired before it could be handled.");
                    string command = Convert.ToString(dialogRequest.Request["command"]);
                    if (command == "get_dialog") result = NativeDialogs.Query();
                    else if (command == "dialog_action") result = NativeDialogs.Respond(dialogRequest.Request);
                    else if (command == "get_ui_frame" && Workspace.LastFrame != null) result = Workspace.LastFrame;
                    else throw new BridgeError("busy", "Answer the active native dialog before issuing another order.");
                }
                catch (BridgeError error) { result = error; }
                catch (Exception error) { Transport.Log("Dialog error: " + error); result = new BridgeError("dialog_failed", "Original dialog interaction failed."); }
                dialogRequest.Result.TrySetResult(result);
        }

        private static void PumpIdle(Form1 __instance)
        {
            if (depth > 1 || dispatching) return;
            try
            {
                if ((int)startupField.GetValue(__instance) < 2) return;
                var game = (GameClass)gameField.GetValue(__instance);
                if (game == null || game.EditObj == null || GameAdapter.Busy(game, __instance)) return;
                Workspace.Tick(game, __instance);
                // Loading runs on a background thread without setting all simulation flags.
                // Only service data reads from known idle screens.
                if (__instance.Screeny == null) return;
                var windows = (WindowClass[])windowsField.GetValue(__instance.Screeny);
                int lastWindow = (int)windowCounterField.GetValue(__instance.Screeny);
                bool loadingWindow = false;
                for (int i = 0; windows != null && i <= lastWindow && i < windows.Length; i++)
                    if (windows[i] is LoadWindow) loadingWindow = true;
                if (game.Data == null) return;
                Pending pending;
                if (!Transport.TryTake(out pending)) return; // At most one request per tick.
                if (DateTime.UtcNow > pending.Deadline)
                {
                    pending.Result.TrySetResult(new BridgeError("busy", "Request expired before the game became idle."));
                    return;
                }
                Workspace.LastQueueMs = (Stopwatch.GetTimestamp() - pending.QueuedAt) * 1000.0 / Stopwatch.Frequency;
                long dispatchStart = Stopwatch.GetTimestamp();
                object result;
                try
                {
                    string command = Convert.ToString(pending.Request["command"]);
                    if ((loadingWindow || Workspace.Loading) && command != "get_world_summary")
                        throw new BridgeError("busy", "Save is loading; wait for the native status to become ready.");
                    dispatching = true;
                    try { result = GameAdapter.Execute(game, __instance, pending.Request); }
                    finally { dispatching = false; }
                }
                catch (BridgeError error) { result = error; }
                catch (Exception error)
                {
                    Transport.Log("Query failed: " + error);
                    result = new BridgeError("query_failed", "Game query failed; see segodot-bridge.log.");
                }
                Workspace.LastDispatchMs = (Stopwatch.GetTimestamp() - dispatchStart) * 1000.0 / Stopwatch.Frequency;
                string actionName = Convert.ToString(pending.Request["command"]);
                string requestKind = pending.Request.ContainsKey("kind") ? Convert.ToString(pending.Request["kind"]) : "";
                bool presentation = actionName == "ui_input"
                    && (requestKind == "move" || requestKind == "pan" || requestKind == "zoom" || requestKind == "wheel");
                // Volatile timings only on probes and view input; cached gameplay results must
                // stay byte-for-byte identical when an operation is replayed.
                var measured = result as Dictionary<string, object>;
                if (measured != null && (presentation || actionName == "get_world_summary" || actionName == "get_ui_frame"))
                {
                    var copy = new Dictionary<string, object>(measured);
                    copy["queue_ms"] = Workspace.LastQueueMs;
                    copy["server_ms"] = Workspace.LastDispatchMs;
                    result = copy;
                }
                pending.Result.TrySetResult(result);
                // Input handlers repaint through PaintScreeny, whose postfix publishes the new
                // bitmap. Re-register that frame for the new revision instead of writing 8 MiB twice.
                if (actionName != "get_dialog" && !actionName.StartsWith("get_"))
                    Workspace.RevalidateFrame(game, __instance);
            }
            catch (Exception exception) { Transport.Log("Pump failed: " + exception); }
        }

        // A finalizer balances depth even if the original timer throws. Preserve its exception.
        static Exception Finalizer(Exception __exception, Form1 __instance)
        {
            depth--;
            if (__exception != null)
                Transport.Log("Original timer error: phase=" + startupField.GetValue(__instance)
                    + ", screen=" + (__instance.Screeny == null ? "null" : __instance.Screeny.GetType().Name) + ": " + __exception);
            return __exception;
        }
    }
}
