"""Check the original combat timer's terminal frames and retained-art replacement."""

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = r"""
using System;
using System.Collections;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.Serialization;
using HarmonyLib;
using WindowsApplication1;
class BattleAnimationTest {
    static Type ui, patch;
    static BindingFlags Flags = BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic;
    static object Call(Type type,string name,params object[] args) {return type.GetMethod(name,Flags).Invoke(null,args);}
    static void Set(object obj,string name,object value) {
        for(Type t=obj.GetType();t!=null;t=t.BaseType) {
            var field=t.GetField(name,BindingFlags.Instance|BindingFlags.Public|BindingFlags.NonPublic|BindingFlags.DeclaredOnly);
            if(field!=null){field.SetValue(obj,value);return;}
        }
        throw new Exception("Unknown field "+name);
    }
    static object Get(object obj,string name) {
        for(Type t=obj.GetType();t!=null;t=t.BaseType) {
            var field=t.GetField(name,BindingFlags.Instance|BindingFlags.Public|BindingFlags.NonPublic|BindingFlags.DeclaredOnly);
            if(field!=null)return field.GetValue(obj);
        }
        throw new Exception(name);
    }
    static void Check(bool ok,string message) {if(!ok)throw new Exception(message);}
    static void Fill(Bitmap bitmap,Color color){using(var g=Graphics.FromImage(bitmap))g.Clear(color);}
    static CombatResultWindowClass2 Window(GameClass game,Bitmap clean,Bitmap target,SimpleList list) {
        var window=(CombatResultWindowClass2)FormatterServices.GetUninitializedObject(typeof(CombatResultWindowClass2));
        Set(window,"game",game);Set(window,"bufferBitmap",clean);Set(window,"OwnBitmap",target);Set(window,"animList",list);
        Set(window,"lastAnimTime",DateTime.Now.AddSeconds(-1));Set(window,"lasttime",DateTime.Now);
        return window;
    }
    static SimpleList Effect(int frame) {var list=new SimpleList();list.Add(42,frame,0,0,10,10,2);return list;}
    static int Count(Bitmap target){return ((ICollection)Call(ui,"TextForUnique",target)).Count;}
    [STAThread] static void Main(string[] args) {
        AppDomain.CurrentDomain.AssemblyResolve+=(sender,e)=> {
            var name=new AssemblyName(e.Name).Name;
            if(name=="WindowsApplication1")return Assembly.LoadFrom(args[0]);
            if(name=="Microsoft.VisualBasic")return Assembly.LoadFrom(args[2]);
            if(name=="0Harmony")return Assembly.LoadFrom(args[3]);
            return null;
        };
        Assembly.LoadFrom(args[1]); Run(args);
    }
    [MethodImpl(MethodImplOptions.NoInlining)] static void Run(string[] args) {
        var assembly=Assembly.LoadFrom(args[1]);
        ui=assembly.GetType("Segodot.Bridge.NativeUi");patch=assembly.GetType("Segodot.Bridge.BattleAnimations");
        new Harmony("segodot.tests.battle-animation").CreateClassProcessor(patch).Patch();
        var game=(GameClass)FormatterServices.GetUninitializedObject(typeof(GameClass));
        game.EditObj=(EditClass)FormatterServices.GetUninitializedObject(typeof(EditClass));
        game.TempCombat=(CombatClass)FormatterServices.GetUninitializedObject(typeof(CombatClass));
        game.TempCombat.BattleEnded=1;game.TempCombat.CombatRound=1;game.TempCombat.ICounter=0;
        game.TempCombat.IList=new Individual[1];game.TempCombat.IList[0].IID=42;
        DrawMod.TGame=game;
        ui.GetField("Enabled",Flags).SetValue(null,false);
        using(var clean=new Bitmap(200,200))using(var target=new Bitmap(200,200)) {
            Fill(clean,Color.Blue);Fill(target,Color.Red);
            var hit=Window(game,clean,target,Effect(32));
            var result=hit.handleTimer();
            Check(result.Flag,"Last hit cleanup invalidates the window");
            Check(target.GetPixel(1,1).ToArgb()==Color.Blue.ToArgb(),"Original final-hit branch restores the backdrop");
            Check(((SimpleList)Get(hit,"animList")).Counter==-1,"Original hit entry was removed");
            Fill(target,Color.Red);game.TempCombat.IList[0].IKilled=1;
            var death=Window(game,clean,target,Effect(32));death.handleTimer();
            var deaths=(SimpleList)Get(death,"animList");
            Check(deaths.Counter==0&&deaths.Weight[0]==-1,"Original death sentinel is preserved");
            Check(target.GetPixel(1,1).ToArgb()==Color.Blue.ToArgb(),"Death terminal frame clears the effect");
            Fill(clean,Color.Transparent);Fill(target,Color.Red);game.TempCombat.IList[0].IKilled=0;
            Window(game,clean,target,Effect(32)).handleTimer();
            Check(target.GetPixel(1,1).A==0,"Transparent background pixels also replace the last explosion");
            Check(game.TempCombat.CombatRound==1&&game.TempCombat.BattleEnded==1,"Cleanup does not advance combat");
        }
        ui.GetField("Enabled",Flags).SetValue(null,true);ui.GetField("CaptureAssets",Flags).SetValue(null,true);
        using(var source=new Bitmap(200,200))using(var effect=new Bitmap(32,32))
        using(var clean=new Bitmap(200,200))using(var target=new Bitmap(200,200)) {
            Call(ui,"TrackAsset",source,"/tmp/graphics/base.png");Call(ui,"TrackAsset",effect,"/tmp/graphics/explosion.png");
            var rect=new RectangleF(0,0,200,200);var blast=new RectangleF(10,10,32,32);
            Call(ui,"CopyText",source,clean,rect,rect);Call(ui,"CloneCommands",clean,target,new object[0]);
            var list=Effect(32);var window=Window(game,clean,target,list);
            var stateArgs=new object[]{window,null};Call(patch,"Before",stateArgs);
            for(int i=0;i<300;i++) {
                Call(ui,"CopyText",clean,target,rect,rect);Call(ui,"CopyText",effect,target,new RectangleF(0,0,32,32),blast);
                Check(Count(target)==2,"Animation frames replace old art instead of accumulating");
            }
            Check(Count(clean)==1,"Restores leave the clean source unchanged");
            list.RemoveNr(0);var result=new WindowReturnClass();Call(patch,"After",window,stateArgs[1],result);
            Check(Count(target)==1&&result.Flag,"Native terminal frame restores art and invalidates cached panels");
            var next=Effect(0);Set(window,"animList",next);var args2=new object[]{window,null};Call(patch,"Before",args2);
            Call(ui,"CopyText",effect,target,new RectangleF(0,0,32,32),blast);Set(window,"animList",new SimpleList());
            Call(patch,"After",window,args2[1],new WindowReturnClass());
            Check(Count(target)==2,"A new round is never overwritten with an old backdrop");
        }
        var fuel=assembly.GetType("Segodot.Bridge.MovementFuel");
        var rates=new System.Collections.Generic.List<double>{0.9,0.3};
        var one=(double[])Call(fuel,"Bounds",rates,1);
        Check(Math.Abs(one[0]-1.2)<1e-8&&one[1]==0&&one[2]==2,"Per-SF consumption preserves the random rounding range");
        var ten=(double[])Call(fuel,"Bounds",rates,10);
        Check(ten[0]==12&&ten[1]==12&&ten[2]==12,"Integer boundaries do not acquire binary rounding errors");
        Check(ten[3]==0&&ten[4]==20,"Queued single-hex moves preserve per-step rounding bounds");
        Console.WriteLine("Original battle timer and retained-animation checks: PASS");
    }
}
"""


