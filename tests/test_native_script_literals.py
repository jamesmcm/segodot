"""Compare integer literal results, exceptions and RNG state with the original script methods."""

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
using System.Runtime.Serialization;
using HarmonyLib;
using WindowsApplication1;
using Segodot.Bridge;
namespace Segodot.Bridge { internal static class NativeUi {internal static bool Enabled;} }
class TableTest {
 static string Outcome(EventRelatedClass events,string value,bool start,bool enabled) {
  NativeUi.Enabled=enabled;var random=new Random(721);string result;
  try {result="value:"+(start?events.CheckLogicStringStart(0,0,value,0,ref random):events.CheckLogicString2(0,0,value,0,ref random));}
  catch(Exception error) {result="error:"+error.GetType().FullName;}
  return result+":"+random.Next();
 }
 static void Main() {
  var events=(EventRelatedClass)FormatterServices.GetUninitializedObject(typeof(EventRelatedClass));
  NativeScriptLiterals.Install(new Harmony("segodot.tests.literals"));
  var values=new List<string>{null,"","-","0","-0","00","01","+1"," 1","1 ","--1","0-1","1.5","1e3","&Hff","١٢","2147483647","-2147483648","2147483648","99999999999","1+1","rnd(6)","dth(1,6)<3"};
  var random=new Random(173);
  for(int i=0;i<30000;i++)values.Add(random.Next(-999999999,999999999).ToString(CultureInfo.InvariantCulture));
  int checks=0;
  foreach(string culture in new[]{"en-US","sv-SE","ar-SA"}) {
   CultureInfo.CurrentCulture=new CultureInfo(culture);
   foreach(string value in values) foreach(bool start in new[]{false,true}) {
    string original=Outcome(events,value,start,false),native=Outcome(events,value,start,true);
    if(original!=native)throw new Exception("Different script result: "+value+": "+original+" -> "+native);checks++;
   }
  }
  var custom=(CultureInfo)CultureInfo.InvariantCulture.Clone();custom.NumberFormat.NegativeSign="~";CultureInfo.CurrentCulture=custom;
  foreach(string value in new[]{"-1","-0","0","12"})foreach(bool start in new[]{false,true})
   if(Outcome(events,value,start,false)!=Outcome(events,value,start,true))throw new Exception("Custom negative sign changed");
  CultureInfo.CurrentCulture=CultureInfo.InvariantCulture;
  var clock=Stopwatch.StartNew();long checksum=0;NativeUi.Enabled=false;Random rng=null;
  for(int i=0;i<300000;i++)checksum+=events.CheckLogicStringStart(0,0,"123456",0,ref rng);
  long before=clock.ElapsedTicks;clock.Restart();long actual=0;NativeUi.Enabled=true;
  for(int i=0;i<300000;i++)actual+=events.CheckLogicStringStart(0,0,"123456",0,ref rng);
  if(actual!=checksum)throw new Exception("Checksum changed");
  Console.WriteLine("Script literal differential: PASS ("+checks+" results/exceptions and RNG states); literal speedup "+((double)before/clock.ElapsedTicks).ToString("F2")+"x");
 }
}
"""


class NativeScriptLiteralTests(unittest.TestCase):
    def test_original_script_literals(self):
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
                    str(ROOT / "bridge/NativeScriptLiterals.cs"),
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
            env.pop("SEGODOT_ORIGINAL_LITERALS", None)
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
