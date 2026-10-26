"""Differential check against the installed VB runtime, including Harmony dispatch."""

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
using HarmonyLib;
using Microsoft.VisualBasic;
namespace Segodot.Bridge { internal static class NativeUi { internal static bool Enabled=true; } }
class NumbersTest {
    static string Outcome(string text) {
        try { return BitConverter.DoubleToInt64Bits(Conversion.Val(text)).ToString(); }
        catch(Exception error) { return error.GetType().FullName; }
    }
    static void Main() {
        var cases=new List<string>{null,"","-0","0000","-0000","+1"," 12","12 ","1\t2","1\n2","1.5","-0.1","1e3","1D3","1%","1&","1!","1#","&Hff","&O17","12junk","1,234","999999999","-999999999","2147483648","99999999999999999999","NaN","Infinity","١٢","--1","0-1"};
        var random=new Random(7341);
        for(int i=0;i<30000;i++) {
            string value=random.Next(-999999999,999999999).ToString(System.Globalization.CultureInfo.InvariantCulture);
            cases.Add(value);cases.Add(value.StartsWith("-")?"-00"+value.Substring(1):"00"+value);
        }
        var original=new List<string>();
        foreach(var text in cases) original.Add(Outcome(text));
        var clock=Stopwatch.StartNew();double checksum=0;
        for(int i=0;i<200000;i++) checksum+=Conversion.Val("123456");
        long before=clock.ElapsedTicks;
        Segodot.Bridge.NativeNumbers.Install(new Harmony("segodot.tests.numbers"));
        for(int i=0;i<cases.Count;i++) if(Outcome(cases[i])!=original[i]) throw new Exception("Different VB result: "+cases[i]);
        clock.Restart();double patched=0;
        for(int i=0;i<200000;i++) patched+=Conversion.Val("123456");
        if(patched!=checksum) throw new Exception("Different checksum");
        Console.WriteLine("VB parsing differential: PASS ("+cases.Count+" cases); short integer speedup "+((double)before/clock.ElapsedTicks).ToString("F2")+"x");
    }
}
"""


class NativeNumbersTests(unittest.TestCase):
    def test_original_and_patched_vb_results(self):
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
                    str(ROOT / "bridge/NativeNumbers.cs"),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            env = dict(
                os.environ,
                MONO_PATH=str(harmony.parent) + ":" + str(candidates[0].parent),
            )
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
