using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Reflection;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Bounded aggregate timings of controller/layout operations, without frame capture.
    internal static class NativeProfile
    {
        private static readonly object gate = new object();
        private static readonly Dictionary<string, double[]> totals = new Dictionary<string, double[]>();
        internal static void Install(Harmony harmony)
        {
            var targets = new Dictionary<Type,string[]> {
                {typeof(ProcessingClass),new[]{"ExecuteMovement"}},
                {typeof(HandyFunctionsclass),new[]{"MakeMovePrediction","MakeSupplyLayer"}},
                {typeof(MapWindowClass2),new[]{"DrawLayersAndSuch","UdsClickUnit"}},
                {typeof(UDSPartClass),new[]{"MakeBitmap"}},
                {typeof(HistoryWindowClass2),new[]{"Forward","dostuff","handleTimer"}},
                {typeof(NativeUi),new[]{"Get"}},
                {typeof(CustomBitmapClass),new[]{"DrawSFTypeGraphic"}},
                {typeof(SpecialWindowClass4),new[]{"ReCalculate","dostuff"}},
                {typeof(SpecialWindowClass6),new[]{"dostuff","DoStuff"}},
                {typeof(SpecialWindowClass8),new[]{"DoStuff"}},
                {typeof(UdsOrderWindowClass),new[]{"dostuff"}},
                {typeof(TabManagementWindowClass2),new[]{"dostuff"}}
            };
            foreach(var pair in targets) foreach(var name in pair.Value)
                foreach(var method in pair.Key.GetMethods(BindingFlags.Public|BindingFlags.NonPublic|BindingFlags.Instance|BindingFlags.Static|BindingFlags.DeclaredOnly))
                    if(method.Name==name) harmony.Patch(method,prefix:new HarmonyMethod(typeof(NativeProfile),"Begin"),finalizer:new HarmonyMethod(typeof(NativeProfile),"End"));
        }
        private static void Begin(out long __state) { __state = Stopwatch.GetTimestamp(); }
        private static void End(MethodBase __originalMethod,long __state)
        {
            double ms=(Stopwatch.GetTimestamp()-__state)*1000.0/Stopwatch.Frequency;
            string key=__originalMethod.DeclaringType.Name+"."+__originalMethod.Name;
            Record(key,ms);
        }
        internal static void Record(string key,double ms)
        {
            lock(gate) { double[] row; if(!totals.TryGetValue(key,out row)) totals[key]=row=new double[3]; row[0]++;row[1]+=ms;row[2]=Math.Max(row[2],ms); }
        }
        internal static object Query()
        {
            var result=new List<object>();
            lock(gate) foreach(var pair in totals) result.Add(GameAdapter.Obj("method",pair.Key,"calls",pair.Value[0],"total_ms",pair.Value[1],"max_ms",pair.Value[2]));
            return result;
        }
    }
}
