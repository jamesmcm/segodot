using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using HarmonyLib;

// Resolve Windows asset spelling against the user's staged Linux tree. Cache directory entries
// rather than creating thousands of aliases. Missing paths remain missing; only spelling changes.
internal static class HostPaths
{
    [ThreadStatic] private static bool resolving;
    private static readonly Dictionary<string, string> entries = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    private static readonly object gate = new object();
    internal static string Resolve(string path)
    {
        if (String.IsNullOrEmpty(path) || resolving) return path;
        resolving = true;
        try
        {
            path = path.Replace('\\', '/');
            if (File.Exists(path) || Directory.Exists(path)) return path;
            string full = Path.GetFullPath(path);
            lock (gate)
            {
                string found;
                if (entries.TryGetValue(full, out found)) return found;
                string current = Path.GetPathRoot(full);
                foreach (string segment in full.Substring(current.Length).Split('/'))
                {
                    string candidate = Path.Combine(current, segment);
                    if (!entries.TryGetValue(candidate, out found))
                    {
                        if (Directory.Exists(current))
                            foreach (string entry in Directory.EnumerateFileSystemEntries(current)) entries[entry] = entry;
                        if (!entries.TryGetValue(candidate, out found)) found = candidate;
                    }
                    current = found;
                }
                return current;
            }
        }
        finally { resolving = false; }
    }
    internal static void Install(Harmony harmony)
    {
        foreach (Type type in new[] { typeof(File), typeof(Directory) })
            harmony.Patch(AccessTools.Method(type, "Exists"), prefix: new HarmonyMethod(typeof(HostPaths), "PathPrefix"));
        harmony.Patch(AccessTools.Constructor(typeof(DirectoryInfo), new[] { typeof(string) }), prefix: new HarmonyMethod(typeof(HostPaths), "OpenPrefix"));
        // GDI+'s font loader bypasses FileStream. Dynamic report/Vidcom fonts use
        // Windows casing and otherwise silently fall back to Georgia on Linux.
        harmony.Patch(AccessTools.Method(typeof(System.Drawing.Text.PrivateFontCollection), "AddFontFile"),
            prefix: new HarmonyMethod(typeof(HostPaths), "OpenPrefix"));
        foreach (var ctor in typeof(FileStream).GetConstructors())
            if (ctor.GetParameters().Length > 0 && ctor.GetParameters()[0].ParameterType == typeof(string))
                harmony.Patch(ctor, prefix: new HarmonyMethod(typeof(HostPaths), "OpenPrefix"));
        foreach (var method in typeof(DirectoryInfo).GetMethods(BindingFlags.Instance | BindingFlags.Public))
        {
            if (method.Name == "GetDirectories") harmony.Patch(method, postfix: new HarmonyMethod(typeof(HostPaths), "Directories"));
            if (method.Name == "GetFiles") harmony.Patch(method, postfix: new HarmonyMethod(typeof(HostPaths), "Files"));
        }
    }
    private static void PathPrefix(ref string path) { path = Resolve(path); }
    private static void OpenPrefix(ref string __0) { __0 = Resolve(__0); }
    private static void Directories(ref DirectoryInfo[] __result) { Array.Sort(__result, (a, b) => StringComparer.OrdinalIgnoreCase.Compare(a.FullName, b.FullName)); }
    private static void Files(ref FileInfo[] __result) { Array.Sort(__result, (a, b) => StringComparer.OrdinalIgnoreCase.Compare(a.FullName, b.FullName)); }
}
