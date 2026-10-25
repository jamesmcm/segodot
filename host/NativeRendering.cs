using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Reflection;
using HarmonyLib;
using Segodot.Bridge;
using WindowsApplication1;

internal static class NativeRendering
{
    private static readonly Bitmap emptyHex = new Bitmap(128, 96);
    private static readonly bool originalBlits = Environment.GetEnvironmentVariable("SEGODOT_ORIGINAL_BLITS") == "1";
    internal static void Install(Harmony harmony)
    {
        NativeUi.IgnoreArtwork(emptyHex);
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(ImageAttributes)))
            if (method.Name == "SetColorMatrix") harmony.Patch(method, postfix: new HarmonyMethod(typeof(NativeRendering), "ColorTransform"));
        harmony.Patch(AccessTools.Method(typeof(CustomBitmapClass), "MakeMiniMap"),
            prefix: new HarmonyMethod(typeof(NativeRendering), "Overview"),
            postfix: new HarmonyMethod(typeof(NativeRendering), "OverviewDone"));
        harmony.Patch(AccessTools.Method(typeof(BitmapStore), "LoadBitmap"), postfix: new HarmonyMethod(typeof(NativeRendering), "AssetLoaded"));
        // AddFile/LoadBitmap build zoomed sprite variants, including late-loaded art.
        // Suppressing their DrawImage calls poisons the cache with transparent sprites.
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(BitmapStore)))
            if (method.Name == "AddFile" || method.Name == "LoadBitmap" || method.Name == "ReloadFile") harmony.Patch(method,
                prefix: new HarmonyMethod(typeof(NativeRendering), "ComposePrefix"),
                finalizer: new HarmonyMethod(typeof(NativeRendering), "ComposePostfix"));
        harmony.Patch(AccessTools.Constructor(typeof(Bitmap), new[] { typeof(string) }), postfix: new HarmonyMethod(typeof(NativeRendering), "AssetCreated"));
        foreach (var method in typeof(Image).GetMethods(BindingFlags.Public | BindingFlags.Static))
            if (method.Name == "FromStream") harmony.Patch(method, postfix: new HarmonyMethod(typeof(NativeRendering), "StreamImageLoaded"));
        harmony.Patch(AccessTools.Method(typeof(DrawMod), "DrawTrapezoid"), prefix: new HarmonyMethod(typeof(NativeRendering), "Trapezoid"));
        // Tab controllers retain their initial menus in cloned background bitmaps.
        // Preserve semantic drawing commands when those backgrounds are restored.
        harmony.Patch(AccessTools.Method(typeof(Image), "Clone", Type.EmptyTypes),
            postfix: new HarmonyMethod(typeof(NativeRendering), "ImageCloned"));
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(Bitmap)))
            if (method.Name == "Clone" && (method.ReturnType == typeof(Bitmap) || method.ReturnType == typeof(object)))
                harmony.Patch(method, postfix: new HarmonyMethod(typeof(NativeRendering), "BitmapCloned"));
        harmony.Patch(AccessTools.Method(typeof(Graphics), "FromImage", new[] { typeof(Image) }),
            postfix: new HarmonyMethod(typeof(NativeRendering), "GraphicsCreated"));
        harmony.Patch(AccessTools.Method(typeof(LoadWindow), "View"), prefix: new HarmonyMethod(typeof(NativeRendering), "Refresh"));
        harmony.Patch(AccessTools.Method(typeof(UDSPartClass), "MakeBitmap"), prefix: new HarmonyMethod(typeof(NativeRendering), "DocumentRebuilt"));
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(DrawMod)))
        {
            if (method.ReturnType == typeof(void) && method.Name.IndexOf("DrawText", StringComparison.OrdinalIgnoreCase) >= 0)
                harmony.Patch(method, prefix: new HarmonyMethod(typeof(NativeRendering), "Text"));
            if (method.Name.StartsWith("CopyPerLine"))
                harmony.Patch(method, prefix: new HarmonyMethod(typeof(NativeRendering), "Copy"));
        }
        foreach (var type in typeof(WindowClass).Assembly.GetTypes())
            if (typeof(WindowClass).IsAssignableFrom(type) || typeof(ScreenClass).IsAssignableFrom(type))
                foreach (var method in AccessTools.GetDeclaredMethods(type))
                    if (!method.IsStatic && (method.Name.Equals("DoStuff", StringComparison.OrdinalIgnoreCase) || method.Name == "DoRefresh"))
                        harmony.Patch(method, prefix: new HarmonyMethod(typeof(NativeRendering), "Refresh"));
        foreach (var method in typeof(Graphics).GetMethods(BindingFlags.Public | BindingFlags.Instance))
            if (method.ReturnType == typeof(void) && method.GetMethodBody() != null
                && (method.Name.StartsWith("Draw") || method.Name.StartsWith("Fill") || method.Name == "Clear"))
                harmony.Patch(method, prefix: new HarmonyMethod(typeof(NativeRendering), "Draw"));
        harmony.Patch(AccessTools.Method(typeof(MapPartClass), "ClickMap"), prefix: new HarmonyMethod(typeof(NativeRendering), "Pick"));
        harmony.Patch(AccessTools.Method(typeof(MapPartClass), "Paint"), prefix: new HarmonyMethod(typeof(NativeRendering), "Map"));
        harmony.Patch(AccessTools.Method(typeof(CustomBitmapClass), "DrawHex"), prefix: new HarmonyMethod(typeof(NativeRendering), "Hex"));
        // Portraits/flags are composed from dozens of layered bitmaps with GDI. Suppressing
        // those draws would produce a blank temporary before it can be exported. Let only the
        // portrait composer rasterize; the ordinary UI/map Graphics calls stay suppressed.
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(CustomBitmapClass)))
            if (method.Name == "DrawLeaderPortrait" || method.Name == "DrawLeaderPortrait_NewGfx" || method.Name == "DrawUnitBig" || method.Name == "DrawUnit" || method.Name == "DrawSFTypeGraphic"
                || method.Name.IndexOf("DrawFlag", StringComparison.Ordinal) == 0)
                harmony.Patch(method,
                    prefix: new HarmonyMethod(typeof(NativeRendering), "ComposePrefix"),
                    finalizer: new HarmonyMethod(typeof(NativeRendering), "ComposePostfix"));
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(CustomBitmapClass)))
            if (method.Name == "DrawUnitBig" || method.Name == "DrawUnit")
                harmony.Patch(method, postfix: new HarmonyMethod(typeof(NativeRendering), "CounterComposed"));
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(CustomBitmapClass)))
            if (method.Name == "DrawLeaderPortrait" || method.Name == "DrawLeaderPortrait_NewGfx")
                harmony.Patch(method, postfix: new HarmonyMethod(typeof(NativeRendering), "PortraitComposed"));
        // Loading a save rebuilds bitmap caches (terrain, flags, regime counters, sprites). Those
        // are asset construction, not screen presentation; let them compose normally.
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(DataClass)))
            if (method.Name == "LoadGraphics")
                harmony.Patch(method,
                    prefix: new HarmonyMethod(typeof(NativeRendering), "ComposePrefix"),
                    finalizer: new HarmonyMethod(typeof(NativeRendering), "ComposePostfix"));
        foreach (var method in AccessTools.GetDeclaredMethods(typeof(RegimeClass)))
            if (method.Name == "LoadSprites" || method.Name.StartsWith("DoTempCounter", StringComparison.Ordinal))
                harmony.Patch(method,
                    prefix: new HarmonyMethod(typeof(NativeRendering), "ComposePrefix"),
                    finalizer: new HarmonyMethod(typeof(NativeRendering), "ComposePostfix"));
        // Vidcom builds its full background/character bitmap when a page loads, before
        // Paint is called. Those cached assets must be real pixels for the fallback.
        foreach (var type in new[] { typeof(DynamicCinematicsScreenClass), typeof(CinematicsScreenClass) })
            foreach (var method in AccessTools.GetDeclaredMethods(type))
                if (method.Name == "loadPageStuff" || method.Name.StartsWith("loadSpecific", StringComparison.Ordinal))
                    harmony.Patch(method,
                        prefix: new HarmonyMethod(typeof(NativeRendering), "ScenePrefix"),
                        finalizer: new HarmonyMethod(typeof(NativeRendering), "ScenePostfix"));
    }
    private static void ScenePrefix(ref bool[] __state)
    { __state = new[] { NativeUi.ComposeArt, NativeUi.CaptureScene }; NativeUi.ComposeArt = true; NativeUi.CaptureScene = true; }
    private static void ScenePostfix(bool[] __state)
    { NativeUi.ComposeArt = __state[0]; NativeUi.CaptureScene = __state[1]; }
    private static void Trapezoid(Graphics objGraphics) { NativeUi.UnsupportedSceneDraw(objGraphics); }
    private static void ComposePrefix(ref bool __state) { __state = NativeUi.ComposeArt; NativeUi.ComposeArt = true; }
    private static void ComposePostfix(bool __state) { NativeUi.ComposeArt = __state; }
    private static void PortraitComposed(Bitmap __result) { NativeUi.ComposedPortrait(__result); }
    private static void CounterComposed(MethodBase __originalMethod, Graphics toG, int tx, int ty)
    {
        if (NativeUi.Enabled && toG != null) NativeUi.ComposedRegion(toG, tx, ty, __originalMethod.Name == "DrawUnitBig" ? 80 : 40);
    }
    private static void Overview(Bitmap tempBmp) { NativeUi.TrackOverview(tempBmp); }
    private static void OverviewDone(CustomBitmapClass __instance, Bitmap tempBmp, int bwidth, int bheight, bool realhex)
    {
        var game = NativeUi.Field(__instance, "game") as GameClass;
        if (game != null) NativeUi.OverviewBackground(game, tempBmp, bwidth, bheight, realhex);
    }
    private static void ColorTransform(ImageAttributes __instance, object[] __args)
    {
        if (__args.Length > 0 && __args[0] is ColorMatrix) NativeUi.TrackColorTransform(__instance, (ColorMatrix)__args[0]);
    }
    private static void AssetLoaded(string filename, Bitmap __result) { NativeUi.TrackAsset(__result, filename); }
    private static void AssetCreated(Bitmap __instance, string __0) { NativeUi.TrackAsset(__instance, __0); }
    private static void StreamImageLoaded(System.IO.Stream __0, Image __result)
    { var file = __0 as System.IO.FileStream; if (file != null) NativeUi.TrackAsset(__result as Bitmap, file.Name); }
    private static void ImageCloned(Image __instance, object __result)
    { NativeUi.CloneCommands(__instance as Bitmap, __result as Bitmap, new object[0]); }
    private static void BitmapCloned(Bitmap __instance, object[] __args, object __result)
    { NativeUi.CloneCommands(__instance, __result as Bitmap, __args); }
    private static void GraphicsCreated(Image __0, Graphics __result) { NativeUi.TrackGraphics(__0, __result); }
    private static bool Text(MethodBase __originalMethod, object[] __args)
    {
        if (NativeUi.ComposeArt) return true;
        return NativeUi.DrawText(__originalMethod, __args);
    }
    [HarmonyPriority(Priority.First)]
    private static bool Copy(object[] __args)
    {
        if (!NativeUi.Enabled || (NativeUi.ComposeArt && !NativeUi.CaptureScene)) return true;
        var source = (Bitmap)__args[0]; var target = (Bitmap)__args[1];
        if (__args.Length == 4) NativeUi.CopyText(source, target, new Rectangle(0, 0, source.Width, source.Height),
            new Rectangle((int)__args[2], (int)__args[3], source.Width, source.Height));
        else NativeUi.CopyText(source, target, new Rectangle((int)__args[2], (int)__args[3], (int)__args[4], (int)__args[5]),
            new Rectangle((int)__args[6], (int)__args[7], (int)__args[4], (int)__args[5]));
        // Normal UI pixels are represented by the commands above. Keep actual copies
        // for asset construction and compatibility composition, not invisible UI surfaces.
        return NativeUi.ComposeArt || (originalBlits && !NativeUi.LayoutOnly);
    }
    private static void Refresh(object __instance) { NativeUi.ResetText(__instance); }
    private static void DocumentRebuilt(UDSPartClass __instance)
    {
        if (!NativeUi.Enabled) return;
        // MakeBitmap reloads and disposes all element backgrounds, but the original
        // forgets their counter. Repeated native edits otherwise hit its 199-slot cap
        // and silently lose buttons/flags. Keep resolved values and handlers intact.
        NativeUi.SetField(__instance,"backBitmapCounter",-1);
        NativeUi.SetField(__instance,"lastY",0);
        var paper=NativeUi.Field(__instance,"paper") as Bitmap;
        if(paper!=null) {paper.Dispose();NativeUi.SetField(__instance,"paper",null);}
        NativeUi.ResetText(__instance);
    }
    private static bool Draw(Graphics __instance, MethodBase __originalMethod, object[] __args)
    {
        if (!NativeUi.Enabled) return true;
        if (NativeUi.ComposeArt && !NativeUi.CaptureScene) return true;
        if (NativeUi.CaptureAssets && (__originalMethod.Name == "DrawImage" || __originalMethod.Name == "DrawImageUnscaled")) NativeUi.DrawImage(__instance, __args);
        NativeUi.GraphicsDrawsSkipped++;
        if (__originalMethod.Name == "DrawString") NativeUi.DrawText(__originalMethod, __args, __instance);
        else NativeUi.DrawPrimitive(__instance, __originalMethod.Name, __args);
        return NativeUi.ComposeArt;
    }
    private static bool Map(MapPartClass __instance, ref Bitmap __result)
    {
        if (!NativeUi.Enabled) return true;
        NativeUi.MapPaintsSkipped++;
        // Preserve the coordinate-controller geometry without rasterizing its terrain.
        var game = (GameClass)NativeUi.Field(__instance, "game");
        int stepX = Convert.ToInt32(NativeUi.Field(__instance, "t53")), stepY = Convert.ToInt32(NativeUi.Field(__instance, "t48"));
        var map = game.Data.MapObj[game.EditObj.MapSelected];
        int columns = __instance.OwnBitmap.Width / stepX, rows = __instance.OwnBitmap.Height / stepY;
        AccessTools.Field(typeof(MapPartClass), "OffSetX").SetValue(__instance, map.MapWidth < columns - 1 ? stepX * (columns - 1 - map.MapWidth) / 2 : 0);
        AccessTools.Field(typeof(MapPartClass), "OffSetY").SetValue(__instance, map.MapHeight < rows - 1 ? stepY * (rows - 1 - map.MapHeight) / 2 : 0);
        __result = __instance.OwnBitmap;
        return false;
    }
    private static bool Pick(ref Coordinate __result)
    {
        if (!NativeUi.Enabled || !NativeUi.PointerHex.HasValue) return true;
        __result = NativeUi.PointerHex.Value;
        return false;
    }
    private static bool Hex(ref Bitmap __result)
    {
        if (!NativeUi.Enabled) return true;
        NativeUi.HexRastersSkipped++;
        __result = emptyHex;
        return false;
    }
}
