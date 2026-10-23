using System;
using System.IO;
using System.Drawing;
using System.Drawing.Text;
using System.Linq;
using System.Runtime.InteropServices;
using HarmonyLib;

internal static class HostFonts
{
    [DllImport("libfontconfig.so.1")] private static extern IntPtr FcConfigGetCurrent();
    [DllImport("libfontconfig.so.1")] private static extern bool FcConfigAppFontAddFile(IntPtr config, string file);
    [DllImport("libfontconfig.so.1")] private static extern bool FcConfigBuildFonts(IntPtr config);

    internal static void Register(string directory)
    {
        var config = FcConfigGetCurrent();
        foreach (string folder in new[] { Path.Combine(directory, "fonts"), Path.Combine(directory, "win/fonts") })
            if (Directory.Exists(folder)) foreach (string file in Directory.GetFiles(folder))
                if (file.EndsWith(".ttf", StringComparison.OrdinalIgnoreCase)) FcConfigAppFontAddFile(config, file);
        FcConfigBuildFonts(config);
        // libgdiplus private collections expose names but their Font objects can fail GetHeight.
        // Resolve the same installed game families through fontconfig instead.
        new Harmony("segodot.host.fonts").Patch(AccessTools.PropertyGetter(typeof(FontCollection), "Families"),
            postfix: new HarmonyMethod(typeof(HostFonts), "Families"));
    }

    private static void Families(FontCollection __instance, ref FontFamily[] __result)
    {
        if (!(__instance is PrivateFontCollection)) return;
        __result = __result.GroupBy(f => f.Name, StringComparer.OrdinalIgnoreCase).Select(g => g.First()).OrderBy(f => f.Name, StringComparer.OrdinalIgnoreCase).ToArray();
        for (int i = 0; i < __result.Length; i++) __result[i] = new FontFamily(__result[i].Name);
    }
}
