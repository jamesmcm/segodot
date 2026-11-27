using System;
using System.IO;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.Serialization;
using System.Windows.Forms;
using HarmonyLib;
using Microsoft.VisualBasic;
using WindowsApplication1;
using Segodot.Bridge;
using System.Collections.Generic;
using OpCodes = System.Reflection.Emit.OpCodes;

// Experimental library-style host for the shipped Shadow Empire assembly. It does not run
// ShadowEmpire.exe as an application, does not create a visible WinForms window, and does not use
// Wine or Proton. It loads the same assembly under Mono, initializes GameClass, and loads a save.
//
// The host executable must live in the game directory because the game resolves assets through
// AppDomain.CurrentDomain.BaseDirectory. tools/build_host.sh copies it there.
internal static class MonoHost
{
    private sealed class Options
    {
        internal string Save;
        internal string VbRuntime;
        internal string SteamApi;
        internal int Width = 1920, Height = 1080;
        internal int HexX = 35, HexY = 39;
        internal bool Serve, SelfTest;
        internal bool Native = true;
    }

    private static Options options;

    [STAThread]
    private static int Main(string[] args)
    {
        options = Parse(args);
        if (!String.IsNullOrEmpty(options.Save)) options.Save = Path.GetFullPath(options.Save);
        string baseDir = AppDomain.CurrentDomain.BaseDirectory;
        if (!File.Exists(Path.Combine(baseDir, "ShadowEmpire.exe")))
        {
            Console.Error.WriteLine("Run segodot-host.exe from the game directory (ShadowEmpire.exe not found in " + baseDir + ").");
            return 2;
        }
        if (!String.IsNullOrEmpty(options.Save) && !File.Exists(options.Save))
        {
            Console.Error.WriteLine("Save file does not exist: " + options.Save);
            return 2;
        }
        if (String.IsNullOrEmpty(options.VbRuntime) || !File.Exists(options.VbRuntime))
        {
            Console.Error.WriteLine("Microsoft.VisualBasic.dll was not found. Pass --vb-runtime <path>.");
            return 2;
        }
        AppDomain.CurrentDomain.AssemblyResolve += ResolveAssembly;
        try { return Run(); }
        catch (Exception error) { Console.Error.WriteLine(error); return 1; }
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    private static int Run()
    {
        if (!GameLoopPatch.CompatibleBuild()) throw new InvalidOperationException("Unsupported game assembly; inspect and update the adapter before running this build.");
        string baseDir = AppDomain.CurrentDomain.BaseDirectory;
        Directory.SetCurrentDirectory(baseDir);
        EnsureFontAliases(baseDir);
        HostFonts.Register(baseDir);
        var harmony = new Harmony("segodot.nonhybrid.host");
        NativeUi.CaptureAssets = options.Native && !options.SelfTest;
        HostPaths.Install(harmony);
        Patch(harmony);
        HostBitmaps.Install(harmony);
        HostTextMetrics.Install(harmony);
        if (options.SelfTest) { HostBitmaps.Verify(); return 0; }

        // GameClass only requires a non-null Form1 for progress messages. An uninitialized form
        // and label avoid constructing a window while still satisfying the original null checks.
        var form = (Form1)FormatterServices.GetUninitializedObject(typeof(Form1));
        var label = (Label)FormatterServices.GetUninitializedObject(typeof(Label));
        typeof(Form1).GetField("_Label1", BindingFlags.Instance | BindingFlags.NonPublic | BindingFlags.Public)?.SetValue(form, label);
        GC.SuppressFinalize(form);
        GC.SuppressFinalize(label);
        label.Text = "segodot host";

        DrawMod.ModFile = "defaultmod.txt";
        var started = DateTime.UtcNow;
        var game = new GameClass(form);
        game.ScreenWidth = game.RealScreenWidth = options.Width;
        game.ScreenHeight = game.RealScreenHeight = options.Height;

        HostSteam.Initialize(game, options.SteamApi);
        NativeUi.Enabled = options.Native && !options.SelfTest;
        // Layout constructors already export temporary portraits/counters. Clear old
        // session artwork before those constructors create references to the new files.
        if (NativeUi.Enabled) NativeUi.CleanCache();
        HostShell.Initialize(game, form);
        if (String.IsNullOrEmpty(options.Save))
        {
            // Form1_Load resets this after loading editobj.txt. A staged preference file
            // may otherwise skip the welcome menu and open an empty scenario setup.
            game.EditObj.ShownWelcome = false;
            form.Screeny = new FirstScreenClass2(ref game, form, true);
        }
        else HostShell.Load(Path.GetFullPath(options.Save));
        double seconds = (DateTime.UtcNow - started).TotalSeconds;

        if (!String.IsNullOrEmpty(options.Save))
        {
        Console.WriteLine("vidcom_groups=" + (game.CustomBitmapObj.seNewGfxVidcomCounter + 1));
        Console.WriteLine("init_seconds=" + seconds.ToString("0.00"));
        Console.WriteLine("loading_result=" + game.EditObj.LoadingResult);
        Console.WriteLine("round=" + game.Data.Round);
        Console.WriteLine("turn=" + game.Data.Turn);
        Console.WriteLine("product=" + game.Data.Product);
        Console.WriteLine("regime=" + game.Data.RegimeObj[game.Data.Turn].Name);
        Console.WriteLine("maps=" + (game.Data.MapCounter + 1));
        Console.WriteLine("regimes=" + (game.Data.RegimeCounter + 1));
        Console.WriteLine("map=" + game.Data.MapObj[0].Name + " " + game.Data.MapObj[0].HexObj.GetLength(0) + "x"
            + game.Data.MapObj[0].HexObj.GetLength(1) + " loop=" + game.Data.MapObj[0].MapLoop);
        Console.WriteLine("own_formations=" + OwnFormations(game));
        PrintHex(game, options.HexX, options.HexY);
        }
        if (options.Serve) HostShell.Serve();
        return 0;
    }

    // Windows is case-insensitive; the game asks for a few capitalized font names that ship
    // lowercase. The staged runtime is a disposable copy, so create the aliases in place.
    private static void EnsureFontAliases(string baseDir)
    {
        string fonts = Path.Combine(baseDir, "fonts");
        if (!Directory.Exists(fonts)) return;
        string[,] aliases = { { "bnt.ttf", "bnt.TTF" }, { "bnto.ttf", "bnto.TTF" }, { "georgia.ttf", "georgia.TTF" } };
        for (int i = 0; i < aliases.GetLength(0); i++)
        {
            string source = Path.Combine(fonts, aliases[i, 0]);
            string target = Path.Combine(fonts, aliases[i, 1]);
            if (File.Exists(source) && !File.Exists(target)) File.Copy(source, target);
        }
    }

    private static void Patch(Harmony harmony)
    {
        // No WinForms message pump in the host; the original calls are progress refreshes only.
        PatchMethod(harmony, typeof(Application), "DoEvents", "NoopPrefix");
        PatchMethod(harmony, typeof(Form1), "SuperImposeMessage", "ProgressPrefix");
        PatchMethod(harmony, typeof(Environment), "GetFolderPath", "FolderPrefix",
            new[] { typeof(Environment.SpecialFolder) });
        PatchMethod(harmony, typeof(HandyFunctionsclass), "SaveSomething", "SavePathPrefix");
        PatchMethod(harmony, typeof(HandyFunctionsclass), "LoadSomething", "LoadPathPrefix");
        foreach (var method in typeof(Interaction).GetMethods(BindingFlags.Public | BindingFlags.Static))
            if (method.Name == "MsgBox")
                harmony.Patch(method, prefix: new HarmonyMethod(typeof(MonoHost).GetMethod("MsgBoxPrefix", BindingFlags.Static | BindingFlags.NonPublic)));
        harmony.Patch(AccessTools.Method(typeof(CustomBitmapClass), "IndexNewGraphicsVidcom"),
            transpiler: new HarmonyMethod(typeof(MonoHost), "VidcomPaths"));
        harmony.Patch(AccessTools.Method(typeof(RegimeClass), "DoTempCounterAnySize"),
            transpiler: new HarmonyMethod(typeof(MonoHost), "CounterBitmap"));
        // libgdiplus treats the raw alpha-0/BGRA bytes written by DrawHex as opaque colour when
        // the temporary hex bitmap is PArgb, producing white wedge seams. Straight ARGB makes
        // the same byte writes composite correctly.
        harmony.Patch(AccessTools.Method(typeof(CustomBitmapClass), "InitializeTextureRelatedStuff"),
            postfix: new HarmonyMethod(typeof(MonoHost).GetMethod("ArgbTempHexes", BindingFlags.Static | BindingFlags.NonPublic)));
        foreach (var method in typeof(Cursors).GetProperties(BindingFlags.Public | BindingFlags.Static))
            if (method.PropertyType == typeof(Cursor)) harmony.Patch(method.GetGetMethod(), prefix: new HarmonyMethod(typeof(MonoHost), "CursorPrefix"));
        harmony.Patch(AccessTools.PropertySetter(typeof(Control), "Cursor"), prefix: new HarmonyMethod(typeof(MonoHost), "NoopPrefix"));
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(Form1)))
            if (method.Name == "PaintScreeny") harmony.Patch(method, prefix: new HarmonyMethod(typeof(MonoHost), "PaintPrefix"));
        AudioFeed.Install(harmony);
        var cursorPosition = AccessTools.PropertyGetter(typeof(Cursor), "Position");
        if (cursorPosition != null)
            harmony.Patch(cursorPosition, prefix: new HarmonyMethod(typeof(MonoHost).GetMethod("CursorPositionPrefix", BindingFlags.Static | BindingFlags.NonPublic)));
        PreferencesTab.Install(harmony);
        BlueprintUi.Install(harmony);
        NativeRendering.Install(harmony);
        NativeProfile.Install(harmony);
        NativeNumbers.Install(harmony);
        NativeScriptLiterals.Install(harmony);
        NativeTextSearch.Install(harmony);
        NativeDocuments.Install(harmony);
        NativeTableLookup.Install(harmony);
        NativeTableRows.Install(harmony);
        DeferredCollections.Install(harmony);
        harmony.CreateClassProcessor(typeof(HistoryReportPatch)).Patch();
        harmony.CreateClassProcessor(typeof(InputBoxPatch)).Patch();
        harmony.CreateClassProcessor(typeof(FileDialogPatch)).Patch();
        harmony.CreateClassProcessor(typeof(FrontendSerializePatch)).Patch();
        harmony.CreateClassProcessor(typeof(FrontendSavePatch)).Patch();
        harmony.CreateClassProcessor(typeof(BattleAnimations)).Patch();
        foreach (var method in typeof(CommonDialog).GetMethods(BindingFlags.Public | BindingFlags.Instance))
            if (method.Name == "ShowDialog") harmony.Patch(method, prefix: new HarmonyMethod(typeof(MonoHost), "FileDialogPrefix"));
        // A windowless Mono host never initializes WinForms. ColorDialog's constructor
        // reaches Control and fails before ShowDialog can be intercepted, so keep an
        // uninitialized shell: only its Color field crosses our patched dialog boundary.
        var colorConstructor = AccessTools.Constructor(typeof(ColorDialog), Type.EmptyTypes);
        if (colorConstructor != null)
            harmony.Patch(colorConstructor, prefix: new HarmonyMethod(typeof(MonoHost), "ColorDialogConstructorPrefix"));
        var colorProperty = AccessTools.Property(typeof(ColorDialog), "Color");
        if (colorProperty != null)
        {
            harmony.Patch(colorProperty.GetGetMethod(), prefix: new HarmonyMethod(typeof(NativeDialogs), "ColorGetPrefix"));
            harmony.Patch(colorProperty.GetSetMethod(), prefix: new HarmonyMethod(typeof(NativeDialogs), "ColorSetPrefix"));
        }
    }

    private static void PatchMethod(Harmony harmony, Type type, string name, string prefix, Type[] arguments = null)
    {
        var method = arguments == null ? AccessTools.Method(type, name) : AccessTools.Method(type, name, arguments);
        if (method == null) throw new MissingMethodException(type.FullName + "." + name);
        harmony.Patch(method, prefix: new HarmonyMethod(typeof(MonoHost).GetMethod(prefix, BindingFlags.Static | BindingFlags.NonPublic)));
    }

    // ---- Harmony shims for Mono/Linux ----

    private static bool NoopPrefix() { return false; }

    // A Windows separator in Replace makes the Unix existence check test the source itself.
    // Every file is excluded, the group counter stays -1, and the final array assignment fails.
    // Normalize only path constants, retaining the original Vidcom parser and layering rules.
    private static IEnumerable<CodeInstruction> VidcomPaths(IEnumerable<CodeInstruction> instructions)
    {
        foreach (var instruction in instructions)
        {
            if (instruction.opcode == OpCodes.Ldstr && instruction.operand is string)
                instruction.operand = ((string)instruction.operand).Replace('\\', '/');
            yield return instruction;
        }
    }

    private static IEnumerable<CodeInstruction> CounterBitmap(IEnumerable<CodeInstruction> instructions)
    {
        var ctor = AccessTools.Constructor(typeof(System.Drawing.Bitmap), new[] { typeof(string) });
        foreach (var instruction in instructions)
        {
            if (instruction.opcode == OpCodes.Newobj && Equals(instruction.operand, ctor))
            {
                instruction.opcode = OpCodes.Call;
                instruction.operand = AccessTools.Method(typeof(MonoHost), "LoadArgb");
            }
            yield return instruction;
        }
    }

    private static System.Drawing.Bitmap LoadArgb(string path)
    {
        using (var source = new System.Drawing.Bitmap(path))
        {
            var bitmap = new System.Drawing.Bitmap(source.Width, source.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            using (var graphics = System.Drawing.Graphics.FromImage(bitmap)) graphics.DrawImageUnscaled(source, 0, 0);
            NativeUi.TrackAsset(bitmap, path);
            return bitmap;
        }
    }

    private static bool SavePathPrefix(string tfilter, string ttitle, string tinitdir, bool withinPath, ref string __result)
    { __result = ChoosePath(tfilter, ttitle, tinitdir, withinPath, true); return false; }
    private static bool LoadPathPrefix(string tfilter, string ttitle, string tinitdir, bool withinPath, ref string __result)
    { __result = ChoosePath(tfilter, ttitle, tinitdir, withinPath, false); return false; }
    private static string ChoosePath(string filter, string title, string directory, bool within, bool save)
    {
        directory = HostPaths.Resolve(directory);
        string result = NativeDialogs.ChoosePath(title, directory, "", filter, save);
        if (String.IsNullOrEmpty(result)) return null;
        result = Path.GetFullPath(HostPaths.Resolve(result));
        if (!save && !File.Exists(result)) throw new BridgeError("invalid_argument", "The chosen file does not exist.");
        if (!save && !within && HostShell.IsSaveFile(result))
        {
            string copyDirectory = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "savedgames", "picked-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(copyDirectory);
            string copy = Path.Combine(copyDirectory, "active.se1"); File.Copy(result, copy);
            FrontendState.PrepareLoad(result);
            result = copy;
        }
        if (within)
        {
            string root = Path.GetFullPath(directory).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            if (!result.StartsWith(root, StringComparison.Ordinal)) throw new BridgeError("invalid_argument", "Choose a file inside " + root);
            result = result.Substring(root.Length);
        }
        return result;
    }

    private static bool ColorDialogConstructorPrefix() { return false; }

    private static bool FileDialogPrefix(CommonDialog __instance, ref DialogResult __result)
    {
        var color = __instance as ColorDialog;
        if (color != null)
        {
            __result = NativeDialogs.ChooseColor(color) ? DialogResult.OK : DialogResult.Cancel;
            return false;
        }
        var file = __instance as FileDialog;
        if (file == null) throw new NotSupportedException("Unported native dialog: " + __instance.GetType().Name);
        __result = NativeDialogs.ChooseFile(file) ? DialogResult.OK : DialogResult.Cancel;
        return false;
    }

    private static bool ProgressPrefix(Form1 __instance, string texty, string texty2)
    {
        // Keep the original generation progress visible while the synchronous dispatcher
        // cannot answer layout requests. UiFeed is served directly by the TCP worker.
        if (NativeUi.Enabled && (__instance.Screeny is RandomScreenClass2 || __instance.Screeny is GameLoopScreenClass2))
            UiFeed.Progress(texty,texty2);
        Console.WriteLine("progress=" + texty + " " + texty2);
        return false;
    }

    private static bool CursorPrefix(ref Cursor __result) { __result = null; return false; }
    private static bool CursorPositionPrefix(ref System.Drawing.Point __result)
    {
        __result = HostShell.Pointer;
        return false;
    }
    private static void ArgbTempHexes(CustomBitmapClass __instance)
    {
        foreach (string name in new[] { "tempHexSmall", "tempHexMed", "tempHexBig" })
        {
            var field = typeof(CustomBitmapClass).GetField(name, BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic);
            if (field == null) continue;
            var old = field.GetValue(__instance) as System.Drawing.Bitmap;
            if (old == null || old.PixelFormat == System.Drawing.Imaging.PixelFormat.Format32bppArgb) continue;
            // Do not call Graphics.Clear here. libgdiplus keeps an empty native image after a
            // clear; later PArgb LockBits writes then update GetPixel/Save but not DrawImage,
            // making every terrain tile draw as transparent. A new bitmap is already zeroed.
            var replacement = new System.Drawing.Bitmap(old.Width, old.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            field.SetValue(__instance, replacement);
            old.Dispose();
        }
    }
    private static bool PaintPrefix(Form1 __instance)
    {
        if (__instance.Screeny == null) return false;
        if (NativeUi.Enabled) { NativeUi.SkippedCompositions++; Workspace.CanvasRevision++; return false; }
        SharedFrames.ComposedBitmap = __instance.Screeny.Paint();
        Workspace.CanvasRevision++;
        SharedFrames.Publish(__instance, true);
        return false;
    }

    private static bool FolderPrefix(Environment.SpecialFolder folder, ref string __result)
    {
        if (folder == Environment.SpecialFolder.MyDocuments)
        {
            __result = Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "..", "documents"));
            Directory.CreateDirectory(__result); return false;
        }
        if (folder == Environment.SpecialFolder.System || folder == Environment.SpecialFolder.Windows)
        {
            string path = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "win", "system32");
            Directory.CreateDirectory(path);
            __result = path;
            return false;
        }
        return true;
    }

    private static bool MsgBoxPrefix(object[] __args, ref MsgBoxResult __result)
    {
        string message = __args.Length > 0 ? Convert.ToString(__args[0]) : "";
        if (!HostShell.Active) throw new InvalidOperationException("Game initialization message: " + message);
        __result = (MsgBoxResult)Int32.Parse(NativeDialogs.Show(message, Convert.ToString(__args[2]), "", (MsgBoxStyle)__args[1], false));
        return false;
    }

    // ---- reporting ----

    private static int OwnFormations(GameClass game)
    {
        int count = 0;
        for (int i = 0; i <= game.Data.UnitCounter && i < game.Data.UnitObj.Length; i++)
        {
            var unit = game.Data.UnitObj[i];
            if (unit != null && unit.Regime == game.Data.Turn && unit.PreDef == -1 && unit.Map == 0
                && unit.X >= 0 && unit.Y >= 0)
                count++;
        }
        return count;
    }

    private static void PrintHex(GameClass game, int x, int y)
    {
        var map = game.Data.MapObj[0];
        if (x < 0 || y < 0 || x >= map.HexObj.GetLength(0) || y >= map.HexObj.GetLength(1)) return;
        var hex = map.HexObj[x, y];
        Console.WriteLine("hex=" + x + "," + y + " name=" + hex.Name + " location=" + hex.Location
            + " terrain=" + hex.LandscapeType + " regime=" + hex.Regime + " see=" + hex.get_SeeNow(game.Data.Turn));
        for (int i = 0; i <= hex.UnitCounter && i < hex.UnitList.Length; i++)
        {
            int index = hex.UnitList[i];
            if (index < 0 || index >= game.Data.UnitObj.Length) continue;
            var unit = game.Data.UnitObj[index];
            if (unit == null) continue;
            Console.WriteLine("hex_unit=" + index + " " + unit.Name + " regime=" + unit.Regime
                + " ap=" + game.HandyFunctionsObj.GetLowestAp(index));
        }
    }

    private static Assembly ResolveAssembly(object sender, ResolveEventArgs args)
    {
        string name = new AssemblyName(args.Name).Name;
        if (name == "WindowsApplication1")
            return Assembly.LoadFrom(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "ShadowEmpire.exe"));
        if (name == "Microsoft.VisualBasic")
            return Assembly.LoadFrom(options.VbRuntime);
        string local = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, name + ".dll");
        return File.Exists(local) ? Assembly.LoadFrom(local) : null;
    }

    private static Options Parse(string[] args)
    {
        var result = new Options();
        for (int i = 0; i < args.Length; i++)
        {
            switch (args[i])
            {
                case "--save": result.Save = args[++i]; break;
                case "--steam-api": result.SteamApi = args[++i]; break;
                case "--vb-runtime": result.VbRuntime = args[++i]; break;
                case "--size":
                    string[] size = args[++i].Split('x'); result.Width = Int32.Parse(size[0]); result.Height = Int32.Parse(size[1]);
                    if (result.Width < 1280 || result.Height < 768 || result.Width > 3840 || result.Height > 2160) throw new ArgumentException("Invalid canvas size.");
                    break;
                case "--hex":
                    string[] parts = args[++i].Split(',');
                    result.HexX = Int32.Parse(parts[0]);
                    result.HexY = Int32.Parse(parts[1]);
                    break;
                case "--compatibility-ui": result.Native = false; break;
                case "--self-test": result.SelfTest = true; break;
                case "--serve": result.Serve = true; break;
                default: throw new ArgumentException("Unknown argument: " + args[i]);
            }
        }
        if (String.IsNullOrEmpty(result.VbRuntime)) result.VbRuntime = FindVbRuntime();
        return result;
    }

    private static string FindVbRuntime()
    {
        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        foreach (string root in new[]
        {
            Path.Combine(home, ".local/share/Steam/steamapps/common"),
            Path.Combine(home, ".steam/steam/steamapps/common"),
            Path.Combine(home, ".var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common"),
            Path.Combine(home, ".var/app/com.valvesoftware.Steam/.steam/steam/steamapps/common")
        })
        {
            if (!Directory.Exists(root)) continue;
            foreach (string proton in Directory.EnumerateDirectories(root, "Proton*"))
            {
                string mono = Path.Combine(proton, "files/share/wine/mono");
                if (!Directory.Exists(mono)) continue;
                foreach (string vb in Directory.EnumerateFiles(mono, "Microsoft.VisualBasic.dll", SearchOption.AllDirectories))
                    if (vb.Contains("/gac/")) return vb;
            }
        }
        return "";
    }
}
