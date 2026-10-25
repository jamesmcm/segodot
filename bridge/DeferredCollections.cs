using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Reflection;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Every original window disposal forces a full collection, even when opening a tab.
    // Bitmaps are already disposed deterministically. Coalesce those requests after input
    // has been idle; the runtime's ordinary automatic collections remain enabled.
    internal static class DeferredCollections
    {
        internal static long Requests, Collections;
        private static long handled,lastRequest,lastCollection,lastActivity;
        internal static void Activity() { lastActivity=Stopwatch.GetTimestamp(); }
        internal static void Install(Harmony harmony)
        {
            foreach(var type in new[]{typeof(WindowClass),typeof(ScreenClass),typeof(SubPartClass)})
            {
                var method=type.GetMethod("Dispose",BindingFlags.Public|BindingFlags.NonPublic|BindingFlags.Instance|BindingFlags.DeclaredOnly);
                if(method!=null) harmony.Patch(method,transpiler:new HarmonyMethod(typeof(DeferredCollections),"Replace"));
            }
        }
        private static IEnumerable<CodeInstruction> Replace(IEnumerable<CodeInstruction> source)
        {
            var original=AccessTools.Method(typeof(GC),"Collect",new[]{typeof(int),typeof(GCCollectionMode)});
            var replacement=AccessTools.Method(typeof(DeferredCollections),"Request");
            foreach(var instruction in source)
            { if(instruction.Calls(original)) instruction.operand=replacement; yield return instruction; }
        }
        private static void Request(int generation,GCCollectionMode mode)
        {
            if(!NativeUi.Enabled) { GC.Collect(generation,mode);return; }
            Requests++;lastRequest=Stopwatch.GetTimestamp();
        }
        internal static void Drain()
        {
            long now=Stopwatch.GetTimestamp();
            if(handled==Requests || (now-lastActivity)<Stopwatch.Frequency || (now-lastRequest)<Stopwatch.Frequency || (now-lastCollection)<Stopwatch.Frequency*10) return;
            handled=Requests;lastCollection=now;
            GC.Collect(GC.MaxGeneration,GCCollectionMode.Optimized,false);Collections++;
        }
    }
}
