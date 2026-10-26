"""Compare cached parser templates and mutable control isolation with original UDS documents."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = r"""
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Reflection;
using System.Runtime.Serialization;
using System.Drawing;
using System.Text;
using HarmonyLib;
using WindowsApplication1;
using Segodot.Bridge;
namespace Segodot.Bridge { internal static class NativeUi {internal static bool Enabled;} }
class TableTest {
 static string Describe(UDSData doc) {
  var result=new StringBuilder(doc.elementCounter+":"+doc.element.Length);
  foreach(var e in doc.element) {
   if(e==null){result.Append("|null");continue;}
   foreach(var f in typeof(UDSElement).GetFields()) {
    object v=f.GetValue(e);var array=v as Array;result.Append('|').Append(f.Name).Append('=');
    if(array!=null)foreach(object x in array)result.Append(x).Append(',');else result.Append(v==null?"<null>":v.ToString());
   }
  }
  return result.ToString();
 }
 static string Outcome(string text,bool gray,bool enabled) {
  NativeUi.Enabled=enabled;try{return Describe(new UDSData(text,gray));}catch(Exception e){return "error:"+e.GetType().FullName;}
 }
 static void Main() {
  CultureInfo.CurrentCulture=CultureInfo.ReadOnly(new CultureInfo("en-US"));
  NativeDocuments.Install(new Harmony("segodot.tests.documents"));
  var cases=new List<string>{null,"","junk","[element][type]text[/type][text]Hello ä 世界[/text][/element]"};
  var random=new Random(35);
  string[] types={"text","button","slider","flag","line","layout","hidden","picture"};
  for(int i=0;i<180;i++) {
   string text="";
   for(int k=0;k<12;k++)text+="[element][type]"+types[random.Next(types.Length)]+"[/type][text]item"+random.Next(20)+"[/text][x]"+random.Next(100)+"[/x][y]"+random.Next(100)+"[/y][w]80[/w][h]30[/h][z]"+random.Next(4)+"[/z][value]5[/value][minvalue]0[/minvalue][maxvalue]100[/maxvalue][key]worker[/key][/element]";
   cases.Add(text);
  }
  int checks=0;
  foreach(string culture in new[]{"en-US","sv-SE","tr-TR"}) {
   CultureInfo.CurrentCulture=CultureInfo.ReadOnly(new CultureInfo(culture));
   foreach(string text in cases)foreach(bool gray in new[]{false,true}) {
    string original=Outcome(text,gray,false);
    for(int pass=0;pass<3;pass++) {
     string actual=Outcome(text,gray,true);if(actual!=original)throw new Exception("Document changed: "+culture+":"+gray);checks++;
    }
   }
  }
  string docText="[element][type]slider[/type][text]Salary[/text][value]8[/value][w]100[/w][/element]";
  NativeUi.Enabled=true;var a=new UDSData(docText,false);string expected=Describe(a);
  a.element[0].value="999";a.element[0].x=123;a.element[0].optiontempvar[1]=77;a.element[0].optiontempvarOn[2]=true;
  var b=new UDSData(new string(docText.ToCharArray()),false);
  if(Describe(b)!=expected || ReferenceEquals(a.element,b.element) || ReferenceEquals(a.element[0],b.element[0]) || ReferenceEquals(a.element[0].optiontempvar,b.element[0].optiontempvar))throw new Exception("Mutable document/array leaked into template");
  CultureInfo.CurrentCulture=new CultureInfo("en-US");
  if(Outcome(docText,false,false)!=Outcome(docText,false,true))throw new Exception("Mutable culture fallback changed");
  CultureInfo.CurrentCulture=CultureInfo.ReadOnly(new CultureInfo("en-US"));
  if(NativeDocuments.Hits<100)throw new Exception("Cache was not exercised");
  var game=(GameClass)FormatterServices.GetUninitializedObject(typeof(GameClass));
  game.Data=(DataClass)FormatterServices.GetUninitializedObject(typeof(DataClass));game.Data.EventPicNr=new[]{0};DrawMod.TGame=game;
  var widths=new[]{11,13};var bitmaps=new[]{new Bitmap(11,21),new Bitmap(13,19)};
  typeof(BitmapStore).GetField("tmpWidth",BindingFlags.NonPublic|BindingFlags.Static).SetValue(null,widths);
  typeof(BitmapStore).GetField("tmpBitmap",BindingFlags.NonPublic|BindingFlags.Static).SetValue(null,bitmaps);
  foreach(int picture in new[]{0,10001,30001}) {
   string text="[element][type]picture[/type][eventpic]"+picture+"[/eventpic][w]0[/w][h]0[/h][/element]";
   for(int step=0;step<4;step++) {
    string original=Outcome(text,false,false),actual=Outcome(text,false,true);
    if(original!=actual || Outcome(text,false,true)!=original)throw new Exception("Picture dimensions or event mapping stale");
    int slot=step%2;widths[slot]+=7;bitmaps[slot].Dispose();bitmaps[slot]=new Bitmap(widths[slot],19+step*5);game.Data.EventPicNr[0]=slot;
   }
  }
  foreach(var bitmap in bitmaps)bitmap.Dispose();
  var clock=Stopwatch.StartNew();NativeUi.Enabled=false;for(int i=0;i<200;i++)new UDSData(cases[4],false);long before=clock.ElapsedTicks;
  NativeUi.Enabled=true;new UDSData(cases[4],false);clock.Restart();for(int i=0;i<200;i++)new UDSData(cases[4],false);
  Console.WriteLine("Document differential: PASS ("+checks+" complete element states, independent mutable controls/arrays); repeated parser speedup "+((double)before/clock.ElapsedTicks).ToString("F2")+"x");
 }
}
"""


class NativeDocumentTests(unittest.TestCase):
    def test_original_document_templates(self):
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
                    str(ROOT / "bridge/NativeDocuments.cs"),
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
            env.pop("SEGODOT_ORIGINAL_DOCUMENTS", None)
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
