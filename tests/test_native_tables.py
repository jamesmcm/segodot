"""Compare accelerated table lookups with the installed game's original methods."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = r"""
using System;
using System.Diagnostics;
using System.Runtime.Serialization;
using HarmonyLib;
using WindowsApplication1;
using Segodot.Bridge;
namespace Segodot.Bridge { internal static class NativeUi {internal static bool Enabled;} }
class TableTest {
    static int checks;
    static string Outcome(Func<string> query,bool enabled) {
        NativeUi.Enabled=enabled;
        try {string result=query();return result==null?"null":"value:"+result;}
        catch(Exception error) {return "error:"+error.GetType().FullName;}
    }
    static void Compare(Func<string> query) {
        string expected=Outcome(query,false),actual=Outcome(query,true);
        if(expected!=actual) throw new Exception("Lookup changed: "+expected+" -> "+actual);
        checks++;
    }
    static StringListClass NewTable(int rows) {
        var table=(StringListClass)FormatterServices.GetUninitializedObject(typeof(StringListClass));
        table.Data=new string[rows,4];table.TempBmp=new int[rows,4];table.TempDesc=new string[rows,4];table.Length=rows-1;table.Width=3;return table;
    }
    static void Check(StringListClass table) {
        foreach(int id in new[]{-2,-1,0,1,2,4,97,Int32.MinValue,Int32.MaxValue}) {
            foreach(int column in new[]{-1,0,1,4}) {
                int key=id,col=column;
                Compare(()=>table.GetData(col,key,3));
                Compare(()=>table.GetData(col,key,99));
                Compare(()=>table.GetData2(col,key,1,0,3));
                Compare(()=>table.GetData2(col,key,2,"sEcOnD",3));
                Compare(()=>table.GetData2(col,key,99,0,3));
            }
        }
    }
    static string State(StringListClass table) {
        var text=new System.Text.StringBuilder(table.Length+":"+table.Width);
        foreach(Array array in new Array[]{table.Data,table.TempBmp,table.TempDesc}) {
            text.Append("|").Append(array.GetLength(0)).Append(",").Append(array.GetLength(1));
            foreach(object cell in array)text.Append(";").Append(cell==null?"<null>":cell.ToString());
        }
        return text.ToString();
    }
    static StringListClass Copy(StringListClass source) {
        var result=NewTable(0);result.Data=(string[,])source.Data.Clone();result.TempBmp=(int[,])source.TempBmp.Clone();result.TempDesc=(string[,])source.TempDesc.Clone();result.Length=source.Length;result.Width=source.Width;return result;
    }
    static void Rows() {
        var random=new Random(921);
        foreach(int length in new[]{0,1,9,99,999,1000,9999,10000,29999,30000,99999,100000}) {
            var source=NewTable(length);
            for(int row=0;row<length;row++)for(int col=0;col<4;col++){source.Data[row,col]=(row+col)%3==0?null:(row+col).ToString();source.TempBmp[row,col]=row-col;source.TempDesc[row,col]=(row+col)%5==0?null:"desc"+row;}
            var a=Copy(source);var b=Copy(source);
            NativeUi.Enabled=false;a.AddRowFast(a.Length);NativeUi.Enabled=true;b.AddRowFast(b.Length);
            if(State(a)!=State(b))throw new Exception("AddRowFast differs at capacity "+length);checks++;
            int remove=length==0?0:random.Next(length);
            NativeUi.Enabled=false;a.RemoveRow(remove);NativeUi.Enabled=true;b.RemoveRow(remove);
            if(State(a)!=State(b))throw new Exception("RemoveRow differs at capacity "+length);checks++;
            NativeUi.Enabled=false;a.AddRowFast(a.Length);NativeUi.Enabled=true;b.AddRowFast(b.Length);
            if(State(a)!=State(b))throw new Exception("Add after Remove differs at capacity "+length);checks++;
        }
    }
    static void Main() {
        NativeTableLookup.Install(new Harmony("segodot.tests.tables"));
        NativeTableRows.Install(new Harmony("segodot.tests.table-rows"));
        Rows();
        var table=NewTable(7);
        string[] values={"-1","2","2","text","4",null,"0"};
        for(int i=0;i<7;i++) {table.Data[i,0]=values[i];table.Data[i,1]=(i%2).ToString();table.Data[i,2]=i%2==0?"SECOND":null;table.Data[i,3]="row"+i;}
        Check(table);
        var random=new Random(423);
        string[] keys={null,"","--2","-002","000","+2"," 2","2junk","1.5","2147483647","2147483648","-2147483648","9999999999999999999","١٢","97","-1","0","2"};
        for(int round=0;round<500;round++) {
            int row=random.Next(7),column=random.Next(4);
            table.Data[row,column]=keys[random.Next(keys.Length)];
            table.Length=random.Next(-1,7);
            if(round%17==0)table.Data=(string[,])table.Data.Clone();
            Check(table);
        }
        table.Length=9;Check(table);table.Length=-1;Check(table);
        table.Data=new string[50,4];table.Length=49;Check(table);
        table.Data=new string[2,4];table.Length=1;Check(table);
        table.Data=null;Check(table);table.Length=2;Check(table);
        var bench=NewTable(4000);
        for(int i=0;i<4000;i++){bench.Data[i,0]=(10000+i).ToString();bench.Data[i,1]="0";bench.Data[i,2]="key";bench.Data[i,3]="result"+i;}
        NativeUi.Enabled=false;var clock=Stopwatch.StartNew();string result="";
        for(int i=0;i<3000;i++)result=bench.GetData(0,13999,3);
        long before=clock.ElapsedTicks;NativeUi.Enabled=true;
        bench.GetData(0,13999,3);clock.Restart();
        for(int i=0;i<3000;i++)result=bench.GetData(0,13999,3);
        if(result!="result3999")throw new Exception("Wrong benchmark result");
        if(NativeTableLookup.Queries<1000 || NativeTableLookup.ParsedCells<1000)throw new Exception("Cached path was not exercised");
        Console.WriteLine("Table differential: PASS ("+checks+" queries with direct cell writes, duplicates, array replacement, length changes, nulls and overflow); scan speedup "+((double)before/clock.ElapsedTicks).ToString("F2")+"x");
    }
}
"""


class NativeTableTests(unittest.TestCase):
    def test_original_and_cached_lookups(self):
        if not shutil.which("mcs") or not shutil.which("mono"):
            self.skipTest("Requires Mono compiler/runtime")
        steam = Path.home() / ".local/share/Steam/steamapps/common"
        game = steam / "Shadow Empire/ShadowEmpire.exe"
        candidates = list(
            steam.glob(
                "Proton*/files/share/wine/mono/**/gac/Microsoft.VisualBasic/*/Microsoft.VisualBasic.dll"
            )
        )
        harmony = ROOT / "seharmony/0Harmony.dll"
        if not candidates or not game.exists() or not harmony.exists():
            self.skipTest("Requires installed game, VB runtime and local Harmony")
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "TableTest.cs"
            source.write_text(SOURCE)
            output = Path(directory) / "TableTest.exe"
            # The executable's assembly name is WindowsApplication1.
            shutil.copyfile(game, Path(directory) / "WindowsApplication1.dll")
            subprocess.run(
                [
                    "mcs",
                    "-optimize+",
                    "-out:" + str(output),
                    "-r:" + str(harmony),
                    "-r:" + str(game),
                    "-r:System.Drawing",
                    "-r:/usr/lib/mono/4.8-api/Microsoft.VisualBasic.dll",
                    str(source),
                    str(ROOT / "bridge/NativeTableLookup.cs"),
                    str(ROOT / "bridge/NativeTableRows.cs"),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            env = dict(
                os.environ,
                MONO_PATH=":".join(
                    map(str, [harmony.parent, game.parent, candidates[0].parent])
                ),
            )
            env.pop("SEGODOT_ORIGINAL_TABLES", None)
            result = subprocess.run(
                ["mono", str(output)],
                env=env,
                check=True,
                capture_output=True,
                text=True,
            )
            self.assertIn("differential: PASS", result.stdout)
            print(result.stdout.strip())


if __name__ == "__main__":
    unittest.main()
