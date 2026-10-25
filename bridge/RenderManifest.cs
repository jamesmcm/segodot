using System;
using System.Collections.Generic;
using Microsoft.VisualBasic;
using WindowsApplication1;

namespace Segodot.Bridge
{
    // Presentation metadata only. No Bitmap, Graphics, DrawHex or raster serialization.
    internal static class RenderManifest
    {
        internal static string Big(string path)
        {
            return String.IsNullOrEmpty(path) || (path.IndexOf('/') < 0 && path.IndexOf('\\') < 0) ? "" : BitmapStore.MakeBigString(path).Replace('\\', '/');
        }
        internal static object Get(GameClass game, Form1 form)
        {
            if (!GameAdapter.Ready(game, form) && !NativeHistory.Active(form) && !NativePreview.Available(game, form))
                throw new BridgeError("not_ready", "Load a human turn before requesting render assets.");
            var terrains = new List<object>();
            for (int i = 0; i <= game.Data.LandscapeTypeCounter; i++)
            {
                var terrain = game.Data.LandscapeTypeObj[i];
                string texture = terrain.PreHexTextureID >= 0 ? BitmapStore.GetFileName(terrain.PreHexTextureID) : terrain.PreHexTextureFileName;
                var sprites = new List<string>();
                for (int sprite = 0; sprite <= terrain.BasicSpriteCounter; sprite++)
                    sprites.Add(Big(BitmapStore.GetFileName(terrain.BasicSpriteID[sprite])));
                var overrides = new List<int>();
                for (int n = 0; n <= terrain.OverridesCount; n++) overrides.Add(terrain.OverridesType[n]);
                terrains.Add(GameAdapter.Obj("index", i, "name", terrain.Name, "use_texture", terrain.UsePreHexTexture,
                    "texture", Big(texture), "texture_key", (texture ?? "").Replace('\\', '/'),
                    "border_sheet", Big(terrain.SheetFileName),
                    "use_border", terrain.UsePreHexBorderTexture, "transparent", terrain.Transparent, "sprites", sprites,
                    "use_sheet", terrain.UseSheet, "interior", terrain.Interior, "z", terrain.OverridesZ,
                    "pre_hex", Big(BitmapStore.GetFileName(terrain.PreHexPicID)), "regular_pre_hex", terrain.UsePreHexTextureAndRegularPreHex,
                    "border_type", terrain.PreHexBorder, "border_own_z", terrain.usePreHexBorderOwnZ,
                    "overrides", overrides, "extra_exterior", terrain.ExtraExterior, "extra_same", terrain.ExtraExteriorSame));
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
            var roads = new List<object>();
            for (int i = 0; i <= game.Data.RoadTypeCounter; i++)
            {
                var road = game.Data.RoadTypeObj[i];
                roads.Add(GameAdapter.Obj("index", i, "category", road.Category,
                    "sheet", road.UseSheet ? Big(BitmapStore.GetFileName(road.SheetSpriteID)) : ""));
            }
            var rivers = new List<object>();
            for (int i = 0; i <= game.Data.RiverTypeCounter; i++)
            {
                var river = game.Data.RiverTypeObj[i];
                var sprites = new List<string>();
                var layers = new List<string>();
                if (!river.UseSheet && !river.Transparent)
                {
                    if (river.SpecialLayer)
                        for (int mask = 0; mask < 64; mask++)
                        {
                            int sprite = game.SPRITE64[mask & 1, (mask >> 1) & 1, (mask >> 2) & 1,
                                (mask >> 3) & 1, (mask >> 4) & 1, (mask >> 5) & 1];
                            layers.Add(Big(BitmapStore.GetFileName(river.LayerSpriteID[sprite])));
                        }
                    else for (int facing = 0; facing < 6; facing++)
                        sprites.Add(Big(BitmapStore.GetFileName(river.BasicSpriteID[facing])));
                }
                rivers.Add(GameAdapter.Obj("index", i, "transparent", river.Transparent,
                    "sprites", sprites, "layer_sprites", layers, "snake_mode", river.snakeMode,
                    "sheet", river.UseSheet ? Big(BitmapStore.GetFileName(river.SheetSpriteID)) : ""));
            }
            var sheetCells = new List<object>();
            var fonts = new Dictionary<string, object>();
            var attacks = new List<string>();
            foreach(int bitmap in new[]{game.ATTACK0,game.ATTACK1,game.ATTACK2,game.ATTACK3,game.ATTACK4,game.ATTACK5}) attacks.Add(Big(BitmapStore.GetFileName(bitmap)));
            var lightZones = new List<string>(); var darkZones = new List<string>();
            for (int direction = 0; direction < 6; direction++)
            {
                lightZones.Add(Big(BitmapStore.GetFileName(game.LIGHTZONEBORDER[direction])));
                darkZones.Add(Big(BitmapStore.GetFileName(game.LIGHTZONEBORDER[direction])));
            }
            foreach (var field in typeof(GameClass).GetFields(System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.Public))
                if (field.FieldType == typeof(System.Drawing.Font))
                {
                    var font = field.GetValue(game) as System.Drawing.Font;
                    if (font != null) fonts[field.Name] = GameAdapter.Obj("family", font.Name, "size", font.Size,
                        "unit", font.Unit.ToString(), "bold", font.Bold, "italic", font.Italic);
                }
            var arrowCells = new List<object>();
            for (int towardDestination = -1; towardDestination < 6; towardDestination++)
                for (int towardOrigin = -1; towardOrigin < 6; towardOrigin++)
                {
                    var directions = new int[6];
                    if (towardOrigin >= 0) directions[towardOrigin] = 1;
                    if (towardDestination >= 0) directions[towardDestination] = 2;
                    arrowCells.Add(game.ARROW64[directions[0], directions[1], directions[2], directions[3], directions[4], directions[5]]);
                }
            for (int mask = 0; mask < 64; mask++)
            {
                int index = game.SPRITE64[mask & 1, (mask >> 1) & 1, (mask >> 2) & 1,
                    (mask >> 3) & 1, (mask >> 4) & 1, (mask >> 5) & 1];
                sheetCells.Add(new[] { game.SHEETX[index], game.SHEETY[index] });
            }
            return GameAdapter.Obj("context", Workspace.Context(game), "graphics_revision", Workspace.GraphicsRevision,
                "renderer", "godot-terrain-v2", "terrains", terrains, "effects", effects,
                "roads", roads, "rivers", rivers, "sheet_cells", sheetCells,
                "arrow_sheet", Big(BitmapStore.GetFileName(game.ARROWSHEET)), "arrow_cells", arrowCells,
                "movement_shades", new[] { Big(BitmapStore.GetFileName(game.WHITEHEXTRANS)),
                    Big(BitmapStore.GetFileName(game.WHITEHEXTRANS2)), Big(BitmapStore.GetFileName(game.WHITEHEXTRANS3)) },
                "fonts", fonts,
                "history_attacks",attacks, "history_target",Big(BitmapStore.GetFileName(game.TARGETHEX)),
                "zone_borders", lightZones, "foreign_zone_borders", darkZones,

                "texture_period", new[] { 848, 768 }, "texture_offset", new[] { 42, 48 },
                "hex_size", new[] { 128, 96 }, "column_step", 106,
                "limitations", new[] { "Terrain transitions, height shading and original unit counters remain incomplete." });
        }
    }
}
