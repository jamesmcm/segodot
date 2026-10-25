using System;
using System.Collections.Generic;
using System.Globalization;
using HarmonyLib;
using Microsoft.VisualBasic;

namespace Segodot.Bridge
{
    // VB searches use culture-aware collation even for repeated UI/script fragments.
    // Cache the original result, keyed by all inputs and the immutable comparison culture.
    // No replacement comparison algorithm is used; Unicode/culture rules stay original.
    internal static class NativeTextSearch
    {
        private struct Key : IEquatable<Key>
        {
            internal string Text, Find;
            internal int Start, Compare;
            internal CompareInfo Culture;
            public bool Equals(Key other)
            { return Start==other.Start && Compare==other.Compare && Equals(Culture,other.Culture) && Text==other.Text && Find==other.Find; }
            public override bool Equals(object other) { return other is Key && Equals((Key)other); }
            public override int GetHashCode()
            { unchecked { return ((Text.GetHashCode()*397 ^ Find.GetHashCode())*397 ^ Start)*397 ^ Compare ^ Culture.GetHashCode(); } }
        }
        private sealed class Cache
        {
            internal readonly Dictionary<Key,int> Values=new Dictionary<Key,int>();
            internal int Characters;
        }
        private struct State { internal bool Store; internal Key Key; }
        [ThreadStatic] private static Cache local;
        internal static void Install(Harmony harmony)
        {
            if (Environment.GetEnvironmentVariable("SEGODOT_ORIGINAL_SEARCH")=="1") return;
            harmony.Patch(AccessTools.Method(typeof(Strings),"InStr",new[]{typeof(int),typeof(string),typeof(string),typeof(CompareMethod)}),
                prefix:new HarmonyMethod(typeof(NativeTextSearch),"Before"),postfix:new HarmonyMethod(typeof(NativeTextSearch),"After"));
        }
        private static bool Before(int __0,string __1,string __2,CompareMethod __3,ref int __result,out State __state)
        {
            __state=default(State);
            // Long UDS documents often find a tag near their beginning; hashing the whole
            // document costs more than that search. Cache only small repeated fragments.
            if (!NativeUi.Enabled || __0<1 || __1==null || __2==null || __1.Length>512 || __2.Length>128
                || (__3!=CompareMethod.Binary && __3!=CompareMethod.Text)) return true;
            var key=new Key {Start=__0,Text=__1,Find=__2,Compare=(int)__3,Culture=CultureInfo.CurrentCulture.CompareInfo};
            if (local==null) local=new Cache();
            if (local.Values.TryGetValue(key,out __result)) return false;
            __state=new State {Store=true,Key=key};return true;
        }
        private static void After(State __state,int __result)
        {
            if (!__state.Store) return;
            var cache=local;
            if (cache.Values.Count>=2048 || cache.Characters>=1048576) {cache.Values.Clear();cache.Characters=0;}
            cache.Values[__state.Key]=__result;
            cache.Characters+=__state.Key.Text.Length+__state.Key.Find.Length;
        }
    }
}
