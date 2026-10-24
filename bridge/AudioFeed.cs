using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // The shipped SoundMod depends on IrrKlang, which has no native Linux library in the
    // installation. Capture its calls instead and let the Godot process play the same files.
    // Every Harmony prefix returns false so the original implementation (and its null engine)
    // is never entered.
    internal static class AudioFeed
    {
        private const int Limit = 512;
        private static readonly object gate = new object();
        private static readonly List<Dictionary<string, object>> events = new List<Dictionary<string, object>>();
        private static long sequence;
        private static string epoch = Guid.NewGuid().ToString("N");
        internal static bool Enabled = true;

        internal static void Install(Harmony harmony)
        {
            Patch(harmony, typeof(SoundMod), "InitSound", "InitPrefix", new[] { typeof(System.Windows.Forms.Form) });
            Patch(harmony, typeof(SoundMod), "PlayAWave", "PlayWavePrefix",
                new[] { typeof(string), typeof(EditClass).MakeByRefType(), typeof(bool), typeof(int) });
            Patch(harmony, typeof(SoundMod), "PlayEventWave", "PlayEventWavePrefix",
                new[] { typeof(string), typeof(EditClass).MakeByRefType() });
            Patch(harmony, typeof(SoundMod), "PlayEventBackground", "PlayBackgroundPrefix",
                new[] { typeof(string), typeof(EditClass).MakeByRefType() });
            Patch(harmony, typeof(SoundMod), "STopEventWave", "StopWavePrefix", Type.EmptyTypes);
            Patch(harmony, typeof(SoundMod), "STopEventBackground", "StopBackgroundPrefix", Type.EmptyTypes);
            Patch(harmony, typeof(SoundMod), "StopWave", "StopAllPrefix", Type.EmptyTypes);
            Patch(harmony, typeof(SoundMod), "EndSound", "StopAllPrefix", Type.EmptyTypes);
            Patch(harmony, typeof(SoundMod), "dssTimer", "NoopPrefix",
                new[] { typeof(EditClass).MakeByRefType() });
        }

        private static void Patch(Harmony harmony, Type type, string name, string prefix, Type[] arguments)
        {
            var target = AccessTools.Method(type, name, arguments);
            if (target == null) { Transport.Log("Audio hook missing: " + type.Name + "." + name); return; }
            harmony.Patch(target, prefix: new HarmonyMethod(typeof(AudioFeed).GetMethod(prefix,
                System.Reflection.BindingFlags.Static | System.Reflection.BindingFlags.NonPublic)));
        }

        private static bool InitPrefix() { return false; }
        private static bool NoopPrefix(ref EditClass teditobj) { return false; }
        private static bool StopWavePrefix() { Publish("stop_effect", "", false, 0); return false; }
        private static bool StopBackgroundPrefix() { Publish("stop_music", "", false, 0); return false; }
        private static bool StopAllPrefix() { Publish("stop_all", "", false, 0); return false; }

        private static bool PlayWavePrefix(string Soundfile, ref EditClass teditobj, bool overrule, int volumeMod)
        {
            if (!Enabled) return false;
            try
            {
                if (teditobj != null && !(teditobj.SoundOn | overrule)) return false;
                double volume = teditobj == null ? 0.5 : Math.Max(0, Math.Min(100, teditobj.Volume2)) / 100.0;
                if (volumeMod > 0) volume *= Math.Max(0, Math.Min(100, volumeMod)) / 100.0;
                Queue("effect", Soundfile, false, volume);
            }
            catch (Exception error) { Transport.Log("Audio event failed: " + error.Message); }
            return false;
        }

        private static bool PlayEventWavePrefix(string Soundfile, ref EditClass teditobj)
        {
            if (!Enabled) return false;
            try
            {
                if (teditobj == null || !teditobj.SoundOn) return false;
                Queue("effect", Soundfile, false, Math.Max(0, Math.Min(100, teditobj.Volume2)) / 100.0);
            }
            catch (Exception error) { Transport.Log("Audio event failed: " + error.Message); }
            return false;
        }

        private static bool PlayBackgroundPrefix(string Soundfile, ref EditClass teditobj)
        {
            if (!Enabled) return false;
            try
            {
                if (teditobj == null || !teditobj.IntroSoundOn) return false;
                // Alternate music uses the same base name with _alternate before the extension.
                string alternate = Soundfile;
                try
                {
                    if (teditobj.AlternateMusic && DrawMod.TGame != null && DrawMod.TGame.Data.RuleVar[990] == 1f
                        && Soundfile.IndexOf('.') > 0)
                        alternate = Soundfile.Insert(Soundfile.LastIndexOf('.'), "_alternate");
                    if (File.Exists(Resolve(alternate))) Soundfile = alternate;
                }
                catch { }
                Queue("music", Soundfile, true, Math.Max(0, Math.Min(100, teditobj.Volume)) / 100.0);
            }
            catch (Exception error) { Transport.Log("Audio event failed: " + error.Message); }
            return false;
        }

        internal static void Publish(string kind, string path, bool loop, double volume)
        {
            lock (gate)
            {
                events.Add(new Dictionary<string, object>
                {
                    { "sequence", Interlocked.Increment(ref sequence) },
                    { "kind", kind },
                    { "path", path ?? "" },
                    { "loop", loop },
                    { "volume", Math.Round(volume, 3) },
                    { "emitted_at_ms", DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() }
                });
                while (events.Count > Limit) events.RemoveAt(0);
            }
        }

        private static void Queue(string kind, string source, bool loop, double volume)
        {
            string path = Resolve(source);
            if (!String.IsNullOrEmpty(path)) Publish(kind, path, loop, volume);
        }

        private static string Resolve(string source)
        {
            if (String.IsNullOrEmpty(source)) return "";
            string path = source.Replace('\\', '/');
            try
            {
                if (!Path.IsPathRooted(path)) path = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, path);
                path = Path.GetFullPath(path);
                // Some game calls pass the mod sound directory name through a replacement.
                if (!File.Exists(path) && DrawMod.TGame != null)
                {
                    string mod = DrawMod.TGame.ModSoundDir;
                    if (!String.IsNullOrEmpty(mod) && path.IndexOf("/sound/", StringComparison.Ordinal) >= 0)
                    {
                        string candidate = Path.GetFullPath(path.Replace("/sound/", "/" + mod + "/"));
                        if (File.Exists(candidate)) path = candidate;
                    }
                }
                if (!File.Exists(path)) return "";
                string baseDir = Path.GetFullPath(AppDomain.CurrentDomain.BaseDirectory)
                    .TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
                return path.StartsWith(baseDir, StringComparison.Ordinal)
                    ? path.Substring(baseDir.Length).Replace('\\', '/') : path;
            }
            catch { return ""; }
        }

        internal static void Reset()
        {
            lock (gate) { events.Clear(); sequence = 0; epoch = Guid.NewGuid().ToString("N"); }
        }

        // Called from the socket thread, outside the simulation dispatcher.
        internal static object Query(Dictionary<string, object> request)
        {
            long after = 0;
            object value;
            if (request.TryGetValue("after", out value) && value != null)
                Int64.TryParse(Convert.ToString(value), out after);
            var selected = new List<object>();
            long latest = 0;
            string currentEpoch;
            lock (gate)
            {
                currentEpoch = epoch;
                if (request.ContainsKey("epoch") && Convert.ToString(request["epoch"]) != epoch) after = 0;
                latest = sequence;
                foreach (var item in events)
                {
                    long number = Convert.ToInt64(item["sequence"]);
                    if (number <= after) continue;
                    selected.Add(new Dictionary<string, object>(item));
                }
            }
            if (selected.Count > 256) selected.RemoveRange(0, selected.Count - 256);
            return GameAdapter.Obj("events", selected, "latest", latest, "epoch", currentEpoch);
        }
    }
}
