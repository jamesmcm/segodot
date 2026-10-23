using System.Collections.Generic;
using System;
using System.Diagnostics;
using System.Reflection;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    [HarmonyPatch]
    internal static class CanvasPatch
    {
        static bool Prepare() { return GameLoopPatch.CompatibleBuild(); }
        static IEnumerable<MethodBase> TargetMethods()
        {
            foreach (var method in AccessTools.GetDeclaredMethods(typeof(Form1)))
                if (method.Name == "PaintScreeny") yield return method;
        }
        private static bool composing;
        [ThreadStatic] private static long paintStart;

        static bool Prefix(Form1 __instance, object[] __args)
        {
            paintStart = Stopwatch.GetTimestamp();
            // Keep original compositing/controllers, skip the redundant Wine -> hidden X window blit.
            if (!SharedFrames.Enabled || !SharedFrames.Offscreen || __instance.Screeny == null) return true;
            if (composing) return false;
            composing = true;
            try { SharedFrames.ComposedBitmap = __instance.Screeny.Paint(); }
            finally { composing = false; }
            return false;
        }

        static void Postfix(Form1 __instance)
        {
            if (paintStart != 0)
            {
                SharedFrames.LastPaintMs = (Stopwatch.GetTimestamp() - paintStart) * 1000.0 / Stopwatch.Frequency;
                paintStart = 0;
            }
            Workspace.CanvasRevision++;
            SharedFrames.Publish(__instance);
        }
    }
}
