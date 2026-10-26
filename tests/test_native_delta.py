"""Offline checks for compact map updates and full-snapshot fallback."""

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = r"""
using System;
using System.Collections;
using System.Collections.Generic;
using Segodot.Bridge;
namespace Segodot.Bridge {
    internal static class NativeUi {internal static bool Enabled=true;}
    internal static class GameAdapter {
        internal static Dictionary<string,object> Obj(params object[] values) {
            var result=new Dictionary<string,object>();for(int i=0;i<values.Length;i+=2)result[(string)values[i]]=values[i+1];return result;
        }
    }
}
class DeltaTest {
    static Dictionary<string,object> O(params object[] values) {return GameAdapter.Obj(values);}
    static Dictionary<string,object> Snapshot(int id,object[] hexes,string context="world:1:0") {
        return O("snapshot_id",id,"type","snapshot","context",context,"map",O("width",1,"height",hexes.Length),"hexes",hexes,"units",new object[0]);
    }
    static void Check(bool value,string message) {if(!value)throw new Exception(message);}
    static void Main() {
        var a=Snapshot(1,new object[]{O("x",0,"y",0,"terrain",1,"visibility","visible","location","Town","roads",new[]{1,0,0,0,0,0})});
        var b=Snapshot(2,new object[]{O("x",0,"y",0,"terrain",1,"visibility","remembered","roads",new[]{1,0,0,0,0,0})});
        NativeWorldDelta.Remember(a);NativeWorldDelta.Remember(b);
        var delta=(Dictionary<string,object>)NativeWorldDelta.Describe(O("known_snapshot_id",1.0),b);
        Check((string)delta["type"]=="world_delta","Godot numeric snapshot ID must match");
        Check(!delta.ContainsKey("hexes"),"Compact response must not repeat the complete map");
        var changes=(IList)delta["hex_changes"];Check(changes.Count==1,"Changed hex must be present");
        var change=(Dictionary<string,object>)changes[0];var fields=(Dictionary<string,object>)change["set"];
        Check(fields.Count==1 && (string)fields["visibility"]=="remembered","Unchanged arrays must be omitted");
        Check(((IList)change["remove"]).Count==1,"Removed fields must be explicit");
        Check(ReferenceEquals(delta["units"],b["units"]),"Authoritative unit membership is complete");
        var unchanged=(Dictionary<string,object>)NativeWorldDelta.Describe(O("known_snapshot_id",2),b);
        Check(((IList)unchanged["hex_changes"]).Count==0,"Unchanged map must have no tile payload");
        Check(ReferenceEquals(NativeWorldDelta.Describe(O(),b),b),"Older clients receive a full snapshot");
        Check(ReferenceEquals(NativeWorldDelta.Describe(O("known_snapshot_id",-1),b),b),"Unknown base falls back to full snapshot");
        var other=Snapshot(3,(object[])b["hexes"],"another:1:0");
        Check(ReferenceEquals(NativeWorldDelta.Describe(O("known_snapshot_id",1),other),other),"Contexts cannot share map deltas");
        NativeWorldDelta.Remember(other);NativeWorldDelta.Remember(Snapshot(4,(object[])b["hexes"]));
        Check(ReferenceEquals(NativeWorldDelta.Describe(O("known_snapshot_id",1),b),b),"Evicted bases fall back to full snapshot");
        var huge=Snapshot(5,new object[65537]);NativeWorldDelta.Remember(huge);
        Check(ReferenceEquals(NativeWorldDelta.Describe(O("known_snapshot_id",5),huge),huge),"Large maps cannot exceed the cache budget");
        Console.WriteLine("Compact world delta checks: PASS");
    }
}
"""


class NativeDeltaTests(unittest.TestCase):
    def test_compact_changes_and_fallbacks(self):
        if not shutil.which("mcs") or not shutil.which("mono"):
            self.skipTest("Requires Mono compiler/runtime")
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "DeltaTest.cs"
            source.write_text(SOURCE)
            output = Path(directory) / "DeltaTest.exe"
            subprocess.run(
                [
                    "mcs",
                    "-optimize+",
                    "-out:" + str(output),
                    str(source),
                    str(ROOT / "bridge/NativeWorldDelta.cs"),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            result = subprocess.run(
                ["mono", str(output)], check=True, capture_output=True, text=True
            )
            self.assertIn("checks: PASS", result.stdout)
            print(result.stdout.strip())


if __name__ == "__main__":
    unittest.main()
