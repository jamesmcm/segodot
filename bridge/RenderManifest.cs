using System;
using System.Collections.Generic;
using Microsoft.VisualBasic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Presentation metadata only. No Bitmap, Graphics, DrawHex or raster serialization.
    internal static class RenderManifest
    {
        private static string Big(string path)
        {
            return String.IsNullOrEmpty(path) || (path.IndexOf('/') < 0 && path.IndexOf('\\') < 0) ? "" : BitmapStore.MakeBigString(path).Replace('\\', '/');
        }
        internal static object Get(GameClass game, Form1 form)
        {
            if (!GameAdapter.Ready(game, form)) throw new BridgeError("not_ready", "Load a human turn before requesting render assets.");
            var terrains = new List<object>();
            for (int i = 0; i <= game.Data.LandscapeTypeCounter; i++)
            {
                var terrain = game.Data.LandscapeTypeObj[i];
                string texture = terrain.PreHexTextureID >= 0 ? BitmapStore.GetFileName(terrain.PreHexTextureID) : terrain.PreHexTextureFileName;
                terrains.Add(GameAdapter.Obj("index", i, "name", terrain.Name, "use_texture", terrain.UsePreHexTexture,
                    "texture", Big(texture), "texture_key", (texture ?? "").Replace('\\', '/'),
                    "border_sheet", Big(terrain.SheetFileName),
                    "use_border", terrain.UsePreHexBorderTexture, "transparent", terrain.Transparent));
            }
            var effects = new List<object>();
            int list = game.Data.RuleVar[451] > 0 ? game.HandyFunctionsObj.GetStringListByID((int)Math.Round(game.Data.RuleVar[451])) : -1;
            if (list >= 0)
            {
                var data = game.Data.StringListObj[list];
                for (int row = 0; row <= data.Length; row++)
                {
                    if (Conversion.Val(data.Data[row, 0]) <= 0) continue;
                    string mode = data.Data[row, 2].Trim().ToLowerInvariant();
                    if (mode == "reload") continue; // loaded_texture already names the substituted asset.
                    effects.Add(GameAdapter.Obj("match", data.Data[row, 1].Replace('\\', '/').ToLowerInvariant(),
                        "mode", mode == "gray" ? "gray" : "multiply",
                        "strength", Conversion.Val(data.Data[row, 3]),
                        "from", new[] { Conversion.Val(data.Data[row, 2]), Conversion.Val(data.Data[row, 3]), Conversion.Val(data.Data[row, 4]) },
                        "to", new[] { Conversion.Val(data.Data[row, 5]), Conversion.Val(data.Data[row, 6]), Conversion.Val(data.Data[row, 7]) }));
                }
            }
            return GameAdapter.Obj("context", Workspace.Context(game), "graphics_revision", Workspace.GraphicsRevision,
                "renderer", "godot-terrain-v1", "terrains", terrains, "effects", effects,
                "texture_period", new[] { 848, 768 }, "texture_offset", new[] { 42, 48 },
                "hex_size", new[] { 128, 96 }, "column_step", 106,
                "limitations", new[] { "Terrain border sheets and original unit sprites are not ported yet; roads and counters use native overlays." });
        }
    }
}
