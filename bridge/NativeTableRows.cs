using System;
using HarmonyLib;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // The original row helpers copy every cell through object[,] and VB object
    // conversions. Typed bulk copies preserve the same arrays, capacities and values.
    internal static class NativeTableRows
    {
        internal static void Install(Harmony harmony)
        {
            if(NativeTableLookup.UseOriginal) return;
            harmony.Patch(AccessTools.Method(typeof(StringListClass),"RemoveRow"),
                prefix:new HarmonyMethod(typeof(NativeTableRows),"Remove"));
            harmony.Patch(AccessTools.Method(typeof(StringListClass),"AddRowFast"),
                prefix:new HarmonyMethod(typeof(NativeTableRows),"Add"));
        }
        private static bool Shape(StringListClass table)
        {
            return NativeUi.Enabled && table.Data!=null && table.Width>=0 && table.Length>=-1
                && table.Data.GetLowerBound(0)==0 && table.Data.GetLowerBound(1)==0
                && table.Data.GetLength(1)==table.Width+1 && table.Data.GetLength(0)>table.Length;
        }
        private static bool Remove(StringListClass __instance,int __0)
        {
            var table=__instance;int row=__0;
            if(!Shape(table) || row<0 || row>table.Length) return true;
            int length=table.Length,columns=table.Width+1;
            var data=new string[length,columns];
            Array.Copy(table.Data,0,data,0,row*columns);
            if(row<length) Array.Copy(table.Data,(row+1)*columns,data,row*columns,(length-row)*columns);
            table.Length=length-1;table.Data=data;
            // The original deliberately leaves TempBmp and TempDesc unchanged here.
            return false;
        }
        private static bool Add(StringListClass __instance,int __0)
        {
            var table=__instance;
            if(!Shape(table) || __0<table.Length || table.TempBmp==null || table.TempDesc==null) return true;
            int columns=table.Width+1,used=table.Length+1;
            if(table.TempBmp.GetLowerBound(0)!=0 || table.TempBmp.GetLowerBound(1)!=0
                || table.TempDesc.GetLowerBound(0)!=0 || table.TempDesc.GetLowerBound(1)!=0
                || table.TempBmp.GetLength(1)!=columns || table.TempDesc.GetLength(1)!=columns
                || table.TempBmp.GetLength(0)<used || table.TempDesc.GetLength(0)<used) return true;
            if(used>=table.Data.GetLength(0))
            {
                int extra=used>=100000?100000:used>=30000?30000:used>=10000?10000:used>=1000?1000:100;
                int capacity=used+extra+1;
                var data=new string[capacity,columns];var bitmaps=new int[capacity,columns];var descriptions=new string[capacity,columns];
                Array.Copy(table.Data,data,used*columns);Array.Copy(table.TempBmp,bitmaps,used*columns);Array.Copy(table.TempDesc,descriptions,used*columns);
                table.Data=data;table.TempBmp=bitmaps;table.TempDesc=descriptions;
            }
            else if(table.TempBmp.GetLength(0)!=table.Data.GetLength(0) || table.TempDesc.GetLength(0)!=table.Data.GetLength(0)) return true;
            table.Length=used;
            for(int column=0;column<columns;column++)
            {table.Data[used,column]="";table.TempBmp[used,column]=0;table.TempDesc[used,column]="";}
            return false;
        }
    }
}
