"""A missing Steam session must not prevent the base game from starting."""

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]

SOURCE = r"""
using System;
namespace WindowsApplication1 {
 public class GameClass {
  public ulong Steam_playerId;
  public int BACKGROUND1MARC2, SE1_REGIMEFRAME2;
  public void AddDLC(int id) { throw new Exception("Unverified DLC ownership"); }
  public bool CheckDLCpresent(int id) { return false; }
 }
 public static class BitmapStore { public static int ReloadFile(int id,string path,bool big) { return id; } }
}
class SteamTest {
 static void Main(string[] args) {
  var game=new WindowsApplication1.GameClass();
  HostSteam.Initialize(game,args[0]);
  if(game.Steam_playerId!=ulong.MaxValue) throw new Exception("Unverified player identity");
  Console.WriteLine("Base game startup: PASS");
 }
}
"""


class HostSteamTests(unittest.TestCase):
    def test_failed_init_continues_without_granting_dlc(self):
        if not all(shutil.which(name) for name in ("cc", "mcs", "mono")):
            self.skipTest("Requires C compiler and Mono")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "SteamTest.cs"
            source.write_text(SOURCE)
            native = root / "steam.c"
            native.write_text("unsigned char SteamAPI_Init(void) { return 0; }\n")
            library = root / "libsteam_test.so"
            subprocess.run(
                ["cc", "-shared", "-fPIC", str(native), "-o", str(library)],
                check=True,
                capture_output=True,
            )
            exe = root / "SteamTest.exe"
            subprocess.run(
                [
                    "mcs",
                    "-out:" + str(exe),
                    str(source),
                    str(ROOT / "host/HostSteam.cs"),
                ],
                check=True,
                capture_output=True,
            )
            for path in (str(library), ""):
                result = subprocess.run(
                    ["mono", str(exe), path], check=True, capture_output=True, text=True
                )
                self.assertIn("Base game startup: PASS", result.stdout)
                self.assertIn("DLC remains disabled", result.stdout)


if __name__ == "__main__":
    unittest.main()
