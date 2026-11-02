using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Opaque, versioned frontend data. The original save is never modified to
    // contain plans. A sidecar is associated with the exact saved bytes, campaign
    // and round, so loading an older save cannot pick up a later branch's orders.
    internal static class FrontendState
    {
        private static readonly object gate = new object();
        private static object owner;
        private static string ownerCampaign = "";
        private static Dictionary<string, object> state = new Dictionary<string, object>();
        private static string pendingPath = "", scope = Guid.NewGuid().ToString("N"), lastError = "";
        private static bool loading;
        [ThreadStatic] private static SaveTicket serialized;
        internal static string StorageError { get { lock (gate) return lastError; } }
        internal static void BeginSerialization() { serialized = null; }

        internal sealed class SaveTicket
        {
            internal GameClass Game;
            internal string Path;
            internal Dictionary<string, object> Envelope;
        }

        private static string Campaign(GameClass game) { return game.Data.GameID.ToString(System.Globalization.CultureInfo.InvariantCulture); }
        private static string Player(GameClass game)
        {
            int player = game.Data.Turn;
            return player >= 0 && player <= game.Data.RegimeCounter ? game.Data.RegimeObj[player].id.ToString() : "none";
        }

        internal static void PrepareLoad(string path)
        {
            lock (gate) { pendingPath = LibraryRuntime.NativePath(path); loading = true; }
        }

        internal static void CancelLoad()
        {
            lock (gate) { pendingPath = ""; loading = false; }
        }

        internal static void Observe(GameClass game)
        {
            lock (gate)
            {
                if (loading && (Workspace.Loading || game.AIThreadRunning || game.se1ThreadRunning || game.delegateRunning)) return;
                string campaign = Campaign(game);
                if (ReferenceEquals(owner, game.Data) && ownerCampaign == campaign) return;
                owner = game.Data;
                ownerCampaign = campaign;
                state = new Dictionary<string, object>();
                scope = Guid.NewGuid().ToString("N");
                lastError = "";
                string path = pendingPath;
                pendingPath = "";
                loading = false;
                if (String.IsNullOrEmpty(path) || !File.Exists(path + ".segodot.json")) return;
                try
                {
                    var info = new FileInfo(path + ".segodot.json");
                    if (info.Length > 1024 * 1024) throw new InvalidDataException("Sidecar exceeds 1 MiB.");
                    var saved = Transport.Json().Deserialize<Dictionary<string, object>>(File.ReadAllText(info.FullName));
                    if (GameAdapter.Argument(saved, "version", -1) != 1 || Workspace.Text(saved, "campaign") != Campaign(game)
                        || GameAdapter.Argument(saved, "round", -1) != game.Data.Round
                        || Workspace.Text(saved, "save_sha256") != Hash(path))
                        throw new InvalidDataException("Sidecar does not match this save's bytes, campaign or round.");
                    state = saved["state"] as Dictionary<string, object>;
                    if (state == null) throw new InvalidDataException("Invalid frontend state.");
                }
                catch (Exception error)
                {
                    state = new Dictionary<string, object>();
                    lastError = "Frontend plans were not restored: " + error.Message;
                    Transport.Log(lastError);
                }
            }
        }

        internal static object Get(GameClass game)
        {
            Observe(game);
            lock (gate)
            {
                object current;
                if (!state.TryGetValue(Player(game), out current)) current = new Dictionary<string, object>();
                return GameAdapter.Obj("scope", scope, "campaign", Campaign(game), "round", game.Data.Round,
                    "context", Workspace.Context(game), "state", current, "storage_error", lastError);
            }
        }

        internal static object Set(GameClass game, Dictionary<string, object> request)
        {
            Observe(game);
            lock (gate)
            {
                if (Workspace.Text(request, "scope") != scope)
                    throw new BridgeError("stale_context", "The loaded save changed; reload frontend plans.");
                object supplied;
                if (!request.TryGetValue("state", out supplied) || !(supplied is Dictionary<string, object>))
                    throw new BridgeError("invalid_argument", "Frontend state must be an object.");
                // Copy rather than retaining a mutable request dictionary.
                state[Player(game)] = Transport.Json().Deserialize<Dictionary<string, object>>(Transport.Json().Serialize(supplied));
                return GameAdapter.Obj("status", "stored", "scope", scope);
            }
        }

        // Pair a real serialization with its following compression. Loading also
        // recompresses saves, but must never overwrite that save's companion data.
        internal static void Serialized(GameClass game, DataClass data, string path)
        {
            if (!ReferenceEquals(game.Data, data) || !path.EndsWith(".se1", StringComparison.OrdinalIgnoreCase)) return;
            lock (gate)
            {
                Observe(game);
                if (loading) return;
                var envelope = GameAdapter.Obj("version", 1, "campaign", Campaign(game), "round", game.Data.Round,
                    "state", state);
                serialized = new SaveTicket { Game = game, Path = SaveStorage.Normalize(path),
                    Envelope = Transport.Json().Deserialize<Dictionary<string, object>>(Transport.Json().Serialize(envelope)) };
            }
        }

        internal static SaveTicket TakeSerialized(GameClass game, string path)
        {
            var ticket = serialized;
            if (ticket == null || !ReferenceEquals(ticket.Game, game)
                || ticket.Path != SaveStorage.Normalize(path)) return null;
            serialized = null;
            return ticket;
        }

        internal static void Saved(SaveTicket ticket)
        {
            if (ticket == null) return;
            lock (gate)
            {
                string path = ticket.Path;
                if (!File.Exists(path)) return;
                string temporary = path + ".segodot.json." + Guid.NewGuid().ToString("N") + ".tmp";
                try
                {
                    ticket.Envelope["save_sha256"] = Hash(path);
                    string json = Transport.Json().Serialize(ticket.Envelope);
                    if (System.Text.Encoding.UTF8.GetByteCount(json) > 1024 * 1024)
                        throw new InvalidDataException("Frontend sidecar exceeds 1 MiB; remove unused plans or notes.");
                    File.WriteAllText(temporary, json);
                    string target = path + ".segodot.json";
                    if (File.Exists(target)) File.Replace(temporary, target, null);
                    else File.Move(temporary, target);
                    lastError = "";
                }
                catch (Exception error)
                {
                    SaveError(error);
                }
                finally
                {
                    try { if (File.Exists(temporary)) File.Delete(temporary); }
                    catch (Exception error) { Transport.Log("Sidecar temporary cleanup: " + error.Message); }
                }
            }
        }

        internal static void SaveError(Exception error)
        {
            lock (gate)
            {
                lastError = "Game saved, but frontend additions could not be saved: " + error.Message;
                Transport.Log(lastError);
            }
        }

        private static string Hash(string path)
        {
            using (var stream = File.OpenRead(path))
            using (var sha = SHA256.Create())
                return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
        }
    }

    [HarmonyPatch]
    internal static class FrontendSerializePatch
    {
        static bool Prepare() { return GameLoopPatch.CompatibleBuild(); }
        static MethodBase TargetMethod() { return AccessTools.Method(typeof(DataClass), "serialize", new[] { typeof(string) }); }
        static void Prefix() { FrontendState.BeginSerialization(); }
        static void Postfix(DataClass __instance, string __0)
        {
            var game = DrawMod.TGame;
            if (game == null) return;
            try { FrontendState.Serialized(game, __instance, __0); }
            catch (Exception error) { FrontendState.SaveError(error); }
        }
    }

    [HarmonyPatch]
    internal static class FrontendSavePatch
    {
        static bool Prepare() { return GameLoopPatch.CompatibleBuild(); }
        static MethodBase TargetMethod() { return AccessTools.Method(typeof(HandyFunctionsclass), "ZipFile", new[] { typeof(string) }); }
        static void Prefix(HandyFunctionsclass __instance, string __0, out FrontendState.SaveTicket __state)
        {
            __state = null;
            var game = NativeUi.Field(__instance, "game") as GameClass;
            if (game == null) return;
            try { __state = FrontendState.TakeSerialized(game, __0); }
            catch (Exception error) { FrontendState.SaveError(error); }
        }
        static void Postfix(FrontendState.SaveTicket __state) { FrontendState.Saved(__state); }
    }
}
