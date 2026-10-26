"""Compare cached VB searches against original Unicode/culture/exception semantics."""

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
using HarmonyLib;
using Microsoft.VisualBasic;
namespace Segodot.Bridge { internal static class NativeUi {internal static bool Enabled;} }
class NumbersTest {
 static string Outcome(string text,string find,int start,CompareMethod compare,bool enabled) {
  Segodot.Bridge.NativeUi.Enabled=enabled;
  try {return "value:"+Strings.InStr(start,text,find,compare);}
  catch(Exception error) {return "error:"+error.GetType().FullName;}
 }
 static void Main() {
  Segodot.Bridge.NativeTextSearch.Install(new Harmony("segodot.tests.search"));
  var words=new List<string>{null,"","a","A","I","ı","İ","i","é","e\u0301","æ","ae","straße","STRASSE","\u00ad","a\u00adb","a\0b","\ud800","\udc00","[element][type]text[/type]","TROOPTYPE ATT-MOD",new string('a',131073)};
  var random=new Random(731);
  for(int i=0;i<400;i++) {string value="";for(int n=0;n<random.Next(1,40);n++)value+=(char)random.Next(0,400);words.Add(value);}
  int checks=0;
  foreach(string culture in new[]{"en-US","sv-SE","tr-TR","de-DE","ja-JP"}) {
   CultureInfo.CurrentCulture=new CultureInfo(culture);
   foreach(string text in words) foreach(string find in new[]{null,"","a","I","i","ae","\u00ad","\0","[type]"})foreach(int start in new[]{-1,0,1,2,50})foreach(CompareMethod compare in new[]{CompareMethod.Binary,CompareMethod.Text,(CompareMethod)2}) {
    string original=Outcome(text,find,start,compare,false),native=Outcome(text,find,start,compare,true);
    if(original!=native)throw new Exception("Search changed: "+culture+":"+start+":"+compare+":"+original+" -> "+native);checks++;
   }
  }
  // Eviction and replacement with equal but distinct strings must stay exact.
  for(int i=0;i<4000;i++) {string text=new string('a',200)+i+"needle";if(Outcome(text,"needle",1,CompareMethod.Text,false)!=Outcome(new string(text.ToCharArray()),"needle",1,CompareMethod.Text,true))throw new Exception("Eviction changed result");}
  string large=new string('a',256)+"[element]";var clock=Stopwatch.StartNew();long originalSum=0;
  for(int i=0;i<10000;i++) originalSum+=int.Parse(Outcome(large,"[element]",1,CompareMethod.Text,false).Substring(6));
  long before=clock.ElapsedTicks;clock.Restart();long actualSum=0;
  for(int i=0;i<10000;i++) actualSum+=int.Parse(Outcome(large,"[element]",1,CompareMethod.Text,true).Substring(6));
  if(originalSum!=actualSum)throw new Exception("Checksum changed");
  Console.WriteLine("Search differential: PASS ("+checks+" results/exceptions plus eviction); repeated collation speedup "+((double)before/clock.ElapsedTicks).ToString("F2")+"x");
 }
}
"""


class NativeTextSearchTests(unittest.TestCase):
    def test_original_and_cached_searches(self):
        if not shutil.which("mcs") or not shutil.which("mono"):
            self.skipTest("Requires Mono compiler/runtime")
        steam = Path.home() / ".local/share/Steam/steamapps/common"
        candidates = list(
            steam.glob(
                "Proton*/files/share/wine/mono/**/gac/Microsoft.VisualBasic/*/Microsoft.VisualBasic.dll"
            )
        )
        if not candidates:
            self.skipTest("Requires an installed VB runtime")
        harmony = ROOT / "seharmony/0Harmony.dll"
        if not harmony.exists():
            self.skipTest("Requires local Harmony library")
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "NumbersTest.cs"
            output = Path(directory) / "NumbersTest.exe"
            source.write_text(SOURCE)
            subprocess.run(
                [
                    "mcs",
                    "-optimize+",
                    "-out:" + str(output),
                    "-r:" + str(harmony),
                    "-r:/usr/lib/mono/4.8-api/Microsoft.VisualBasic.dll",
                    str(source),
                    str(ROOT / "bridge/NativeTextSearch.cs"),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            env = dict(
                os.environ,
                MONO_PATH=str(harmony.parent) + ":" + str(candidates[0].parent),
            )
            env.pop("SEGODOT_ORIGINAL_SEARCH", None)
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
