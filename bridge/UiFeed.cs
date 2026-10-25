using System;
using System.Collections.Generic;
using System.Threading;

namespace Segodot.Bridge
{
    // Actions requested by the SEGODOT tab inside the game's own Preferences window. The
    // frontend polls this feed; the original game stays authoritative for the settings screen.
    internal static class UiFeed
    {
        private const int Limit = 64;
        private static readonly object gate = new object();
        private static readonly List<Dictionary<string, object>> events = new List<Dictionary<string, object>>();
        private static long sequence;
        private static string progressTitle = "", progressDetail = "";
        internal static void Progress(string title, string detail)
        {
            lock (gate) { progressTitle = title ?? ""; progressDetail = detail ?? ""; }
        }
        internal static void ClearProgress()
        {
            lock (gate) { progressTitle = ""; progressDetail = ""; }
        }

        internal static void Publish(string kind)
        {
            lock (gate)
            {
                events.Add(new Dictionary<string, object>
                {
                    { "sequence", Interlocked.Increment(ref sequence) },
                    { "kind", kind }
                });
                while (events.Count > Limit) events.RemoveAt(0);
            }
        }

        internal static object Query(Dictionary<string, object> request)
        {
            long after = 0;
            object value;
            if (request.TryGetValue("after", out value) && value != null)
                Int64.TryParse(Convert.ToString(value), out after);
            var selected = new List<object>();
            long latest = 0;
            object progress;
            lock (gate)
            {
                latest = sequence;
                // Actions are one-shot. Consume them so a restarted frontend cannot replay a
                // non-idempotent toggle (minimap/music) from an earlier session.
                for (int i = events.Count - 1; i >= 0; i--)
                {
                    long number = Convert.ToInt64(events[i]["sequence"]);
                    if (number <= after) { events.RemoveAt(i); continue; }
                    selected.Insert(0, new Dictionary<string, object>(events[i]));
                }
                events.Clear();
                progress = GameAdapter.Obj("active", progressTitle.Length > 0 || progressDetail.Length > 0,
                    "title", progressTitle, "detail", progressDetail);
            }
            return GameAdapter.Obj("events", selected, "latest", latest, "progress", progress);
        }
    }
}
