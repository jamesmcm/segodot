using System;
using System.IO;
using System.Reflection;
using HarmonyLib;

// Optional comparison launcher. It loads the locally built bridge before entering
// the installed game's own entry point; no game code is included in this project.
internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        string directory = AppDomain.CurrentDomain.BaseDirectory;
        Directory.SetCurrentDirectory(directory);
        AppDomain.CurrentDomain.AssemblyResolve += (sender, request) =>
        {
            string name = new AssemblyName(request.Name).Name;
            string path = Path.Combine(directory, name == "WindowsApplication1" ? "ShadowEmpire.exe" : name + ".dll");
            return File.Exists(path) ? Assembly.LoadFrom(path) : null;
        };
        var harmony = new Harmony("segodot.proton");
        // Wine's resource loader can throw instead of falling back to neutral resources.
        var groveler = typeof(System.Resources.ResourceManager).Assembly.GetType("System.Resources.ManifestBasedResourceGroveler");
        var satellite = groveler == null ? null : AccessTools.Method(groveler, "GetSatelliteAssembly");
        if (satellite != null)
            harmony.Patch(satellite, finalizer: new HarmonyMethod(typeof(Program), "SatelliteFinalizer"));
        harmony.PatchAll(Assembly.LoadFrom(Path.Combine(directory, "HarmonyMods/Segodot.Bridge.dll")));
        var entry = Assembly.LoadFrom(Path.Combine(directory, "ShadowEmpire.exe")).EntryPoint;
        entry.Invoke(null, entry.GetParameters().Length == 0 ? null : new object[] { args });
    }

    private static Exception SatelliteFinalizer(Exception __exception, ref Assembly __result)
    {
        if (!(__exception is FileNotFoundException)) return __exception;
        __result = null;
        return null;
    }
}
