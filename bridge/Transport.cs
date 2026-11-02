using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace Segodot.Bridge
{
    internal sealed class Pending
    {
        internal Dictionary<string, object> Request;
        internal DateTime Deadline = DateTime.UtcNow.AddSeconds(8);
        internal readonly TaskCompletionSource<object> Result = new TaskCompletionSource<object>();
        internal readonly long QueuedAt = Stopwatch.GetTimestamp();
    }

    internal static class Transport
    {
        internal static readonly ConcurrentQueue<Pending> Dialog = new ConcurrentQueue<Pending>();
        internal static readonly ConcurrentQueue<Pending> Interactive = new ConcurrentQueue<Pending>();
        internal static readonly ConcurrentQueue<Pending> Queue = new ConcurrentQueue<Pending>();
        private static long lastInteractive;
        private static string token;
        private static int clientCount;
        private static int queued;
        internal const int MaxRequestBytes = 65536;
        private const int MaxClients = 12; // Frontend channels (frame/input/dialog/report/audio/UI) plus monitors.
        internal static bool Listening;

        internal static bool IsInteractive(string command)
        {
            return command == "native_action" || command == "ui_input" || command == "open_system" || command == "select_unit"
                || command == "move_unit" || command == "load_save" || command == "resize_canvas"
                || command == "set_audio" || command == "hover_hex" || command == "planned_move_step" || command == "set_frontend_state";
        }

        internal static bool IsDialog(string command)
        {
            return command == "get_dialog" || command == "dialog_action";
        }

        internal static JavaScriptSerializer Json()
        {
            return new JavaScriptSerializer { MaxJsonLength = 32 * 1024 * 1024, RecursionLimit = 32 };
        }

        internal static void Start()
        {
            string path = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "segodot-bridge.json");
            var config = Json().Deserialize<Dictionary<string, object>>(File.ReadAllText(path));
            Workspace.Configure(config);
            token = Convert.ToString(config["token"]);
            if (token.Length < 32) throw new InvalidOperationException("Bridge token must have at least 32 characters.");
            int port = GameAdapter.Argument(config, "port", 19784);
            var listener = new TcpListener(IPAddress.Loopback, port);
            listener.Start(MaxClients);
            Listening = true;
            new Thread(() => Accept(listener)) { IsBackground = true, Name = "Segodot accept" }.Start();
            Log("Listening on 127.0.0.1:" + port + " (writes=" + Workspace.AllowWrite + ", protocol 1)");
        }

        private static void Accept(TcpListener listener)
        {
            while (true)
            {
                TcpClient client;
                try { client = listener.AcceptTcpClient(); }
                catch (SocketException) { return; }
                if (Interlocked.Increment(ref clientCount) > MaxClients)
                {
                    client.Close();
                    Interlocked.Decrement(ref clientCount);
                    continue;
                }
                new Thread(() => Serve(client)) { IsBackground = true, Name = "Segodot client" }.Start();
            }
        }

        // Bound bytes before UTF-8 decoding; StreamReader.ReadLine alone is unbounded.
        private static string ReadLine(Stream stream)
        {
            using (var bytes = new MemoryStream())
            {
                int b;
                while ((b = stream.ReadByte()) != -1)
                {
                    if (b == 10) return new UTF8Encoding(false, true).GetString(bytes.ToArray()).TrimEnd('\r');
                    if (bytes.Length >= MaxRequestBytes) throw new IOException("Request too large.");
                    bytes.WriteByte((byte)b);
                }
                return null;
            }
        }

        private static bool TokenMatches(string supplied)
        {
            if (supplied == null || supplied.Length != token.Length) return false;
            int difference = 0;
            for (int i = 0; i < token.Length; i++) difference |= supplied[i] ^ token[i];
            return difference == 0;
        }

        private static void Serve(TcpClient client)
        {
            try
            {
                using (client)
                {
                    client.NoDelay = true;
                    client.ReceiveTimeout = 5000;
                    client.SendTimeout = 10000;
                    var stream = client.GetStream();
                    var writer = new StreamWriter(stream, new UTF8Encoding(false)) { AutoFlush = true, NewLine = "\n" };
                    bool authenticated = false;
                    while (true)
                    {
                        string line = ReadLine(stream);
                        if (line == null) return;
                        object id = null;
                        object response;
                        try
                        {
                            var request = Json().Deserialize<Dictionary<string, object>>(line);
                            if (request == null || !request.ContainsKey("id") || !(request["id"] is int)
                                || !request.ContainsKey("command") || !(request["command"] is string))
                                throw new BridgeError("invalid_request", "Expected integer id and string command.");
                            id = request["id"];
                            if (!authenticated)
                            {
                                object supplied;
                                if ((string)request["command"] != "hello" || !request.TryGetValue("token", out supplied)
                                    || !TokenMatches(supplied as string))
                                    throw new BridgeError("unauthorized", "Authentication failed.");
                                if (GameAdapter.Argument(request, "protocol", -1) != 1)
                                    throw new BridgeError("protocol_mismatch", "Expected protocol 1.");
                                authenticated = true;
                                client.ReceiveTimeout = 120000;
                                response = GameAdapter.Obj("protocol", 1, "game_version", GameAdapter.SupportedVersion,
                                    "capabilities", GameAdapter.Commands, "read_only", !Workspace.AllowWrite, "icon_png", Workspace.IconPng);
                            }
                            else
                            {
                                if ((string)request["command"] == "get_live_reports")
                                {
                                    response = ReportFeed.Query(request);
                                    writer.WriteLine(Json().Serialize(GameAdapter.Obj("id", id, "status", "ok", "data", response)));
                                    continue;
                                }
                                // Audio events are already published on the UI thread; answer them
                                // directly so interface sounds do not wait behind a long simulation tick.
                                if ((string)request["command"] == "get_audio_events")
                                {
                                    response = AudioFeed.Query(request);
                                    writer.WriteLine(Json().Serialize(GameAdapter.Obj("id", id, "status", "ok", "data", response)));
                                    continue;
                                }
                                if ((string)request["command"] == "get_ui_events")
                                {
                                    response = UiFeed.Query(request);
                                    writer.WriteLine(Json().Serialize(GameAdapter.Obj("id", id, "status", "ok", "data", response)));
                                    continue;
                                }
                                if (Interlocked.Increment(ref queued) > 32)
                                {
                                    Interlocked.Decrement(ref queued);
                                    throw new BridgeError("busy", "Request queue is full.");
                                }
                                string name = (string)request["command"];
                                var pending = new Pending { Request = request };
                                if (IsDialog(name)) Dialog.Enqueue(pending);
                                else if (IsInteractive(name)) Interactive.Enqueue(pending);
                                else Queue.Enqueue(pending);
                                GameLoopPatch.Wake();
                                bool write = IsInteractive(name);
                                if (!pending.Result.Task.Wait(write ? 600000 : 8500))
                                    throw new BridgeError("busy", "Game thread is busy; retry later.");
                                response = pending.Result.Task.Result;
                                var error = response as BridgeError;
                                if (error != null) throw error;
                            }
                            writer.WriteLine(Json().Serialize(GameAdapter.Obj("id", id, "status", "ok", "data", response)));
                            if (LibraryRuntime.Enabled && LibraryRuntime.QuitRequested
                                && (string)request["command"] == "native_action")
                                LibraryRuntime.QuitResponseSent = true;
                        }
                        catch (Exception exception)
                        {
                            var error = exception as BridgeError;
                            writer.WriteLine(Json().Serialize(GameAdapter.Obj("id", id, "status", "error", "error",
                                GameAdapter.Obj("code", error == null ? "invalid_request" : error.Code,
                                    "message", error == null ? "Malformed request." : error.Message))));
                            if (!authenticated) return;
                        }
                    }
                }
            }
            catch (Exception exception)
            {
                if (!(exception is IOException) && !(exception is SocketException)) Log(exception.GetType().Name);
            }
            finally { Interlocked.Decrement(ref clientCount); }
        }

        // Input and dialog traffic must never wait behind a snapshot or map-tile query. Queries
        // still get a slot after 4 ms of input so a monitor cannot be starved by held movement.
        internal static bool TryTake(out Pending request)
        {
            long now = Stopwatch.GetTimestamp();
            if (Dialog.TryDequeue(out request))
            {
                Interlocked.Decrement(ref queued);
                return true;
            }
            bool queryPending = !Queue.IsEmpty;
            bool interactivePending = !Interactive.IsEmpty;
            if (interactivePending && (!queryPending
                || (now - lastInteractive) * 1000.0 / Stopwatch.Frequency >= 4))
            {
                if (Interactive.TryDequeue(out request))
                {
                    lastInteractive = now;
                    Interlocked.Decrement(ref queued);
                    return true;
                }
            }
            if (Queue.TryDequeue(out request))
            {
                Interlocked.Decrement(ref queued);
                return true;
            }
            if (Interactive.TryDequeue(out request))
            {
                lastInteractive = now;
                Interlocked.Decrement(ref queued);
                return true;
            }
            return false;
        }

        internal static bool TryTakeDialog(out Pending request)
        {
            if (Dialog.TryDequeue(out request))
            {
                Interlocked.Decrement(ref queued);
                return true;
            }
            return false;
        }

        internal static void Log(string message)
        {
            Console.WriteLine("[Segodot] " + message);
            try { File.AppendAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "segodot-bridge.log"),
                DateTime.UtcNow.ToString("o") + " " + message + Environment.NewLine); }
            catch (IOException) { }
        }
    }
}
