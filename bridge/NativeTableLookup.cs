using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;
using System.Threading;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Cache only parsing of immutable cell strings, never query results or game state.
    // Every lookup still checks current cells in original row order, so direct table
    // writes, duplicates, inserted rows and changing return values take effect immediately.
    internal static class NativeTableLookup
    {
        private sealed class Column
        {
            internal readonly string[] Text;
            internal readonly int[] Value;
            internal Column(int rows,Column previous=null)
            {
                Text=new string[rows];Value=new int[rows];
                if(previous!=null) {Array.Copy(previous.Text,Text,previous.Text.Length);Array.Copy(previous.Value,Value,previous.Value.Length);}
            }
            [MethodImpl(MethodImplOptions.AggressiveInlining)]
            internal int Read(StringListClass table,string[,] data,int row,int column,bool rejectNull)
            {
                string text=data[row,column];
                if(text==null)
                {
                    if(rejectNull) throw new NullReferenceException();
                    return 0;
                }
                if(!ReferenceEquals(Text[row],text))
                {
                    // Invoke the original parser, including its overflow/sign rules.
                    int value=table.CintVal(text);
                    Text[row]=text;Value[row]=value;
                    Interlocked.Increment(ref ParsedCells);
                }
                return Value[row];
            }
        }
        private sealed class Table {internal readonly Dictionary<int,Column> Columns=new Dictionary<int,Column>();}
        [ThreadStatic] private static ConditionalWeakTable<StringListClass,Table> tables;
        [ThreadStatic] private static int cachedCells;
        internal static long Queries,ParsedCells;
        internal static readonly bool UseOriginal=Environment.GetEnvironmentVariable("SEGODOT_ORIGINAL_TABLES")=="1";
        private const int MaxCells=524288;
        internal static void Install(Harmony harmony)
        {
            if(UseOriginal) return;
            harmony.Patch(AccessTools.Method(typeof(StringListClass),"GetData",new[]{typeof(int),typeof(int),typeof(int)}),
                prefix:new HarmonyMethod(typeof(NativeTableLookup),"Get"));
            harmony.Patch(AccessTools.Method(typeof(StringListClass),"GetData2",new[]{typeof(int),typeof(int),typeof(int),typeof(int),typeof(int)}),
                prefix:new HarmonyMethod(typeof(NativeTableLookup),"GetTwoNumbers"));
            harmony.Patch(AccessTools.Method(typeof(StringListClass),"GetData2",new[]{typeof(int),typeof(int),typeof(int),typeof(string),typeof(int)}),
                prefix:new HarmonyMethod(typeof(NativeTableLookup),"GetNumberAndText"));
        }
        private static Column GetColumn(StringListClass source,int column)
        {
            int rows=source.Data.GetLength(0);
            if(tables==null) tables=new ConditionalWeakTable<StringListClass,Table>();
            var table=tables.GetOrCreateValue(source);
            Column result;
            if(!table.Columns.TryGetValue(column,out result) || result.Text.Length<rows)
            {
                int added=rows-(result==null?0:result.Text.Length);
                if(cachedCells+added>MaxCells)
                {tables=new ConditionalWeakTable<StringListClass,Table>();cachedCells=0;table=tables.GetOrCreateValue(source);result=null;added=rows;}
                table.Columns[column]=result=new Column(rows,result);cachedCells+=added;
            }
            return result;
        }
        private static bool Supported(StringListClass table,int column)
        {
            return NativeUi.Enabled && table.Data!=null && table.Length>=0 && table.Length<table.Data.GetLength(0)
                && table.Data.GetLength(0)<=MaxCells && table.Data.GetLowerBound(0)==0 && table.Data.GetLowerBound(1)==0
                && column>=0 && column<table.Data.GetLength(1);
        }
        private static bool Get(StringListClass __instance,int __0,int __1,int __2,ref string __result)
        {
            if(!Supported(__instance,__0)) return true;
            var data=__instance.Data;var column=GetColumn(__instance,__0);int length=__instance.Length;
            Interlocked.Increment(ref Queries);
            for(int row=0;row<=length;row++) if(column.Read(__instance,data,row,__0,true)==__1)
            {__result=data[row,__2];return false;}
            __result="-1";return false;
        }
        private static bool GetTwoNumbers(StringListClass __instance,int __0,int __1,int __2,int __3,int __4,ref string __result)
        {
            if(!Supported(__instance,__0) || !Supported(__instance,__2)) return true;
            var data=__instance.Data;var first=GetColumn(__instance,__0);var second=GetColumn(__instance,__2);int length=__instance.Length;
            Interlocked.Increment(ref Queries);
            for(int row=0;row<=length;row++) if(first.Read(__instance,data,row,__0,false)==__1 && second.Read(__instance,data,row,__2,false)==__3)
            {__result=data[row,__4];return false;}
            __result="0";return false;
        }
        private static bool GetNumberAndText(StringListClass __instance,int __0,int __1,int __2,string __3,int __4,ref string __result)
        {
            if(!Supported(__instance,__0)) return true;
            var data=__instance.Data;var column=GetColumn(__instance,__0);int length=__instance.Length;
            Interlocked.Increment(ref Queries);
            for(int row=0;row<=length;row++) if(column.Read(__instance,data,row,__0,false)==__1 && String.Equals(data[row,__2],__3,StringComparison.OrdinalIgnoreCase))
            {__result=data[row,__4];return false;}
            __result="0";return false;
        }
    }
}