class BattleAnimationTests(unittest.TestCase):
    def test_original_terminal_frames_and_retained_art(self):
        game = ROOT / ".local/game/ShadowEmpire.exe"
        host = ROOT / "host/bin/Segodot.Host.exe"
        harmony = ROOT / ".local/game/0Harmony.dll"
        candidates = list(
            (Path.home() / ".local/share/Steam/steamapps/common").glob(
                "Proton*/files/share/wine/mono/**/gac/Microsoft.VisualBasic/*/Microsoft.VisualBasic.dll"
            )
        )
        if not all(p.exists() for p in (game, host, harmony)) or not candidates:
            self.skipTest("Requires a built host, staged game and installed VB runtime")
        if not shutil.which("mcs") or not shutil.which("mono"):
            self.skipTest("Requires Mono")
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "BattleAnimationTest.cs"
            source.write_text(SOURCE)
            output = source.with_suffix(".exe")
            build = subprocess.run(
                [
                    "mcs",
                    "-sdk:4.8",
                    "-out:" + str(output),
                    "-r:" + str(game),
                    "-r:" + str(harmony),
                    "-r:System.Drawing",
                    "-r:System.Windows.Forms",
                    str(source),
                ],
                capture_output=True,
                text=True,
            )
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)
            result = subprocess.run(
                [
                    "mono",
                    str(output),
                    str(game),
                    str(host),
                    str(candidates[0]),
                    str(harmony),
                ],
                capture_output=True,
                text=True,
                timeout=60,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("checks: PASS", result.stdout)
            print(result.stdout.strip())
